import 'package:flutter_test/flutter_test.dart';
import 'package:loop_flutter/src/models.dart';

void main() {
  group('EventEnvelope', () {
    test('JSON has all required top-level fields', () {
      final ctx = EventContext(os: 'Android', osVersion: '14');
      final env = EventEnvelope(
        tenantId: 'tenant_1',
        externalId: 'user_42',
        name: 'plan_viewed',
        context: ctx,
      );
      final json = env.toJson();
      expect(json['eventId'], isNotNull);
      expect(json['tenantId'], equals('tenant_1'));
      expect(json['externalId'], equals('user_42'));
      expect(json['name'], equals('plan_viewed'));
      expect(json['occurredAt'], isA<int>());
      expect(json['context'], isNotNull);
      expect(json['traceparent'], isNotNull);
    });

    test('occurredAt is epoch milliseconds (int64-range)', () {
      final before = DateTime.now().millisecondsSinceEpoch;
      final env = EventEnvelope(
        tenantId: 't',
        externalId: 'u',
        name: 'e',
        context: EventContext(),
      );
      final after = DateTime.now().millisecondsSinceEpoch;
      final ts = env.toJson()['occurredAt'] as int;
      expect(ts >= before && ts <= after, isTrue);
      // Must be in ms range (> 10^12).
      expect(ts, greaterThan(1_000_000_000_000));
    });

    test('traceparent matches W3C format', () {
      final env = EventEnvelope(
        tenantId: 't',
        externalId: 'u',
        name: 'e',
        context: EventContext(),
      );
      final tp = env.toJson()['traceparent'] as String;
      final regex = RegExp(r'^00-[0-9a-f]{32}-[0-9a-f]{16}-01$');
      expect(regex.hasMatch(tp), isTrue, reason: 'traceparent was: $tp');
    });

    test('two envelopes have different eventIds', () {
      final a = EventEnvelope(tenantId: 't', externalId: 'u', name: 'e', context: EventContext());
      final b = EventEnvelope(tenantId: 't', externalId: 'u', name: 'e', context: EventContext());
      expect(a.eventId, isNot(equals(b.eventId)));
    });

    test('tracestate is omitted when null', () {
      final env = EventEnvelope(
        tenantId: 't',
        externalId: 'u',
        name: 'e',
        context: EventContext(),
      );
      expect(env.toJson().containsKey('tracestate'), isFalse);
    });

    test('tracestate included when set', () {
      final env = EventEnvelope(
        tenantId: 't',
        externalId: 'u',
        name: 'e',
        context: EventContext(),
        tracestate: 'foo=bar',
      );
      expect(env.toJson()['tracestate'], equals('foo=bar'));
    });
  });

  group('EventContext', () {
    test('sdk is always present', () {
      final ctx = EventContext();
      expect(ctx.toJson()['sdk'], equals('loop-flutter'));
    });

    test('null optional fields are omitted', () {
      final ctx = EventContext(sdk: 'loop-flutter'); // no os, osVersion, etc.
      final json = ctx.toJson();
      expect(json.containsKey('os'), isFalse);
      expect(json.containsKey('osVersion'), isFalse);
      expect(json.containsKey('appVersion'), isFalse);
      expect(json.containsKey('environment'), isFalse);
      expect(json.containsKey('installSource'), isFalse);
      expect(json.containsKey('tzIana'), isFalse);
      expect(json.containsKey('locale'), isFalse);
    });

    test('present fields are serialised', () {
      final ctx = EventContext(
        os: 'iOS',
        osVersion: '17.4',
        appVersion: '2.0.0',
        environment: 'production',
        installSource: 'appstore',
        tzIana: 'Europe/Paris',
        locale: 'fr_FR',
      );
      final json = ctx.toJson();
      expect(json['os'], equals('iOS'));
      expect(json['osVersion'], equals('17.4'));
      expect(json['appVersion'], equals('2.0.0'));
      expect(json['environment'], equals('production'));
      expect(json['installSource'], equals('appstore'));
      expect(json['tzIana'], equals('Europe/Paris'));
      expect(json['locale'], equals('fr_FR'));
    });
  });

  group('LoopValue', () {
    test('String serialises to string', () {
      expect(const LoopString('hello').toJson(), equals('hello'));
    });

    test('int serialises to int', () {
      expect(const LoopInt(42).toJson(), equals(42));
    });

    test('double serialises to double', () {
      expect(const LoopDouble(3.14).toJson(), equals(3.14));
    });

    test('bool serialises to bool', () {
      expect(const LoopBool(true).toJson(), isTrue);
    });

    test('array serialises recursively', () {
      const arr = LoopArray([LoopString('a'), LoopInt(1)]);
      expect(arr.toJson(), equals(['a', 1]));
    });

    test('loopValueOf maps Dart native types', () {
      expect(loopValueOf('hi'), isA<LoopString>());
      expect(loopValueOf(7), isA<LoopInt>());
      expect(loopValueOf(1.5), isA<LoopDouble>());
      expect(loopValueOf(false), isA<LoopBool>());
      expect(loopValueOf(['a', 1]), isA<LoopArray>());
    });

    test('loopValueOf returns null for unsupported types', () {
      expect(loopValueOf(Object()), isNull);
    });
  });

  group('Trace', () {
    test('randomHex length is 2×bytes', () {
      expect(Trace.randomHex(4).length, equals(8));
      expect(Trace.randomHex(16).length, equals(32));
    });

    test('newTraceparent matches format', () {
      for (var i = 0; i < 20; i++) {
        final tp = Trace.newTraceparent();
        final regex = RegExp(r'^00-[0-9a-f]{32}-[0-9a-f]{16}-01$');
        expect(regex.hasMatch(tp), isTrue, reason: 'traceparent was: $tp');
      }
    });
  });
}
