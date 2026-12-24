// apps/client/lib/engines/transport/chat_repository.dart
import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:drift/drift.dart';

import '../../data/database/app_database.dart';
import '../../features/auth/models/user.dart';
import 'transport_engine.dart';

/// Drift-backed message store with a retrying outgoing queue and an inbox
/// drain. All writes use client-generated ids so optimistic and received
/// copies are deduplicated at the database boundary.
class ChatRepository extends DatabaseAccessor<AppDatabase> {
  ChatRepository({
    required AppDatabase db,
    required TransportEngine transport,
    required Future<String> Function(String envelope) decrypt,
    required this.currentUser,
  })  : _transport = transport,
        _decrypt = decrypt,
        super(db) {
    _statusSubscription = transport.statusStream.listen((status) {
      connectivity = ConnectivityState(
        isOnline: status.isOnline,
        error: status.error,
        peerId: status.peerId,
      );
      _connectivityController.add(connectivity);
    });
  }

  final TransportEngine _transport;
  final Future<String> Function(String envelope) _decrypt;
  final User currentUser;

  ConnectivityState connectivity = const ConnectivityState();
  late final StreamSubscription<TransportStatus> _statusSubscription;
  final StreamController<ConnectivityState> _connectivityController =
      StreamController<ConnectivityState>.broadcast();

  Stream<ConnectivityState> get connectivityStream =>
      _connectivityController.stream;

  Stream<List<DbMessage>> watchConversation(String peer) {
    // Case-insensitive peer match: rows are stored under the server's
    // canonical username casing, while routes may carry any case alias
    // (e.g. 'andsnap' vs 'Andsnap') — an exact match hid received mail.
    final query = select(db.messages)
      ..where((m) => m.peerUsername.lower().equals(peer.toLowerCase()))
      ..orderBy(<OrderingTerm Function(Messages)>[
        (m) => OrderingTerm.asc(m.createdAt),
      ]);
    return query.watch();
  }

  Future<void> dispose() async {
    await _statusSubscription.cancel();
    await _connectivityController.close();
  }

  // Wire markers (control-char prefixed, stripped on receive): outgoing
  // messages carry the sender's client id + optional reply target so the
  // peer can match later edit packets to the original bubble.
  //   \u0001gcid=<id>|reply=<targetId>|rsender=<enc>|rprev=<enc>\u0001<content>
  //   \u0001edit=<targetId>\u0001<newContent>
  static String wrapOutgoing(DbMessage row) {
    if (row.content.startsWith('\u0001')) return row.content;
    final parts = <String>['gcid=${row.clientMessageId}'];
    if (row.replyToClientId != null && row.replyToClientId!.isNotEmpty) {
      parts.add('reply=${row.replyToClientId}');
      parts.add('rsender=${Uri.encodeComponent(row.replyToSender ?? '')}');
      parts.add('rprev=${Uri.encodeComponent(row.replyToSnippet ?? '')}');
    }
    return '\u0001${parts.join('|')}\u0001${row.content}';
  }

  static ({String content, String? senderClientId, String? replyToId, String? replyToSender, String? replyToSnippet}) unwrapIncoming(String plaintext) {
    if (!plaintext.startsWith('\u0001gcid=')) {
      return (content: plaintext, senderClientId: null, replyToId: null, replyToSender: null, replyToSnippet: null);
    }
    final end = plaintext.indexOf('\u0001', 1);
    if (end < 0) {
      return (content: plaintext, senderClientId: null, replyToId: null, replyToSender: null, replyToSnippet: null);
    }
    final meta = plaintext.substring(1, end);
    String? senderId;
    String? replyId;
    String? replySender;
    String? replyPrev;
    for (final part in meta.split('|')) {
      final eq = part.indexOf('=');
      if (eq < 0) continue;
      final key = part.substring(0, eq);
      final value = part.substring(eq + 1);
      switch (key) {
        case 'gcid':
          senderId = value;
        case 'reply':
          replyId = value.isEmpty ? null : value;
        case 'rsender':
          replySender = _tryDecode(value);
        case 'rprev':
          replyPrev = _tryDecode(value);
      }
    }
    return (
      content: plaintext.substring(end + 1),
      senderClientId: senderId,
      replyToId: replyId,
      replyToSender: replySender,
      replyToSnippet: replyPrev,
    );
  }

  static String? _tryDecode(String value) {
    try {
      return Uri.decodeComponent(value);
    } on Object {
      return value;
    }
  }

