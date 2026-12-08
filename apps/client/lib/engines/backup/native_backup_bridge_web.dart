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
      'Local encrypted backups require a native build.';

  bool get isNative => false;

  Future<bool> isReady() async => false;

  Future<String> documentsDirectory() async => '';

  Future<String> defaultBackupFilePath() async => 'gitchat-backup.zip';

  Future<bool> fileExists(String path) async => false;

  Future<BackupArchiveStats> createEncryptedBackup(
    String sourceDir,
    String outputFile,
    String passphrase,
  ) async =>
      const BackupArchiveStats(
        files: 0,
        plaintextBytes: 0,
        encryptedBytes: 0,
      );

  Future<int> restoreEncryptedBackup(
    String backupFile,
    String targetDir,
    String passphrase,
  ) async =>
      0;
}
