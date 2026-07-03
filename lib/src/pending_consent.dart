import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Abstract storage interface used by [PendingConsentStore].
/// The default implementation uses [FlutterSecureStorage]; a fake can be
/// injected in tests.
abstract class ConsentStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Production storage backed by `flutter_secure_storage`.
class _SecureConsentStorage implements ConsentStorage {
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Durable, best-effort record of explicit consent choices that have not yet
/// been acknowledged by the backend.
///
/// JSON shape: `{externalId: {category: action}}` stored under
/// `com.loop.sdk.pendingConsent`.
///
/// Invariants:
/// - `record` overwrites any previous entry for the same externalId/category.
/// - `clear` removes the entry ONLY if the stored action still matches
///   `ifAction` — prevents a late ack of a superseded choice (e.g. an opt_out
///   retry landing after the user has already re-opted-in) from erasing the
///   newer still-pending choice.
/// - Write choice FIRST, then POST; clear only on 2xx.
class PendingConsentStore {
  static const _key = 'com.loop.sdk.pendingConsent';

  // Injectable: override in tests to avoid the platform channel.
  static ConsentStorage _storage = _SecureConsentStorage();

  /// Override the storage backend. Use in tests only.
  // ignore: avoid_setters_without_getters
  static set storage(ConsentStorage s) => _storage = s;

  // Serialise mutations — Dart is single-threaded but async interleaving
  // must be prevented.
  static Future<void> _lock = Future.value();

  static Future<T> _withLock<T>(Future<T> Function() body) {
    final prev = _lock;
    final completer = Completer<void>();
    _lock = completer.future;
    return prev.then((_) => body()).whenComplete(completer.complete);
  }

  /// Record (or overwrite) the latest explicit choice for `externalId`/`category`.
  static Future<void> record({
    required String externalId,
    required String category,
    required String action,
  }) {
    return _withLock(() async {
      final root = await _load();
      root[externalId] = (root[externalId] ?? {})..[category] = action;
      await _save(root);
    });
  }

  /// Remove the pending entry ONLY if it still holds `ifAction`.
  static Future<void> clear({
    required String externalId,
    required String category,
    required String ifAction,
  }) {
    return _withLock(() async {
      final root = await _load();
      final byCategory = root[externalId];
      if (byCategory == null) return;
      if (byCategory[category] != ifAction) return; // superseded — leave it
      byCategory.remove(category);
      if (byCategory.isEmpty) {
        root.remove(externalId);
      } else {
        root[externalId] = byCategory;
      }
      await _save(root);
    });
  }

  /// The unacknowledged choices for `externalId` as `{category: action}`.
  static Future<Map<String, String>> pending(String externalId) async {
    final root = await _load();
    final byCategory = root[externalId];
    if (byCategory == null) return {};
    return Map<String, String>.from(byCategory);
  }

  // ---------------------------------------------------------------------------
  // Storage
  // ---------------------------------------------------------------------------

  static Future<Map<String, Map<String, String>>> _load() async {
    try {
      final raw = await _storage.read(_key);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) =>
          MapEntry(k, Map<String, String>.from(v as Map)));
    } catch (_) {
      return {};
    }
  }

  static Future<void> _save(Map<String, Map<String, String>> root) async {
    if (root.isEmpty) {
      await _storage.delete(_key);
    } else {
      await _storage.write(_key, jsonEncode(root));
    }
  }
}
