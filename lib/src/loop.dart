import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/widgets.dart';

import 'config.dart';
import 'lifecycle.dart';
import 'log.dart';
import 'models.dart';
import 'pending_consent.dart';
import 'platform_context.dart';
import 'push.dart';
import 'secure_store.dart';
import 'session_manager.dart';
import 'transport.dart';

/// The Loop SDK facade.
///
/// All methods are static. Fire-and-forget: they return or complete when the
/// call is *enqueued*, never when the HTTP round-trip finishes. No method throws
/// for network reasons.
///
/// ## Quick start
///
/// ```dart
/// void main() async {
///   WidgetsFlutterBinding.ensureInitialized();
///   await Firebase.initializeApp();
///   FirebaseMessaging.onBackgroundMessage(loopFirebaseBackgroundHandler);
///
///   await Loop.configure(
///     apiBase: 'https://loop-ingest.loop-push.workers.dev',
///     tenantId: 'your-tenant-id',
///     publishableKey: 'lpk_live_…',
///   );
///   Loop.identify('user@example.com');
///   Loop.start();
///   await Loop.registerForPush();
///   Loop.track('plan_viewed');
///   runApp(const MyApp());
/// }
/// ```
class Loop {
  Loop._();

  // ---------------------------------------------------------------------------
  // Singleton state (private, accessed only through static methods)
  // ---------------------------------------------------------------------------

  static LoopConfig? _config;
  static Transport? _transport;
  static String? _externalId;
  static PlatformContext? _platformCtx;
  static SessionManager? _sessionManager;
  static LoopLifecycleObserver? _lifecycleObserver;
  static PushManager? _pushManager;

  // N22 — warn at most once per process when track/register/consent is called
  // before identify(). Shared across all triggering methods.
  static bool _didWarnNoIdentity = false;

  // Loop.start() emits app_open at most once per process.
  static bool _didEmitAppOpen = false;

  // ---------------------------------------------------------------------------
  // configure
  // ---------------------------------------------------------------------------

  /// Configure the SDK. Must be called before any other method.
  ///
  /// `apiBase` defaults to the Loop production endpoint in doc samples — always
  /// pass it explicitly.
  ///
  /// `publishableKey` (`lpk_live_…`) is sent as `Authorization: Bearer …`.
  ///
  /// `appGroup` is accepted for future iOS NSE integration; silently ignored on
  /// Android. Keeping it makes one call site work for both OSes.
  ///
  /// Idempotent; may be called again to reconfigure.
  static Future<void> configure({
    required String apiBase,
    required String tenantId,
    String? publishableKey,
    String? appGroup,
  }) async {
    final config = LoopConfig(
      apiBase: apiBase,
      tenantId: tenantId,
      publishableKey: publishableKey,
      appGroup: appGroup,
    );
    _config = config;
    _transport = Transport(config);

    // Fetch platform metadata (os, appVersion, installSource, …).
    _platformCtx = await PlatformContext.fetch();

    // Restore persisted identity so attribution survives process death.
    final stored = await LoopSecureStore.loadIdentity();
    if (_externalId == null && stored.externalId != null) {
      _externalId = stored.externalId;
      LoopLog.debug('restored externalId from secure store');
    }

    // Persist config for background isolate (received handler).
    await LoopSecureStore.saveIdentity(
      externalId: _externalId,
      tenantId: tenantId,
      publishableKey: publishableKey,
      apiBase: apiBase,
    );

    // Build push manager with lazy accessors (reads current state at dispatch).
    _pushManager = PushManager(
      getExternalId: () => _externalId,
      getTransport: () => _transport,
      getPlatformCtx: () => _platformCtx,
      onRegisterSuccess: (externalId) => _replayPendingConsent(externalId),
      trackInternal: _internalTrack,
    );

    // Wire open/received callbacks. The cold-launch-tap handler must be
    // installed before the first frame — do it here during configure.
    _pushManager!.wireCallbacks();

    LoopLog.debug('configured (tenantId=$tenantId)');
  }

