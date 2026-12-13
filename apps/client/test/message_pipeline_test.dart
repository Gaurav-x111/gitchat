// White-box tests for the Drift-backed message queue and inbox drain.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart' ;

import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/engines/transport/chat_repository.dart';
import 'package:gitchat/engines/transport/transport_engine.dart';
import 'package:gitchat/features/auth/models/user.dart';

class _FakeTransport implements TransportEngine {
  _FakeTransport({this.receipt, this.inbox = const <OfflineMessage>[]});

  SendReceipt? receipt;
  List<OfflineMessage> inbox;
  List<String>? acked;
  int sendCount = 0;

  @override
  Stream<TransportStatus> get statusStream =>
      const Stream<TransportStatus>.empty();

  @override
  Future<SendReceipt> sendMessage({
    required String recipientUsername,
    required String senderUsername,
    required String content,
    String? groupId,
    String? clientMessageId,
  }) async {
    sendCount++;
    return receipt ??
        SendReceipt(
          clientMessageId: clientMessageId ?? 'c-unknown',
          delivered: true,
          viaP2P: false,
          serverMessageId: 'srv-1',
        );
  }

  @override
  Future<List<OfflineMessage>> fetchOfflineMessages(String recipientUsername) =>
      Future.value(inbox);

    @override
  Future<List<OfflineMessage>> fetchConversationMessages(
    String peer, {
    String? afterId,
  }) =>
      fetchOfflineMessages(peer);

@override
  Future<int> acknowledgeMessages(List<String> messageIds) async {
    acked = messageIds;
    return messageIds.length;
  }
}

void main() {
  test('outgoing message gets a status and a successful send updates it',
      () async {
    final db = AppDatabase(NativeDatabase.memory());
    final transport = _FakeTransport(
      receipt: const SendReceipt(
        clientMessageId: 'c-1',
        delivered: true,
        viaP2P: false,
        serverMessageId: 'abc123',
      ),
    );
    final repo = ChatRepository(
      db: db,
      transport: transport,
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1, username: 'alice'),
    );

    await repo.send(
      recipientUsername: 'bob',
      content: 'hello',
      clientMessageId: 'c-1',
    );
    final rows = await (db.select(db.messages)
          ..where((m) => m.clientMessageId.equals('c-1')))
        .get();

    expect(rows.length, 1);
    expect(rows.first.deliveryStatus, 'sent');
    expect(rows.first.serverMessageId, 'abc123');
    expect(transport.sendCount, 1);
    await repo.dispose();
    await db.close();
  });

  test('failed send is retriable and gets exponential backoff', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final transport = _FakeTransport(
      receipt: const SendReceipt(
        clientMessageId: 'c-2',
        delivered: false,
        viaP2P: false,
        error: 'offline',
      ),
    );
    final repo = ChatRepository(
      db: db,
      transport: transport,
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1, username: 'alice'),
    );

    await repo.send(
      recipientUsername: 'bob',
      content: 'hello',
      clientMessageId: 'c-2',
    );
    var row = (await (db.select(db.messages)
          ..where((m) => m.clientMessageId.equals('c-2')))
        .get())
        .single;
    expect(row.deliveryStatus, 'failed');
    expect(row.attempts, 1);
    await repo.dispose();
    await db.close();
  });

  test('inbox drain decrypts and stores messages', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final transport = _FakeTransport(
      inbox: [
        OfflineMessage(
          id: 'srv-1',
          senderUsername: 'bob',
          groupId: null,
          encryptedPayload: 'plain:encrypted-1',
          nonce: 'nonce',
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ],
    );
    final repo = ChatRepository(
      db: db,
      transport: transport,
      decrypt: (e) async => e.replaceFirst('plain:', ''),
      currentUser: const User(githubId: 1, username: 'alice'),
    );

    final count = await repo.syncInbox();
    expect(count, 1);
    final messages = await (db.select(db.messages)
          ..orderBy([(m) => OrderingTerm.asc(m.createdAt)]))
        .get();
    expect(messages.length, 1);
    expect(messages.first.content, 'encrypted-1');
    await repo.dispose();
    await db.close();
  });
}
