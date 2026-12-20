// apps/client/lib/core/storage/local_db.dart
import 'dart:convert';

import 'package:sqlite3/sqlite3.dart' as sql;

/// Process-wide in-memory mirror of negative cache entries so stateless
/// widgets (e.g. [GithubAvatar]) can consult miss_cache without awaiting
/// database open, and so background fetch loops stop retrying misses.
final Map<String, int> _globalMissMemo = <String, int>{};

bool isMissMemoActive(String cacheKey, {int? nowMs}) {
  final expiry = _globalMissMemo[cacheKey];
  if (expiry == null) return false;
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  if (expiry <= now) {
    _globalMissMemo.remove(cacheKey);
    return false;
  }
  return true;
}

void recordMissMemo(String cacheKey, Duration ttl, {int? nowMs}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  _globalMissMemo[cacheKey] = now + ttl.inMilliseconds;
}

void clearMissMemo() => _globalMissMemo.clear();

/// Local SQLite store (reuses the `sqlite3` native library already bundled
/// by `sqlite3_flutter_libs` / Drift). Versioned schema with WAL mode and
/// clean in-memory support for unit tests.
///
/// Tables: meta_flags, miss_cache, outbox_messages, chat_drafts,
/// scheduled_messages, local_media_cache, message_edit_history.
class LocalDb {
  LocalDb._(this._db, this.path);

  final sql.Database _db;
  final String path;

  static const int schemaVersion = 1;
  static const String missCacheVersionKey = 'miss_cache_version';
  static const String currentMissCacheVersion = 'v1';

  /// Miss-cache TTLs by status.
  static const Duration ttlNone = Duration(hours: 24);
  static const Duration ttlHidden = Duration(hours: 12);
  static const Duration ttlError = Duration(minutes: 15);

  /// Open a file-backed database. WAL mode is enabled where supported
  /// (Android/iOS/desktop); in-memory uses memory journal.
  factory LocalDb.open(String path) {
    final db = sql.sqlite3.open(path);
    try {
      db.execute('PRAGMA journal_mode = WAL');
    } catch (_) {
      // Some platforms do not support WAL; safe to ignore.
    }
    try {
      db.execute('PRAGMA foreign_keys = ON');
    } catch (_) {}
    final local = LocalDb._(db, path);
    local._ensureSchema();
    return local;
  }

  /// In-memory database for tests.
  factory LocalDb.inMemory() {
    final db = sql.sqlite3.openInMemory();
    final local = LocalDb._(db, ':memory:');
    local._ensureSchema();
    return local;
  }

  void close() {
    try {
      _db.close();
    } catch (_) {}
  }

