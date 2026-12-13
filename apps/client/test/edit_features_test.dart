// Edit post / edit comment dialogs (Explore detail) and chat
// reply/edit (long-press sheet, reply bar, edited label).
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/engines/transport/chat_repository.dart';
import 'package:gitchat/engines/transport/transport_engine.dart';
import 'package:gitchat/features/auth/models/user.dart';
import 'package:gitchat/features/chat/widgets/chat_pane.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/pq_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/screens/post_detail_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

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
  Future<List<OfflineMessage>> fetchOfflineMessages(String recipientUsername) =>
      Future.value(const []);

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('edit post and edit comment via dialogs', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'access_token': 'test-jwt',
      'username': 'alice',
      'auth_kind': 'github',
      'github_id': 1001,
    });
    final prefs = await SharedPreferences.getInstance();

    var postBody = 'hello post';
    var commentBody = 'my comment @bob hi';
    Map<String, dynamic> postJson() => {
          'id': 'p1',
          'author_username': 'alice',
          'body': postBody,
          'content': postBody,
          'created_at': '2026-12-12T16:00:00.000Z',
          'like_count': 0,
          'comment_count': 1,
          'comments_count': 1,
        };
    Map<String, dynamic> commentJson() => {
          'id': 'c1',
          'post_id': 'p1',
          'author_username': 'alice',
          'body': commentBody,
          'content': commentBody,
          'created_at': '2026-12-12T16:48:26.000Z',
        };

    final dio = fakeDioClient((options) {
      final path = options.path;
      if (options.method == 'PATCH' && path.endsWith('/posts/p1/comments/c1')) {
        commentBody = (options.data as Map)['body'] as String;
        return {'success': true, 'comment': commentJson()};
      }
      if (options.method == 'PATCH' && path.endsWith('/posts/p1')) {
        postBody = (options.data as Map)['body'] as String;
        return {'success': true, 'post': postJson()};
      }
      if (path.contains('/comments')) {
        return {'comments': [commentJson()], 'total': 1};
      }
      if (path.endsWith('/posts/p1')) {
        return {'post': postJson(), 'comments': [commentJson()], 'total': 1};
      }
      return {'posts': [postJson()], 'total': 1};
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          dioClientProvider.overrideWithValue(dio),
        ],
        child: const MaterialApp(
          home: PostDetailPage(postId: 'p1', authorUsername: 'alice'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('hello post'), findsOneWidget);
    expect(find.textContaining('my comment'), findsWidgets);

    // Edit post.
    await tester.tap(find.byTooltip('Edit post'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
        find.widgetWithText(TextField, 'hello post'), 'hello edited');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('hello edited'), findsOneWidget);
    expect(postBody, 'hello edited');

    // Edit own comment.
    await tester.ensureVisible(find.byTooltip('Edit comment'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Edit comment'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
        find.widgetWithText(TextField, 'my comment @bob hi'),
        'comment edited');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.textContaining('comment edited'), findsWidgets);
    expect(commentBody, 'comment edited');
    expect(tester.takeException(), isNull);
  });

  testWidgets('chat reply bar, quote bubble, and edit message', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'access_token': 'test-jwt',
      'username': 'alice',
      'auth_kind': 'github',
      'github_id': 1001,
    });
    final prefs = await SharedPreferences.getInstance();

    final db = AppDatabase(NativeDatabase.memory());
    final transport = _CaptureTransport();
    final repo = ChatRepository(
      db: db,
      transport: transport,
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1001, username: 'alice'),
    );

    await db.into(db.messages).insert(MessagesCompanion.insert(
          chatId: 0,
          role: 'receiver',
          content: 'earlier bob message',
          clientMessageId: const Value('srv-1'),
          peerUsername: const Value('bob'),
          createdAt: 1000,
          senderClientId: const Value('bob-c-1'),
        ));
    await db.into(db.messages).insert(MessagesCompanion.insert(
          chatId: 0,
          role: 'sender',
          content: 'hello bob',
          clientMessageId: const Value('c-1'),
          peerUsername: const Value('bob'),
          createdAt: 2000,
        ));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          chatRepositoryProvider.overrideWith((ref) async => repo),
          peerProvider('bob').overrideWith(
            (ref) async => const User(githubId: 2, username: 'bob'),
          ),
        ],
        child: const MaterialApp(home: ChatPane(username: 'bob')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('hello bob'), findsOneWidget);

    // Long-press own bubble -> Reply.
    await tester.longPress(find.text('hello bob'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('Edit message'), findsOneWidget);
    await tester.tap(find.text('Reply'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Replying to alice'), findsOneWidget);
    expect(find.textContaining('hello bob'), findsWidgets);

    // Send the reply.
    await tester.enterText(find.byType(TextField).last, 'my reply text');
    await tester.tap(find.byTooltip('Send (as alice)'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(transport.sentContents.last, contains('reply=c-1'));
    expect(transport.sentContents.last, contains('my reply text'));
    expect(find.text('my reply text'), findsOneWidget);
    // Quote preview inside the new bubble.
    expect(find.textContaining('hello bob'), findsWidgets);

    // Long-press the reply -> Edit message.
    await tester.longPress(find.text('my reply text'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Edit message'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 500));
    final dialogField = find.byType(TextField).last;
    tester.widget<TextField>(dialogField).controller!.text = 'reply edited';
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    // Bubble text (dialog EditableText may still be animating out).
    expect(find.text('reply edited'), findsWidgets);
    expect(find.text('edited'), findsWidgets);
    expect(tester.takeException(), isNull);
    // Flush pending debounce timers (SuggestionField) before teardown.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 10));
    // NOTE: repo.dispose()/db.close() intentionally not awaited here:
    // ChatRepository.dispose() awaits closing its broadcast connectivity
    // controller, which never completes while the (now unmounted)
    // provider subscription is still winding down in tests. Production
    // calls it unawaited (message_providers.dart). In-memory DBs are
    // reclaimed at process exit.
  });
}
