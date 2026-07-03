# loop_flutter

Loop SDK for Flutter — push notification lifecycle analytics, opt-out consent model, session tracking.

`context.sdk = "loop-flutter"` · `context.sdkVersion = "0.1.0"`

---

## Install

```yaml
# pubspec.yaml
dependencies:
  loop_flutter: ^0.1.0
  firebase_messaging: ^15.0.0
  firebase_core: ^3.0.0
```

---

## Android setup

1. Add `google-services.json` to `android/app/`.
2. Apply the Google Services plugin in `android/app/build.gradle`:

```groovy
apply plugin: 'com.google.gms.google-services'
```

3. In `android/build.gradle` (project level):

```groovy
dependencies {
    classpath 'com.google.gms:google-services:4.4.0'
}
```

No additional Firebase configuration is needed — `loop_flutter` declares the
`firebase_messaging` dependency for you.

---

## iOS setup

1. Add your APNs key in the Firebase console (Project → Cloud Messaging → iOS).
2. Enable **Push Notifications** in Xcode → Signing & Capabilities.
3. Optionally enable **Background Modes → Remote notifications** to receive
   data-payload pushes while backgrounded.

---

## Quickstart

```dart
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:loop_flutter/loop.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();

  // Register Loop's background handler BEFORE runApp.
  FirebaseMessaging.onBackgroundMessage(loopFirebaseBackgroundHandler);

  await Loop.configure(
    apiBase: 'https://loop-ingest.loop-push.workers.dev',
    tenantId: 'your-tenant-id',
    publishableKey: 'lpk_live_…',
  );

  Loop.identify('user@example.com');
  Loop.start(); // emits app_open once per process

  runApp(const MyApp());
}

// Later, after the user grants push permission:
await Loop.registerForPush();

// Track a custom event:
Loop.track('plan_viewed', {'plan': 'pro', 'trial': true});
```

---

## API reference

### `Loop.configure({required apiBase, required tenantId, publishableKey?, appGroup?})`

Configure the SDK. Call once at app launch before any other method. Idempotent.

- `apiBase` — base URL of the Loop ingest worker. Must be `https` (or `http://localhost` for local dev).
- `tenantId` — your tenant id from the Loop dashboard.
- `publishableKey` — `lpk_live_…` key from the dashboard, sent as `Authorization: Bearer …`.
- `appGroup` — iOS App Group id for NSE integration (silently ignored on Android).

### `Loop.identify(String externalId)`

Set the user identity. Must be called before `track`, `registerForPush`, or `setConsent`.

Persists the identity in the platform secure store so push attribution works
after process death.

### `Loop.reset()`

Log out: clears the in-memory and persisted `externalId`. Subsequent calls are
back in the pre-identify state.

### `Loop.start()`

Call at app launch (after `identify`). Emits `app_open {session_id}` once per
process. Installs a `WidgetsBindingObserver` that emits `session_started` when
the app returns from ≥ 30 s in the background.

### `Loop.track(String name, [Map<String, Object?> properties])`

Track a named event. Property values: `String`, `int`, `double`, `bool`, `List`.

Dropped (with a one-time debug log) when called before `identify`.

### `Loop.registerForPush()`

Request push notification permission, obtain the FCM token, and POST
`/v1/register`. Automatically re-registers on token refresh.

On emulators/simulators where no FCM token is available, the SDK emits
`push_registration_failed` and swallows the error gracefully.

Dropped (with a one-time debug log) when called before `identify`.

### `Loop.setConsent({String category = "marketing", required bool optedIn})`

Record an explicit user consent choice.

**Loop is opt-out by default.** A registered device token alone is sufficient for
delivery. Call this only when the user makes an explicit choice in your UI.

An explicit opt-out is always honoured server-side. The choice is written durably
before the network call and replayed after the first successful `/v1/register` —
it can never be lost.

### `Loop.setMarketingConsent(bool optedIn)`

Shorthand for `setConsent(category: "marketing", optedIn: optedIn)`.

### `String Loop.identifyForRevenueCat(String userId)`

Calls `identify(userId)` and returns `userId` unchanged, to hand to RevenueCat:

```dart
final uid = Loop.identifyForRevenueCat(currentUser.id);
await Purchases.logIn(uid);
```

No dependency on the RevenueCat SDK.

---

## Push background handler (required)

Register `loopFirebaseBackgroundHandler` as the FCM background handler **before
`runApp`**. It emits the `received` event for deliverability tracking:

```dart
FirebaseMessaging.onBackgroundMessage(loopFirebaseBackgroundHandler);
```

### Coexistence with your own background handler

If your app already has a background handler, forward to Loop's handler from it:

```dart
@pragma('vm:entry-point')
Future<void> myBackgroundHandler(RemoteMessage message) async {
  await loopFirebaseBackgroundHandler(message);
  // ... your own logic ...
}

// In main():
FirebaseMessaging.onBackgroundMessage(myBackgroundHandler);
```

---

## Consent model

Loop operates on an **opt-out model**. Device registration alone = deliverable.
`setConsent` / `setMarketingConsent` are for recording explicit user choices only
(e.g. a toggle in your Settings screen). Never auto-call them.

```dart
// User turns the marketing toggle OFF in Settings:
Loop.setMarketingConsent(false);

// User turns it back ON:
Loop.setMarketingConsent(true);
```

---

## RevenueCat integration

```dart
final uid = Loop.identifyForRevenueCat(currentUser.id);
await Purchases.configure(PurchasesConfiguration('appl_…')..appUserID = uid);
```

---

## Security

- `publishableKey` (`lpk_live_…`) is a **publishable** write-key — safe to ship in
  client code, same as iOS. Never embed any other key.
- `http://` bases are only accepted towards loopback (`localhost`, `127.0.0.1`,
  `::1`, `*.localhost`). Any other cleartext base is rejected and all sends
  become no-ops.
- Identity is stored in `flutter_secure_storage` (Keychain on iOS /
  EncryptedSharedPreferences on Android). No cleartext fallback.

---

## Transport behaviour

| Scenario | Action |
|---|---|
| Network error | Retry with backoff |
| HTTP 5xx / 429 | Retry with backoff |
| HTTP 404 for consent | Retry (backend user may not exist yet) |
| HTTP 4xx (other) | Drop silently |
| Max retries (events/register) | 4 |
| Max retries (consent) | 8 |
| Backoff formula | `min(2^attempt × 0.5 s, 30 s)` |

---

## Logging

Debug-build diagnostics are prefixed `[Loop]` and gated on `kDebugMode` — they
are stripped from release builds. The one exception is the cleartext-http error,
which is logged in release as a static error message (no keys or URLs with credentials).