  // ---------------------------------------------------------------------------
  // identify / reset
  // ---------------------------------------------------------------------------

  /// Set the user identity for all subsequent calls.
  ///
  /// Persists `externalId` in the platform secure store so push-open/received
  /// events can attribute after process death. Server-side dedup (R1) — the SDK
  /// never hashes or canonicalises the id.
  static void identify(String externalId) {
    _externalId = externalId;
    // Persist asynchronously (fire-and-forget).
    LoopSecureStore.saveIdentity(
      externalId: externalId,
      tenantId: _config?.tenantId,
      publishableKey: _config?.publishableKey,
      apiBase: _config?.apiBase,
    );
    LoopLog.debug('identify(externalId=$externalId)');
  }

  /// Log out: clear in-memory and persisted `externalId`.
  ///
  /// Subsequent `track` / `registerForPush` / `setConsent` are back in the
  /// pre-identify state.
  static void reset() {
    _externalId = null;
    _didWarnNoIdentity = false;
    LoopSecureStore.clearIdentity();
    LoopLog.debug('reset()');
  }

  // ---------------------------------------------------------------------------
  // track
  // ---------------------------------------------------------------------------

  /// Track a named event with optional typed properties.
  ///
  /// Property values: `String`, `int`, `double`, `bool`, or `List` thereof.
  /// The backend coerces against the declared catalogue type — never coerce
  /// client-side.
  ///
  /// Dropped (with a one-time debug warning) when called before `identify`.
  static void track(String name, [Map<String, Object?> properties = const {}]) {
    if (!_guardIdentified('track("$name")')) return;
    _internalTrack(name, _toLoopValues(properties));
  }

  // ---------------------------------------------------------------------------
  // start (sessions / app-open)
  // ---------------------------------------------------------------------------

  /// Call once at app launch. Emits `app_open {session_id}` exactly once per
  /// process and installs the lifecycle observer that rotates sessions on
  /// ≥ 30 s background gaps.
  ///
  /// A return to the foreground after ≥ 30 s emits `session_started` and
  /// rotates the session id. A quick app-switch (< 30 s) does not.
  static void start() {
    if (_didEmitAppOpen) return;
    _didEmitAppOpen = true;

    _sessionManager ??= SessionManager();
    final sessionId = _sessionManager!.sessionId;
    LoopLog.debug('start() — session_id=$sessionId');

    // Emit app_open once per process.
    _internalTrack('app_open', {'session_id': LoopString(sessionId)});

    // Remove any stale observer before adding a fresh one (idempotent).
    if (_lifecycleObserver != null) {
      WidgetsBinding.instance.removeObserver(_lifecycleObserver!);
    }
    _lifecycleObserver = LoopLifecycleObserver(
      sessions: _sessionManager!,
      onSessionStarted: (sid) {
        _internalTrack('session_started', {'session_id': LoopString(sid)});
      },
    );
    WidgetsBinding.instance.addObserver(_lifecycleObserver!);
  }

  // ---------------------------------------------------------------------------
  // registerForPush
  // ---------------------------------------------------------------------------

  /// Request push notification permission, obtain the FCM token, and POST
  /// `/v1/register`. Automatically re-registers on token refresh.
  ///
  /// Dropped (with a one-time debug warning) when called before `identify`.
  static Future<void> registerForPush() async {
    if (!_guardIdentified('registerForPush()')) return;
    await _pushManager?.registerForPush();
  }

  // ---------------------------------------------------------------------------
  // Consent (opt-out model)
  // ---------------------------------------------------------------------------

