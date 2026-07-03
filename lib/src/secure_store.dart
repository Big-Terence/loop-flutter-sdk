import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secure storage for identity and config data that must survive process death
/// and be accessible from the background isolate (for `received`/`opened`).
///
/// Uses `flutter_secure_storage` → Keychain (iOS) / EncryptedSharedPreferences
/// (Android). Fail-closed: no cleartext fallback.
class LoopSecureStore {
  static const _storage = FlutterSecureStorage();

  static const _keyExternalId = 'com.loop.sdk.externalId';
  static const _keyTenantId = 'com.loop.sdk.tenantId';
  static const _keyPublishableKey = 'com.loop.sdk.publishableKey';
  static const _keyApiBase = 'com.loop.sdk.apiBase';

  /// Persist identity. Pass `null` to clear individual fields.
  static Future<void> saveIdentity({
    String? externalId,
    String? tenantId,
    String? publishableKey,
    String? apiBase,
  }) async {
    await Future.wait([
      _write(_keyExternalId, externalId),
      _write(_keyTenantId, tenantId),
      _write(_keyPublishableKey, publishableKey),
      _write(_keyApiBase, apiBase),
    ]);
  }

  /// Load persisted identity and config.
  static Future<LoopStoredIdentity> loadIdentity() async {
    final results = await Future.wait([
      _storage.read(key: _keyExternalId),
      _storage.read(key: _keyTenantId),
      _storage.read(key: _keyPublishableKey),
      _storage.read(key: _keyApiBase),
    ]);
    return LoopStoredIdentity(
      externalId: results[0],
      tenantId: results[1],
      publishableKey: results[2],
      apiBase: results[3],
    );
  }

  /// Clear all persisted identity data (used by `Loop.reset()`).
  static Future<void> clearIdentity() async {
    await Future.wait([
      _storage.delete(key: _keyExternalId),
      _storage.delete(key: _keyTenantId),
      _storage.delete(key: _keyPublishableKey),
      // Intentionally keep apiBase — it belongs to the app config, not the user.
    ]);
  }

  static Future<void> _write(String key, String? value) async {
    if (value == null) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: value);
    }
  }
}

/// Snapshot of persisted identity data.
class LoopStoredIdentity {
  final String? externalId;
  final String? tenantId;
  final String? publishableKey;
  final String? apiBase;

  const LoopStoredIdentity({
    this.externalId,
    this.tenantId,
    this.publishableKey,
    this.apiBase,
  });
}
