// REST sync + Drift cache for GitHub Bot threads/messages.
// Server is the source of truth; Drift is the offline cache. Bot content is
// bridged GitHub activity (sanitized Markdown), never E2EE ciphertext.
import 'dart:convert';

import 'package:dio/dio.dart' show Options;
import 'package:drift/drift.dart';

import '../../../core/api/dio_client.dart';
import '../../data/database/app_database.dart';
import 'bot_models.dart';

class BotRepository {
  BotRepository({
    required this.db,
    required DioClient client,
    required this.username,
  }) : _client = client;

  final AppDatabase db;
  final DioClient _client;
  final String username;

  // ── Threads ────────────────────────────────────────────────────────
  Stream<List<BotThreadInfo>> watchThreads() {
    final query = db.select(db.botThreads)
      ..where((t) => t.username.equals(username))
      ..orderBy([
        (t) => OrderingTerm.desc(t.lastMessageAt),
        (t) => OrderingTerm.desc(t.createdAt),
      ]);
    return query.watch().asyncMap((rows) async {
      final out = <BotThreadInfo>[];
      for (final row in rows) {
        final bot = await (db.select(db.bots)
              ..where((b) => b.login.equals(row.botLogin)))
            .getSingleOrNull();
        out.add(BotThreadInfo.fromDrift(row, bot));
      }
      return out;
    });
  }

