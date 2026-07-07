// Per-step JavaScript injected by PurchaseRunner. Each snippet is an IIFE
// that returns a short status string ('ok' | 'no-match' | 'no-next' | ...)
// synchronously (read via runJavaScriptReturningResult) and posts richer
// detail to the `parkinatorBridge` channel for the log panel.

/// Returns 'true' if the user is logged in (Logout link / "Welcome," present),
/// 'false' otherwise. Run on /Account/Portal.
const String probeLogin = r'''
(function () {
  var html = document.documentElement ? document.documentElement.innerHTML : '';
  var loggedIn = html.indexOf('Logout') >= 0 || /Welcome,\s/i.test(html);
  return loggedIn ? 'true' : 'false';
})();
''';

/// On /cmn/auth_ext.aspx: click the "UW Login" button to start the SAML
/// redirect to the UW NetID IdP. Returns 'clicked' | 'no-button'. The click
/// triggers a full navigation, so the eval may surface as a context-torn
/// error on some platforms — callers tolerate that and wait for the IdP URL.
const String clickExtLogin = r'''
(function () {
  var btn = document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_cmdExtLogin');
  if (!btn) return 'no-button';
  btn.click();
  return 'clicked';
})();
''';

/// On /per/selectpermit.aspx: find the radio whose label text contains
/// "DAILY" and "OUT OF AREA" but EXCLUDES "SLU" (so "DAILY / SLU Out of Area"
/// is not selected — the desired permit is "DAILY / Out of Area"), check it,
/// tick the terms checkbox, click Next. Returns 'ok' | 'no-match' | 'no-next'.
const String stepSelectPermit = r'''
(function () {
  function labelFor(r) {
    if (r.id) {
      var lab = document.querySelector('label[for="' + r.id + '"]');
      if (lab) return lab.innerText || lab.textContent || '';
    }
    var node = r, i = 0;
    while (node && i < 4) { node = node.parentElement; i++; if (!node) break;
      var lab2 = node.querySelector('label'); if (lab2) return lab2.innerText || ''; }
    var row = r.closest('tr') || r.closest('li') || r.closest('dd') || r.closest('fieldset') || r.closest('.radio, .checkbox');
    if (row) return row.innerText || row.textContent || '';
    return '';
  }
  var radios = Array.prototype.slice.call(document.querySelectorAll('input[name=radChoosePermit]'));
  var target = radios.filter(function (r) {
    var t = (labelFor(r) || '').toUpperCase();
    return t.indexOf('DAILY') >= 0 && t.indexOf('OUT OF AREA') >= 0 && t.indexOf('SLU') < 0;
  })[0];
  if (!target) {
    parkinatorBridge.postMessage(JSON.stringify({
      type: 'step', step: 'selectpermit', status: 'no-match',
      options: radios.map(function (r) { return { id: r.id, label: (labelFor(r) || '').trim().slice(0, 80) }; })
    }));
    return 'no-match';
  }
  // Set .checked only — do NOT dispatch a change event. ASP.NET reads radio
  // state from the POST on the cmdNext postback; dispatching 'change' can
  // trigger an auto-postback that tears down the JS context mid-evaluation.
  target.checked = true;
  var ag = document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_chkAgreement_chk0');
  if (ag) ag.checked = true;
  parkinatorBridge.postMessage(JSON.stringify({
    type: 'step', step: 'selectpermit', status: 'selected',
    id: target.id, label: (labelFor(target) || '').trim().slice(0, 80)
  }));
  var next = document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_cmdNext');
  if (!next) return 'no-next';
  next.click();
  return 'ok';
})();
''';

