// Edit/reply at the repository layer: wire markers, local edit, and
// applying a peer's edit packet to the original bubble on inbox drain.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/engines/transport/chat_repository.dart';
import 'package:gitchat/engines/transport/transport_engine.dart';
import 'package:gitchat/features/auth/models/user.dart';

class _CaptureTransport implements TransportEngine {
  final sentContents = <String>[];
  List<OfflineMessage> inbox = const [];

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
    sentContents.add(content);
    return SendReceipt(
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
  Future<int> acknowledgeMessages(List<String> messageIds) async =>
      messageIds.length;
}

ChatRepository _repo(AppDatabase db, _CaptureTransport transport) =>
    ChatRepository(
      db: db,
      transport: transport,
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1, username: 'alice'),
    );

void main() {
  test('send with reply wraps wire marker and stores reply fields', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final transport = _CaptureTransport();
    final repo = _repo(db, transport);

    await repo.send(
      recipientUsername: 'bob',
      content: 'my reply',
      clientMessageId: 'c-2',
      replyToClientId: 'c-1',
      replyToSender: 'bob',
      replyToSnippet: 'original question',
    );

    expect(transport.sentContents.single,
        startsWith('\u0001gcid=c-2|reply=c-1|rsender=bob|rprev=original%20question\u0001my reply'));
    final row = (await db.select(db.messages).get()).single;
    expect(row.replyToClientId, 'c-1');
    expect(row.replyToSender, 'bob');
    expect(row.replyToSnippet, 'original question');
    expect(row.content, 'my reply'); // stored/displayed without marker
    await repo.dispose();
    await db.close();
  });

  test('editMessage updates locally and emits an edit packet', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final transport = _CaptureTransport();
    final repo = _repo(db, transport);

    await repo.send(
      recipientUsername: 'bob',
      content: 'hello',
      clientMessageId: 'c-1',
    );
    transport.sentContents.clear();

    final ok = await repo.editMessage('c-1', 'hello edited');
    expect(ok, isTrue);
    final row = (await db.select(db.messages).get()).single;
    expect(row.content, 'hello edited');
    expect(row.editedAt != null, isTrue);
    expect(transport.sentContents.single,
        '\u0001edit=c-1\u0001hello edited');
    await repo.dispose();
    await db.close();
  });

  test('incoming edit packet updates the original bubble in place', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final transport = _CaptureTransport();
    final repo = _repo(db, transport);

    transport.inbox = [
      OfflineMessage(
        id: 'srv-1',
        senderUsername: 'bob',
        groupId: null,
        encryptedPayload:
            '\u0001gcid=bob-c-1|reply=|rsender=|rprev=\u0001hi alice',
        nonce: 'n',
        createdAt: 1000,
      ),
    ];
    await repo.syncInbox();
    var rows = await db.select(db.messages).get();
    expect(rows.length, 1);
    expect(rows.single.content, 'hi alice');
    expect(rows.single.senderClientId, 'bob-c-1');

    transport.inbox = [
      OfflineMessage(
        id: 'srv-2',
        senderUsername: 'bob',
        groupId: null,
        encryptedPayload: '\u0001edit=bob-c-1\u0001hi alice (edited)',
        nonce: 'n',
        createdAt: 2000,
      ),
    ];
    await repo.syncInbox();
    rows = await db.select(db.messages).get();
    expect(rows.length, 1); // no duplicate bubble
    expect(rows.single.content, 'hi alice (edited)');
    expect(rows.single.editedAt != null, isTrue);
    await repo.dispose();
    await db.close();
  });
}
