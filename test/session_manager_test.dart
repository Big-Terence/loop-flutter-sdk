import 'package:flutter_test/flutter_test.dart';
import 'package:loop_flutter/src/session_manager.dart';

void main() {
  group('SessionManager', () {
    test('cold launch: sessionId is set', () {
      final sm = SessionManager();
      expect(sm.sessionId, isNotEmpty);
    });

    test('foreground without background does not rotate', () {
      final sm = SessionManager();
      final id = sm.sessionId;
      final rotated = sm.willEnterForeground();
      expect(rotated, isFalse);
      expect(sm.sessionId, equals(id));
    });

    test('< 30s gap: no rotation', () {
      final sm = SessionManager();
      final id = sm.sessionId;
      final now = DateTime(2024, 1, 1, 12, 0, 0);
      sm.didEnterBackground(at: now);
      final rotated = sm.willEnterForeground(
        at: now.add(const Duration(seconds: 29)),
      );
      expect(rotated, isFalse);
      expect(sm.sessionId, equals(id));
    });

    test('exactly 30s gap: rotates', () {
      final sm = SessionManager();
      final id = sm.sessionId;
      final now = DateTime(2024, 1, 1, 12, 0, 0);
      sm.didEnterBackground(at: now);
      final rotated = sm.willEnterForeground(
        at: now.add(const Duration(seconds: 30)),
      );
      expect(rotated, isTrue);
      expect(sm.sessionId, isNot(equals(id)));
    });

    test('> 30s gap: rotates', () {
      final sm = SessionManager();
      final id = sm.sessionId;
      final now = DateTime(2024, 1, 1, 12, 0, 0);
      sm.didEnterBackground(at: now);
      final rotated = sm.willEnterForeground(
        at: now.add(const Duration(seconds: 120)),
      );
      expect(rotated, isTrue);
      expect(sm.sessionId, isNot(equals(id)));
    });

    test('cold-launch: willEnterForeground never double-counts', () {
      // At cold launch there is no background time — willEnterForeground
      // returns false (no rotation), so app_open and session_started never
      // both fire for the same launch.
      final sm = SessionManager();
      final rotated = sm.willEnterForeground();
      expect(rotated, isFalse);
    });

    test('second rotation uses a new session id', () {
      final sm = SessionManager();
      final base = DateTime(2024, 1, 1, 12, 0, 0);

      sm.didEnterBackground(at: base);
      sm.willEnterForeground(at: base.add(const Duration(seconds: 60)));
      final id1 = sm.sessionId;

      sm.didEnterBackground(at: base.add(const Duration(seconds: 120)));
      sm.willEnterForeground(at: base.add(const Duration(seconds: 200)));
      final id2 = sm.sessionId;

      expect(id1, isNot(equals(id2)));
    });
  });
}
