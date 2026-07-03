import 'models.dart';

/// Pure session-boundary logic (no Flutter dependency; fully unit-testable).
///
/// A return to the foreground after ≥30 s in the background starts a NEW
/// session (rotates the session id) and triggers a `session_started` event.
/// A quick app-switch (< 30 s) does NOT rotate.
///
/// Mirrors `SessionManager` in `Loop.swift`.
class SessionManager {
  static const int sessionGapSeconds = 30;

  /// Current session id (lowercase UUID v4).
  String sessionId;

  DateTime? _backgroundedAt;

  SessionManager({String? sessionId})
      : sessionId = sessionId ?? Trace.newUuid();

  /// Call when the app enters the background.
  void didEnterBackground({DateTime? at}) {
    _backgroundedAt = at ?? DateTime.now();
  }

  /// Call when the app returns to the foreground.
  ///
  /// Returns `true` (and rotates `sessionId`) when a new session should start
  /// (gap ≥ 30 s). Returns `false` for a quick app-switch (< 30 s).
  bool willEnterForeground({DateTime? at}) {
    final bg = _backgroundedAt;
    _backgroundedAt = null;
    if (bg == null) return false;
    final now = at ?? DateTime.now();
    if (now.difference(bg).inSeconds >= sessionGapSeconds) {
      sessionId = Trace.newUuid();
      return true;
    }
    return false;
  }
}
