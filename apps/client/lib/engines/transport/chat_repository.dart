// apps/client/lib/engines/transport/chat_repository.dart
import 'dart:async';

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
    final query = select(db.messages)
      ..where((m) => m.peerUsername.equals(peer))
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
  /// on reconnect and on a timer.
  Future<void> flushOutgoing() async {
    final now = DateTime.now().microsecondsSinceEpoch;
    final pending = await (db.select(db.messages)
          ..where((m) =>
              m.deliveryStatus.isIn(<String>['sending', 'failed', 'queued']))
          ..where((m) => m.nextAttemptAt.isNull() | m.nextAttemptAt.isSmallerThanValue(now)))
        .get();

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
              nextAttemptAt: Value(
                DateTime.now().add(const Duration(hours: 1)).microsecondsSinceEpoch,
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

  /// Drain the Worker inbox: decrypt, deduplicate into Drift, then ACK using
  /// the exact server-issued string ids.
  Future<int> syncInbox() async {
    final messages =
        await _transport.fetchOfflineMessages(currentUser.username);
    final acked = <String>[];
    for (final message in messages) {
      final already = await (db.select(db.offlineInbox)
            ..where((o) => o.serverId.equals(message.id)))
          .get();
      if (already.isNotEmpty) {
        acked.add(message.id);
        continue;
      }
      String plaintext;
      try {
        plaintext = await _decrypt(message.encryptedPayload);
      } on Object {
        // Keep the envelope for a later retry; never ACK undecryptable data.
        continue;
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
        acked.add(message.id);
        continue;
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
              createdAt: message.createdAt > 0 ? message.createdAt : now,
              senderClientId: Value(incoming.senderClientId),
              replyToClientId: Value(incoming.replyToId),
              replyToSender: Value(incoming.replyToSender),
              replyToSnippet: Value(incoming.replyToSnippet),
            ),
          );
      acked.add(message.id);
    }
    if (acked.isNotEmpty) {
      await _transport.acknowledgeMessages(acked);
    }
    return acked.length;
  }

  /// Disappearing-messages enforcement: delete this conversation's rows
  /// older than [cutoffMicros] (microseconds since epoch).
  Future<void> expireMessages(String peer, int cutoffMicros) async {
    await (db.delete(db.messages)
          ..where((m) => m.peerUsername.equals(peer))
          ..where((m) => m.createdAt.isSmallerThanValue(cutoffMicros)))
        .go();
  }

  /// Wipe user-scoped rows on logout / account switch.
  Future<void> wipeCurrentAccount() async {
    await db.delete(db.messages).go();
    await db.delete(db.offlineInbox).go();
  }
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
