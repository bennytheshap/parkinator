# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

`parkinator` is a Flutter app that buys a UW "DAILY / Out of Area" parking permit for the current day in as few taps as possible. The permit portal (`https://uwts.t2hosted.com/Account/Portal`) sits behind a Queue-it waiting room and UW NetID SSO + Duo 2FA, so a headless HTTP client is infeasible. Instead the app embeds the portal in a `WebView`, lets the user log in once (session cookies persist), and drives the multi-step purchase by injecting JavaScript. Target platforms: **iOS and Android** only (a Flutter web build cannot drive another site's DOM; the WebView plugins are mobile-only).

## Common commands

```bash
flutter pub get                          # install/refresh dependencies
flutter run -d <device>                  # run on a device (ios / macos / chrome / ...)
flutter analyze                          # static analysis (flutter_lints) — keep clean
flutter test                             # run all tests
flutter test test/log_store_test.dart    # run a single test file
flutter build apk                        # release build (or: ios)
```

`analysis_options.yaml` `include`s `package:flutter_lints/flutter.yaml`. After editing `pubspec.yaml`, run `flutter pub get`.

## Architecture

The app is a single screen (`PermitScreen`) hosting a `WebView` plus an overlay control bar and a collapsible log panel. Three collaborating pieces live under `lib/`:

- **`permit_screen.dart`** — owns the `WebViewController` (JS unrestricted, the `parkinatorBridge` JS channel, a `NavigationDelegate` whose `onPageFinished` feeds the runner). AppBar actions (Inspect DOM / Copy log / Clear log / toggle log) and a Buy FAB whose label reflects the runner's current step.
- **`purchase_runner.dart`** — `PurchaseRunner extends ChangeNotifier`. A state machine: navigate → poll for a URL → inject the step's JS → repeat. Drives the purchase flow `selectpermit → selectvehicle → selectlocation → cart → collect → final`. Also handles sign-in: `maybeAutoSignIn()` (called on portal page load) auto-starts the UW NetID SSO flow when the session has expired; `_ensureSignedIn(wait: true)` (called from `run()`) waits for the user to finish Duo then auto-continues. Exposes `isRunning` / `currentStep` for the FAB.
- **`inspector/automation.dart`** — the JS snippet constants injected per step (`probeLogin`, `clickExtLogin`, `stepSelectPermit`, `stepSelectVehicle`, `stepSelectLocation`, `stepCartContinue`, `stepCollectNext`, `stepFinalAction`). Each is an IIFE that returns a short status string (read via `runJavaScriptReturningResult`) and posts richer detail to `parkinatorBridge`.
- **`inspector/snippets.dart`** — `autoSummary` / `domDump`, the DOM-capture snippets used during Stage A to map the portal's purchase flow. Still wired to the **Inspect DOM** button for re-capturing if the portal changes.
- **`inspector/log_store.dart`** — `ChangeNotifier` log; bridge messages are timestamped and appended; `copyAll()` writes the log to the clipboard.

### How the portal flow is driven

Each wizard page is a distinct `.aspx` URL, so the runner detects step transitions by URL. The `cmdNext` submit button has the same id (`ctl00_ctl01_MainContentPlaceHolder_T2Main_cmdNext`) on every wizard page. The permit-type radio is matched **by label text** ("DAILY" + "OUT OF AREA", excluding "SLU" so the regular permit is chosen over "DAILY / SLU Out of Area") rather than by the brittle numeric radio id.

### Critical ASP.NET gotcha

The T2 portal is WebForms. Set `.checked` on radios/checkboxes **only — never dispatch a `change` event**. Some controls have auto-postback wired to `onchange`; dispatching `change` triggers `__doPostBack` mid-evaluation, tearing down the JS context and surfacing as `PlatformException(FWFEvaluateJavaScriptError)`. ASP.NET reads checkbox/radio state from the POST data on the `cmdNext` postback, so setting `.checked` is sufficient.

## Conventions

- Keep `flutter analyze` clean before committing; tests under `test/` mirror `lib/`.
- The post-`crt/collect.aspx` page is unknown (the permit is $0.00; the tail is likely a simple confirm/receipt). `stepFinalAction` handles it generically — detect a receipt, else click a tight-allowlist action button, else stop and log candidates. If it stalls, capture that page with Inspect DOM and refine.
- Selectors are tied to the live T2 portal DOM; if a step breaks, re-capture with Inspect DOM and update the snippet in `inspector/automation.dart`.
