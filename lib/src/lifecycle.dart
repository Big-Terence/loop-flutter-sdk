import 'package:flutter/widgets.dart';

import 'log.dart';
import 'session_manager.dart';

/// Callback signatures for lifecycle events.
typedef OnAppOpen = void Function(String sessionId);
typedef OnSessionStarted = void Function(String sessionId);

/// `WidgetsBindingObserver` that drives `SessionManager` and emits
/// `app_open`/`session_started` via callbacks.
///
/// Register with `WidgetsBinding.instance.addObserver(observer)` during
/// `Loop.start()`. Lifecycle state `paused` → `didEnterBackground`;
/// `resumed` → `willEnterForeground`.
class LoopLifecycleObserver extends WidgetsBindingObserver {
  final SessionManager _sessions;
  final OnSessionStarted _onSessionStarted;

  LoopLifecycleObserver({
    required SessionManager sessions,
    required OnSessionStarted onSessionStarted,
  })  : _sessions = sessions,
        _onSessionStarted = onSessionStarted;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        LoopLog.debug('lifecycle → background');
        _sessions.didEnterBackground();
        break;
      case AppLifecycleState.resumed:
        LoopLog.debug('lifecycle → foreground');
        final newSession = _sessions.willEnterForeground();
        if (newSession) {
          LoopLog.debug('session_started (id=${_sessions.sessionId})');
          _onSessionStarted(_sessions.sessionId);
        }
        break;
      default:
        break;
    }
  }
}