/// On /per/selectvehicle.aspx: check the first unchecked vehicle checkbox
/// (data-grid control `chkChooseVehicles`), then click Next. Returns
/// 'ok' | 'no-next'. Sets `.checked` only — no change event (see note on
/// stepSelectPermit: dispatching 'change' can trigger an auto-postback that
/// tears down the JS context).
const String stepSelectVehicle = r'''
(function () {
  var boxes = Array.prototype.slice.call(document.querySelectorAll('input[type=checkbox][id$="chkChooseVehicles"]'));
  var pick = boxes.filter(function (b) { return !b.checked; })[0];
  if (pick) {
    pick.checked = true;
    parkinatorBridge.postMessage(JSON.stringify({ type: 'step', step: 'selectvehicle', status: 'checked', id: pick.id }));
  } else if (boxes.length) {
    parkinatorBridge.postMessage(JSON.stringify({ type: 'step', step: 'selectvehicle', status: 'already-checked' }));
  }
  var next = document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_cmdNext');
  if (!next) return 'no-next';
  next.click();
  return 'ok';
})();
''';

/// On /per/selectlocation.aspx: click Next. (Out-of-Area permits typically
/// need no location choice; if one is required we'll capture it next run.)
/// Returns 'ok' | 'no-next'.
const String stepSelectLocation = r'''
(function () {
  var next = document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_cmdNext');
  if (!next) return 'no-next';
  next.click();
  return 'ok';
})();
''';

/// On /crt/view.aspx (cart): proceed via the email-continue button.
/// Returns 'ok' | 'no-next'.
const String stepCartContinue = r'''
(function () {
  var btn = document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_collectEmailForAuthenticatedUser_btnContinue')
    || document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_cmdNext');
  if (!btn) return 'no-next';
  btn.click();
  return 'ok';
})();
''';

/// On /crt/collect.aspx (payment info): tick the agreement checkbox, click Next.
/// Returns 'ok' | 'no-next'.
const String stepCollectNext = r'''
(function () {
  var ag = document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_chkAgreement');
  if (ag) ag.checked = true;
  var next = document.getElementById('ctl00_ctl01_MainContentPlaceHolder_T2Main_cmdNext');
  if (!next) return 'no-next';
  next.click();
  return 'ok';
})();
''';

/// Generic final step. If the page looks like a receipt/confirmation, returns
/// 'done'. Otherwise finds a conservative primary-action button (Pay Now /
/// Submit / Confirm / Complete / Next) and clicks it. Returns
/// 'done' | 'clicked' | 'stuck'. Posts candidate list when stuck.
const String stepFinalAction = r'''
(function () {
  var html = (document.documentElement && document.documentElement.innerHTML) || '';
  var url = location.href.toLowerCase();
  var doneHints = ['receipt', 'order number', 'your permit', 'confirmation', 'thank you', 'purchase is complete', 'view your permits'];
  if (doneHints.some(function (h) { return html.toLowerCase().indexOf(h) >= 0 || url.indexOf(h.replace(/\s/g,'')) >= 0; })) {
    return 'done';
  }
  function textOf(b) { return (b.innerText || b.value || b.textContent || '').trim().toLowerCase(); }
  var all = Array.prototype.slice.call(document.querySelectorAll('input[type=submit], button[type=submit], button, a'));
  var bad = ['cancel', 'remove', 'back', 'previous', 'logout', 'sign out', 'add citation', 'menu', 'navigation', 'edit'];
  var good = ['pay now', 'submit payment', 'submit order', 'place order', 'complete purchase', 'complete', 'confirm', 'finish', 'continue', 'next'];
  var cands = all.filter(function (b) {
    var t = textOf(b); if (!t) return false;
    if (bad.some(function (k) { return t.indexOf(k) >= 0; })) return false;
    return good.some(function (k) { return t.indexOf(k) >= 0; });
  });
  if (!cands.length) {
    parkinatorBridge.postMessage(JSON.stringify({ type: 'step', step: 'final', status: 'stuck',
      candidates: all.map(function (b) { return { tag: b.tagName, id: b.id, text: textOf(b).slice(0, 60), href: b.href || null }; }).slice(0, 40) }));
    return 'stuck';
  }
  var pick = cands[0];
  parkinatorBridge.postMessage(JSON.stringify({ type: 'step', step: 'final', status: 'clicked', id: pick.id, text: textOf(pick).slice(0, 60) }));
  pick.click();
  return 'clicked';
})();
''';
