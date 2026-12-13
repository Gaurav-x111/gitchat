// apps/client/lib/core/security/secure_session_store.dart
/// Hardware-backed storage for auth/session secrets.
///
/// All session tokens live in [FlutterSecureStorage] configured with
/// encryptedSharedPreferences (Android Keystore AES-256-GCM). A sync
/// in-memory cache mirrors loaded values so existing synchronous token
/// resolvers (Dio interceptor, GitHub token provider) keep working.
/// Legacy plaintext SharedPreferences copies are migrated on startup
/// and deleted.
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';

class SecureSessionStore {
  SecureSessionStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              // ignore: deprecated_member_use -- explicit per hardening spec
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;
  final Map<String, String> _cache = <String, String>{};

  /// Keys that must never remain in plaintext SharedPreferences.
  static const List<String> secretKeys = <String>[
    'access_token',
    'github_access_token',
    'github_backup_token',
  ];

  /// Synchronous cached value (null until [load] completes or [set]).
  String? cached(String key) => _cache[key];

  /// Test seam: seed the sync cache without touching the platform.
  void seedCache(String key, String value) => _cache[key] = value;

  Future<void> load() async {
    for (final key in secretKeys) {
      try {
        final value = await _storage.read(key: key);
        if (value != null && value.isNotEmpty) _cache[key] = value;
      } on Object catch (e) {
        AppLog.warn('secure storage read failed for $key', e);
      }
    }
  }

  Future<void> set(String key, String value) async {
    _cache[key] = value;
    try {
      await _storage.write(key: key, value: value);
    } on Object catch (e) {
      AppLog.warn('secure storage write failed for $key', e);
    }
  }

  Future<void> delete(String key) async {
    _cache.remove(key);
    try {
      await _storage.delete(key: key);
    } on Object catch (e) {
      AppLog.warn('secure storage delete failed for $key', e);
    }
  }

  Future<void> deleteAll() async {
    _cache.clear();
    try {
      await _storage.deleteAll();
    } on Object catch (e) {
      AppLog.warn('secure storage wipe failed', e);
    }
  }

  /// Move plaintext tokens out of [prefs] into secure storage and delete
  /// the legacy copies. Returns how many keys were migrated. Safe to run
  /// on every startup (already-migrated keys are no-ops).
  Future<int> migrateLegacy(SharedPreferences prefs) async {
    var moved = 0;
    for (final key in secretKeys) {
      final legacy = prefs.getString(key)?.trim();
      if (legacy == null || legacy.isEmpty) continue;
      if (cached(key) == null) {
        await set(key, legacy);
      }
      await prefs.remove(key);
      moved++;
    }
    if (moved > 0) AppLog.info('migrated $moved legacy token(s) to secure storage');
    return moved;
  }
}