  /// Record an explicit user consent choice for the given notification category
  /// (default: `"marketing"`).
  ///
  /// **Loop is opt-out by default.** A registered device token alone is
  /// sufficient for delivery. Call this only when the user makes an explicit
  /// choice in your preference UI (e.g. a toggle in Settings).
  ///
  /// An explicit opt-out is always honoured server-side. The choice is written
  /// durably before the network call and replayed after the first successful
  /// `/v1/register` — it can never be lost.
  ///
  /// Dropped (with a one-time debug warning) when called before `identify`.
  static void setConsent({
    String category = 'marketing',
    required bool optedIn,
  }) {
    if (!_guardIdentified('setConsent(category="$category")')) return;
    final transport = _transport;
    final externalId = _externalId;
    if (transport == null || externalId == null) return;

    final action = optedIn ? 'opt_in' : 'opt_out';
    // Write choice FIRST (the sacred invariant), then POST.
    PendingConsentStore.record(
      externalId: externalId,
      category: category,
      action: action,
    );
    transport.sendConsent(
      externalId: externalId,
      category: category,
      optedIn: optedIn,
      onSuccess: () => PendingConsentStore.clear(
        externalId: externalId,
        category: category,
        ifAction: action,
      ),
    );
  }

  /// Shorthand for `setConsent(category: "marketing", optedIn: optedIn)`.
  static void setMarketingConsent(bool optedIn) =>
      setConsent(category: 'marketing', optedIn: optedIn);

  // ---------------------------------------------------------------------------
  // RevenueCat
  // ---------------------------------------------------------------------------

  /// Identify the user for Loop AND return `userId` unchanged, to hand to
  /// RevenueCat:
  ///
  /// ```dart
  /// final uid = Loop.identifyForRevenueCat(currentUser.id);
  /// await Purchases.logIn(uid);
  /// ```
  ///
  /// No dependency on the RevenueCat SDK — just keeps the two ids in sync.
  static String identifyForRevenueCat(String userId) {
    identify(userId);
    return userId;
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  /// N22 — Pre-identify guard. Returns `true` when safe to proceed.
  /// Logs a one-time debug warning and returns `false` when no externalId.
  static bool _guardIdentified(String caller) {
    if (_externalId != null) return true;
    if (!_didWarnNoIdentity) {
      _didWarnNoIdentity = true;
      LoopLog.debug(
        '$caller called before Loop.identify() — the call is dropped. '
        'Call Loop.identify(yourUserId) first.',
      );
    }
    return false;
  }

  /// Internal track bypasses the N22 guard (used for reserved events that are
  /// already guarded, e.g. app_open/session_started/opened/received).
  static void _internalTrack(String name, Map<String, LoopValue> props) {
    final transport = _transport;
    final externalId = _externalId;
    final config = _config;
    if (transport == null || externalId == null || config == null) return;

    final ctx = _platformCtx;
    final context = EventContext(
      os: ctx?.os,
      osVersion: ctx?.osVersion,
      appVersion: ctx?.appVersion,
      environment: ctx?.pushEnvironment,
      installSource: ctx?.installSource,
      tzIana: ctx?.tzIana,
      locale: ctx?.locale,
    );
    final envelope = EventEnvelope(
      tenantId: config.tenantId,
      externalId: externalId,
      name: name,
      properties: props,
      context: context,
    );
    transport.send(envelope);
  }

  static void _replayPendingConsent(String externalId) {
    final transport = _transport;
    if (transport == null) return;
    PendingConsentStore.pending(externalId).then((pending) {
      for (final entry in pending.entries) {
        final category = entry.key;
        final action = entry.value;
        transport.sendConsent(
          externalId: externalId,
          category: category,
          optedIn: action == 'opt_in',
          onSuccess: () => PendingConsentStore.clear(
            externalId: externalId,
            category: category,
            ifAction: action,
          ),
        );
      }
    });
  }

  static Map<String, LoopValue> _toLoopValues(Map<String, Object?> raw) {
    final result = <String, LoopValue>{};
    for (final entry in raw.entries) {
      final lv = loopValueOf(entry.value, debugKey: entry.key);
      if (lv != null) {
        result[entry.key] = lv;
      } else if (kDebugMode) {
        LoopLog.debug(
          'track: property "${entry.key}" has unsupported type '
          '${entry.value.runtimeType} — dropped.',
        );
      }
    }
    return result;
  }
}
