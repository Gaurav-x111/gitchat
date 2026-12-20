// Reliability pass verification: peer-scoped encryption banner, dedupe +
// chronological ordering, notification dedup, composer clear-on-send,
// swipe-to-reply, call state machine, Explore cleanup + carousel overflow,
// @mention rendering, chat themes, dynamic empty-chat peer.
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/core/notifications/notification_dedup.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/engines/transport/chat_repository.dart';
import 'package:gitchat/engines/transport/transport_engine.dart';
import 'package:gitchat/features/auth/models/user.dart';
import 'package:gitchat/features/call/call_state_machine.dart';
import 'package:gitchat/features/chat/chat_prefs.dart';
import 'package:gitchat/features/chat/peer_encryption.dart';
import 'package:gitchat/features/chat/swipe_to_reply.dart';
import 'package:gitchat/features/chat/widgets/chat_pane.dart';
import 'package:gitchat/features/di/pq_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/core/widgets/local_media_image.dart';
import 'package:gitchat/features/explore/widgets/post_card.dart';
import 'package:gitchat/features/explore/widgets/post_media_view.dart';

class _FakeTransport implements TransportEngine {
  _FakeTransport({List<OfflineMessage> inbox = const [], this.receipt})
      : _inbox = inbox;
  List<OfflineMessage> _inbox;
  SendReceipt? receipt;
  final List<String> acked = <String>[];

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
  }) async =>
      receipt ??
      SendReceipt(
        clientMessageId: clientMessageId ?? 'c-x',
        delivered: true,
        viaP2P: false,
        serverMessageId: 'srv-x',
      );

  @override
  Future<List<OfflineMessage>> fetchOfflineMessages(String recipientUsername) =>
      Future.value(_inbox);

  @override
  Future<List<OfflineMessage>> fetchConversationMessages(
    String peer, {
    String? afterId,
  }) =>
      fetchOfflineMessages(peer);

  @override
  Future<int> acknowledgeMessages(List<String> messageIds) async {
    acked.addAll(messageIds);
    return messageIds.length;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('peer-scoped encryption banner', () {
    test('queued banner always uses the active peer login', () {
      expect(queuedBannerForPeer('kir0ul'),
          'Queued until @kir0ul signs in');
      expect(queuedBannerForPeer('@Kir0ul'),
          'Queued until @kir0ul signs in');
      expect(queuedBannerForPeer('kir0ul'), isNot(contains('scientiac')));
      expect(canonicalPeerLogin('  @ScientiaC '), 'scientiac');
    });

    testWidgets('empty-chat title uses active peer, never another handle',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            peerProvider('kir0ul').overrideWith(
              (ref) async => const User(githubId: 7, username: 'kir0ul'),
            ),
          ],
          child: const MaterialApp(home: ChatPane(username: 'kir0ul')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('No messages yet with @kir0ul'), findsOneWidget);
      expect(find.textContaining('@scientiac'), findsNothing);
      // Privacy pill on the empty state.
      expect(find.textContaining('always private'), findsOneWidget);
    });
  });

  group('repository dedupe + chronological normalization', () {
    test('duplicate server ids ingest once; ISO/legacy timestamps normalize',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const ts1 = '2026-01-01 10:00:00'; // legacy space, no TZ
      const ts2 = '2026-01-01T10:00:01Z';
      final transport = _FakeTransport(inbox: const [
        OfflineMessage(
          id: 'srv-2',
          senderUsername: 'bob',
          groupId: null,
          encryptedPayload: 'second',
          nonce: 'n',
          createdAt: 1767264001000,
        ),
        OfflineMessage(
          id: 'srv-1',
          senderUsername: 'bob',
          groupId: null,
          encryptedPayload: 'first',
          nonce: 'n',
          createdAt: 1767264000000,
        ),
      ]);
      final repo = ChatRepository(
        db: db,
        transport: transport,
        decrypt: (e) async => e,
        currentUser: const User(githubId: 1, username: 'alice'),
      );
      addTearDown(repo.dispose);
      expect(await repo.syncInbox(), 2);
      // Second drain: same ids re-ack safely but must not duplicate rows.
      await repo.syncInbox();
      final rows = await (db.select(db.messages)
            ..where((m) => m.role.equals('receiver')))
          .get();
      expect(rows.length, 2);
      expect(ChatRepository.parseServerCreatedAt(ts1),
          ChatRepository.parseServerCreatedAt(ts2) - 1000);
      expect(ChatRepository.createdAtMs(ts2), DateTime.utc(2026, 1, 1, 10, 0, 1).millisecondsSinceEpoch);
    });

    test('failed send stays as a failed (retryable) local row', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = ChatRepository(
        db: db,
        transport: _FakeTransport(
          receipt: const SendReceipt(
            clientMessageId: 'c-fail',
            delivered: false,
            viaP2P: false,
            error: 'offline',
          ),
        ),
        decrypt: (e) async => e,
        currentUser: const User(githubId: 1, username: 'alice'),
      );
      addTearDown(repo.dispose);
      await repo.send(
          recipientUsername: 'bob', content: 'hi', clientMessageId: 'c-fail');
      final row = await (db.select(db.messages)
            ..where((m) => m.clientMessageId.equals('c-fail')))
          .getSingle();
      expect(row.deliveryStatus, 'failed');
    });
  });

  group('notification dedup', () {
    test('FIFO 500 persisted claims suppress duplicates', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final dedup = NotificationDedup.fromPrefs(prefs);
      expect(await dedup.claim(prefs, 'm-1'), isTrue);
      expect(await NotificationDedup.fromPrefs(prefs).claim(prefs, 'm-1'),
          isFalse);
      for (var i = 2; i <= 502; i++) {
        await NotificationDedup.fromPrefs(prefs).claim(prefs, 'm-$i');
      }
      final stored = NotificationDedup.fromPrefs(prefs);
      expect(stored.ids.length, NotificationDedup.cap);
      expect(stored.contains('m-1'), isFalse); // evicted FIFO
      expect(stored.contains('m-502'), isTrue);
    });

    test('notification ids group per peer', () {
      expect(peerNotificationId('Bob'), peerNotificationId('@bob'));
      expect(peerNotificationId('bob'), isNot(peerNotificationId('alice')));
    });
  });

  group('composer', () {
    testWidgets('send clears the composer immediately, even on failure',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            peerProvider('bob').overrideWith(
              (ref) async => const User(githubId: 2, username: 'bob'),
            ),
          ],
          child: const MaterialApp(home: ChatPane(username: 'bob')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'hello peer');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller!.text, isEmpty);
    });

    testWidgets('swipe-right triggers reply with a single haptic tick',
        (tester) async {
      var replies = 0;
      var ticks = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SwipeToReply(
              onReply: () => replies++,
              hapticTick: () => ticks++,
              child: const Text('bubble'),
            ),
          ),
        ),
      );
      await tester.drag(find.byType(SwipeToReply), const Offset(160, 0));
      await tester.pumpAndSettle();
      expect(replies, 1);
      expect(ticks, 1);
      expect(swipeShouldReply(56, 0), isTrue);
      expect(swipeShouldReply(10, 0), isFalse);
      expect(swipeShouldReply(10, 400), isTrue);
    });
  });

  group('call state machine', () {
    test('cold accept, ICE buffering, timeout, idempotent end', () {
      final sm = CallStateMachine();
      expect(sm.beginAccept('call-1', offerSdp: 'offer'), isTrue);
      expect(sm.active!.state, CallSessionState.accepting);
      expect(sm.active!.offerSdp, 'offer');
      // Duplicate accept is idempotent.
      sm.beginAccept('call-1');
      expect(sm.active!.state, CallSessionState.accepting);
      // ICE before remote description is buffered, then drained.
      expect(sm.bufferIce('ice-1'), isTrue);
      expect(sm.drainPendingIce(), ['ice-1']);
      expect(sm.drainPendingIce(), isEmpty);
      expect(sm.markConnected('call-1'), isTrue);
      expect(sm.markConnected('call-1'), isFalse); // duplicate ignored
      expect(sm.end('call-1'), isTrue);
      expect(sm.end('call-1'), isFalse); // teardown fires exactly once

      final sm2 = CallStateMachine(
          ringingTimeout: const Duration(seconds: 45));
      final s = sm2.begin(callId: 'c2', outgoing: true);
      expect(s.state, CallSessionState.outgoingRinging);
      expect(
          sm2.hasTimedOut('c2',
              now: DateTime.now().add(const Duration(seconds: 46))),
          isTrue);
      expect(sm2.cancelTimedOut('c2',
          now: DateTime.now().add(const Duration(seconds: 46))), isTrue);
      expect(sm2.active!.endReason, 'timeout');
    });
  });

  group('explore cleanup + carousel + overflow', () {
    const tinyPng =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

    testWidgets('no overflow at 360x780 with textScaler 1.5; carousel taps open viewer',
        (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final post = ExplorePost(
        id: 'p1',
        authorUsername: 'someverylongusernameforoverflow',
        content:
            '@bob hello @carol this is a long post mentioning people and '
            'wrapping over several lines at large text scale in a narrow '
            'feed column with quite a lot of words to force wrapping.',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        media: const [
          PostMediaItem(url: tinyPng, type: 'image', width: 800, height: 600),
          PostMediaItem(url: tinyPng, type: 'image', width: 800, height: 600),
          PostMediaItem(url: tinyPng, type: 'gif', width: 800, height: 600),
        ],
        likesCount: 12,
        commentsCount: 3,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(child: PostCard(post: post)),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('1/3'), findsOneWidget);
      await tester.ensureVisible(find.byType(PostMediaCarousel));
      await tester.pump();
      await tester.tap(find.byType(LocalMediaImage).first);
      await tester.pumpAndSettle();
      expect(find.byType(FullScreenMediaViewer), findsOneWidget);
      expect(find.byIcon(Icons.close), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.byType(FullScreenMediaViewer), findsNothing);
    });

    testWidgets('mention tap opens profile; email is not a mention',
        (tester) async {
      final tapped = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MentionText(
              content: '@bob please mail a@b.com thanks',
              mentionColor: Colors.blue,
              style: const TextStyle(fontSize: 16),
              onMentionTap: tapped.add,
            ),
          ),
        ),
      );
      await tester.pump();
      // Tap near the start of the text where @bob sits.
      final topLeft = tester.getTopLeft(find.byType(Text).first);
      await tester.tapAt(topLeft + const Offset(12, 10));
      await tester.pump();
      expect(tapped, ['bob']);
    });
  });

  group('chat themes', () {
    test('8 polished themes with exact labels', () {
      expect(kChatThemes.map((t) => t.label), <String>[
        'Midnight Default',
        'GitHub Dimmed',
        'AMOLED Pure Black',
        'Forest Terminal',
        'Ocean Slate',
        'Sunset Plum',
        'Cyber Grid',
        'Soft Light',
      ]);
      expect(kChatThemes.length, 8);
    });

    test('global theme persists and seeds new per-peer prefs', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        kGlobalChatThemeKey: 'forest',
      });
      final prefs = await SharedPreferences.getInstance();
      final notifier = ChatPrefsNotifier(prefs, 'kir0ul');
      expect(notifier.state.themeId, 'forest');
      await notifier.setTheme('ocean');
      expect(notifier.state.themeId, 'ocean');
      expect(
        ChatPrefsNotifier(prefs, 'kir0ul').state.themeId,
        'ocean',
      );
    });
  });

  group('model round-trips', () {
    test('ExplorePost media parses and serializes', () {
      final post = ExplorePost.fromJson(<String, dynamic>{
        'id': 'p9',
        'author_username': 'alice',
        'content': 'pics',
        'created_at': '2026-01-01T00:00:00Z',
        'media': <dynamic>[
          <String, dynamic>{
            'url': 'https://x/1.png',
            'type': 'image',
            'width': 10,
            'height': 20,
          },
        ],
      });
      expect(post.media.single.width, 10);
      expect(post.toJson()['media'], isNotNull);
    });

    test('group summary parses server shape', () {
      final g = GroupSummary.fromJson(<String, dynamic>{
        'id': 'g1',
        'name': 'Core',
        'member_count': 3,
      });
      expect(g.memberCount, 3);
    });
  });
}
