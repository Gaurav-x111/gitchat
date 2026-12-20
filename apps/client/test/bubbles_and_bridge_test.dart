// WhatsApp-style bubbles, link previews, header sanitization, and the
// idempotent flutter_rust_bridge init guard (cold-start send safety).
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/core/security/app_logger.dart';
import 'package:gitchat/core/widgets/local_media_image.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/engines/transport/chat_repository.dart';
import 'package:gitchat/engines/transport/hybrid_transport_engine.dart';
import 'package:gitchat/engines/transport/transport_engine.dart';
import 'package:gitchat/features/auth/models/user.dart';
import 'package:gitchat/features/chat/widgets/chat_pane.dart';
import 'package:gitchat/features/chat/widgets/link_preview_card.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/pq_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/src/rust/core_service.dart';

import 'bot_test_fakes.dart';

const _tinyPng =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

class _CaptureTransport implements TransportEngine {
  final sentContents = <String>[];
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
      clientMessageId: clientMessageId ?? 'c-x',
      delivered: true,
      viaP2P: false,
      serverMessageId: 'srv-1',
    );
  }

  @override
  Future<List<OfflineMessage>> fetchOfflineMessages(String r) =>
      Future.value(const []);
  @override
  Future<List<OfflineMessage>> fetchConversationMessages(String peer,
          {String? afterId}) =>
      fetchOfflineMessages(peer);
  @override
  Future<int> acknowledgeMessages(List<String> ids) async => ids.length;
}

class _StubCore implements CoreService {
  int encryptCalls = 0;
  @override
  Future<String> encryptOfflinePayloadAsync(
      String pub, String? pq, String plaintext) async {
    encryptCalls++;
    return 'envelope-for:$plaintext';
  }

  @override
  Future<String> decryptOfflinePayloadAsync(String dir, String envelope) async =>
      envelope;
  @override
  Future<IdentityInfo> initNode(String dir) async =>
      const IdentityInfo(nodeId: 'n1', x25519PublicKeyB64: 'pk');
  @override
  Future<void> shutdownNode() async {}
  @override
  Future<SendOutcome> sendDirectMessage(
          String target, Map<String, dynamic> packet) async =>
      SendOutcome.peerOffline;
  @override
  Future<bool> pingPeer(String target) async => false;
  @override
  Future<BlobShareResult> shareFileBlob(String path) async =>
      throw UnimplementedError();
  @override
  Future<void> downloadFileBlob(
          String ticket, String out, void Function(DownloadProgress) cb) async =>
      throw UnimplementedError();
  @override
  String encryptOfflinePayload(String pub, String plaintext) => plaintext;
  @override
  String decryptOfflinePayload(String dir, String envelope) => envelope;
  @override
  BackupStats createEncryptedBackup(String s, String o, String p) =>
      throw UnimplementedError();
  @override
  int restoreEncryptedBackup(String b, String t, String p) =>
      throw UnimplementedError();
}

