// apps/client/lib/features/security/app_lock_service.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Background timeout before the app re-locks.
enum AutoLockTimeout {
  immediately,
  oneMinute,
  fiveMinutes;

  Duration get duration => switch (this) {
        AutoLockTimeout.immediately => Duration.zero,
        AutoLockTimeout.oneMinute => const Duration(minutes: 1),
        AutoLockTimeout.fiveMinutes => const Duration(minutes: 5),
      };

  String get label => switch (this) {
        AutoLockTimeout.immediately => 'Immediately',
        AutoLockTimeout.oneMinute => 'After 1 minute',
        AutoLockTimeout.fiveMinutes => 'After 5 minutes',
      };

  static AutoLockTimeout parse(String? value) {
    switch (value) {
      case 'oneMinute':
      case '1m':
        return AutoLockTimeout.oneMinute;
      case 'fiveMinutes':
      case '5m':
        return AutoLockTimeout.fiveMinutes;
      case 'immediately':
      default:
        return AutoLockTimeout.immediately;
    }
  }
}

class AuthResult {
  const AuthResult._(this.ok, this.cancelled, this.message);

  const AuthResult.ok() : this._(true, false, null);
  const AuthResult.cancelled([String? message]) : this._(false, true, message);
  const AuthResult.failed(String message) : this._(false, false, message);
  const AuthResult.unavailable(String message) : this._(false, false, message);

  final bool ok;
  final bool cancelled;
  final String? message;
}

typedef BiometricAuthenticator = Future<AuthResult> Function(String reason);

/// Default local_auth v3 implementation. Matches the installed 3.0.4 API:
/// `LocalAuthentication.authenticate(localizedReason:, biometricOnly:,
/// persistAcrossBackgrounding:)` and catches `LocalAuthException` to inspect
/// `LocalAuthExceptionCode`. Allows device PIN/passcode fallback
/// (`biometricOnly: false`) and persists across backgrounding.
class LocalAuthAuthenticator {
  LocalAuthAuthenticator([LocalAuthentication? auth])
      : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  Future<AuthResult> authenticate(String reason) async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
      if (ok) return const AuthResult.ok();
      return const AuthResult.cancelled();
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.userCanceled:
        case LocalAuthExceptionCode.systemCanceled:
        case LocalAuthExceptionCode.timeout:
          return const AuthResult.cancelled();
        case LocalAuthExceptionCode.authInProgress:
          return const AuthResult.failed('Authentication already in progress');
        case LocalAuthExceptionCode.noCredentialsSet:
        case LocalAuthExceptionCode.noBiometricsEnrolled:
        case LocalAuthExceptionCode.noBiometricHardware:
          return const AuthResult.unavailable(
            'Set up a device PIN, pattern, or biometrics to use App Lock.',
          );
        case LocalAuthExceptionCode.temporaryLockout:
        case LocalAuthExceptionCode.biometricLockout:
          return const AuthResult.failed(
            'Too many attempts. Try again in a moment.',
          );
        case LocalAuthExceptionCode.uiUnavailable:
        case LocalAuthExceptionCode.deviceError:
        case LocalAuthExceptionCode.unknownError:
        case LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable:
        case LocalAuthExceptionCode.userRequestedFallback:
          return AuthResult.failed(
            e.description?.isNotEmpty == true
                ? e.description!
                : 'Authentication failed. Try again.',
          );
      }
    } on Object {
      return const AuthResult.unavailable(
        'Authentication is unavailable on this device.',
      );
    }
  }
}

/// App-wide biometric/PIN lock + per-chat lock state persisted in
/// SharedPreferences. Never stores tokens or biometric material.
class AppLockService extends ChangeNotifier {
  AppLockService({
    SharedPreferences? prefs,
    BiometricAuthenticator? authenticator,
    DateTime Function()? clock,
  })  : _prefs = prefs,
        _authenticator = authenticator ??
            ((reason) => LocalAuthAuthenticator().authenticate(reason)),
        _clock = clock ?? DateTime.now {
    _load();
  }

  final SharedPreferences? _prefs;
  final BiometricAuthenticator _authenticator;
  final DateTime Function() _clock;

  static const String _enabledKey = 'app_lock_enabled_v1';
  static const String _timeoutKey = 'app_lock_timeout_v1';
  static const String _chatLocksKey = 'app_chat_locks_v1';

  bool _enabled = false;
  AutoLockTimeout _timeout = AutoLockTimeout.immediately;
  bool _locked = false;
  DateTime? _backgroundedAt;
  Set<String> _chatLocks = <String>{};
  bool _callRouteActive = false;
  bool _authenticating = false;

