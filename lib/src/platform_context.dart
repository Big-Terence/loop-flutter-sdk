import 'dart:io';

import 'package:flutter/services.dart';

/// Platform metadata that Dart cannot derive natively.
///
/// `MethodChannel("loop_flutter/platform").invokeMethod("context")` returns:
/// `os`, `osVersion`, `appVersion`, `installSource`, `pushEnvironment`, `tzIana`.
///
/// Dart supplies `locale` directly via `Platform.localeName`.
class PlatformContext {
  static const _channel = MethodChannel('loop_flutter/platform');

  String? os;
  String? osVersion;
  String? appVersion;
  String? installSource;
  String? pushEnvironment;
  String? tzIana;
  String? locale;

  PlatformContext._();

  /// Fetch metadata from the native side. Returns a best-effort object; any
  /// field may be null if the native side does not support it.
  static Future<PlatformContext> fetch() async {
    final ctx = PlatformContext._();
    try {
      final result = await _channel.invokeMethod<Map>('context');
      if (result != null) {
        ctx.os = result['os'] as String?;
        ctx.osVersion = result['osVersion'] as String?;
        ctx.appVersion = result['appVersion'] as String?;
        ctx.installSource = result['installSource'] as String?;
        ctx.pushEnvironment = result['pushEnvironment'] as String?;
        ctx.tzIana = result['tzIana'] as String?;
      }
    } catch (_) {
      // Graceful degradation: no crash if native unavailable (unit tests, etc.)
    }
    // Locale is pure Dart.
    try {
      ctx.locale = Platform.localeName;
    } catch (_) {}
    return ctx;
  }
}
