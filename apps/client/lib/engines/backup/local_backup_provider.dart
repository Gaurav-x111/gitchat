import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/core/api/dio_client.dart';

import 'backup_provider.dart';
import 'native_backup_bridge_web.dart' if (dart.library.io) 'native_backup_bridge.dart';

class LocalBackupProvider implements BackupProvider {
  LocalBackupProvider({NativeBackupBridge? bridge})
      : _bridge = bridge ?? const NativeBackupBridge();

  static const String providerId = 'local';

  final NativeBackupBridge _bridge;

  String _passphrase = '';
  String _outputFile = '';
  String _statusMessage = 'Ready to export or restore an encrypted archive';
  BackupResult? _lastResult;

  @override
  String get displayName => 'Local encrypted ZIP';

  @override
  String get icon => 'folder_zip';

  String get statusMessage => _statusMessage;
  String get passphrase => _passphrase;
  String get outputFile => _outputFile;
  BackupResult? get lastResult => _lastResult;

  void configure({String? passphrase, String? outputFile}) {
    if (passphrase != null) _passphrase = passphrase;
    if (outputFile != null) _outputFile = outputFile;
  }

  @override
  Future<bool> isReady() async {
    try {
      final ready = await _bridge.isReady();
      _statusMessage = ready
          ? 'Native encryption engine is ready'
          : NativeBackupBridge.unsupportedMessage;
      return ready;
    } on Object catch (error) {
      return _fail(describeApiError(error)).success;
    }
  }

  Future<BackupResult> exportBackup({
    String? passphrase,
    String? sourceDir,
    String? outputFile,
  }) async {
    try {
      final pass = (passphrase ?? _passphrase).trim();
      if (pass.isEmpty) {
        return _fail('Enter a passphrase to encrypt the backup.');
      }
      if (!await isReady()) return _fail(_statusMessage);

      final suppliedSource = sourceDir?.trim() ?? '';
      final source = suppliedSource.isNotEmpty
          ? suppliedSource
          : await _bridge.documentsDirectory();
      if (source.isEmpty) {
        return _fail('Could not locate the application data directory.');
      }

      final suppliedOutput = outputFile?.trim() ?? '';
      String target;
      if (suppliedOutput.isNotEmpty) {
        target = suppliedOutput;
      } else if (_outputFile.isNotEmpty) {
        target = _outputFile;
      } else {
        target = await _bridge.defaultBackupFilePath();
      }

      final stats = await _bridge.createEncryptedBackup(source, target, pass);
      _passphrase = pass;
      _outputFile = target;
      return _ok(
        'Exported ${stats.files} files (${stats.encryptedBytes} bytes) to $target',
        backupPath: target,
      );
    } on Object catch (error) {
      return _fail(describeApiError(error));
    }
  }

  Future<BackupResult> restoreBackup({
    String? passphrase,
    String? backupFile,
    String? targetDir,
  }) async {
    try {
      final pass = (passphrase ?? _passphrase).trim();
      if (pass.isEmpty) {
        return _fail('Enter the passphrase used for this backup.');
      }
      if (!await isReady()) return _fail(_statusMessage);

      final suppliedFile = backupFile?.trim() ?? '';
      final file = suppliedFile.isNotEmpty
          ? suppliedFile
          : _outputFile.isNotEmpty
              ? _outputFile
              : await _bridge.defaultBackupFilePath();
      if (!await _bridge.fileExists(file)) {
        return _fail('Backup file not found: $file');
      }

      final suppliedTarget = targetDir?.trim() ?? '';
      final target = suppliedTarget.isNotEmpty
          ? suppliedTarget
          : await _bridge.documentsDirectory();
      if (target.isEmpty) {
        return _fail('Could not locate the application data directory.');
      }

      final count = await _bridge.restoreEncryptedBackup(file, target, pass);
      return _ok('Restored $count files from $file', backupPath: file);
    } on Object catch (error) {
      return _fail(describeApiError(error));
    }
  }

  @override
  Future<bool> backup({String? chatId}) async =>
      (await exportBackup()).success;

  @override
  Future<bool> restore() async => (await restoreBackup()).success;

  BackupResult _ok(String message, {String? backupPath}) {
    final result = BackupResult(
      success: true,
      message: message,
      backupPath: backupPath,
      backupAt: DateTime.now(),
    );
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

final localBackupProvider = Provider<LocalBackupProvider>((ref) {
  return LocalBackupProvider();
});