  static String? editPacketTarget(String plaintext) {
    if (!plaintext.startsWith('\u0001edit=')) return null;
    final end = plaintext.indexOf('\u0001', 1);
    if (end < 0) return null;
    return plaintext.substring('\u0001edit='.length, end);
  }

  Future<void> send({
    required String recipientUsername,
    required String content,
    String? groupId,
    String? clientMessageId,
    String? replyToClientId,
    String? replyToSender,
    String? replyToSnippet,
  }) async {
    final id = clientMessageId ??
        'c-${DateTime.now().microsecondsSinceEpoch}-$recipientUsername';
    final now = DateTime.now().microsecondsSinceEpoch;
    await db.into(db.messages).insertOnConflictUpdate(
          MessagesCompanion.insert(
            chatId: 0,
            role: 'sender',
            content: content,
            clientMessageId: Value(id),
            peerUsername: Value(groupId ?? recipientUsername),
            groupId: Value(groupId),
            deliveryStatus: const Value('sending'),
            createdAt: now,
            replyToClientId: Value(replyToClientId),
            replyToSender: Value(replyToSender),
            replyToSnippet: Value(replyToSnippet),
          ),
        );
    await flushOutgoing();
  }

  /// Edit one of the user's own messages: updates the local bubble
  /// immediately and best-effort sends an edit packet so the peer's copy
  /// updates in place on their next inbox drain.
  Future<bool> editMessage(String clientMessageId, String newContent) async {
    final trimmed = newContent.trim();
    if (trimmed.isEmpty) return false;
    final row = await (db.select(db.messages)
          ..where((m) => m.clientMessageId.equals(clientMessageId)))
        .getSingleOrNull();
    if (row == null || row.role != 'sender') return false;
    final now = DateTime.now().microsecondsSinceEpoch;
    await (db.update(db.messages)
          ..where((m) => m.clientMessageId.equals(clientMessageId)))
        .write(MessagesCompanion(
      content: Value(trimmed),
      editedAt: Value(now),
    ));
    try {
      await _transport.sendMessage(
        recipientUsername: row.peerUsername ?? '',
        senderUsername: currentUser.username,
        content: '\u0001edit=${row.clientMessageId}\u0001$trimmed',
        groupId: row.groupId,
        clientMessageId: '$clientMessageId-edit-$now',
      );
    } on Object catch (_) {
      // Local edit already applied; peer picks it up on a later retry/sync.
    }
    return true;
  }

  /// Retry all pending/failed rows with exponential backoff. Called on send,
  /// on reconnect and on a timer. [force] (startup / socket connect / chat
  /// open) ignores nextAttemptAt so queued rows flush immediately.
  Future<void> flushOutgoing({bool force = false}) async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final pendingQuery = db.select(db.messages)
      ..where((m) =>
          m.deliveryStatus.isIn(<String>['sending', 'failed', 'queued']));
    if (!force) {
      pendingQuery.where(
        (m) => m.nextAttemptAt.isNull() | m.nextAttemptAt.isSmallerThanValue(now),
      );
    }
    final pending = await pendingQuery.get();

