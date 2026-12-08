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

  Future<void> send({
    required String recipientUsername,
    required String content,
    String? groupId,
    String? clientMessageId,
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
          ),
        );
    await flushOutgoing();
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
        content: row.content,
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
              content: plaintext,
              clientMessageId: Value('srv-${message.id}'),
              peerUsername: Value(message.groupId ?? message.senderUsername),
              groupId: Value(message.groupId),
              deliveryStatus: const Value('delivered'),
              serverMessageId: Value(message.id),
              createdAt: message.createdAt > 0 ? message.createdAt : now,
            ),
          );
      acked.add(message.id);
    }
    if (acked.isNotEmpty) {
      await _transport.acknowledgeMessages(acked);
    }
    return acked.length;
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
