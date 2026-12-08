/// Abstract interface for backup providers.
/// Users can enable ANY combination of backup providers.
library;

abstract class BackupProvider {
  /// Perform a backup operation.
  /// [chatId] - optional chat ID for per-chat backup, null for full history
  Future<bool> backup({String? chatId});

  /// Restore from backup.
  /// Returns true on success.
  Future<bool> restore();

  /// Check if this backup provider is configured and ready.
  Future<bool> isReady();
  
  /// Get display name for UI
  String get displayName;
  
  /// Get icon for UI
  String get icon;
}

class BackupResult {
  final bool success;
  final String? message;
  final String? backupPath;
  final DateTime? backupAt;
  
  BackupResult({
    required this.success,
    this.message,
    this.backupPath,
    this.backupAt,
  });
}