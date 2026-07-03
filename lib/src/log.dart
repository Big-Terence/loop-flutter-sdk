import 'package:flutter/foundation.dart';

/// L17 — Developer diagnostics: visible only in debug builds (`kDebugMode`);
/// stripped / gated from release. Prefix `[Loop]`.
///
/// `error` is allowed in release but MUST be static text — never keys, tokens,
/// ids, or URLs with credentials.
abstract final class LoopLog {
  /// Debug-only diagnostic. No-op in release.
  static void debug(String message) {
    if (kDebugMode) {
      // ignore: avoid_print
      print('[Loop] $message');
    }
  }

  /// Misconfiguration error (allowed in release, static text only).
  static void error(String message) {
    // ignore: avoid_print
    print('[Loop] ERROR: $message');
  }
}