  bool get enabled => _enabled;
  AutoLockTimeout get timeout => _timeout;
  bool get isLocked => _enabled && _locked;
  bool get callRouteActive => _callRouteActive;
  bool get authenticating => _authenticating;
  Set<String> get chatLocks => Set<String>.unmodifiable(_chatLocks);

  void _load() {
    final prefs = _prefs;
    if (prefs == null) return;
    _enabled = prefs.getBool(_enabledKey) ?? false;
    _timeout = AutoLockTimeout.parse(prefs.getString(_timeoutKey));
    _chatLocks = _decodeLocks(prefs.getString(_chatLocksKey));
    // Cold launch with App Lock on always starts locked.
    _locked = _enabled;
  }

  static Set<String> _decodeLocks(String? raw) {
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => PrivacyKey.normalize('$e'))
            .where((e) => e.isNotEmpty)
            .toSet();
      }
    } catch (_) {}
    return <String>{};
  }

  bool isChatLocked(String chatKey) =>
      _enabled || _chatLocks.contains(PrivacyKey.normalize(chatKey));

  bool isSpecificChatLocked(String chatKey) =>
      _chatLocks.contains(PrivacyKey.normalize(chatKey));

  void setEnabled(bool enabled) {
    _enabled = enabled;
    final prefs = _prefs;
    if (prefs != null) unawaited(prefs.setBool(_enabledKey, enabled));
    // Disabling removes the cold-launch wall; enabling requires the caller
    // to have authenticated (Settings toggle authenticates before calling).
    _locked = false;
    notifyListeners();
  }

  void setAppEnabled(bool enabled) => setEnabled(enabled);

  void setTimeout(AutoLockTimeout timeout) {
    _timeout = timeout;
    final prefs = _prefs;
    if (prefs != null) unawaited(prefs.setString(_timeoutKey, timeout.name));
    notifyListeners();
  }

  void lock() {
    if (!_enabled) return;
    if (!_locked) {
      _locked = true;
      notifyListeners();
    }
  }

  /// Called when the app goes to background/hidden.
  void markBackgrounded() {
    if (!_enabled) return;
    _backgroundedAt = _clock();
    if (_timeout == AutoLockTimeout.immediately && !_locked) {
      _locked = true;
      notifyListeners();
    }
  }

  /// Called on app resume: locks if the configured timeout elapsed.
  void markResumed() {
    if (!_enabled) return;
    final since = _backgroundedAt;
    _backgroundedAt = null;
    if (_locked) return;
    if (since == null) return;
    if (_timeout == AutoLockTimeout.immediately ||
        _clock().difference(since) >= _timeout.duration) {
      _locked = true;
      notifyListeners();
    }
  }

  /// Critical calling exception: call routes / incoming call accept UI are
  /// never blocked behind the biometric wall. Message history stays locked.
  bool lockBlocksRoute(String location) {
    if (!isLocked) return false;
    if (location.startsWith('/call/')) return false;
    return true;
  }

  void setCallRouteActive(bool active) {
    if (_callRouteActive == active) return;
    _callRouteActive = active;
    notifyListeners();
  }

  bool get shouldShowLockWall => isLocked && !_callRouteActive;

  Future<AuthResult> unlock() async {
    if (!_locked) return const AuthResult.ok();
    if (_authenticating) return const AuthResult.failed('Authentication in progress');
    _authenticating = true;
    notifyListeners();
    try {
      final result = await _authenticator('Unlock GitChat');
      if (result.ok) {
        _locked = false;
      }
      return result;
    } finally {
      _authenticating = false;
      notifyListeners();
    }
  }

  void lockChat(String chatKey) {
    final key = PrivacyKey.normalize(chatKey);
    if (key.isEmpty) return;
    if (_chatLocks.add(key)) {
      _persistLocks();
      notifyListeners();
    }
  }

  void unlockChat(String chatKey) {
    final key = PrivacyKey.normalize(chatKey);
    if (_chatLocks.remove(key)) {
      _persistLocks();
      notifyListeners();
    }
  }

  Future<AuthResult> unlockChatWithAuth(String chatKey) async {
    final result = await _authenticator('Unlock this chat');
    if (result.ok) unlockChat(chatKey);
    return result;
  }

  Future<AuthResult> authenticateAction(String reason) =>
      _authenticator(reason);

  void _persistLocks() {
    final prefs = _prefs;
    if (prefs != null) {
      unawaited(prefs.setString(_chatLocksKey, jsonEncode(_chatLocks.toList())));
    }
  }
}

/// Local key normalizer kept dependency-free to avoid import cycles.
class PrivacyKey {
  static String normalize(String key) => key.trim().toLowerCase();
}
