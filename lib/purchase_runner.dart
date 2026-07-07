import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'inspector/automation.dart' as js;
import 'inspector/log_store.dart';

/// Drives the DAILY / Out of Area permit purchase through the T2 portal.
///
/// A small state machine: navigate → wait for URL → inject the step's JS →
/// repeat. Each step's JS returns a short status synchronously and posts
/// richer detail to the `parkinatorBridge` channel (which the LogStore
/// already surfaces). Progress and errors are written to [log].
///
/// Extends [ChangeNotifier] so the Buy button can reflect [isRunning].
class PurchaseRunner extends ChangeNotifier {
  PurchaseRunner({
    required this.controller,
    required this.log,
    required this.onUrlChanged,
  });

  final WebViewController controller;
  final LogStore log;
  final ValueChanged<String> onUrlChanged;

  static final Uri _portalUrl =
      Uri.parse('https://uwts.t2hosted.com/Account/Portal');
  static final Uri _selectPermitUrl =
      Uri.parse('https://uwts.t2hosted.com/per/selectpermit.aspx');
  static final Uri _authUrl =
      Uri.parse('https://uwts.t2hosted.com/cmn/auth.aspx');

  bool _running = false;
  bool get isRunning => _running;

  /// True once we've kicked off the SSO redirect this session, so launch-time
  /// auto-sign-in and a concurrent Buy tap don't both try to drive login.
  bool _signInTriggered = false;

  /// The name of the step currently executing (e.g. 'selectvehicle'), or ''
  /// when nothing is running. Surfaces progress to the Buy button.
  String currentStep = '';

  /// The most recent URL reported by the WebView's navigation delegate.
  /// Updated by [onPageFinished] so the runner can poll for page transitions.
  String currentUrl = '';

  void onPageFinished(String url) {
    currentUrl = url;
    onUrlChanged(url);
  }

  /// Runs the full purchase. Safe to call from the UI; re-entrancy is ignored.
  Future<void> run() async {
    if (_running) return;
    _running = true;
    currentStep = 'start';
    notifyListeners();
    log.add('▶ Starting purchase flow');
    try {
      await _ensureSignedIn(wait: true);
      await _step('selectpermit', '/per/selectpermit.aspx', js.stepSelectPermit,
          skipTo: _selectPermitUrl);
      await _step('selectvehicle', '/per/selectvehicle.aspx', js.stepSelectVehicle);
      await _step('selectlocation', '/per/selectlocation.aspx', js.stepSelectLocation);
      await _step('cart', '/crt/view.aspx', js.stepCartContinue);
      await _step('collect', '/crt/collect.aspx', js.stepCollectNext);
      await _finalSteps();
      log.add('✓ Purchase flow complete');
    } on _StepError catch (e) {
      log.add('✗ ${e.message} (at $currentUrl)');
    } catch (e) {
      log.add('✗ Unexpected error: $e (at $currentUrl)');
    } finally {
      _running = false;
      currentStep = '';
      notifyListeners();
    }
  }

  /// Called from the UI when the portal page finishes loading. If the session
  /// has expired, automatically starts the UW NetID SSO flow so the user lands
  /// on the NetID page without manually tapping LOGIN. Fire-and-forget: it
  /// leaves the user on the IdP page; a later Buy tap waits for completion.
  Future<void> maybeAutoSignIn() async {
    if (_running || _signInTriggered) return;
    if (!currentUrl.toLowerCase().contains('/account/portal')) return;
    if (await _eval(js.probeLogin) == 'true') return; // session still valid
    _running = true;
    currentStep = 'signin';
    notifyListeners();
    try {
      await _triggerSignIn();
      log.add('• Sign-in started — complete UW NetID + Duo, then tap Buy.');
    } on _StepError catch (e) {
      log.add('✗ Auto sign-in failed: ${e.message}');
    } catch (e) {
      log.add('✗ Auto sign-in error: $e');
    } finally {
      _running = false;
      currentStep = '';
      notifyListeners();
    }
  }

  /// Ensures the user is logged in. If not, kicks off SSO and (when [wait] is
  /// true) blocks until the user finishes NetID + Duo and lands back on the
  /// portal — so a Buy tap auto-continues after login. Never navigates away
  /// from an in-progress IdP/Duo page.
  Future<void> _ensureSignedIn({required bool wait}) async {
    currentStep = 'login';
    notifyListeners();
    final url = currentUrl.toLowerCase();
    final onPortal = url.contains('/account/portal');
    final onSso = url.contains('idp.u.washington.edu') ||
        url.contains('duosecurity.com');
    if (!onPortal && !onSso) {
      await _load(_portalUrl);
    }
    if (await _eval(js.probeLogin) == 'true') {
      log.add('• Logged in');
      return;
    }
    if (!onSso) {
      log.add('• Not logged in — starting sign-in');
      await _triggerSignIn();
    } else {
      log.add('• Sign-in already in progress on IdP page');
    }
    if (!wait) return;
    if (!await _waitForLogin(timeoutSeconds: 180)) {
      throw _StepError('Sign-in timed out — complete UW NetID + Duo, then tap '
          'Buy again.');
    }
    log.add('• Logged in');
  }

