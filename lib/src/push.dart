import 'package:firebase_messaging/firebase_messaging.dart';

import 'config.dart';
import 'log.dart';
import 'models.dart';
import 'platform_context.dart';
import 'secure_store.dart';
import 'transport.dart';

// ---------------------------------------------------------------------------
// Background message handler (top-level function, required by firebase_messaging)
// ---------------------------------------------------------------------------

/// Top-level background message handler. Register it via:
///
/// ```dart
/// FirebaseMessaging.onBackgroundMessage(loopFirebaseBackgroundHandler);
/// ```
///
/// **If your app already owns a background handler**, forward to Loop's handler:
///
/// ```dart
/// @pragma('vm:entry-point')
/// Future<void> myBackgroundHandler(RemoteMessage message) async {
///   await loopFirebaseBackgroundHandler(message);
///   // your own logic…
/// }
/// ```
@pragma('vm:entry-point')
Future<void> loopFirebaseBackgroundHandler(RemoteMessage message) async {
  // Runs in a separate background isolate — Loop singleton unavailable.
  // Load identity + config from the durable secure store.
  try {
    final identity = await LoopSecureStore.loadIdentity();
    final externalId = identity.externalId;
    if (externalId == null || externalId.isEmpty) return;
    final tenantId = identity.tenantId;
    if (tenantId == null || tenantId.isEmpty) return;

    const defaultApiBase = 'https://loop-ingest.loop-push.workers.dev';
    final apiBase = identity.apiBase ?? defaultApiBase;

    final platformCtx = await PlatformContext.fetch();

    final traceparent =
        (message.data['traceparent'] as String?) ?? Trace.newTraceparent();
    final props = extractPushProps(message);

    final context = EventContext(
      os: platformCtx.os,
      osVersion: platformCtx.osVersion,
      appVersion: platformCtx.appVersion,
      environment: platformCtx.pushEnvironment,
      installSource: platformCtx.installSource,
      tzIana: platformCtx.tzIana,
      locale: platformCtx.locale,
    );
    final envelope = EventEnvelope(
      tenantId: tenantId,
      externalId: externalId,
      name: 'received',
      properties: props,
      context: context,
      traceparent: traceparent,
    );

    final config = LoopConfig(
      apiBase: apiBase,
      tenantId: tenantId,
      publishableKey: identity.publishableKey,
    );
    Transport(config).send(envelope);
  } catch (_) {
    // Never block notification display.
  }
}

/// Extract the three Loop-reserved push properties from a message's data map.
Map<String, LoopValue> extractPushProps(RemoteMessage message) {
  final props = <String, LoopValue>{};
  final mid = message.data['message_id'];
  final fid = message.data['flow_id'];
  final nid = message.data['node_id'];
  if (mid != null) props['message_id'] = LoopString(mid.toString());
  if (fid != null) props['flow_id'] = LoopString(fid.toString());
  if (nid != null) props['node_id'] = LoopString(nid.toString());
  return props;
}

// ---------------------------------------------------------------------------
// PushManager — main-isolate push wiring
// ---------------------------------------------------------------------------

/// Handles FCM token registration and notification callbacks on the main isolate.
///
/// [externalId], [transport], and [platformCtx] are read lazily via callbacks
/// so they always reflect the current Loop state (not a snapshot at configure
/// time).
class PushManager {
  /// Returns the current `externalId`, or null when not yet identified.
  final String? Function() _getExternalId;

  /// Returns the current [Transport], or null when not yet configured.
  final Transport? Function() _getTransport;

  /// Returns the current [PlatformContext], or null when not yet fetched.
  final PlatformContext? Function() _getPlatformCtx;

  /// Called after a successful /v1/register (triggers consent replay).
  final void Function(String externalId) _onRegisterSuccess;

  /// Delegate to Loop's internal _track so reserved events are attributed.
  final void Function(String name, Map<String, LoopValue> props) _trackInternal;

  PushManager({
    required String? Function() getExternalId,
    required Transport? Function() getTransport,
    required PlatformContext? Function() getPlatformCtx,
    required void Function(String externalId) onRegisterSuccess,
    required void Function(String name, Map<String, LoopValue> props) trackInternal,
  })  : _getExternalId = getExternalId,
        _getTransport = getTransport,
        _getPlatformCtx = getPlatformCtx,
        _onRegisterSuccess = onRegisterSuccess,
        _trackInternal = trackInternal;

  /// Request permission, obtain FCM token, POST /v1/register.
  /// Dropped when no externalId is set (N22 guard is on the caller side).
  Future<void> registerForPush() async {
    try {
      await FirebaseMessaging.instance.requestPermission();
    } catch (e) {
      LoopLog.debug('push permission error: $e');
    }

    String? token;
    try {
      token = await FirebaseMessaging.instance.getToken();
    } catch (e) {
      LoopLog.debug('FCM getToken error: $e');
    }

    if (token == null || token.isEmpty) {
      LoopLog.debug(
        'push_registration_failed: no FCM token (expected on emulator/simulator)',
      );
      _trackInternal('push_registration_failed', {'error': LoopString('no_token')});
      return;
    }

    _doRegister(token);

    // Re-register on token refresh — parity with onNewToken in Java/Kotlin.
    FirebaseMessaging.instance.onTokenRefresh.listen(_doRegister);
  }

  void _doRegister(String token) {
    final externalId = _getExternalId();
    final transport = _getTransport();
    final platformCtx = _getPlatformCtx();
    if (externalId == null || transport == null) return;

    transport.register(
      externalId: externalId,
      deviceToken: token,
      pushEnvironment: platformCtx?.pushEnvironment ?? 'production',
      osVersion: platformCtx?.osVersion,
      appVersion: platformCtx?.appVersion,
      onSuccess: () => _onRegisterSuccess(externalId),
    );
  }

  /// Install notification open + foreground-received listeners.
  /// Called once at configure time (before the first frame) to catch cold-launch taps.
  void wireCallbacks() {
    // Background tap.
    FirebaseMessaging.onMessageOpenedApp.listen(_handleOpen);

    // Cold-launch tap — must be installed before the first frame.
    FirebaseMessaging.instance.getInitialMessage().then((message) {
      if (message != null) _handleOpen(message);
    });

    // Foreground message → `received`.
    FirebaseMessaging.onMessage.listen(_handleForeground);
  }

  void _handleOpen(RemoteMessage message) {
    final props = extractPushProps(message);
    LoopLog.debug('push opened');
    _trackInternal('opened', props);
  }

  void _handleForeground(RemoteMessage message) {
    final externalId = _getExternalId();
    if (externalId == null) return; // no identity — skip (parity with iOS NSE)

    final transport = _getTransport();
    final platformCtx = _getPlatformCtx();
    final config = transport?.config;
    if (transport == null || config == null) return;

    final traceparent =
        (message.data['traceparent'] as String?) ?? Trace.newTraceparent();
    final props = extractPushProps(message);

    LoopLog.debug('push received (foreground)');

    final context = EventContext(
      os: platformCtx?.os,
      osVersion: platformCtx?.osVersion,
      appVersion: platformCtx?.appVersion,
      environment: platformCtx?.pushEnvironment,
      installSource: platformCtx?.installSource,
      tzIana: platformCtx?.tzIana,
      locale: platformCtx?.locale,
    );
    final envelope = EventEnvelope(
      tenantId: config.tenantId,
      externalId: externalId,
      name: 'received',
      properties: props,
      context: context,
      traceparent: traceparent,
    );
    transport.send(envelope);
  }
}