  Future<void> syncThreads() async {
    final response = await _client.get<Map<String, dynamic>>('/bots/threads');
    // Worker returns {ok, threads, items} (items mirrors threads); accept
    // either key (and legacy data[]) so a shape change never silently
    // empties the Bots section.
    final data = response.data;
    final raw = data?['threads'] ?? data?['items'] ?? data?['data'];
    if (raw is! List) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.batch((batch) {
      for (final item in raw.whereType<Map>()) {
        final json = item.map((k, v) => MapEntry('$k', v));
        final thread = BotThreadInfo.fromServerJson(json, username);
        if (thread.id.isEmpty || thread.botLogin.isEmpty) continue;
        batch.insert(
          db.bots,
          botCompanionFrom(
            login: thread.botLogin,
            displayName: thread.displayName,
            avatarUrl: thread.avatarUrl,
            supportedCommands: thread.supportedCommands,
            createdAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
        batch.insert(db.botThreads, thread.toCompanion(),
            mode: InsertMode.insertOrReplace);
      }
    });
  }

  // ── Messages ───────────────────────────────────────────────────────
  Stream<List<BotMessageInfo>> watchMessages(String threadId) {
    final query = db.select(db.botMessages)
      ..where((m) => m.threadId.equals(threadId))
      ..orderBy([
        (m) => OrderingTerm.asc(m.createdAt),
        (m) => OrderingTerm.asc(m.id),
      ]);
    return query.watch().map(
          (rows) => rows.map(BotMessageInfo.fromDrift).toList(),
        );
  }

  /// Cursor-paginated full sync for one thread. Returns rows upserted.
  Future<int> syncMessages(String threadId, {int limit = 100}) async {
    var total = 0;
    String? cursor;
    while (true) {
      final response = await _client.get<Map<String, dynamic>>(
        '/bots/threads/$threadId/messages',
        queryParameters: {
          'limit': limit,
          if (cursor != null) 'cursor': cursor,
        },
      );
      final raw = response.data?['messages'];
      if (raw is! List || raw.isEmpty) break;
      final messages = raw
          .whereType<Map>()
          .map((m) => BotMessageInfo.fromServerJson(
              m.map((k, v) => MapEntry('$k', v))))
          .where((m) => m.id.isNotEmpty)
          .toList();
      if (messages.isNotEmpty) {
        await db.batch((batch) {
          for (final m in messages) {
            batch.insert(db.botMessages, m.toCompanion(),
                mode: InsertMode.insertOrReplace);
          }
        });
        total += messages.length;
      }
      final next = response.data?['next_cursor'] as String?;
      if (next == null || next.isEmpty) break;
      cursor = next;
    }
    return total;
  }

  Future<void> markRead(String threadId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await (db.update(db.botThreads)..where((t) => t.id.equals(threadId))).write(
      BotThreadsCompanion(
        unreadCount: const Value(0),
        lastReadAt: Value(now),
      ),
    );
    try {
      await _client.post<dynamic>('/bots/threads/$threadId/read');
    } on Object catch (_) {
      // Local read state already applied; server resets on next sync.
    }
  }

  /// Ingest one UserHub frame: {type:'bot_message', thread_id, message}.
  /// Returns true when a bot_message was stored.
  Future<bool> ingestSocketFrame(Map<String, dynamic> frame) async {
    if (frame['type'] != 'bot_message') return false;
    final rawMessage = frame['message'];
    if (rawMessage is! Map) return false;
    final message = BotMessageInfo.fromServerJson(
      rawMessage.map((k, v) => MapEntry('$k', v)),
    );
    if (message.id.isEmpty || message.threadId.isEmpty) return false;
    final now = DateTime.now().millisecondsSinceEpoch;

    await db.batch((batch) {
      batch.insert(
        db.bots,
        botCompanionFrom(login: message.botLogin, createdAt: now),
        mode: InsertMode.insertOrIgnore,
      );
      batch.insert(db.botMessages, message.toCompanion(),
          mode: InsertMode.insertOrReplace);
    });

    // Bump (or create) the thread row and refresh its unread count.
    final existing = await (db.select(db.botThreads)
          ..where((t) => t.id.equals(message.threadId)))
        .getSingleOrNull();
    final repoId = _repoIdFromFrame(frame, message);
    if (existing == null) {
      await db.into(db.botThreads).insert(
            BotThreadInfo(
              id: message.threadId,
              username: username,
              repoId: repoId,
              repoFullName: message.repoFullName,
              botLogin: message.botLogin,
              unreadCount: 1,
              lastMessageAt: message.createdAt,
              createdAt: message.createdAt,
            ).toCompanion(),
            mode: InsertMode.insertOrIgnore,
          );
    } else {
      await (db.update(db.botThreads)..where((t) => t.id.equals(existing.id)))
          .write(
        BotThreadsCompanion(
          unreadCount: Value(existing.unreadCount + 1),
          lastMessageAt: Value(message.createdAt),
          repoFullName: Value(
              message.repoFullName.isNotEmpty ? message.repoFullName : existing.repoFullName),
        ),
      );
    }
    return true;
  }

  int _repoIdFromFrame(Map<String, dynamic> frame, BotMessageInfo message) {
    final direct = frame['message'] is Map
        ? (frame['message'] as Map)['repo_id']
        : null;
    final parsed = int.tryParse('${direct ?? ''}');
    if (parsed != null && parsed > 0) return parsed;
    return 0;
  }

  // ── Repo links (Settings) ──────────────────────────────────────────
  Future<List<BotRepoLink>> fetchLinkedRepos() async {
    final response = await _client.get<Map<String, dynamic>>('/bots/repos');
    final raw = response.data?['repos'] ??
        response.data?['items'] ??
        response.data?['data'];
    if (raw is! List) return const <BotRepoLink>[];
    return raw
        .whereType<Map>()
        .map((m) => BotRepoLink.fromJson(m.map((k, v) => MapEntry('$k', v))))
        .toList();
  }

  Future<BotRepoLink> linkRepo({
    required int repoId,
    required String repoFullName,
    int? installationId,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/bots/repos/link',
      data: {
        'repo_id': repoId,
        'repo_full_name': repoFullName,
        if (installationId != null) 'installation_id': installationId,
      },
    );
    final link = response.data?['link'];
    if (link is Map) {
      return BotRepoLink.fromJson(link.map((k, v) => MapEntry('$k', v)));
    }
    return BotRepoLink(id: '', repoId: repoId, repoFullName: repoFullName);
  }

  Future<void> unlinkRepo(String linkIdOrRepoId) async {
    await _client.delete<dynamic>(
        '/bots/repos/${Uri.encodeComponent(linkIdOrRepoId)}');
  }

  /// Repos the signed-in user can link. Primary source is GET /bots/repos'
  /// `linkable` list (the Worker's /user/repos fallback — used when the
  /// login OAuth token yields no GitHub App installations); GET
  /// /github/repos is merged in as a fallback and deduped by repo id.
  Future<List<LinkableRepo>> fetchLinkableRepos() async {
    final byId = <int, LinkableRepo>{};
    void addFrom(List<dynamic> raw, {required bool botsShape}) {
      for (final item in raw.whereType<Map>()) {
        final json = item.map((k, v) => MapEntry('$k', v));
        final repo = LinkableRepo.fromJson(json);
        if (repo.repoId <= 0 || !repo.repoFullName.contains('/')) continue;
        byId.putIfAbsent(repo.repoId, () => repo);
      }
    }

    Object? firstError;
    try {
      final botsResponse = await _client.get<Map<String, dynamic>>('/bots/repos');
      // Already-linked rows first so their `linked: true` flags win dedupe.
      final linked = botsResponse.data?['repos'];
      if (linked is List) addFrom(linked, botsShape: true);
      final linkable = botsResponse.data?['linkable'];
      if (linkable is List) addFrom(linkable, botsShape: true);
    } on Object catch (e) {
      firstError = e;
    }
    if (byId.isEmpty) {
      try {
        final response = await _client.get<Map<String, dynamic>>(
          '/github/repos',
          queryParameters: {'username': username},
        );
        final raw = response.data?['repos'];
        if (raw is List) addFrom(raw, botsShape: false);
      } on Object catch (_) {
        // Both sources failing surfaces below as a real error.
      }
    }
    if (byId.isEmpty && firstError != null) {
      // Never report a failed /bots/repos call as "no repositories":
      // the dialog shows the actual error with a retry.
      throw firstError;
    }
    final all = byId.values.toList();
    // Own repositories first, then organizations/collaborations.
    all.sort((a, b) {
      final aOwn = a.isOwnedBy(username) ? 0 : 1;
      final bOwn = b.isOwnedBy(username) ? 0 : 1;
      if (aOwn != bOwn) return aOwn - bOwn;
      return a.repoFullName.toLowerCase().compareTo(b.repoFullName.toLowerCase());
    });
    return all;
  }

  /// Backfills recent bot activity for every active linked repo on the
  /// Worker (POST /bots/sync), then refreshes the local thread cache.
  Future<void> syncBots() async {
    await _client.post<Map<String, dynamic>>('/bots/sync');
    await syncThreads();
  }

  /// GitHub App authorize URL (Settings -> GitHub Bots). Null when the
  /// Worker has no GitHub App OAuth configured (503).
  Future<String?> fetchGitHubAppAuthUrl() async {
    final response = await _client.get<Map<String, dynamic>>('/bots/auth/url');
    final url = (response.data?['url'] ?? response.data?['authUrl']) as String?;
    return (url == null || url.isEmpty) ? null : url;
  }

  /// Best-effort server-side token revocation on sign-out. Short timeout:
  /// offline sign-out must never hang. Local wipe always proceeds after.
  Future<void> revokeTokensOnSignOut() async {
    try {
      await _client.raw.post<dynamic>(
        '/bots/tokens/revoke',
        options: Options(
          sendTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 3),
        ),
      );
    } on Object catch (_) {
      // Best effort only — local wipe is authoritative for this device.
    }
  }

  // ── Sign-out cleanup ───────────────────────────────────────────────
  Future<void> wipeAll() async {
    await db.delete(db.botMessages).go();
    await db.delete(db.botThreads).go();
    await db.delete(db.bots).go();
  }

  static String encodeLocalJson(Object value) => jsonEncode(value);
}
