// Push routing: message.new / call.invite / call.ended -> notification &
// CallKit handlers, token registration, plain-reply ingest, and the
// lock-screen accept intent reaching IncomingCallListener.
import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/core/notifications/push_notification_service.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/engines/transport/chat_repository.dart';
import 'package:gitchat/engines/transport/transport_engine.dart';
import 'package:gitchat/features/auth/models/user.dart';
import 'package:gitchat/features/call/widgets/incoming_call_listener.dart';
import 'package:gitchat/features/di/message_providers.dart';

class _RecordingAdapter implements HttpClientAdapter {
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      '{"ok":true}',
      200,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeTransport implements TransportEngine {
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
  }) async =>
      SendReceipt(
        clientMessageId: clientMessageId ?? 'c-1',
        delivered: true,
        viaP2P: false,
        serverMessageId: 'srv-1',
      );

  @override
  Future<List<OfflineMessage>> fetchOfflineMessages(String recipientUsername) =>
      Future.value(inbox);

  @override
  Future<List<OfflineMessage>> fetchConversationMessages(
    String peer, {
    String? afterId,
  }) =>
      Future.value(const []);

  @override
  Future<int> acknowledgeMessages(List<String> messageIds) async =>
      messageIds.length;
}

void main() {
  group('PushRouter routing', () {
    test('message.new, call.invite, call.ended route to their handlers',
        () async {
      final seen = <String>[];
      final router = PushRouter(
        onMessageNew: (d) async => seen.add('msg:${d['senderLogin']}'),
        onCallInvite: (d) async => seen.add('call:${d['callerLogin']}'),
        onCallEnded: (d) async => seen.add('ended:${d['callId']}'),
      );
      expect(
        await router.route({'type': 'message.new', 'senderLogin': 'bob'}),
        PushDataKind.messageNew,
      );
      expect(
        await router.route({'type': 'call.invite', 'callerLogin': 'carol'}),
        PushDataKind.callInvite,
      );
      expect(
        await router.route({'type': 'call.ended', 'callId': 42}),
        PushDataKind.callEnded,
      );
      expect(
        await router.route({'type': 'something.else'}),
        PushDataKind.unknown,
      );
      expect(seen, ['msg:bob', 'call:carol', 'ended:42']);
    });

    test('classifyPushData distinguishes the three payload types', () {
      expect(classifyPushData({'type': 'message.new'}), PushDataKind.messageNew);
      expect(classifyPushData({'type': 'call.invite'}), PushDataKind.callInvite);
      expect(classifyPushData({'type': 'call.ended'}), PushDataKind.callEnded);
      expect(classifyPushData({}), PushDataKind.unknown);
    });
  });

  group('CallKit params', () {
    test('video invite -> type 1, video handle, 45s, full-screen android',
        () {
      final params = buildCallKitParams({
        'callId': 'call-1',
        'callerLogin': 'bob',
        'callerAvatar': 'https://x.test/b.png',
        'isVideo': 'true',
      });
      expect(params.id, 'call-1');
      expect(params.nameCaller, '@bob');
      expect(params.handle, 'GitChat Video Call');
      expect(params.type, 1);
      expect(params.duration, 45000);
      expect(params.avatar, 'https://x.test/b.png');
      expect(params.android?.textAccept, 'Accept');
      expect(params.android?.textDecline, 'Decline');
      expect(params.android?.isShowFullLockedScreen, isTrue);
    });

    test('audio invite -> type 0 voice handle', () {
      final params = buildCallKitParams({
        'callId': 'call-2',
        'callerLogin': 'alice',
        'isVideo': 'false',
      });
      expect(params.type, 0);
      expect(params.handle, 'GitChat Voice Call');
    });
  });

  group('notification payload + ids', () {
    test('encode/decode round-trips sender info', () {
      final encoded = encodeNotificationPayload(
        senderLogin: 'bob',
        senderId: 'u-bob',
        messageId: 'm-1',
      );
      final decoded = decodeNotificationPayload(encoded);
      expect(decoded?.senderLogin, 'bob');
      expect(decoded?.senderId, 'u-bob');
      expect(decoded?.messageId, 'm-1');
      expect(decodeNotificationPayload(null), isNull);
      expect(decodeNotificationPayload('not json'), isNull);
    });

    test('notification ids are stable and distinct per message', () {
      expect(pushNotificationId('m-1', 'bob'), pushNotificationId('m-1', 'bob'));
      expect(
        pushNotificationId('m-1', 'bob'),
        isNot(pushNotificationId('m-2', 'bob')),
      );
    });
  });

  group('PushNotificationService token sync', () {
    test('registerToken POSTs /devices/token; unregisterToken DELETEs it',
        () async {
      final adapter = _RecordingAdapter();
      final client = DioClient(
        baseUrl: 'https://example.test',
        dio: Dio(),
        httpClientAdapter: adapter,
      );
      addTearDown(client.dispose);
      final service = PushNotificationService();
      addTearDown(service.dispose);
      service.bindClient(client);

      await service.registerToken('device-token-1');
      expect(adapter.requests.single.method, 'POST');
      expect(adapter.requests.single.path, '/devices/token');
      expect(adapter.requests.single.data['token'], 'device-token-1');
      expect(adapter.requests.single.data['platform'], 'android');

      await service.unregisterToken();
      expect(adapter.requests.last.method, 'DELETE');
      expect(adapter.requests.last.path, '/devices/token');
      expect(adapter.requests.last.data['token'], 'device-token-1');
    });

    test('unknown payload routes to unknown without touching plugins',
        () async {
      final service = PushNotificationService();
      addTearDown(service.dispose);
      expect(await service.routeData({'type': 'nope'}), PushDataKind.unknown);
      expect(await service.routeData({}), PushDataKind.unknown);
    });
  });

  group('plain-reply ingest', () {
    test('plain-reply nonce renders even when E2EE decrypt fails', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final transport = _FakeTransport()
        ..inbox = const [
          OfflineMessage(
            id: 'srv-reply-1',
            senderUsername: 'bob',
            groupId: null,
            encryptedPayload: 'quick reply from lock screen',
            nonce: 'plain-reply',
            createdAt: 2000000000000000,
          ),
        ];
      final repo = ChatRepository(
        db: db,
        transport: transport,
        decrypt: (_) async => throw Exception('cannot decrypt'),
        currentUser: const User(githubId: 1, username: 'alice'),
      );
      addTearDown(repo.dispose);
      expect(await repo.syncInbox(), 1);
      final rows = await repo.watchConversation('bob').first;
      expect(rows.single.content, 'quick reply from lock screen');
    });
  });

  group('lock-screen accept intent', () {
    testWidgets('CallKit accept opens the incoming call flow',
        (tester) async {
      final service = PushNotificationService();
      addTearDown(service.dispose);
      Map<String, dynamic>? accepted;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pushNotificationServiceProvider.overrideWithValue(service),
          ],
          child: MaterialApp(
            home: IncomingCallListener(
              events: const Stream<Map<String, dynamic>>.empty(),
              onAccept: (invite) => accepted = invite,
              child: const Text('home-body'),
            ),
          ),
        ),
      );
      await tester.pump();
      service.handleCallKitEvent(
        CallEventActionCallAccept(
          buildCallKitParams({
            'callId': 'call-7',
            'callerLogin': 'bob',
            'isVideo': 'true',
            'roomId': 'room-7',
          }),
        ),
      );
      await tester.pump();
      expect(accepted?['from'], 'bob');
      expect(accepted?['video'], isTrue);
      expect(accepted?['room_id'], 'room-7');
    });
  });
}
