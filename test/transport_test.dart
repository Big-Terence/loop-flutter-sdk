import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:loop_flutter/src/config.dart';
import 'package:loop_flutter/src/models.dart';
import 'package:loop_flutter/src/transport.dart';

// ---------------------------------------------------------------------------
// Fake HTTP client — returns a preset sequence of status codes.
// ---------------------------------------------------------------------------

class _Req {
  final Uri url;
  final Map<String, String> headers;
  final String body;
  _Req(this.url, this.headers, this.body);
}

class _FakeClient extends http.BaseClient {
  final List<_Req> calls = [];
  final List<int> statuses;
  int _idx = 0;

  _FakeClient(this.statuses);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request is http.Request ? request.body : '';
    calls.add(_Req(request.url, Map.from(request.headers), body));
    final status =
        statuses[_idx < statuses.length ? _idx++ : statuses.length - 1];
    return http.StreamedResponse(Stream.value(utf8.encode('')), status);
  }
}

/// Always throws a network error.
class _ErrorClient extends http.BaseClient {
  int callCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    callCount++;
    throw Exception('network error');
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Transport with zero-delay backoff (so retry tests complete instantly).
Transport _transport(
  _FakeClient client, {
  String? key,
  String apiBase = 'https://ingest.example.com',
}) =>
    Transport(
      LoopConfig(apiBase: apiBase, tenantId: 'T1', publishableKey: key),
      client: client,
      backoffFn: (_) => Duration.zero,
    );

Transport _errorTransport(_ErrorClient client) => Transport(
      LoopConfig(apiBase: 'https://ingest.example.com', tenantId: 'T1'),
      client: client,
      backoffFn: (_) => Duration.zero,
    );

EventEnvelope _env() => EventEnvelope(
      tenantId: 'T1',
      externalId: 'U1',
      name: 'test_event',
      context: EventContext(os: 'Android'),
    );

// Pump the event loop enough times for all retries to complete.
// With Duration.zero backoff and up to 9 retries (consent), 50 iterations
// is generous — each retry needs ~2-3 event loop turns.
Future<void> _pump() async {
  for (var i = 0; i < 50; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  group('Transport — https-only guard (L16)', () {
    test('http to external host: send is a no-op', () async {
      final client = _FakeClient([200]);
      Transport(
        LoopConfig(apiBase: 'http://evil.com', tenantId: 'T1'),
        client: client,
        backoffFn: (_) => Duration.zero,
      ).send(_env());
      await _pump();
      expect(client.calls, isEmpty);
    });

    test('http to localhost: send proceeds', () async {
      final client = _FakeClient([200]);
      Transport(
        LoopConfig(apiBase: 'http://localhost:8787', tenantId: 'T1'),
        client: client,
        backoffFn: (_) => Duration.zero,
      ).send(_env());
      await _pump();
      expect(client.calls, isNotEmpty);
    });

    test('http to 127.0.0.1: send proceeds', () async {
      final client = _FakeClient([200]);
      Transport(
        LoopConfig(apiBase: 'http://127.0.0.1:8787', tenantId: 'T1'),
        client: client,
        backoffFn: (_) => Duration.zero,
      ).send(_env());
      await _pump();
      expect(client.calls, isNotEmpty);
    });

    test('http to *.localhost: send proceeds', () async {
      final client = _FakeClient([200]);
      Transport(
        LoopConfig(apiBase: 'http://worker.localhost:8787', tenantId: 'T1'),
        client: client,
        backoffFn: (_) => Duration.zero,
      ).send(_env());
      await _pump();
      expect(client.calls, isNotEmpty);
    });
  });

  group('Transport — Authorization header', () {
    test('publishableKey sent as Bearer', () async {
      final client = _FakeClient([200]);
      _transport(client, key: 'lpk_live_abc').send(_env());
      await _pump();
      expect(client.calls.first.headers['Authorization'],
          equals('Bearer lpk_live_abc'));
    });

    test('Bearer omitted when no key configured', () async {
      final client = _FakeClient([200]);
      _transport(client).send(_env());
      await _pump();
      expect(
          client.calls.first.headers.containsKey('Authorization'), isFalse);
    });
  });

  group('Transport — /v1/events headers and body', () {
    test('traceparent header matches body field', () async {
      final client = _FakeClient([200]);
      final envelope = _env();
      _transport(client).send(envelope);
      await _pump();
      final req = client.calls.first;
      expect(req.headers['traceparent'], equals(envelope.traceparent));
      final body = jsonDecode(req.body) as Map;
      expect(body['traceparent'], equals(envelope.traceparent));
    });

    test('Content-Type is application/json', () async {
      final client = _FakeClient([200]);
      _transport(client).send(_env());
      await _pump();
      expect(client.calls.first.headers['Content-Type'],
          equals('application/json'));
    });
  });

  group('Transport — retry classification', () {
    test('5xx is retried up to maxRetries=4', () async {
      // 5 × 503 then 200 — only 5 calls reach the server (4 retries exhausted).
      final client = _FakeClient([503, 503, 503, 503, 503, 200]);
      _transport(client).send(_env());
      await _pump();
      expect(client.calls.length, equals(5));
    });

    test('429 is retried', () async {
      final client = _FakeClient([429, 200]);
      _transport(client).send(_env());
      await _pump();
      expect(client.calls.length, equals(2));
    });

    test('400 dropped after one attempt (non-transient)', () async {
      final client = _FakeClient([400]);
      _transport(client).send(_env());
      await _pump();
      expect(client.calls.length, equals(1));
    });

    test('404 on /v1/events dropped (not retried)', () async {
      final client = _FakeClient([404]);
      _transport(client).send(_env());
      await _pump();
      expect(client.calls.length, equals(1));
    });

    test('consent 404 is retried', () async {
      final client = _FakeClient([404, 404, 200]);
      _transport(client)
          .sendConsent(externalId: 'U1', category: 'marketing', optedIn: false);
      await _pump();
      expect(client.calls.length, equals(3));
    });

    test('consent max retries is 8 not 4', () async {
      // 9 × 503 — 1 initial + 8 retries = 9 calls (then exhausted).
      final client = _FakeClient(List.filled(9, 503));
      _transport(client)
          .sendConsent(externalId: 'U1', category: 'marketing', optedIn: false);
      await _pump();
      expect(client.calls.length, equals(9));
    });

    test('network error triggers retry', () async {
      final client = _ErrorClient();
      _errorTransport(client).send(_env());
      await _pump();
      // At least initial + 1 retry.
      expect(client.callCount, greaterThanOrEqualTo(2));
    });
  });

  group('Transport — onSuccess callback', () {
    test('onSuccess called on 2xx for register', () async {
      final client = _FakeClient([200]);
      var called = false;
      _transport(client).register(
        externalId: 'U1',
        deviceToken: 'tok',
        pushEnvironment: 'production',
        onSuccess: () => called = true,
      );
      await _pump();
      expect(called, isTrue);
    });

    test('onSuccess NOT called when retries exhausted', () async {
      final client = _FakeClient(List.filled(6, 503));
      var called = false;
      _transport(client).register(
        externalId: 'U1',
        deviceToken: 'tok',
        pushEnvironment: 'production',
        onSuccess: () => called = true,
      );
      await _pump();
      expect(called, isFalse);
    });

    test('consent onSuccess called on 2xx', () async {
      final client = _FakeClient([200]);
      var called = false;
      _transport(client).sendConsent(
        externalId: 'U1',
        category: 'marketing',
        optedIn: true,
        onSuccess: () => called = true,
      );
      await _pump();
      expect(called, isTrue);
    });
  });

  group('Transport — register payload', () {
    test('appVersion omitted when empty', () async {
      final client = _FakeClient([200]);
      _transport(client).register(
        externalId: 'U1',
        deviceToken: 'tok',
        pushEnvironment: 'production',
        appVersion: '',
      );
      await _pump();
      final body = jsonDecode(client.calls.first.body) as Map;
      expect(body.containsKey('appVersion'), isFalse);
    });

    test('appVersion included when non-empty', () async {
      final client = _FakeClient([200]);
      _transport(client).register(
        externalId: 'U1',
        deviceToken: 'tok',
        pushEnvironment: 'production',
        appVersion: '2.3.1',
      );
      await _pump();
      final body = jsonDecode(client.calls.first.body) as Map;
      expect(body['appVersion'], equals('2.3.1'));
    });

    test('register payload has required fields', () async {
      final client = _FakeClient([200]);
      _transport(client).register(
        externalId: 'user_42',
        deviceToken: 'fcm_token_xyz',
        pushEnvironment: 'production',
        osVersion: '14',
      );
      await _pump();
      final body = jsonDecode(client.calls.first.body) as Map;
      expect(body['tenantId'], equals('T1'));
      expect(body['externalId'], equals('user_42'));
      expect(body['deviceToken'], equals('fcm_token_xyz'));
      expect(body['pushEnvironment'], equals('production'));
      expect(body['osVersion'], equals('14'));
    });
  });

  group('Transport — consent payload', () {
    test('opt_in action', () async {
      final client = _FakeClient([200]);
      _transport(client).sendConsent(
        externalId: 'U1',
        category: 'marketing',
        optedIn: true,
      );
      await _pump();
      final body = jsonDecode(client.calls.first.body) as Map;
      expect(body['externalId'], equals('U1'));
      expect(body['category'], equals('marketing'));
      expect(body['action'], equals('opt_in'));
    });

    test('opt_out action', () async {
      final client = _FakeClient([200]);
      _transport(client).sendConsent(
        externalId: 'U1',
        category: 'marketing',
        optedIn: false,
      );
      await _pump();
      final body = jsonDecode(client.calls.first.body) as Map;
      expect(body['action'], equals('opt_out'));
    });
  });
}
