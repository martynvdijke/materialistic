# Push notifications (FCM, client scaffolding)

Materialistic is a third-party Hacker News client with **no backend of its own**.
There is no server to configure and no device-registration endpoint, so this is
an FCM-ready client, not a push pipeline: the app can initialise Firebase,
obtain a token and show foreground messages, but nothing sends to that token
yet.

FCM is optional. With no Firebase values the app logs
`Push disabled: FCM --dart-define values are not set` once, never initialises
Firebase, and behaves exactly as before.

## How it fits together

| Piece | File |
|---|---|
| Build-time options from `--dart-define`, Firebase init, plugin adapter | `flutter_app/lib/src/push/firebase_push.dart` |
| No-op service, foreground stream, token-registration seam | `flutter_app/lib/src/push/push_service.dart` |
| Startup call (unawaited, after telemetry) | `flutter_app/lib/main.dart` |
| Foreground banner | `flutter_app/lib/app.dart` (`_DeepLinkListener`) |
| `POST_NOTIFICATIONS` + default channel meta-data | `flutter_app/android/app/src/main/AndroidManifest.xml` |

`google-services.json` and the Google Services Gradle plugin are **not** used:
`FirebaseOptions` is passed explicitly from Dart, exactly like the telemetry
build-time configuration.

## What an operator needs

1. Create a Firebase project, then **Add app → Android** with package
   `xyz.vandijke.materialistic`. Skip downloading `google-services.json`.
2. Note the four values under **Project settings → General → Your apps**:
   `apiKey`, `appId` (`1:...:android:...`), `messagingSenderId` (project
   number) and `projectId`. `storageBucket` is optional.
3. Build with them:

   ```sh
   cd flutter_app
   flutter build apk --release \
     --dart-define=FCM_API_KEY=AIza...example \
     --dart-define=FCM_APP_ID=1:000000000000:android:0000000000000000 \
     --dart-define=FCM_MESSAGING_SENDER_ID=000000000000 \
     --dart-define=FCM_PROJECT_ID=example-project
   # --dart-define=FCM_STORAGE_BUCKET=example-project.appspot.com   optional
   ```

   Omitting any of the four required values (or passing an empty string)
   leaves push disabled in that build, so CI can pass `${{ secrets.FCM_* }}`
   unconditionally.

No real credentials belong in this repository; the values above are
placeholders.

## Behaviour

- `initialisePush()` runs unawaited at startup. All configuration and
  initialisation errors are caught and only logged.
- Permission is **never** requested at launch. `PushService.requestPermission()`
  is exposed for a future settings toggle; startup registers the token only
  when notifications are already allowed.
- Foreground messages are delivered on `PushService.onForegroundMessage` and
  shown as a SnackBar (`app.dart`). Backgrounded/closed apps use the system
  tray; the app does not bundle `flutter_local_notifications`, so there is no
  custom notification rendering yet.
- The token goes to `PushTokenRegistrar`. The default
  `NoopPushTokenRegistrar` logs it in debug builds only and drops it; see the
  `TODO(push)` in `push_service.dart` for where a backend client would go.

## Limits

- Cold-starting a force-stopped app from a push needs a build-time Firebase
  Android app (Gradle plugin / `google-services.json`), which this scaffolding
  deliberately avoids. Delivery is best effort while the process is alive.
- `firebase_messaging` 17 deprecates `getToken()`/`onTokenRefresh` in favour of
  `register()`/`onRegistered`; the token API is kept (with `ignore:` comments)
  until the registration backend decides what it needs.
- The manifest names the channel `materialistic_default`, but no channel is
  created yet, so Android uses the FCM fallback channel. A future
  notification-display implementation must create it.