    for (final row in pending) {
      final receipt = await _transport.sendMessage(
        recipientUsername: row.peerUsername ?? '',
        senderUsername: currentUser.username,
        content: wrapOutgoing(row),
        groupId: row.groupId,
        clientMessageId: row.clientMessageId,
      );
      final attempts = row.attempts + 1;
      if (receipt.status == 'queued') {
        await (db.update(db.messages)
              ..where((m) => m.clientMessageId.equals(row.clientMessageId)))
            .write(MessagesCompanion(
              deliveryStatus: const Value('queued'),
              attempts: Value(attempts),
              // Short retry: the recipient usually appears within moments
              // of signing in; an hour-long trap was the "Queued until…"
              // bug. Force-flush on connect/open bypasses even this.
              nextAttemptAt: Value(
                DateTime.now()
                    .add(const Duration(seconds: 30))
                    .microsecondsSinceEpoch,
              ),
            ));
      } else if (receipt.delivered) {
        await (db.update(db.messages)
              ..where((m) => m.clientMessageId.equals(row.clientMessageId)))
            .write(MessagesCompanion(
              deliveryStatus: Value(receipt.status),
              serverMessageId: Value(receipt.serverMessageId),
              attempts: Value(attempts),
              nextAttemptAt: const Value(null),
            ));
      } else {
        final backoffSeconds = 1 << (attempts > 6 ? 6 : attempts);
        await (db.update(db.messages)
              ..where((m) => m.clientMessageId.equals(row.clientMessageId)))
            .write(MessagesCompanion(
              deliveryStatus: const Value('failed'),
              attempts: Value(attempts),
              nextAttemptAt: Value(
                DateTime.now()
                    .add(Duration(seconds: backoffSeconds))
                    .microsecondsSinceEpoch,
              ),
            ));
      }
    }
  }

  Future<void> retry(String clientMessageId) async {
    await (db.update(db.messages)
          ..where((m) => m.clientMessageId.equals(clientMessageId)))
        .write(const MessagesCompanion(
      deliveryStatus: Value('sending'),
      nextAttemptAt: Value(null),
    ));
    await flushOutgoing();
  }

  Future<int>? _syncInFlight;

  /// Drain the Worker inbox: decrypt, deduplicate into Drift, then ACK using
  /// the exact server-issued string ids. Concurrent calls share one drain.
  Future<int> syncInbox() {
    final existing = _syncInFlight;
    if (existing != null) return existing;
    final run = () async {
      final messages =
          await _transport.fetchOfflineMessages(currentUser.username);
      return _ingestAll(messages);
    }();
    _syncInFlight = run;
    return run.whenComplete(() {
      if (identical(_syncInFlight, run)) _syncInFlight = null;
    });
  }

  /// Ingest one hub-pushed `message.new` frame immediately (no poll wait).
  Future<bool> ingestHubMessage(Map<String, dynamic> event) async {
    final raw = event['message'];
    final item = raw is Map
        ? raw.cast<String, dynamic>()
        : event;
    final id = '${item['id'] ?? event['message_id'] ?? ''}';
    if (id.isEmpty) return false;
    final message = OfflineMessage(
      id: id,
      senderUsername: '${item['sender_username'] ?? event['from'] ?? ''}',
      groupId: (item['group_id'] as String?)?.nullIfEmpty,
      encryptedPayload: '${item['ciphertext'] ?? item['text'] ?? ''}',
      nonce: '${item['nonce'] ?? ''}',
      createdAt: parseServerCreatedAt(item['created_at']),
      clientMessageId: item['client_message_id'] as String?,
      status: item['status'] as String?,
    );
    if (message.encryptedPayload.isEmpty) return false;
    final acked = await _ingestAll([message]);
    return acked > 0;
  }

  /// Apply a hub `message.status` frame: flip the sender's bubble from
  /// Sent (✓) to Delivered (✓✓) the moment the recipient fetches.
  Future<void> applyServerStatus(Map<String, dynamic> event) async {
    final status = event['status'] as String?;
    if (status == null || status.isEmpty) return;
    final serverId = event['message_id']?.toString();
    final clientId = event['client_message_id']?.toString();
    final query = db.update(db.messages);
    if (serverId != null && serverId.isNotEmpty) {
      query.where((m) => m.serverMessageId.equals(serverId));
    } else if (clientId != null && clientId.isNotEmpty) {
      query.where((m) => m.clientMessageId.equals(clientId));
    } else {
      return;
    }
    await query.write(MessagesCompanion(deliveryStatus: Value(status)));
  }

  /// Server `created_at` may be epoch-ms (current) or an ISO-8601 /
  /// `YYYY-MM-DD HH:MM:SS` string (legacy rows); normalize to epoch-ms.
  static int parseServerCreatedAt(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String && raw.isNotEmpty) {
      final asInt = int.tryParse(raw);
      if (asInt != null) return asInt;
      var iso = raw.trim().replaceFirst(' ', 'T');
      if (!RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(iso)) {
        iso = '${iso}Z';
      }
      final parsed = DateTime.tryParse(iso);
      if (parsed != null) return parsed.toUtc().millisecondsSinceEpoch;
    }
    return 0;
  }

  /// Epoch-milliseconds helper for normalized server timestamps.
  static int createdAtMs(Object? raw) => parseServerCreatedAt(raw);

  /// Normalize a server timestamp (epoch-ms or epoch-us) to epoch-us so it
  /// matches `DateTime.now().microsecondsSinceEpoch` written for sent rows.
  static int toEpochMicros(int raw, int fallbackMicros) {
    if (raw <= 0) return fallbackMicros;
    return raw < 100000000000000 ? raw * 1000 : raw;
  }

  final Map<String, String> _deltaCursors = <String, String>{};

  /// Lightweight incremental delta for an open conversation (2.5s poll):
  /// only rows newer than the last server id seen, deduplicated by id.
  Future<int> pollConversationDelta(String peer) async {
    final cursorKey = peer.toLowerCase();
    var cursor = _deltaCursors[cursorKey];
    if (cursor == null) {
      final latest = await (db.select(db.messages)
            ..where((m) => m.peerUsername.lower().equals(peer.toLowerCase()))
            ..where((m) => m.serverMessageId.isNotNull())
            ..orderBy(<OrderingTerm Function(Messages)>[
              (m) => OrderingTerm.desc(m.createdAt),
            ])
            ..limit(1))
          .getSingleOrNull();
      cursor = latest?.serverMessageId;
    }
    final messages = await _transport.fetchConversationMessages(
      peer,
      afterId: cursor,
    );
    if (messages.isEmpty) return 0;
    final ingested = await _ingestAll(messages);
    _deltaCursors[cursorKey] = messages.last.id;
    return ingested;
  }

  Future<int> _ingestAll(List<OfflineMessage> messages) async {
    final acked = <String>[];
    for (final message in messages) {
      if (await _ingestOne(message)) acked.add(message.id);
    }
    if (acked.isNotEmpty) {
      await _transport.acknowledgeMessages(acked);
    }
    return acked.length;
  }

  /// Returns true when [message] was ingested (or already known) and is
  /// safe to ACK; false keeps the envelope for a later retry.
  Future<bool> _ingestOne(OfflineMessage message) async {
      final already = await (db.select(db.offlineInbox)
            ..where((o) => o.serverId.equals(message.id)))
          .get();
      if (already.isNotEmpty) {
        return true;
      }
      // Own sent message echoed back by a conversation delta: correlate
      // by client id, stamp the server id, and never duplicate the row.
      final cid = message.clientMessageId;
      if (cid != null && cid.isNotEmpty) {
        final mine = await (db.select(db.messages)
              ..where((m) => m.clientMessageId.equals(cid)))
            .getSingleOrNull();
        if (mine != null && mine.role == 'sender') {
          await (db.update(db.messages)
                ..where((m) => m.id.equals(mine.id)))
              .write(MessagesCompanion(
            serverMessageId: Value(message.id),
            deliveryStatus: Value(message.status ?? mine.deliveryStatus),
          ));
          return true;
        }
      }
      String plaintext;
      try {
        plaintext = await _decrypt(message.encryptedPayload);
      } on Object catch (e) {
        // Notification quick-replies arrive as documented plaintext
        // ('plain-reply' nonce, sent from the recipient's background
        // isolate rate-limit-free reply action). Everything else that
        // fails decryption stays unacked for a later retry.
        if (message.nonce == 'plain-reply') {
          plaintext = message.encryptedPayload;
        } else {
          debugPrint(
            '[ChatRepository] decrypt failed for msg ${message.id} '
            'from ${message.senderUsername}: $e',
          );
          return false;
        }
      }
      // Edit packets update the original bubble in place (no new bubble).
      final editTarget = editPacketTarget(plaintext);
      if (editTarget != null) {
        final end = plaintext.indexOf('\u0001', 1);
        final newContent = end >= 0 ? plaintext.substring(end + 1) : '';
        if (newContent.isNotEmpty) {
          final matches = await (db.select(db.messages)
                ..where((m) =>
                    m.senderClientId.equals(editTarget) |
                    m.clientMessageId.equals(editTarget))
                ..limit(1))
              .get();
          if (matches.isNotEmpty) {
            await (db.update(db.messages)
                  ..where((m) => m.id.equals(matches.first.id)))
                .write(MessagesCompanion(
              content: Value(newContent),
              editedAt: Value(DateTime.now().microsecondsSinceEpoch),
            ));
          }
        }
        return true;
      }
      final incoming = unwrapIncoming(plaintext);
      final now = DateTime.now().microsecondsSinceEpoch;
      await db.into(db.offlineInbox).insertOnConflictUpdate(
            OfflineInboxCompanion.insert(
              serverId: Value(message.id),
              recipientUsername: currentUser.username,
              senderUsername: message.senderUsername,
              groupId: Value(message.groupId),
              encryptedPayload: message.encryptedPayload,
              nonce: Value(message.nonce),
              createdAt: now,
            ),
          );
      await db.into(db.messages).insertOnConflictUpdate(
            MessagesCompanion.insert(
              chatId: 0,
              role: 'receiver',
              content: incoming.content,
              clientMessageId: Value('srv-${message.id}'),
              peerUsername: Value(message.groupId ?? message.senderUsername),
              groupId: Value(message.groupId),
              deliveryStatus: const Value('delivered'),
              serverMessageId: Value(message.id),
              createdAt: toEpochMicros(message.createdAt, now),
              senderClientId: Value(incoming.senderClientId),
              replyToClientId: Value(incoming.replyToId),
              replyToSender: Value(incoming.replyToSender),
              replyToSnippet: Value(incoming.replyToSnippet),
            ),
          );
      return true;
  }

  /// Direct conversations for the Messages inbox, most recently active
  /// first (`last_message_at DESC`). Any sent or received DM creates a
  /// row here, so the inbox never shows an empty placeholder once the
  /// user has chatted with anyone.
  Stream<List<LocalConversation>> watchConversations() {
    final query = select(db.messages)
      ..where((m) => m.groupId.isNull())
      ..orderBy(<OrderingTerm Function(Messages)>[
        (m) => OrderingTerm.desc(m.createdAt),
      ]);
    return query.watch().map((rows) => summarizeConversations(rows));
  }

  /// Group [rows] (any order) into per-peer summaries sorted by recency.
  /// Pure and static so ordering/preview logic is unit-testable.
  static List<LocalConversation> summarizeConversations(List<DbMessage> rows) {
    final byPeer = <String, List<DbMessage>>{};
    for (final row in rows) {
      final peer = row.peerUsername ?? '';
      if (peer.isEmpty) continue;
      byPeer.putIfAbsent(peer.toLowerCase(), () => <DbMessage>[]).add(row);
    }
    final result = <LocalConversation>[];
    for (final entry in byPeer.entries) {
      final msgs = List<DbMessage>.of(entry.value)
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      var unread = 0;
      for (var i = msgs.length - 1; i >= 0; i--) {
        if (msgs[i].role == 'receiver') {
          unread++;
        } else {
          break;
        }
      }
      final recent = msgs.length <= 3 ? msgs : msgs.sublist(msgs.length - 3);
      result.add(LocalConversation(
        peerUsername: msgs.last.peerUsername ?? entry.key,
        lastMessageAtMicros: msgs.last.createdAt,
        lastMessage: previewLineOf(msgs.last.content),
        previewLines: recent.map((m) => previewLineOf(m.content)).toList(),
        unreadCount: unread,
      ));
    }
    return sortConversationsByRecency(result);
  }

  /// One-line, marker-free preview text for a stored message body.
  static String previewLineOf(String content) {
    final text = unwrapIncoming(content).content;
    final mediaAt = text.indexOf('\ndata:image');
    final head = mediaAt >= 0 ? text.substring(0, mediaAt) : text;
    final oneLine = head.replaceAll('\n', ' ').trim();
    return oneLine.isEmpty ? 'Attachment' : oneLine;
  }

  /// Recency ordering: newest activity first, deterministic tie-break.
  static List<LocalConversation> sortConversationsByRecency(
    List<LocalConversation> items,
  ) {
    final sorted = List<LocalConversation>.of(items)
      ..sort((a, b) {
        final byTime = b.lastMessageAtMicros.compareTo(a.lastMessageAtMicros);
        if (byTime != 0) return byTime;
        return a.peerUsername.toLowerCase().compareTo(b.peerUsername.toLowerCase());
      });
    return sorted;
  }

  /// Disappearing-messages enforcement: delete this conversation's rows
  /// older than [cutoffMicros] (microseconds since epoch).
  Future<void> expireMessages(String peer, int cutoffMicros) async {
    await (db.delete(db.messages)
          ..where((m) => m.peerUsername.lower().equals(peer.toLowerCase()))
          ..where((m) => m.createdAt.isSmallerThanValue(cutoffMicros)))
        .go();
  }

  /// Wipe user-scoped rows on logout / account switch.
  Future<void> wipeCurrentAccount() async {
    await db.delete(db.messages).go();
    await db.delete(db.offlineInbox).go();
  }
}

extension _NullableStringX on String? {
  String? get nullIfEmpty => (this == null || this!.isEmpty) ? null : this;
}

/// One direct conversation in the Messages inbox (local projection).
class LocalConversation {
  const LocalConversation({
    required this.peerUsername,
    required this.lastMessageAtMicros,
    required this.lastMessage,
    required this.previewLines,
    required this.unreadCount,
  });

  final String peerUsername;
  final int lastMessageAtMicros;
  final String lastMessage;

  /// Up to the 3 most recent messages, oldest-to-newest, one per line.
  final List<String> previewLines;
  final int unreadCount;
}

class ConnectivityState {
  const ConnectivityState({
    this.isOnline = false,
    this.peerId,
    this.error,
  });
  final bool isOnline;
  final String? peerId;
  final String? error;
}
