import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'config.dart';
import 'log.dart';
import 'models.dart';

/// HTTP transport that mirrors `Transport.swift`.
///
/// - POST `application/json`, `Authorization: Bearer <publishableKey>` when set.
/// - Paths: `v1/events`, `v1/register`, `v1/consent` appended to `apiBase`.
/// - `/v1/events` also sets `traceparent` header.
/// - Backoff: `min(2^attempt × 0.5s, 30s)`.
/// - Transient (retry): network error, ≥500, 429; 404 for consent only.
/// - Max retries: 4 (events/register), 8 (consent). Non-transient 4xx → drop.
/// - Fire-and-forget; injectable `http.Client` for tests.
class Transport {
  /// Exposed so callers (e.g. PushManager) can read `tenantId`.
  final LoopConfig config;

  final http.Client _client;

  /// L16 — false when `apiBase` would leak secrets over cleartext http to a
  /// non-loopback host. Every send is a no-op when false.
  late final bool _allowed;

  /// Backoff provider — injectable for tests (pass `(_) => Duration.zero`).
  final Duration Function(int attempt) _backoffFn;

  Transport(
    this.config, {
    http.Client? client,
    Duration Function(int attempt)? backoffFn,
  })  : _client = client ?? http.Client(),
        _backoffFn = backoffFn ?? _defaultBackoff {
    _allowed = _isTransportSafe(config.apiBase);
    if (!_allowed) {
      LoopLog.error(
        'Loop refuses to send: apiBase must be https '
        '(http is only allowed towards localhost for dev). '
        'Events and registrations are dropped.',
      );
    }
  }

  /// L16 — https always ok; http only to loopback.
  static bool _isTransportSafe(String rawBase) {
    final uri = Uri.tryParse(rawBase);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return true;
    if (scheme == 'http') {
      final host = uri.host.toLowerCase();
      return host == 'localhost' ||
          host == '127.0.0.1' ||
          host == '::1' ||
          host.endsWith('.localhost');
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // Public send methods
  // ---------------------------------------------------------------------------

  /// POST `/v1/events`. Also sets `traceparent` header.
  void send(EventEnvelope envelope) {
    if (!_allowed) return;
    final body = jsonEncode(envelope.toJson());
    final url = _url('v1/events');
    final headers = _baseHeaders()..['traceparent'] = envelope.traceparent;
    _post(url, headers, body, attempt: 0, maxRetries: 4);
  }

  /// POST `/v1/register`. Calls `onSuccess` on 2xx.
  void register({
    required String externalId,
    required String deviceToken,
    required String pushEnvironment,
    String? osVersion,
    String? appVersion,
    void Function()? onSuccess,
  }) {
    if (!_allowed) return;
    final payload = <String, String>{
      'tenantId': config.tenantId,
      'externalId': externalId,
      'deviceToken': deviceToken,
      'pushEnvironment': pushEnvironment,
      if (osVersion != null && osVersion.isNotEmpty) 'osVersion': osVersion,
    };
    if (appVersion != null && appVersion.isNotEmpty) {
      payload['appVersion'] = appVersion;
    }
    final body = jsonEncode(payload);
    final url = _url('v1/register');
    _post(url, _baseHeaders(), body,
        attempt: 0, maxRetries: 4, onSuccess: onSuccess);
  }

  /// POST `/v1/consent`. Retries on 404 (pre-register consent). Calls
  /// `onSuccess` on 2xx.
  void sendConsent({
    required String externalId,
    required String category,
    required bool optedIn,
    void Function()? onSuccess,
  }) {
    if (!_allowed) return;
    final body = jsonEncode({
      'externalId': externalId,
      'category': category,
      'action': optedIn ? 'opt_in' : 'opt_out',
    });
    final url = _url('v1/consent');
    _post(
      url,
      _baseHeaders(),
      body,
      attempt: 0,
      maxRetries: 8,
      retryNotFound: true,
      onSuccess: onSuccess,
    );
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  Uri _url(String path) {
    final base = config.apiBase.endsWith('/')
        ? config.apiBase
        : '${config.apiBase}/';
    return Uri.parse('$base$path');
  }

  Map<String, String> _baseHeaders() {
    final h = <String, String>{'Content-Type': 'application/json'};
    final key = config.publishableKey;
    if (key != null && key.isNotEmpty) {
      h['Authorization'] = 'Bearer $key';
    }
    return h;
  }

  /// Default backoff: `min(2^attempt × 0.5 s, 30 s)`.
  static Duration _defaultBackoff(int attempt) {
    final seconds = math.min(math.pow(2.0, attempt) * 0.5, 30.0);
    return Duration(milliseconds: (seconds * 1000).round());
  }

  void _post(
    Uri url,
    Map<String, String> headers,
    String body, {
    required int attempt,
    required int maxRetries,
    bool retryNotFound = false,
    void Function()? onSuccess,
  }) {
    unawaited(
      _doPost(url, headers, body).then((status) {
        if (status >= 200 && status < 300) {
          onSuccess?.call();
          return;
        }
        final transient = status == 0 ||
            status >= 500 ||
            status == 429 ||
            (retryNotFound && status == 404);
        if (transient && attempt < maxRetries) {
          Future.delayed(_backoffFn(attempt), () {
            _post(
              url,
              headers,
              body,
              attempt: attempt + 1,
              maxRetries: maxRetries,
              retryNotFound: retryNotFound,
              onSuccess: onSuccess,
            );
          });
        }
        // Non-transient 4xx: drop silently.
      }).catchError((_) {
        // Network error → retry.
        if (attempt < maxRetries) {
          Future.delayed(_backoffFn(attempt), () {
            _post(
              url,
              headers,
              body,
              attempt: attempt + 1,
              maxRetries: maxRetries,
              retryNotFound: retryNotFound,
              onSuccess: onSuccess,
            );
          });
        }
      }),
    );
  }

  /// Returns HTTP status code, or 0 on network error.
  Future<int> _doPost(
      Uri url, Map<String, String> headers, String body) async {
    try {
      final response = await _client.post(url, headers: headers, body: body);
      return response.statusCode;
    } catch (_) {
      return 0;
    }
  }
}