Future<ProviderContainer> _pumpChat(
  WidgetTester tester,
  AppDatabase db,
  ChatRepository repo, {
  LinkPreviewData? preview,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'access_token': 'test-jwt',
    'username': 'alice',
    'auth_kind': 'github',
    'github_id': 1001,
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      appDatabaseProvider.overrideWithValue(db),
      chatRepositoryProvider.overrideWith((ref) async => repo),
      peerProvider('bob').overrideWith(
        (ref) async => const User(githubId: 2, username: 'bob'),
      ),
      if (preview != null)
        linkPreviewProvider('https://example.com/page')
            .overrideWith((ref) async => preview),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: const ChatPane(username: 'bob'),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
  return container;
}

Future<void> _teardown(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox.shrink());
  container.dispose();
  await tester.pump(const Duration(milliseconds: 10));
  await tester.pump(const Duration(milliseconds: 10));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _seed(AppDatabase db, List<MessagesCompanion> rows) async {
  for (final row in rows) {
    await db.into(db.messages).insert(row);
  }
}

MessagesCompanion _msg({
  required String id,
  required int createdAt,
  required String content,
  String role = 'receiver',
  String? replyToId,
  String? replyToSender,
  String? replyToSnippet,
  String? deliveryStatus,
}) =>
    MessagesCompanion.insert(
      chatId: 0,
      role: role,
      content: content,
      clientMessageId: Value(id),
      peerUsername: const Value('bob'),
      createdAt: createdAt,
      deliveryStatus: Value(deliveryStatus ?? 'delivered'),
      replyToClientId: Value(replyToId),
      replyToSender: Value(replyToSender),
      replyToSnippet: Value(replyToSnippet),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('rust bridge init guard', () {
    test('concurrent ensure calls share one memoized future', () async {
      final f1 = ensureRustBridgeInitialized();
      final f2 = ensureRustBridgeInitialized();
      expect(identical(f1, f2), isTrue);
      final result = await f1;
      expect(result, isA<bool>());
    });

    test('cold-start text + image sends deliver via inbox without bridge crash',
        () async {
      final core = _StubCore();
      final requests = <String>[];
      final dio = fakeDioClient((options) {
        requests.add(options.path);
        return {
          'ok': true,
          'message': {'id': 'srv-1', 'status': 'sent'},
        };
      });
      final engine = HybridTransportEngine(
        client: dio,
        core: core,
        appDataDir: () async => '.',
        fetchPeer: (username) async => const User(
          githubId: 2,
          username: 'bob',
          publicKey: 'pk-bob',
          mlkem768PublicKeyB64: 'pq-bob',
        ),
      );
      final text = await engine.sendMessage(
        recipientUsername: 'bob',
        senderUsername: 'alice',
        content: 'hello cold start',
        clientMessageId: 'c-cold-1',
      );
      expect(text.delivered, isTrue);
      expect(text.error, isNull);
      final image = await engine.sendMessage(
        recipientUsername: 'bob',
        senderUsername: 'alice',
        content: 'photo\n$_tinyPng',
        clientMessageId: 'c-cold-2',
      );
      expect(image.delivered, isTrue);
      expect(core.encryptCalls, 2);
      expect(requests.where((p) => p.endsWith('/messages')).length, 2);
    });
  });

  group('header subtitle sanitization', () {
    test('never renders raw bridge/exception text', () {
      final s = headerStatusText(
        online: false,
        error: 'Bad state: flutter_rust_bridge... not initialized',
      );
      expect(s, 'Offline · encrypted inbox');
      expect(s, isNot(contains('Bad state')));
      expect(s, isNot(contains('flutter_rust_bridge')));
      expect(headerStatusText(online: true, error: 'x'), 'Online');
    });
  });

  testWidgets(
      'captionless image bubble is tight (<=4dp frame) with overlaid time',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    final repo = ChatRepository(
      db: db,
      transport: _CaptureTransport(),
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1001, username: 'alice'),
    );
    await _seed(db, [
      _msg(id: 'img-1', createdAt: 1700000000000000, content: _tinyPng),
    ]);
    final container = await _pumpChat(tester, db, repo);
    await tester.pump(const Duration(milliseconds: 300));

    // Tight 3dp frame around the image.
    final containers = tester.widgetList<Container>(
      find.ancestor(
        of: find.byType(LocalMediaImage).first,
        matching: find.byType(Container),
      ),
    );
    expect(
      containers.any((w) => w.padding == const EdgeInsets.all(3)),
      isTrue,
      reason: 'image bubble must use a <=4dp frame, no slate padding',
    );
    // Overlaid timestamp on the image (captionless).
    expect(find.textContaining(RegExp(r'\d{1,2}:\d{2} [ap]m')), findsWidgets);
    expect(tester.takeException(), isNull);
    await _teardown(tester, container);
  });

  testWidgets('quoted reply card: accent bar, bold sender, snippet, thumbnail',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    final repo = ChatRepository(
      db: db,
      transport: _CaptureTransport(),
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1001, username: 'alice'),
    );
    await _seed(db, [
      _msg(id: 'orig-1', createdAt: 1700000000000000, content: _tinyPng),
      _msg(
        id: 'reply-1',
        createdAt: 1700000060000000,
        content: 'nice photo',
        role: 'sender',
        deliveryStatus: 'delivered',
        replyToId: 'orig-1',
        replyToSender: 'bob',
        replyToSnippet: 'Photo',
      ),
    ]);
    final container = await _pumpChat(tester, db, repo);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('bob'), findsWidgets);
    expect(find.textContaining('nice photo'), findsOneWidget);
    // Original image + quote thumbnail (>=2 media images).
    expect(find.byType(LocalMediaImage), findsAtLeastNWidgets(2));
    // Phone with scale 1.5: zero overflow.
    expect(tester.takeException(), isNull);
    await _teardown(tester, container);
  });

  testWidgets('link preview card renders domain/title/description, no overflow',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    final repo = ChatRepository(
      db: db,
      transport: _CaptureTransport(),
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1001, username: 'alice'),
    );
    await _seed(db, [
      _msg(
        id: 'link-1',
        createdAt: 1700000000000000,
        content: 'check this https://example.com/page out',
      ),
    ]);
    final container = await _pumpChat(
      tester,
      db,
      repo,
      preview: const LinkPreviewData(
        url: 'https://example.com/page',
        domain: 'example.com',
        title: 'Example Domain Title',
        description: 'An example description for previews.',
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(find.byType(LinkPreviewCard), findsOneWidget);
    expect(find.text('Example Domain Title'), findsOneWidget);
    expect(
        find.text('An example description for previews.'), findsOneWidget);
    expect(find.text('example.com'), findsWidgets);
    expect(tester.takeException(), isNull);
    await _teardown(tester, container);
  });

  testWidgets('short text bubble keeps time inline without dead gap',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    final repo = ChatRepository(
      db: db,
      transport: _CaptureTransport(),
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1001, username: 'alice'),
    );
    await _seed(db, [
      _msg(
        id: 'own-1',
        createdAt: 1700000000000000,
        content: 'hello',
        role: 'sender',
        deliveryStatus: 'delivered',
      ),
    ]);
    final container = await _pumpChat(tester, db, repo);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('hello'), findsOneWidget);
    // Bubble height stays compact for a one-word message.
    final helloTop = tester.getTopLeft(find.text('hello')).dy;
    final timeFinder = find.textContaining(RegExp(r'\d{1,2}:\d{2} [ap]m'));
    expect(timeFinder, findsWidgets);
    final timeTop = tester.getTopLeft(timeFinder.first).dy;
    // Inline: timestamp sits on (near) the text line, not a row below.
    expect((timeTop - helloTop).abs(), lessThan(56));
    expect(tester.takeException(), isNull);
    await _teardown(tester, container);
  });
}
