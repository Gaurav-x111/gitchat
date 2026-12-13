// Real-time delivery + calls: hub socket lifecycle, outbox flush,
// conversation recency/previews, incoming-call UI, and call helpers.
import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/engines/transport/chat_repository.dart';
import 'package:gitchat/engines/transport/realtime_socket_service.dart';
import 'package:gitchat/engines/transport/transport_engine.dart';
import 'package:gitchat/features/auth/models/user.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/call/widgets/incoming_call_listener.dart';
import 'package:gitchat/features/di/providers.dart';

class _FakeTransport implements TransportEngine {
  _FakeTransport({this.receipt, this.inbox = const <OfflineMessage>[]});

  SendReceipt? receipt;
  List<OfflineMessage> inbox;
  List<OfflineMessage> delta = const <OfflineMessage>[];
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
          statusOverride: 'sent',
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
      Future.value(delta);

  @override
  Future<int> acknowledgeMessages(List<String> messageIds) async =>
      messageIds.length;
}

ChatRepository _repo(AppDatabase db, _FakeTransport transport) => ChatRepository(
      db: db,
      transport: transport,
      decrypt: (e) async => e,
      currentUser: const User(githubId: 1, username: 'alice'),
    );

void main() {
  group('RealtimeSocketService', () {
    late _FakeSocketBackend backend;
    late RealtimeSocketService service;

    setUp(() {
      backend = _FakeSocketBackend();
      service = RealtimeSocketService(
        url: 'wss://example.test/ws',
        tokenResolver: () => 'tok-1',
        channelFactory: backend.connect,
        pingInterval: const Duration(milliseconds: 20),
      );
    });
    tearDown(() async => service.dispose());

    test('wsUrlFor maps https->wss and appends /ws once', () {
      expect(
        RealtimeSocketService.wsUrlFor('https://host.workers.dev'),
        'wss://host.workers.dev/ws',
      );
      expect(
        RealtimeSocketService.wsUrlFor('https://host.workers.dev/ws'),
        'wss://host.workers.dev/ws',
      );
      expect(
        RealtimeSocketService.wsUrlFor('http://localhost:8787/'),
        'ws://localhost:8787/ws',
      );
    });

    test('connects with token, pings on interval, fans out events+presence',
        () async {
      await service.ensureConnected();
      expect(service.isConnected, isTrue);
      expect(backend.lastUri?.queryParameters['token'], 'tok-1');
      await Future<void>.delayed(const Duration(milliseconds: 55));
      final frames = backend.channels.last.sinkImpl.added
          .map((f) => jsonDecode(f as String) as Map<String, dynamic>)
          .toList();
      expect(frames.any((f) => f['type'] == 'ping'), isTrue);

      final events = <Map<String, dynamic>>[];
      final sub = service.events.listen(events.add);
      backend.channels.last.push({
        'type': 'presence',
        'login': 'Bob',
        'online': true,
        'last_seen': 123,
      });
      backend.channels.last.push({
        'type': 'message.new',
        'message': {'id': 'm1'},
      });
      await Future<void>.delayed(Duration.zero);
      expect(service.presenceFor('bob')?.online, isTrue);
      expect(events.map((e) => e['type']), containsAll(['presence', 'message.new']));
      await sub.cancel();
    });

    test('drop schedules reconnect; reconnectNow reconnects immediately',
        () async {
      await service.ensureConnected();
      final first = backend.channels.last;
      await first.drop();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(service.isConnected, isFalse);
      await service.reconnectNow();
      expect(backend.channels.length, 2);
      expect(service.isConnected, isTrue);
    });

    test('no token -> never connects', () async {
      final svc = RealtimeSocketService(
        url: 'wss://example.test/ws',
        tokenResolver: () => '',
        channelFactory: backend.connect,
      );
      addTearDown(svc.dispose);
      await svc.ensureConnected();
      expect(svc.isConnected, isFalse);
      expect(backend.channels, isEmpty);
    });
  });

  group('ChatRepository realtime delivery', () {
    test('hub message.new ingests immediately; status flips bubble to delivered',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _FakeTransport();
      final repo = _repo(db, transport);
      addTearDown(repo.dispose);

      await repo.send(recipientUsername: 'bob', content: 'hi bob');
      var rows = await repo.watchConversation('bob').first;
      expect(rows.single.deliveryStatus, 'sent');
      expect(rows.single.content, isNot(contains('Queued until')));

      await repo.applyServerStatus({
        'type': 'message.status',
        'message_id': 'srv-1',
        'status': 'delivered',
      });
      rows = await repo.watchConversation('bob').first;
      expect(rows.single.deliveryStatus, 'delivered');

      final ingested = await repo.ingestHubMessage({
        'type': 'message.new',
        'message': {
          'id': 'srv-bob-1',
          'sender_username': 'bob',
          'ciphertext': 'hello from bob',
          'nonce': 'n',
          'created_at': 2000000000000000,
        },
      });
      expect(ingested, isTrue);
      rows = await repo.watchConversation('bob').first;
      expect(rows.map((r) => r.content), contains('hello from bob'));
      // Duplicate hub push is deduped by server id.
      await repo.ingestHubMessage({
        'type': 'message.new',
        'message': {
          'id': 'srv-bob-1',
          'sender_username': 'bob',
          'ciphertext': 'hello from bob',
        },
      });
      rows = await repo.watchConversation('bob').first;
      expect(rows.where((r) => r.role == 'receiver').length, 1);
    });

    test('queued outbox auto-flushes on force (startup/connect/open-chat)',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _FakeTransport(
        receipt: const SendReceipt(
          clientMessageId: 'c-q',
          delivered: false,
          viaP2P: false,
          statusOverride: 'queued',
          error: 'Queued until @bob signs in',
        ),
      );
      final repo = _repo(db, transport);
      addTearDown(repo.dispose);

      await repo.send(recipientUsername: 'bob', content: 'later');
      var rows = await repo.watchConversation('bob').first;
      expect(rows.single.deliveryStatus, 'queued');
      // Backoff timestamp is near-term (30s), not the old 1h trap; a
      // force flush bypasses it entirely once the peer is reachable.
      expect(
        rows.single.nextAttemptAt,
        lessThan(DateTime.now().add(const Duration(minutes: 1)).microsecondsSinceEpoch),
      );

      transport.receipt = const SendReceipt(
        clientMessageId: 'c-q',
        delivered: true,
        viaP2P: false,
        serverMessageId: 'srv-late',
        statusOverride: 'sent',
      );
      await repo.flushOutgoing(force: true);
      rows = await repo.watchConversation('bob').first;
      expect(rows.single.deliveryStatus, 'sent');
      expect(rows.single.serverMessageId, 'srv-late');
    });

    test('conversations pin most-recently-active to top with line previews',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _FakeTransport(inbox: [
        OfflineMessage(
          id: 'srv-bob-latest',
          senderUsername: 'bob',
          groupId: null,
          encryptedPayload: 'latest from bob',
          nonce: '',
          createdAt: 3000000000000000,
        ),
      ]);
      final repo = _repo(db, transport);
      addTearDown(repo.dispose);

      await repo.send(recipientUsername: 'bob', content: 'first to bob');
      await repo.send(recipientUsername: 'carol', content: 'to carol');
      await repo.syncInbox();

      final conversations = await repo.watchConversations().first;
      expect(conversations.map((c) => c.peerUsername), ['bob', 'carol']);
      expect(conversations.first.previewLines.last, 'latest from bob');
      expect(conversations.first.previewLines, contains('first to bob'));
      expect(conversations.first.lastMessage, 'latest from bob');
      // Pure sorter is the same ordering the provider exposes.
      final sorted = ChatRepository.sortConversationsByRecency(
          conversations.reversed.toList());
      expect(sorted.first.peerUsername, 'bob');
    });

    test('delta poll dedupes by id and correlates own sent echoes',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _FakeTransport();
      final repo = _repo(db, transport);
      addTearDown(repo.dispose);

      await repo.send(
        recipientUsername: 'bob',
        content: 'echo me',
        clientMessageId: 'c-echo',
      );
      transport.delta = [
        const OfflineMessage(
          id: 'srv-echo',
          senderUsername: 'alice',
          groupId: null,
          encryptedPayload: 'echo me',
          nonce: '',
          createdAt: 1,
          clientMessageId: 'c-echo',
          status: 'delivered',
        ),
        const OfflineMessage(
          id: 'srv-bob-delta',
          senderUsername: 'bob',
          groupId: null,
          encryptedPayload: 'delta reply',
          nonce: '',
          createdAt: 2,
        ),
      ];
      final count = await repo.pollConversationDelta('bob');
      expect(count, 2);
      final rows = await repo.watchConversation('bob').first;
      // Own echo did not duplicate; status advanced to delivered.
      expect(rows.where((r) => r.content == 'echo me').length, 1);
      expect(rows.firstWhere((r) => r.content == 'echo me').deliveryStatus,
          'delivered');
      expect(rows.map((r) => r.content), contains('delta reply'));
    });
  });

  group('call helpers', () {
    test('media constraints carry AEC/NS/AGC + 720p video', () {
      final audio = buildMediaConstraints(isVideo: false);
      expect(audio['video'], isFalse);
      expect((audio['audio'] as Map)['echoCancellation'], isTrue);
      expect((audio['audio'] as Map)['noiseSuppression'], isTrue);
      expect((audio['audio'] as Map)['autoGainControl'], isTrue);
      final video = buildMediaConstraints(isVideo: true);
      final v = video['video'] as Map;
      expect(v['facingMode'], 'user');
      expect((v['width'] as Map)['ideal'], 1280);
      expect((v['height'] as Map)['ideal'], 720);
    });

    test('ICE candidates buffer until remote description, then flush in order',
        () {
      final buffer = IceCandidateBuffer<String>();
      expect(buffer.add('c1'), isEmpty);
      expect(buffer.add('c2'), isEmpty);
      expect(buffer.pendingCount, 2);
      expect(buffer.markRemoteDescriptionSet(), ['c1', 'c2']);
      expect(buffer.add('c3'), ['c3']);
    });

    test('status label + duration transitions', () {
      expect(
        callStatusLabel(
            phase: CallPhase.ringing,
            username: 'bob',
            isVideo: true,
            duration: Duration.zero),
        'Ringing @bob...',
      );
      expect(
        callStatusLabel(
            phase: CallPhase.connecting,
            username: 'bob',
            isVideo: true,
            duration: Duration.zero),
        'Connecting audio/video...',
      );
      expect(
        callStatusLabel(
            phase: CallPhase.connected,
            username: 'bob',
            isVideo: false,
            duration: const Duration(seconds: 61)),
        'Connected · 01:01',
      );
      expect(formatCallDuration(const Duration(minutes: 2, seconds: 5)), '02:05');
    });

    test('ICE server parsing falls back to STUN, keeps TURN entries', () {
      expect(parseIceServersJson(null), kDefaultIceServers);
      expect(parseIceServersJson({'iceServers': []}), kDefaultIceServers);
      final parsed = parseIceServersJson({
        'iceServers': [
          {'urls': ['turn:turn.example.com:3478'], 'username': 'u', 'credential': 'p'},
          {'urls': 'stun:stun.l.google.com:19302'},
        ],
      });
      expect(parsed.length, 2);
      expect(parsed.first['username'], 'u');
      final config = peerConnectionConfig(parsed);
      expect(config['sdpSemantics'], 'unified-plan');
      expect(config['iceCandidatePoolSize'], 4);
    });
  });

  group('call widgets', () {
    Widget scoped(Widget child) => ProviderScope(
          overrides: [
            githubFollowingProvider
                .overrideWith((ref) async* { yield const <FollowingUser>[]; }),
          ],
          child: MaterialApp(home: child),
        );

    testWidgets('CallScreen shows ringing status + Speaker control',
        (tester) async {
      await tester.pumpWidget(scoped(const CallScreen(
        username: 'bob',
        roomId: 'room-1',
        jwtToken: 'tok',
        video: true,
      )));
      await tester.pump();
      expect(find.text('Ringing @bob...'), findsOneWidget);
      expect(find.text('Speaker'), findsOneWidget);
      expect(find.text('Mute'), findsOneWidget);
      await tester.tap(find.text('Speaker'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('End call'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('call.invite shows incoming sheet; Decline fires callback',
        (tester) async {
      final events = StreamController<Map<String, dynamic>>();
      addTearDown(events.close);
      Map<String, dynamic>? declined;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: IncomingCallListener(
              events: events.stream,
              onDecline: (invite) => declined = invite,
              child: const Text('home-body'),
            ),
          ),
        ),
      );
      await tester.pump();
      events.add({
        'type': 'call.invite',
        'from': 'bob',
        'video': true,
        'room_id': 'room-9',
        'call_id': 'call-9',
      });
      await tester.pumpAndSettle();
      expect(find.text('Incoming video call'), findsOneWidget);
      expect(find.text('@bob'), findsOneWidget);
      await tester.tap(find.text('Decline'));
      await tester.pumpAndSettle();
      expect(declined?['from'], 'bob');
      expect(find.text('Incoming video call'), findsNothing);
    });
  });
}

/// In-memory WebSocket backend: every connect() yields a fresh fake
/// channel whose sink records frames and whose stream tests can push to.
class _FakeSocketBackend {
  final List<_FakeChannel> channels = <_FakeChannel>[];
  Uri? lastUri;

  WebSocketChannel connect(Uri uri) {
    lastUri = uri;
    final channel = _FakeChannel();
    channels.add(channel);
    return channel;
  }
}

class _FakeChannel with StreamChannelMixin implements WebSocketChannel {
  @override
  Future<void> get ready => Future<void>.value();
  final StreamController<dynamic> _controller =
      StreamController<dynamic>.broadcast();
  final _FakeSink _sink = _FakeSink();

  _FakeSink get sinkImpl => _sink;

  @override
  Stream<dynamic> get stream => _controller.stream;

  @override
  WebSocketSink get sink => _sink;

  @override
  String? get protocol => null;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  void push(Map<String, dynamic> frame) => _controller.add(jsonEncode(frame));

  Future<void> drop() async {
    await _controller.close();
  }
}

class _FakeSink implements WebSocketSink {
  final List<dynamic> added = <dynamic>[];
  final StreamController<dynamic> _done = StreamController<dynamic>.broadcast();

  @override
  void add(dynamic data) => added.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<dynamic> stream) async {
    await for (final item in stream) {
      added.add(item);
    }
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    if (!_done.isClosed) await _done.close();
  }

  @override
  Future<dynamic> get done => _done.stream.first;
}
