import 'package:flutter_test/flutter_test.dart';
import 'package:loop_flutter/src/pending_consent.dart';

// ---------------------------------------------------------------------------
// Pure in-memory storage — no platform channel, no Flutter engine needed.
// ---------------------------------------------------------------------------

class _MemoryStorage implements ConsentStorage {
  final _store = <String, String>{};

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async => _store[key] = value;

  @override
  Future<void> delete(String key) async => _store.remove(key);
}

void main() {
  setUp(() {
    // Reset the store to an isolated in-memory backend before each test.
    PendingConsentStore.storage = _MemoryStorage();
    // Reset the async lock to a resolved future.
    // (The lock is internal — each test starts fresh because we reset storage.)
  });

  group('PendingConsentStore', () {
    test('record then pending returns the entry', () async {
      await PendingConsentStore.record(
        externalId: 'u1',
        category: 'marketing',
        action: 'opt_out',
      );
      final p = await PendingConsentStore.pending('u1');
      expect(p['marketing'], equals('opt_out'));
    });

    test('record overwrites previous entry for same key', () async {
      await PendingConsentStore.record(
        externalId: 'u2',
        category: 'marketing',
        action: 'opt_out',
      );
      await PendingConsentStore.record(
        externalId: 'u2',
        category: 'marketing',
        action: 'opt_in',
      );
      final p = await PendingConsentStore.pending('u2');
      expect(p['marketing'], equals('opt_in'));
    });

    test('clear removes entry when action matches', () async {
      await PendingConsentStore.record(
        externalId: 'u3',
        category: 'marketing',
        action: 'opt_out',
      );
      await PendingConsentStore.clear(
        externalId: 'u3',
        category: 'marketing',
        ifAction: 'opt_out',
      );
      final p = await PendingConsentStore.pending('u3');
      expect(p.containsKey('marketing'), isFalse);
    });

    test('guarded clear: does NOT remove when stored action differs (late ack)', () async {
      // Scenario: user toggles opt_out → opt_in while an opt_out retry is in
      // flight. The late opt_out 2xx ack must NOT erase the newer opt_in.
      await PendingConsentStore.record(
        externalId: 'u4',
        category: 'marketing',
        action: 'opt_in', // latest choice
      );
      // Late ack of a superseded opt_out — must be a no-op.
      await PendingConsentStore.clear(
        externalId: 'u4',
        category: 'marketing',
        ifAction: 'opt_out',
      );
      final p = await PendingConsentStore.pending('u4');
      expect(p['marketing'], equals('opt_in'));
    });

    test('pending returns empty map for unknown externalId', () async {
      final p = await PendingConsentStore.pending('nobody');
      expect(p, isEmpty);
    });

    test('multiple categories stored independently', () async {
      await PendingConsentStore.record(
        externalId: 'u5',
        category: 'marketing',
        action: 'opt_out',
      );
      await PendingConsentStore.record(
        externalId: 'u5',
        category: 'analytics',
        action: 'opt_in',
      );
      final p = await PendingConsentStore.pending('u5');
      expect(p['marketing'], equals('opt_out'));
      expect(p['analytics'], equals('opt_in'));
    });

    test('JSON round-trip: data survives serialisation', () async {
      // Write three entries and verify the JSON round-trip preserves all.
      await PendingConsentStore.record(
        externalId: 'u6',
        category: 'marketing',
        action: 'opt_out',
      );
      await PendingConsentStore.record(
        externalId: 'u6',
        category: 'push',
        action: 'opt_in',
      );
      await PendingConsentStore.record(
        externalId: 'u7',
        category: 'marketing',
        action: 'opt_in',
      );

      // Each user's map is distinct.
      final p6 = await PendingConsentStore.pending('u6');
      final p7 = await PendingConsentStore.pending('u7');
      expect(p6['marketing'], equals('opt_out'));
      expect(p6['push'], equals('opt_in'));
      expect(p7['marketing'], equals('opt_in'));
    });

    test('clear last category removes the externalId entry', () async {
      await PendingConsentStore.record(
        externalId: 'u8',
        category: 'marketing',
        action: 'opt_out',
      );
      await PendingConsentStore.clear(
        externalId: 'u8',
        category: 'marketing',
        ifAction: 'opt_out',
      );
      // The externalId entry should be gone entirely.
      final p = await PendingConsentStore.pending('u8');
      expect(p, isEmpty);
    });
  });
}