  /// Navigates to the T2 auth page (which redirects to auth_ext.aspx) and
  /// clicks the "UW Login" button to begin the SAML redirect to the IdP.
  Future<void> _triggerSignIn() async {
    if (_signInTriggered) return;
    _signInTriggered = true;
    await _load(_authUrl);
    if (!await _waitForPath('/cmn/auth_ext.aspx', timeoutSeconds: 20)) {
      throw _StepError('Did not reach the UW Login page (auth_ext.aspx)');
    }
    final st = await _eval(js.clickExtLogin);
    // 'clicked' is the happy path; 'error' can happen when the click's
    // navigation tears down the JS context before the value returns — treat
    // both as success and let _waitForLogin confirm the redirect.
    if (st == 'no-button') {
      throw _StepError('UW Login button not found on auth_ext.aspx');
    }
  }

  /// Polls until the user has completed NetID + Duo and returned to the portal
  /// in a logged-in state.
  Future<bool> _waitForLogin({required int timeoutSeconds}) async {
    final deadline = DateTime.now().add(Duration(seconds: timeoutSeconds));
    while (DateTime.now().isBefore(deadline)) {
      if (currentUrl.toLowerCase().contains('/account/portal') &&
          await _eval(js.probeLogin) == 'true') {
        return true;
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    return false;
  }

  /// Runs [action] once the WebView reaches a URL containing [pathContains].
  /// If [skipTo] is given, that URL is loaded first (we skip the intro page).
  Future<void> _step(
    String name,
    String pathContains,
    String action, {
    Uri? skipTo,
  }) async {
    currentStep = name;
    notifyListeners();
    if (skipTo != null) {
      await _load(skipTo);
    }
    if (!await _waitForPath(pathContains)) {
      throw _StepError('Timed out waiting for $name ($pathContains)');
    }
    final status = await _eval(action);
    log.add('• $name → $status');
    if (status == 'no-match' || status == 'no-next' || status == 'stuck') {
      throw _StepError('$name step could not proceed ($status); see log.');
    }
    // Give the postback navigation a moment to begin before the next step polls.
    await _briefDelay();
  }

  /// After the collect step, the remaining pages are unknown. Loop a few times:
  /// detect a receipt (done), or click a conservative action button, or give up.
  Future<void> _finalSteps() async {
    currentStep = 'final';
    notifyListeners();
    for (var i = 0; i < 4; i++) {
      // Wait for *some* navigation away from collect.aspx.
      final moved = await _waitForChange(offPath: '/crt/collect.aspx', timeoutSeconds: 30);
      if (!moved) {
        throw _StepError('Timed out waiting for the page after payment info');
      }
      final status = await _eval(js.stepFinalAction);
      log.add('• final[$i] → $status');
      if (status == 'done') return;
      if (status == 'stuck') {
        throw _StepError('Reached an unknown page after payment; see log for '
            'candidate buttons, then refine.');
      }
      await _briefDelay();
    }
    throw _StepError('Too many final-step attempts; see log.');
  }

  // --- low-level helpers -------------------------------------------------

  Future<void> _load(Uri url) async {
    currentUrl = '';
    await controller.loadRequest(url);
    // Wait until onPageFinished fires for this load.
    const maxWait = Duration(seconds: 30);
    final deadline = DateTime.now().add(maxWait);
    while (DateTime.now().isBefore(deadline) && currentUrl.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (currentUrl.isEmpty) {
      throw _StepError('Page did not load: $url');
    }
  }

  Future<bool> _waitForPath(String pathContains,
      {int timeoutSeconds = 30}) async {
    final deadline = DateTime.now().add(Duration(seconds: timeoutSeconds));
    while (DateTime.now().isBefore(deadline)) {
      if (currentUrl.toLowerCase().contains(pathContains.toLowerCase())) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return false;
  }

  Future<bool> _waitForChange({
    required String offPath,
    required int timeoutSeconds,
  }) async {
    final deadline = DateTime.now().add(Duration(seconds: timeoutSeconds));
    while (DateTime.now().isBefore(deadline)) {
      if (!currentUrl.toLowerCase().contains(offPath.toLowerCase())) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return false;
  }

  Future<void> _briefDelay() async {
    // Let the ASP.NET postback navigation begin before we poll for the next URL.
    await Future<void>.delayed(const Duration(milliseconds: 800));
  }

  /// Evaluates an IIFE snippet that returns a string. On iOS/WKWebView the
  /// string result can come back wrapped in quotes; strip them.
  Future<String> _eval(String js) async {
    try {
      final result = await controller.runJavaScriptReturningResult(js);
      return _normalize(result);
    } catch (e) {
      log.add('  (eval error: $e)');
      return 'error';
    }
  }

  String _normalize(Object? result) {
    var s = result.toString();
    // WKWebView returns string literals with surrounding quotes.
    if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
      try {
        s = (jsonDecode(s) as String).toString();
      } catch (_) {
        s = s.substring(1, s.length - 1);
      }
    }
    return s;
  }
}

class _StepError implements Exception {
  _StepError(this.message);
  final String message;
  @override
  String toString() => message;
}
