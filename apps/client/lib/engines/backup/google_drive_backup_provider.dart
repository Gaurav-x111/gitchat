import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'backup_provider.dart';

class GoogleDriveBackupProvider implements BackupProvider {
  GoogleDriveBackupProvider({String? clientId})
      : _clientId = clientId ??
            const String.fromEnvironment(
              'GOOGLE_DRIVE_CLIENT_ID',
              defaultValue: '',
            );

  static const String providerId = 'google_drive';
  static const String notConfiguredMessage =
      'Google Sign-In client ID not configured';

  final String _clientId;
  GoogleSignIn? _signIn;
  String _statusMessage = notConfiguredMessage;
  BackupResult? _lastResult;

  @override
  String get displayName => 'Google Drive';

  @override
  String get icon => 'drive_file_move';

  String get statusMessage => _statusMessage;
  BackupResult? get lastResult => _lastResult;
  bool get isConfigured => _clientId.trim().isNotEmpty;

  GoogleSignIn _signInInstance() => _signIn ??= GoogleSignIn(
        scopes: const <String>['https://www.googleapis.com/auth/drive.appdata'],
        clientId: _clientId,
      );

  @override
  Future<bool> isReady() async {
    try {
      if (!isConfigured) {
        _statusMessage = notConfiguredMessage;
        return false;
      }
      final account = await _signInInstance().signInSilently();
      _statusMessage = account == null
          ? 'Sign in to Google Drive to enable backup'
          : 'Signed in as ${account.email}';
      return account != null;
    } on Object catch (error) {
      _statusMessage = error.toString().replaceFirst('Exception: ', '');
      return false;
    }
  }

  Future<BackupResult> signIn() async {
    try {
      if (!isConfigured) return _fail(notConfiguredMessage);
      final account = await _signInInstance().signIn();
      if (account == null) return _fail('Google Sign-In was cancelled.');
      return _ok('Signed in to Google Drive as ${account.email}.');
    } on Object catch (error) {
      return _fail(error.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<BackupResult> sync() async {
    if (!isConfigured) return _fail(notConfiguredMessage);
    return _fail('Google Drive sync is not available yet.');
  }

  @override
  Future<bool> backup({String? chatId}) async => (await sync()).success;

  @override
  Future<bool> restore() async => (await sync()).success;

  BackupResult _ok(String message) {
    final result = BackupResult(success: true, message: message, backupAt: DateTime.now());
    _lastResult = result;
    _statusMessage = message;
    return result;
  }

  BackupResult _fail(String message) {
    final result = BackupResult(success: false, message: message);
    _lastResult = result;
    _statusMessage = message;
    return result;
  }
}

final googleDriveBackupProvider = Provider<GoogleDriveBackupProvider>((ref) {
  return GoogleDriveBackupProvider();
});
