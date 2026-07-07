# parkinator

A Flutter app that buys a University of Washington **DAILY / Out of Area** parking permit for the current day in as few taps as possible.

The UW T2 permit portal (`https://uwts.t2hosted.com/Account/Portal`) sits behind a Queue-it waiting room and UW NetID SSO + Duo 2FA, so parkinator embeds the portal in a WebView: you log in once (session cookies persist), then injected JavaScript drives the multi-step purchase. iOS and Android only.

## Run

**The dependencies used by this project may only work on mobile devices.** So make sure to choose a mobile device as a run target.

```bash
flutter pub get
flutter run
```

On launch, if your session has expired the app automatically enters the UW NetID sign-in flow. After logging in (NetID + Duo), tap **Buy today's permit**. See `CLAUDE.md` for architecture and development notes.