  void _ensureSchema() {
    final current =
        (_db.select('PRAGMA user_version').first.values.first as num?)?.toInt() ??
            0;
    if (current == 0) {
      _db.execute('BEGIN');
      try {
        _createSchemaV1();
        _db.execute('PRAGMA user_version = $schemaVersion');
        _db.execute('COMMIT');
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
    } else if (current < schemaVersion) {
      _migrate(current);
    }
    _invalidateMissCacheIfNeeded();
  }

  void _createSchemaV1() {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS meta_flags (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS miss_cache (
        cache_key TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        status TEXT NOT NULL,
        expires_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS outbox_messages (
        client_temp_id TEXT PRIMARY KEY,
        conversation_type TEXT NOT NULL,
        conversation_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        local_media_paths_json TEXT,
        reply_to_id TEXT,
        status TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0,
        next_retry_at_ms INTEGER NOT NULL,
        last_error TEXT,
        created_at_ms INTEGER NOT NULL,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_outbox_due
      ON outbox_messages(status, next_retry_at_ms)
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS chat_drafts (
        conversation_key TEXT PRIMARY KEY,
        body TEXT NOT NULL,
        reply_to_json TEXT,
        updated_at_ms INTEGER NOT NULL
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS scheduled_messages (
        id TEXT PRIMARY KEY,
        conversation_type TEXT NOT NULL,
        conversation_id TEXT NOT NULL,
        body TEXT NOT NULL,
        local_media_paths_json TEXT,
        scheduled_for_ms INTEGER NOT NULL,
        status TEXT NOT NULL,
        created_at_ms INTEGER NOT NULL
      )
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS local_media_cache (
        media_id TEXT PRIMARY KEY,
        conversation_key TEXT NOT NULL,
        local_path TEXT NOT NULL,
        mime_type TEXT NOT NULL,
        byte_size INTEGER NOT NULL,
        width INTEGER,
        height INTEGER,
        last_accessed_at_ms INTEGER NOT NULL
      )
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_media_cache_conv
      ON local_media_cache(conversation_key)
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS message_edit_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        conversation_key TEXT NOT NULL,
        message_id TEXT NOT NULL,
        previous_body TEXT NOT NULL,
        event_type TEXT NOT NULL,
        captured_at_ms INTEGER NOT NULL
      )
    ''');
    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_edit_history_msg
      ON message_edit_history(conversation_key, message_id)
    ''');
    _setFlagRaw(missCacheVersionKey, currentMissCacheVersion);
  }

  /// Generic forward migrations. Version 1 is the first schema; future
  /// versions append to this switch without wiping chat history.
  void _migrate(int fromVersion) {
    _db.execute('BEGIN');
    try {
      if (fromVersion < 1) _createSchemaV1();
      // Future migrations: if (fromVersion < 2) { ... }
      _db.execute('PRAGMA user_version = $schemaVersion');
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Versioned invalidation: clears stale avatar/preview misses once when
  /// the miss-cache schema changes, never touching messages/outbox.
  void _invalidateMissCacheIfNeeded() {
    final stored = getFlag(missCacheVersionKey);
    if (stored != currentMissCacheVersion) {
      _db.execute('DELETE FROM miss_cache');
      _globalMissMemo.clear();
      _setFlagRaw(missCacheVersionKey, currentMissCacheVersion);
    }
  }

  // ── meta_flags ────────────────────────────────────────────────
  String? getFlag(String key) {
    final rows = _db.select('SELECT value FROM meta_flags WHERE key = ?', [key]);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  void setFlag(String key, String value) => _setFlagRaw(key, value);

  void _setFlagRaw(String key, String value) {
    _db.execute(
      'INSERT INTO meta_flags(key, value) VALUES(?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      [key, value],
    );
  }

  void removeFlag(String key) {
    _db.execute('DELETE FROM meta_flags WHERE key = ?', [key]);
  }

  // ── Legacy bridge ─────────────────────────────────────────────
  /// Preserve existing SharedPreferences cached drafts and group chat
  /// caches on upgrade without wiping anything. Returns number of entries
  /// bridged.
  int bridgeLegacyEntries(Map<String, Object?> entries, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    var count = 0;
    for (final entry in entries.entries) {
      final key = entry.key;
      final value = entry.value;
      if (value is! String || value.isEmpty) continue;
      if (key.startsWith('chat_draft_')) {
        final conversationKey = key.substring('chat_draft_'.length);
        final existing = getDraft(conversationKey);
        if (existing == null) {
          saveDraft(conversationKey, value, nowMs: now);
          count++;
        }
      } else if (key.startsWith('group_cache_')) {
        final flagKey = 'legacy_group_cache_${key.substring('group_cache_'.length)}';
        if (getFlag(flagKey) == null) {
          setFlag(flagKey, value);
          count++;
        }
      }
    }
    return count;
  }

  // ── miss_cache ────────────────────────────────────────────────
  static Duration ttlForStatus(String status) {
    switch (status) {
      case 'none':
        return ttlNone;
      case 'hidden':
        return ttlHidden;
      case 'error':
      default:
        return ttlError;
    }
  }

  /// Returns a live miss entry or null when absent/expired.
  MissCacheEntry? getMiss(String cacheKey, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final rows = _db.select(
      'SELECT cache_key, kind, status, expires_at_ms, updated_at_ms '
      'FROM miss_cache WHERE cache_key = ?',
      [cacheKey],
    );
    if (rows.isEmpty) return null;
    final entry = MissCacheEntry.fromRow(rows.first);
    if (entry.expiresAtMs <= now) {
      _db.execute('DELETE FROM miss_cache WHERE cache_key = ?', [cacheKey]);
      _globalMissMemo.remove(cacheKey);
      return null;
    }
    _globalMissMemo[cacheKey] = entry.expiresAtMs;
    return entry;
  }

  /// Record a negative cache hit (`none`, `hidden`, or `error`).
  MissCacheEntry putMiss(
    String cacheKey,
    String kind,
    String status, {
    Duration? ttl,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final effectiveTtl = ttl ?? ttlForStatus(status);
    final expires = now + effectiveTtl.inMilliseconds;
    _globalMissMemo[cacheKey] = expires;
    _db.execute(
      'INSERT INTO miss_cache(cache_key, kind, status, expires_at_ms, updated_at_ms) '
      'VALUES(?, ?, ?, ?, ?) '
      'ON CONFLICT(cache_key) DO UPDATE SET kind = excluded.kind, '
      'status = excluded.status, expires_at_ms = excluded.expires_at_ms, '
      'updated_at_ms = excluded.updated_at_ms',
      [cacheKey, kind, status, expires, now],
    );
    return MissCacheEntry(
      cacheKey: cacheKey,
      kind: kind,
      status: status,
      expiresAtMs: expires,
      updatedAtMs: now,
    );
  }

  void clearMissCache() {
    _db.execute('DELETE FROM miss_cache');
    _globalMissMemo.clear();
  }

  // ── outbox_messages ───────────────────────────────────────────
  /// Enqueue the same `client_temp_id` twice is a no-op (idempotent).
  bool enqueueOutbox(OutboxMessage message) {
    _db.execute(
      'INSERT OR IGNORE INTO outbox_messages('
      'client_temp_id, conversation_type, conversation_id, payload_json, '
      'local_media_paths_json, reply_to_id, status, attempt_count, '
      'next_retry_at_ms, last_error, created_at_ms, updated_at_ms) '
      'VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        message.clientTempId,
        message.conversationType,
        message.conversationId,
        message.payloadJson,
        message.localMediaPathsJson,
        message.replyToId,
        message.status,
        message.attemptCount,
        message.nextRetryAtMs,
        message.lastError,
        message.createdAtMs,
        message.updatedAtMs,
      ],
    );
    return _db.updatedRows > 0;
  }

  OutboxMessage? getOutbox(String clientTempId) {
    final rows = _db.select(
      'SELECT * FROM outbox_messages WHERE client_temp_id = ?',
      [clientTempId],
    );
    if (rows.isEmpty) return null;
    return OutboxMessage.fromRow(rows.first);
  }

  List<OutboxMessage> allOutbox({
    String? conversationType,
    String? conversationId,
  }) {
    final where = <String>[];
    final args = <Object?>[];
    if (conversationType != null) {
      where.add('conversation_type = ?');
      args.add(conversationType);
    }
    if (conversationId != null) {
      where.add('conversation_id = ?');
      args.add(conversationId);
    }
    final sqlText = 'SELECT * FROM outbox_messages'
        '${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'} '
        'ORDER BY created_at_ms ASC';
    return _db
        .select(sqlText, args)
        .map(OutboxMessage.fromRow)
        .toList(growable: false);
  }

  /// Messages eligible for automatic drain: queued or retryable under the
  /// attempt cap and due by [nowMs].
  List<OutboxMessage> dueOutbox({
    int? nowMs,
    int maxAttempts = 5,
    int limit = 25,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final rows = _db.select(
      'SELECT * FROM outbox_messages '
      'WHERE status IN (?, ?) AND attempt_count < ? AND next_retry_at_ms <= ? '
      'ORDER BY created_at_ms ASC LIMIT ?',
      ['queued', 'failed_retryable', maxAttempts, now, limit],
    );
    return rows.map(OutboxMessage.fromRow).toList(growable: false);
  }

  /// Atomically claim a due row: queued/failed_retryable -> sending.
  bool claimOutbox(String clientTempId, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'UPDATE outbox_messages SET status = ?, updated_at_ms = ? '
      'WHERE client_temp_id = ? AND status IN (?, ?)',
      ['sending', now, clientTempId, 'queued', 'failed_retryable'],
    );
    return _db.updatedRows > 0;
  }

  void markOutboxSent(String clientTempId) {
    // Reconciled with the server row: remove from the local outbox.
    _db.execute(
      'DELETE FROM outbox_messages WHERE client_temp_id = ?',
      [clientTempId],
    );
  }

  void markOutboxRetryable(
    String clientTempId, {
    required int nextRetryAtMs,
    required int attemptCount,
    String? error,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'UPDATE outbox_messages SET status = ?, attempt_count = ?, '
      'next_retry_at_ms = ?, last_error = ?, updated_at_ms = ? '
      'WHERE client_temp_id = ?',
      [
        'failed_retryable',
        attemptCount,
        nextRetryAtMs,
        error,
        now,
        clientTempId,
      ],
    );
  }

  void markOutboxPermanent(
    String clientTempId, {
    required int attemptCount,
    String? error,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'UPDATE outbox_messages SET status = ?, attempt_count = ?, '
      'last_error = ?, updated_at_ms = ? WHERE client_temp_id = ?',
      ['failed_permanent', attemptCount, error, now, clientTempId],
    );
  }

  /// Manual retry: queue again and reset attempts.
  void requeueOutbox(String clientTempId, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'UPDATE outbox_messages SET status = ?, attempt_count = 0, '
      'next_retry_at_ms = ?, last_error = NULL, updated_at_ms = ? '
      'WHERE client_temp_id = ?',
      ['queued', now, now, clientTempId],
    );
  }

  void deleteOutbox(String clientTempId) {
    _db.execute(
      'DELETE FROM outbox_messages WHERE client_temp_id = ?',
      [clientTempId],
    );
  }

  // ── chat_drafts ───────────────────────────────────────────────
  void saveDraft(
    String conversationKey,
    String body, {
    String? replyToJson,
    int? nowMs,
  }) {
    if (body.isEmpty && (replyToJson == null || replyToJson.isEmpty)) {
      clearDraft(conversationKey);
      return;
    }
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'INSERT INTO chat_drafts(conversation_key, body, reply_to_json, updated_at_ms) '
      'VALUES(?, ?, ?, ?) '
      'ON CONFLICT(conversation_key) DO UPDATE SET body = excluded.body, '
      'reply_to_json = excluded.reply_to_json, updated_at_ms = excluded.updated_at_ms',
      [conversationKey, body, replyToJson, now],
    );
  }

  ChatDraft? getDraft(String conversationKey) {
    final rows = _db.select(
      'SELECT * FROM chat_drafts WHERE conversation_key = ?',
      [conversationKey],
    );
    if (rows.isEmpty) return null;
    return ChatDraft.fromRow(rows.first);
  }

  List<ChatDraft> allDrafts() => _db
      .select('SELECT * FROM chat_drafts ORDER BY updated_at_ms DESC')
      .map(ChatDraft.fromRow)
      .toList(growable: false);

  void clearDraft(String conversationKey) {
    _db.execute(
      'DELETE FROM chat_drafts WHERE conversation_key = ?',
      [conversationKey],
    );
  }

  // ── scheduled_messages ────────────────────────────────────────
  void addScheduled(ScheduledMessage message) {
    _db.execute(
      'INSERT OR REPLACE INTO scheduled_messages('
      'id, conversation_type, conversation_id, body, local_media_paths_json, '
      'scheduled_for_ms, status, created_at_ms) VALUES(?, ?, ?, ?, ?, ?, ?, ?)',
      [
        message.id,
        message.conversationType,
        message.conversationId,
        message.body,
        message.localMediaPathsJson,
        message.scheduledForMs,
        message.status,
        message.createdAtMs,
      ],
    );
  }

  ScheduledMessage? getScheduled(String id) {
    final rows =
        _db.select('SELECT * FROM scheduled_messages WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    return ScheduledMessage.fromRow(rows.first);
  }

  List<ScheduledMessage> listScheduled({
    String? conversationType,
    String? conversationId,
    String? status,
  }) {
    final where = <String>[];
    final args = <Object?>[];
    if (conversationType != null) {
      where.add('conversation_type = ?');
      args.add(conversationType);
    }
    if (conversationId != null) {
      where.add('conversation_id = ?');
      args.add(conversationId);
    }
    if (status != null) {
      where.add('status = ?');
      args.add(status);
    }
    final sqlText = 'SELECT * FROM scheduled_messages'
        '${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'} '
        'ORDER BY scheduled_for_ms ASC';
    return _db
        .select(sqlText, args)
        .map(ScheduledMessage.fromRow)
        .toList(growable: false);
  }

  List<ScheduledMessage> dueScheduled({required int nowMs}) {
    return _db
        .select(
          'SELECT * FROM scheduled_messages WHERE status = ? '
          'AND scheduled_for_ms <= ? ORDER BY scheduled_for_ms ASC',
          ['pending', nowMs],
        )
        .map(ScheduledMessage.fromRow)
        .toList(growable: false);
  }

  void updateScheduledStatus(String id, String status) {
    _db.execute(
      'UPDATE scheduled_messages SET status = ? WHERE id = ?',
      [status, id],
    );
  }

  void rescheduleScheduled(String id, int scheduledForMs) {
    _db.execute(
      'UPDATE scheduled_messages SET scheduled_for_ms = ? WHERE id = ?',
      [scheduledForMs, id],
    );
  }

  void deleteScheduled(String id) {
    _db.execute('DELETE FROM scheduled_messages WHERE id = ?', [id]);
  }

  // ── local_media_cache ─────────────────────────────────────────
  void upsertMediaCache(LocalMediaCacheEntry entry) {
    _db.execute(
      'INSERT INTO local_media_cache('
      'media_id, conversation_key, local_path, mime_type, byte_size, width, '
      'height, last_accessed_at_ms) VALUES(?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(media_id) DO UPDATE SET '
      'conversation_key = excluded.conversation_key, '
      'local_path = excluded.local_path, mime_type = excluded.mime_type, '
      'byte_size = excluded.byte_size, width = excluded.width, '
      'height = excluded.height, last_accessed_at_ms = excluded.last_accessed_at_ms',
      [
        entry.mediaId,
        entry.conversationKey,
        entry.localPath,
        entry.mimeType,
        entry.byteSize,
        entry.width,
        entry.height,
        entry.lastAccessedAtMs,
      ],
    );
  }

  List<LocalMediaCacheEntry> listMediaCache({String? conversationKey}) {
    final rows = conversationKey == null
        ? _db.select('SELECT * FROM local_media_cache ORDER BY last_accessed_at_ms DESC')
        : _db.select(
            'SELECT * FROM local_media_cache WHERE conversation_key = ? '
            'ORDER BY last_accessed_at_ms DESC',
            [conversationKey],
          );
    return rows
        .map(LocalMediaCacheEntry.fromRow)
        .toList(growable: false);
  }

  List<String> mediaConversationKeys() => _db
      .select('SELECT DISTINCT conversation_key FROM local_media_cache '
          'ORDER BY conversation_key ASC')
      .map((row) => row['conversation_key'] as String)
      .toList(growable: false);

  void deleteMediaCacheRow(String mediaId) {
    _db.execute('DELETE FROM local_media_cache WHERE media_id = ?', [mediaId]);
  }

  void deleteMediaCacheForConversation(String conversationKey) {
    _db.execute(
      'DELETE FROM local_media_cache WHERE conversation_key = ?',
      [conversationKey],
    );
  }

  void deleteAllMediaCache() {
    _db.execute('DELETE FROM local_media_cache');
  }

  // ── message_edit_history ──────────────────────────────────────
  int addEditHistory({
    required String conversationKey,
    required String messageId,
    required String previousBody,
    required String eventType,
    int? capturedAtMs,
  }) {
    final at = capturedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    _db.execute(
      'INSERT INTO message_edit_history('
      'conversation_key, message_id, previous_body, event_type, captured_at_ms) '
      'VALUES(?, ?, ?, ?, ?)',
      [conversationKey, messageId, previousBody, eventType, at],
    );
    return _db.lastInsertRowId;
  }

  List<MessageEditHistoryEntry> listEditHistory(
    String conversationKey,
    String messageId,
  ) =>
      _db
          .select(
            'SELECT * FROM message_edit_history WHERE conversation_key = ? '
            'AND message_id = ? ORDER BY captured_at_ms ASC, id ASC',
            [conversationKey, messageId],
          )
          .map(MessageEditHistoryEntry.fromRow)
          .toList(growable: false);

  void deleteEditHistoryForConversation(String conversationKey) {
    _db.execute(
      'DELETE FROM message_edit_history WHERE conversation_key = ?',
      [conversationKey],
    );
  }

  // ── Raw helper for tests ──────────────────────────────────────
  int rawUserVersion() =>
      (_db.select('PRAGMA user_version').first.values.first as num?)?.toInt() ??
      0;

  String? rawJournalMode() {
    try {
      return _db.select('PRAGMA journal_mode').first.values.first?.toString();
    } catch (_) {
      return null;
    }
  }

  /// Encode a JSON payload defensively.
  static String encodeJson(Object? value) => jsonEncode(value);
}

class MissCacheEntry {
  const MissCacheEntry({
    required this.cacheKey,
    required this.kind,
    required this.status,
    required this.expiresAtMs,
    required this.updatedAtMs,
  });

  final String cacheKey;
  final String kind;
  final String status;
  final int expiresAtMs;
  final int updatedAtMs;

  factory MissCacheEntry.fromRow(Map<String, Object?> row) => MissCacheEntry(
        cacheKey: row['cache_key'] as String,
        kind: row['kind'] as String,
        status: row['status'] as String,
        expiresAtMs: (row['expires_at_ms'] as num).toInt(),
        updatedAtMs: (row['updated_at_ms'] as num).toInt(),
      );
}

class OutboxMessage {
  const OutboxMessage({
    required this.clientTempId,
    required this.conversationType,
    required this.conversationId,
    required this.payloadJson,
    this.localMediaPathsJson,
    this.replyToId,
    this.status = 'queued',
    this.attemptCount = 0,
    required this.nextRetryAtMs,
    this.lastError,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String clientTempId;
  final String conversationType; // 'dm' | 'group'
  final String conversationId;
  final String payloadJson;
  final String? localMediaPathsJson;
  final String? replyToId;
  final String status;
  final int attemptCount;
  final int nextRetryAtMs;
  final String? lastError;
  final int createdAtMs;
  final int updatedAtMs;

  Map<String, dynamic> get payload {
    try {
      final decoded = jsonDecode(payloadJson);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return const <String, dynamic>{};
  }

  List<String> get localMediaPaths {
    final raw = localMediaPathsJson;
    if (raw == null || raw.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.map((e) => '$e').toList();
    } catch (_) {}
    return const <String>[];
  }

  factory OutboxMessage.fromRow(Map<String, Object?> row) => OutboxMessage(
        clientTempId: row['client_temp_id'] as String,
        conversationType: row['conversation_type'] as String,
        conversationId: row['conversation_id'] as String,
        payloadJson: row['payload_json'] as String,
        localMediaPathsJson: row['local_media_paths_json'] as String?,
        replyToId: row['reply_to_id'] as String?,
        status: row['status'] as String,
        attemptCount: (row['attempt_count'] as num?)?.toInt() ?? 0,
        nextRetryAtMs: (row['next_retry_at_ms'] as num).toInt(),
        lastError: row['last_error'] as String?,
        createdAtMs: (row['created_at_ms'] as num).toInt(),
        updatedAtMs: (row['updated_at_ms'] as num).toInt(),
      );

  OutboxMessage copyWith({
    String? status,
    int? attemptCount,
    int? nextRetryAtMs,
    String? lastError,
    int? updatedAtMs,
  }) =>
      OutboxMessage(
        clientTempId: clientTempId,
        conversationType: conversationType,
        conversationId: conversationId,
        payloadJson: payloadJson,
        localMediaPathsJson: localMediaPathsJson,
        replyToId: replyToId,
        status: status ?? this.status,
        attemptCount: attemptCount ?? this.attemptCount,
        nextRetryAtMs: nextRetryAtMs ?? this.nextRetryAtMs,
        lastError: lastError ?? this.lastError,
        createdAtMs: createdAtMs,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );
}

class ChatDraft {
  const ChatDraft({
    required this.conversationKey,
    required this.body,
    this.replyToJson,
    required this.updatedAtMs,
  });

  final String conversationKey;
  final String body;
  final String? replyToJson;
  final int updatedAtMs;

  factory ChatDraft.fromRow(Map<String, Object?> row) => ChatDraft(
        conversationKey: row['conversation_key'] as String,
        body: row['body'] as String,
        replyToJson: row['reply_to_json'] as String?,
        updatedAtMs: (row['updated_at_ms'] as num).toInt(),
      );
}

class ScheduledMessage {
  const ScheduledMessage({
    required this.id,
    required this.conversationType,
    required this.conversationId,
    required this.body,
    this.localMediaPathsJson,
    required this.scheduledForMs,
    this.status = 'pending',
    required this.createdAtMs,
  });

  final String id;
  final String conversationType;
  final String conversationId;
  final String body;
  final String? localMediaPathsJson;
  final int scheduledForMs;
  final String status;
  final int createdAtMs;

  DateTime get scheduledFor =>
      DateTime.fromMillisecondsSinceEpoch(scheduledForMs);

  factory ScheduledMessage.fromRow(Map<String, Object?> row) =>
      ScheduledMessage(
        id: row['id'] as String,
        conversationType: row['conversation_type'] as String,
        conversationId: row['conversation_id'] as String,
        body: row['body'] as String,
        localMediaPathsJson: row['local_media_paths_json'] as String?,
        scheduledForMs: (row['scheduled_for_ms'] as num).toInt(),
        status: row['status'] as String,
        createdAtMs: (row['created_at_ms'] as num).toInt(),
      );
}

class LocalMediaCacheEntry {
  const LocalMediaCacheEntry({
    required this.mediaId,
    required this.conversationKey,
    required this.localPath,
    required this.mimeType,
    required this.byteSize,
    this.width,
    this.height,
    required this.lastAccessedAtMs,
  });

  final String mediaId;
  final String conversationKey;
  final String localPath;
  final String mimeType;
  final int byteSize;
  final int? width;
  final int? height;
  final int lastAccessedAtMs;

  factory LocalMediaCacheEntry.fromRow(Map<String, Object?> row) =>
      LocalMediaCacheEntry(
        mediaId: row['media_id'] as String,
        conversationKey: row['conversation_key'] as String,
        localPath: row['local_path'] as String,
        mimeType: row['mime_type'] as String,
        byteSize: (row['byte_size'] as num).toInt(),
        width: (row['width'] as num?)?.toInt(),
        height: (row['height'] as num?)?.toInt(),
        lastAccessedAtMs: (row['last_accessed_at_ms'] as num).toInt(),
      );
}

class MessageEditHistoryEntry {
  const MessageEditHistoryEntry({
    required this.id,
    required this.conversationKey,
    required this.messageId,
    required this.previousBody,
    required this.eventType,
    required this.capturedAtMs,
  });

  final int id;
  final String conversationKey;
  final String messageId;
  final String previousBody;
  final String eventType;
  final int capturedAtMs;

  factory MessageEditHistoryEntry.fromRow(Map<String, Object?> row) =>
      MessageEditHistoryEntry(
        id: (row['id'] as num).toInt(),
        conversationKey: row['conversation_key'] as String,
        messageId: row['message_id'] as String,
        previousBody: row['previous_body'] as String,
        eventType: row['event_type'] as String,
        capturedAtMs: (row['captured_at_ms'] as num).toInt(),
      );
}
