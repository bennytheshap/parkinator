# Parkinator — one-tap UW daily permit purchase

## Context

The user (UW employee) buys a "DAILY / Out of Area" parking permit every workday through the UW T2 portal at `https://uwts.t2hosted.com/Account/Portal`. The portal sits behind a Queue-it virtual waiting room (`permitlobby.t2hosted.com`) and authenticates via UW NetID SSO with Duo 2FA — both of which make a headless Dart HTTP client infeasible (Queue-it interstitial, Shibboleth redirect, Duo push approval, CSRF/viewstate). The robust approach is a Flutter app with an embedded **WebView**: the user logs in once (cookies persist across launches), then injected JavaScript drives the multi-step purchase. The user confirmed: target iOS/Android, a saved payment method is on file, a default vehicle exists, and they want a debug-inspector mode first so we can capture the exact DOM (which we cannot see from outside the authenticated session) before writing the automation.

Goal: open app → tap one button → permit for today is purchased. (First run still requires NetID + Duo; subsequent runs reuse the persisted session, so no re-login unless the session expired.)

## Approach

WebView + injected JavaScript, built in two stages. **Stage A (this implementation)** ships the app shell + the debug inspector so the user can log in and capture the purchase flow. **Stage B** fills in the automation JS from the captured DOM and wires the one-tap buy button.

## Stage A — app shell + debug inspector

### Dependencies (`pubspec.yaml`)
- `webview_flutter: ^4.10.0` (core)
- `webview_flutter_wkwebview: ^3.16.0` (iOS)
- `webview_flutter_android: ^4.3.0` (Android)
- Keep existing `flutter_lints`.

### Files to create/modify
- `lib/main.dart` — replace scaffold: `runApp(MaterialApp(home: PermitScreen()))`.
- `lib/permit_screen.dart` — main screen. Holds the `WebViewController`, an overlay control bar, and a collapsible log panel.
- `lib/inspector/snippets.dart` — pure-Dart string constants of the JS we inject (kept here so Stage B can add an `automation` snippet alongside).
- `lib/inspector/log_store.dart` — simple `ValueNotifier<List<String>>` log with a `copyAll()` that writes to clipboard via `services.dart`.

### WebView setup (`permit_screen.dart`)
- `WebViewController()`
  - `setJavaScriptMode(JavaScriptMode.unmasked)` — required for both inspection and automation.
  - `addJavaScriptChannel('parkinatorBridge', onMessageReceived: ...)` — JS posts `JSON.stringify({type, url, summary})` back to Dart; Dart appends to `LogStore`.
  - `setNavigationCallback`/`onPageFinished` — on every page load, run the **auto-summary** snippet (below) so the user just clicks through the portal and every step is captured.
  - `loadRequest(Uri.parse('https://uwts.t2hosted.com/Account/Portal'))`.
- Cookie persistence: rely on the platform WebView's default persistent cookie store (WKWebView / Android WebView reuse the app's store across launches). No extra code unless testing shows otherwise; fallback is to capture `document.cookie` via the bridge and re-inject with `WebViewCookieManager` next launch.
- Overlay controls (a `Stack` over the WebView):
  - **Inspect DOM** button — runs the richer DOM-dump snippet on the current page.
  - **Copy log** button — copies the full captured log to clipboard so the user can paste it back to me.
  - **Clear log** button.
  - Collapsible log panel showing the tail of captured entries.

### Inspector JS snippets (`inspector/snippets.dart`)

`autoSummary` (run on every `onPageFinished`):
```js
(function(){
  var btns = [...document.querySelectorAll('button,a,input[type=submit]')]
    .map(e => ({tag:e.tagName, id:e.id, name:e.name||null, text:(e.innerText||e.value||'').trim().slice(0,60), href:e.href||null}))
    .filter(b => b.text || b.id || b.name).slice(0,40);
  parkinatorBridge.postMessage(JSON.stringify({type:'page', url:location.href, title:document.title, buttons:btns}));
})();
```

`domDump` (run on **Inspect DOM** tap — richer, includes selects/forms):
```js
(function(){
  var pick = sel => [...document.querySelectorAll(sel)].map(e=>({tag:e.tagName,id:e.id,name:e.name,type:e.type||null,text:(e.innerText||e.value||'').trim().slice(0,80),href:e.href||null,options: e.tagName==='SELECT'?[...e.options].map(o=>o.value+':'+o.text):null}));
  parkinatorBridge.postMessage(JSON.stringify({type:'dump', url:location.href,
    links:pick('a'), , buttons:pick('button,input[type=submit],input[type=button]'),
    selects:pick('select'), inputs:pick('input:not([type=submit])')}));
})();
```
(Both wrapped via `controller.runJavaScript(...)`; bridge messages arrive async through the channel.)

### Platform config
- iOS `ios/Runner/Info.plist`: portal is HTTPS so ATS needs no exception. webview_flutter_wkwebview requires iOS deployment target ≥ 12.0 (current template is higher — verify).
- Android `android/app/build.gradle`: `minSdkVersion` ≥ 19 (current template is higher — verify).

### Stage A verification
1. `flutter pub get`
2. `flutter run -d <ios-or-android-device>`
3. App loads portal → Queue-it waiting room renders → clears → UW NetID login page.
4. User logs in (NetID + Duo push). Lands on the T2 portal dashboard.
5. User manually walks the real purchase: navigate to permits → "DAILY / Out of Area" → today → add to cart → checkout → confirm.
6. At each page, the auto-summary logs URL + visible buttons/links. **Inspect DOM** on each key page captures the full element map. **Copy log** → paste back.
7. From the captured log we extract the exact selectors/steps for Stage B.

## Stage B — automation (after DOM captured)

- Add `inspector/automation.dart`: a JS string that, when run on the portal, performs the captured steps — e.g. `document.querySelector('<buyPermitsBtn>').click()` → wait for page → `querySelector('<dailyOutOfAreaOption>').click()` → ... → checkout → confirm. Step sequencing uses a small `async function` with `MutationObserver`/polling helpers (a `waitForSelector(sel, timeout)` utility inside the snippet) since clicks trigger async navigation/SPA updates.
- Replace the **Inspect DOM** button with a primary **Buy today's permit** button that runs `automation` JS; status (each step reached / success / error) flows back through `parkinatorBridge` and renders in the log panel.
- The JS targets "today's date" via `new Date()` in-browser where a date picker is involved (the portal renders in the device's timezone, which matches UW).
- Keep the inspector accessible behind a debug toggle so we can re-capture if the portal changes.

### Stage B verification
1. Log in once (session persists).
2. Tap **Buy today's permit** → JS drives the flow → confirmation/receipt page appears.
3. Verify in the portal's order history that a DAILY / Out of Area permit for today was purchased.
4. Kill & relaunch app → session still valid (no re-login) → tap Buy again works.
5. Force session expiry (clear cookies or wait) → tapping Buy lands on NetID login → after Duo, re-run Buy.

## Notes / risks
- **Queue-it**: handled implicitly by the WebView (it renders the interstitial and follows the redirect when the queue clears). No code needed; just don't block on it.
- **Session lifetime**: UW SSO sessions expire (often hours–a day). When expired, the Buy flow will hit the login page; the user re-does Duo, then taps Buy again. Acceptable per the user's "few clicks" goal.
- **Portal UI changes**: selectors will break if T2 updates the portal. The debug-inspector mode stays available for re-capture.
- **Money safety**: Stage B keeps an explicit **Buy** tap rather than auto-purchasing on launch, so a real transaction never fires without intent.
