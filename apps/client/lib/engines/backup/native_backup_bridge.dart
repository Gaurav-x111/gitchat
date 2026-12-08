import 'dart:io';

import 'package:gitchat/src/rust/core_service.dart';
import 'package:gitchat/src/rust/core_service_native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class BackupArchiveStats {
  const BackupArchiveStats({
    required this.files,
    required this.plaintextBytes,
    required this.encryptedBytes,
  });

  final int files;
  final int plaintextBytes;
  final int encryptedBytes;
}

class NativeBackupBridge {
  const NativeBackupBridge();

  static const String unsupportedMessage =
      'Native encryption engine is unavailable on this platform';

  static const String _notReady =
      'Native encryption engine is unavailable. Build the Rust core first.';

  bool get isNative => isNativeCoreAvailable;

  Future<bool> isReady() async {
    if (!isNativeCoreAvailable) return false;
    return initCoreService();
  }

  Future<String> documentsDirectory() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      return directory.path;
    } on Object {
      return '';
    }
  }

  Future<String> defaultBackupFilePath() async {
    final directory = await documentsDirectory();
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
          RegExp(r'[:.]'),
          '-',
        );
    final name = 'gitchat-backup-$stamp.zip';
    return directory.isEmpty ? name : p.join(directory, 'backups', name);
  }

  Future<bool> fileExists(String path) async {
    try {
      return await File(path).exists();
    } on Object {
      return false;
    }
  }

  Future<BackupArchiveStats> createEncryptedBackup(
    String sourceDir,
    String outputFile,
    String passphrase,
  ) async {
    if (!await isReady()) throw StateError(_notReady);
    final parent = p.dirname(outputFile);
    if (parent.isNotEmpty && parent != '.') {
      await Directory(parent).create(recursive: true);
    }
    final stats = await coreService.createEncryptedBackupAsync(
      sourceDir,
      outputFile,
      passphrase,
    );
    return BackupArchiveStats(
      files: stats.files,
      plaintextBytes: stats.plaintextBytes,
      encryptedBytes: stats.encryptedBytes,
    );
  }

  Future<int> restoreEncryptedBackup(
    String backupFile,
    String targetDir,
    String passphrase,
  ) async {
    if (!await isReady()) throw StateError(_notReady);
    if (!await fileExists(backupFile)) {
      throw FileSystemException('Backup file not found', backupFile);
    }
    await Directory(targetDir).create(recursive: true);
    return coreService.restoreEncryptedBackupAsync(
      backupFile,
      targetDir,
      passphrase,
    );
  }
}
