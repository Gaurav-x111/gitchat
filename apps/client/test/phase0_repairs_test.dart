// Phase 0 regression gate:
//  - pure-Dart AEAD envelope round-trip / tamper / wrong-key rejection
//  - encrypted inbox delivery with the Rust bridge unavailable (no
//    StateError / warning spam; classical v1 fallback)
//  - 1:1 composer Camera button opens the live camera screen via
//    Navigator.push (no '/camera' route) + attachment sheet options
//  - call engine renderer initialization ordering + hangup race guard
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/core/security/app_logger.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/engines/transport/chat_repository.dart';
import 'package:gitchat/engines/transport/dart_classical_crypto.dart';
import 'package:gitchat/engines/transport/hybrid_transport_engine.dart';
import 'package:gitchat/engines/transport/transport_engine.dart';
import 'package:gitchat/features/auth/models/user.dart';
import 'package:gitchat/features/call/call_engine_controller.dart';
import 'package:gitchat/features/chat/widgets/chat_pane.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/pq_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/group_chat/screens/group_camera_screen.dart';
import 'package:gitchat/src/rust/core_service.dart';

import 'bot_test_fakes.dart';

Future<({String pubB64, List<int> seed})> _x25519Identity(int fill) async {
  final seed = Uint8List.fromList(List<int>.generate(32, (i) => (fill + i) & 0xff));
  final pair = await X25519().newKeyPairFromSeed(seed);
  final pub = await pair.extractPublicKey();
  return (pubB64: base64Encode(pub.bytes), seed: seed);
}

class _UnavailableCore implements CoreService {
  @override
  Future<String> encryptOfflinePayloadAsync(
      String pub, String? pq, String plaintext) async {
    throw StateError('Rust core unavailable');
  }

  @override
  Future<String> decryptOfflinePayloadAsync(
      String dir, String envelope) async {
    throw StateError('Rust core unavailable');
  }

  @override
  Future<IdentityInfo> initNode(String dir) async =>
      throw StateError('Rust core unavailable');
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
  String encryptOfflinePayload(String pub, String plaintext) =>
      throw StateError('Rust core unavailable');
  @override
  String decryptOfflinePayload(String dir, String envelope) =>
      throw StateError('Rust core unavailable');
  @override
  BackupStats createEncryptedBackup(String s, String o, String p) =>
      throw UnimplementedError();
  @override
  int restoreEncryptedBackup(String b, String t, String p) =>
      throw UnimplementedError();
}

class _CaptureTransport implements TransportEngine {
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
        clientMessageId: clientMessageId ?? 'c-x',
        delivered: true,
        viaP2P: false,
        serverMessageId: 'srv-1',
      );
  @override
  Future<List<OfflineMessage>> fetchOfflineMessages(String r) async => const [];
  @override
  Future<List<OfflineMessage>> fetchConversationMessages(String peer,
          {String? afterId}) async =>
      const [];
  @override
  Future<int> acknowledgeMessages(List<String> ids) async => ids.length;
}

class _RecordingRingtone implements RingtonePlayer {
  final List<String> calls = <String>[];
  @override
  Future<void> playLoop() async => calls.add('play');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> dispose() async => calls.add('dispose');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pure-Dart classical AEAD envelope', () {
    test('round-trips between X25519 identities', () async {
      final alice = await _x25519Identity(1);
      final bob = await _x25519Identity(40);
      final envelope = await encryptClassicalEnvelope(
        recipientPublicB64: bob.pubB64,
        plaintext: 'hello \u{1F44B} secret',
      );
      final decoded = jsonDecode(envelope) as Map<String, dynamic>;
      expect(decoded['v'], 1);
      expect(decoded['alg'], kClassicalEnvelopeAlg);
      final out = await decryptClassicalEnvelope(
        localSecretSeed: bob.seed,
        envelopeJson: envelope,
      );
      expect(out, 'hello \u{1F44B} secret');
    });

    test('rejects tampered ciphertext, wrong key, malformed and v2', () async {
      final alice = await _x25519Identity(2);
      final bob = await _x25519Identity(60);
      final mallory = await _x25519Identity(90);
      final envelope = await encryptClassicalEnvelope(
        recipientPublicB64: bob.pubB64,
        plaintext: 'authenticated',
      );
      final map = jsonDecode(envelope) as Map<String, dynamic>;

      // Tamper one ciphertext byte (keeping valid base64).
      final ct = base64Decode(map['ct'] as String);
      ct[0] = ct[0] ^ 0xff;
      final tampered = jsonEncode({...map, 'ct': base64Encode(ct)});
      await expectLater(
        decryptClassicalEnvelope(
            localSecretSeed: bob.seed, envelopeJson: tampered),
        throwsA(isA<Object>()),
      );

      // Wrong recipient key.
      await expectLater(
        decryptClassicalEnvelope(
            localSecretSeed: mallory.seed, envelopeJson: envelope),
        throwsA(isA<Object>()),
      );

      // Malformed fields.
      await expectLater(
        decryptClassicalEnvelope(
            localSecretSeed: bob.seed, envelopeJson: 'not-json'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        decryptClassicalEnvelope(
            localSecretSeed: bob.seed,
            envelopeJson: jsonEncode({'v': 1, 'epk': 'AA==', 'nonce': 'AA==', 'ct': 'AA=='})),
        throwsA(isA<FormatException>()),
      );

      // Hybrid v2 refused explicitly (needs the Rust core).
      await expectLater(
        decryptClassicalEnvelope(
            localSecretSeed: bob.seed,
            envelopeJson: jsonEncode({...map, 'v': 2})),
        throwsA(isA<StateError>()),
      );
      expect(alice.pubB64, isNotEmpty);
    });
  });

  group('encrypted inbox without Rust bridge', () {
    test('send succeeds via classical fallback; warning throttled once',
        () async {
      final bob = await _x25519Identity(11);
      final requests = <Map<String, dynamic>>[];
      final dio = fakeDioClient((options) {
        requests.add(Map<String, dynamic>.from(options.data as Map));
        return <String, dynamic>{
          'ok': true,
          'message': {'id': 'srv-${requests.length}', 'status': 'sent'},
        };
      });
      var now = DateTime(2026, 1, 1, 12);
      final logs = <String>[];
      final previousDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };
      addTearDown(() => debugPrint = previousDebugPrint);

      final engine = HybridTransportEngine(
        client: dio,
        core: _UnavailableCore(),
        appDataDir: () async => '.',
        fetchPeer: (username) async => User(
          githubId: 2,
          username: 'bob',
          publicKey: bob.pubB64,
        ),
        clock: () => now,
        bridgeWarnBackoff: const Duration(minutes: 5),
        bridgeInitializer: () async => false,
        coreReadyChecker: () => false,
      );

      final first = await engine.sendMessage(
        recipientUsername: 'bob',
        senderUsername: 'alice',
        content: 'first offline-safe message',
        clientMessageId: 'c-p0-1',
      );
      final second = await engine.sendMessage(
        recipientUsername: 'bob',
        senderUsername: 'alice',
        content: 'second offline-safe message',
        clientMessageId: 'c-p0-2',
      );
      expect(first.delivered, isTrue);
      expect(second.delivered, isTrue);
      expect(first.error, isNull);
      expect(second.error, isNull);
      expect(engine.bridgeUnavailableWarningCount, 1);
      final warnLines = logs
          .where((l) => l.contains('gitchat_rust_core unavailable'))
          .toList();
      expect(warnLines.length, 1);

      // The fallback envelope is real AEAD and decrypts with bob's seed.
      for (final req in requests) {
        final ct = req['ciphertext'] as String;
        final plain = await decryptClassicalEnvelope(
          localSecretSeed: bob.seed,
          envelopeJson: ct,
        );
        expect(plain, contains('offline-safe message'));
      }

      // After the backoff window a fresh warning is allowed (still bounded).
      now = now.add(const Duration(minutes: 6));
      final third = await engine.sendMessage(
        recipientUsername: 'bob',
        senderUsername: 'alice',
        content: 'third after window',
        clientMessageId: 'c-p0-3',
      );
      expect(third.delivered, isTrue);
      expect(engine.bridgeUnavailableWarningCount, 2);
    });

    test('decrypt falls back to local identity.key; rejects tamper', () async {
      final bob = await _x25519Identity(21);
      final dir = await Directory.systemTemp.createTemp('gitchat_p0_');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/identity.key').writeAsString(jsonEncode({
        'x25519_secret_hex':
            bob.seed.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      }));
      final envelope = await encryptClassicalEnvelope(
        recipientPublicB64: bob.pubB64,
        plaintext: 'inbox payload',
      );
      final engine = HybridTransportEngine(
        client: fakeDioClient((_) => const <String, dynamic>{}),
        core: _UnavailableCore(),
        appDataDir: () async => dir.path,
        fetchPeer: (_) async => null,
        clock: () => DateTime(2026, 1, 1),
        bridgeInitializer: () async => false,
        coreReadyChecker: () => false,
      );
      expect(
        await engine.decryptMessage(envelope),
        'inbox payload',
      );
      final map = jsonDecode(envelope) as Map<String, dynamic>;
      final ct = base64Decode(map['ct'] as String);
      ct[ct.length - 1] ^= 0x01;
      await expectLater(
        engine.decryptMessage(jsonEncode({...map, 'ct': base64Encode(ct)})),
        throwsA(isA<Object>()),
      );
    });

    test('redacts paths and tokens from sanitized error text', () {
      final out = sanitizeErrorText(
        'dlopen /data/user/0/com.example.gitchat/files/libgitchat_rust_core.so '
        'failed token ${'a1B2' * 16}',
      );
      expect(out, isNot(contains('/data/user/0')));
      expect(out, isNot(contains('a1B2a1B2')));
      expect(out, contains('[path]'));
      expect(out, contains('[redacted]'));
    });
  });

  group('1:1 composer camera + attachment sheet', () {
    Future<ProviderContainer> pumpChat(
      WidgetTester tester, {
      required DioClient dio,
    }) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'access_token': 'test-jwt',
        'username': 'alice',
        'auth_kind': 'github',
        'github_id': 1001,
      });
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      final repo = ChatRepository(
        db: db,
        transport: _CaptureTransport(),
        decrypt: (e) async => e,
        currentUser: const User(githubId: 1001, username: 'alice'),
      );
      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
        dioClientProvider.overrideWithValue(dio),
        chatRepositoryProvider.overrideWith((ref) async => repo),
        peerProvider('bob').overrideWith(
          (ref) async => const User(githubId: 2, username: 'bob'),
        ),
      ]);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ChatPane(username: 'bob')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      return container;
    }

    testWidgets('Camera button pushes GroupCameraScreen via Navigator',
        (tester) async {
      final container = await pumpChat(
        tester,
        dio: fakeDioClient((_) => const <String, dynamic>{'ok': true}),
      );
      final observer = _RouteObserver();
      // Attach observer through a rebuilt MaterialApp navigator.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            navigatorObservers: [observer],
            home: const ChatPane(username: 'bob'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byTooltip('Camera'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(GroupCameraScreen), findsOneWidget);
      expect(observer.pushedRoutes, isNotEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 50));
    });

    testWidgets('attachment sheet lists Camera/Gallery/GIF/File and GIF '
        'explains when GIF_PROVIDER=none', (tester) async {
      final container = await pumpChat(
        tester,
        dio: fakeDioClient((options) {
          if (options.path.contains('/gifs/')) {
            return const <String, dynamic>{'enabled': false, 'items': []};
          }
          return const <String, dynamic>{'ok': true};
        }),
      );
      await tester.tap(find.byTooltip('Attach image, GIF, or file'));
      await tester.pumpAndSettle();
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('Gallery'), findsOneWidget);
      expect(find.text('GIF'), findsOneWidget);
      expect(find.text('File'), findsOneWidget);
      await tester.tap(find.text('GIF'));
      await tester.pumpAndSettle();
      expect(
        find.text('GIF provider is not configured on this server.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 50));
    });
  });

  group('call engine renderer init + hangup race', () {
    late List<String> methodLog;
    late List<Map<dynamic, dynamic>> srcObjectCalls;
    late List<String> stoppedTracks;
    Completer<Map<String, dynamic>>? userMediaGate;

    void installMock() {
      methodLog = <String>[];
      srcObjectCalls = <Map<dynamic, dynamic>>[];
      stoppedTracks = <String>[];
      var texture = 0;
      const channel = MethodChannel('FlutterWebRTC.Method');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        methodLog.add(call.method);
        final args = call.arguments;
        switch (call.method) {
          case 'createVideoRenderer':
            texture++;
            return <String, dynamic>{'textureId': texture};
          case 'videoRendererSetSrcObject':
            if (args is Map) {
              srcObjectCalls.add(Map<dynamic, dynamic>.from(args));
            }
            return null;
          case 'getUserMedia':
            final gate = userMediaGate;
            if (gate != null) return gate.future;
            return <String, dynamic>{
              'streamId': 'stream-1',
              'audioTracks': [
                {
                  'id': 'audio-1',
                  'label': 'mic',
                  'kind': 'audio',
                  'enabled': true,
                }
              ],
              'videoTracks': <dynamic>[],
            };
          case 'createPeerConnection':
            return <String, dynamic>{'peerConnectionId': 'pc1'};
          case 'createAnswer':
            return <String, dynamic>{'sdp': 'v=0 answer', 'type': 'answer'};
          case 'addTrack':
            return <String, dynamic>{
              'senderId': 'sender-1',
              'track': <String, dynamic>{},
              'rtpParameters': <String, dynamic>{
                'transactionId': '',
                'encodings': <dynamic>[],
                'headerExtensions': <dynamic>[],
                'codecs': <dynamic>[],
                'rtcp': <String, dynamic>{
                  'cname': 'c',
                  'reducedSize': false,
                },
              },
              'ownsTrack': false,
            };
          case 'trackDispose':
            if (args is Map && args['trackId'] != null) {
              stoppedTracks.add('${args['trackId']}');
            }
            return null;
          default:
            return null;
        }
      });
      for (final name in [
        'FlutterWebRTC/Texture1',
        'FlutterWebRTC/Texture2',
        'FlutterWebRTC/Texture3',
        'FlutterWebRTC/Texture4',
        'FlutterWebRTC/peerConnectionEventpc1',
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(name), (call) async => null);
      }
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('FlutterWebRTC.Method'), null);
      userMediaGate = null;
    });

    test('awaits renderer initialize before srcObject and before answer',
        () async {
      installMock();
      final hub = CallEngineHub();
      final signals = <Map<String, dynamic>>[];
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r1',
        incoming: true,
        videoRequested: false,
        initialCallId: 'call-p0',
        ringtonePlayer: _RecordingRingtone(),
        micPermissionStatusRequester: () async => PermissionStatus.granted,
        foregroundChecker: () => true,
        events: const Stream<Map<String, dynamic>>.empty(),
        signalSender: (body) async {
          signals.add(body);
          return <String, dynamic>{'ok': true};
        },
        sessionLoader: (id, since) async => <String, dynamic>{
          'offerSdp': 'v=0 offer',
          'iceCandidates': <dynamic>[],
          'lastIceId': 0,
        },
        iceConfigLoader: () async => (
          servers: kDefaultIceServers,
          hasTurn: false,
          iceProvider: 'stun',
        ),
      );
      engine.attachView(dioGetter: () => null, onChanged: () {});
      engine.startIfNeeded();
      await Future<void>.delayed(const Duration(milliseconds: 250));

      final firstRenderer = methodLog.indexOf('createVideoRenderer');
      final firstBindIndex = methodLog.indexOf('videoRendererSetSrcObject');
      final answerIndex = methodLog.indexOf('createAnswer');
      expect(firstRenderer, greaterThanOrEqualTo(0));
      expect(firstBindIndex, greaterThan(firstRenderer));
      expect(answerIndex, greaterThan(firstBindIndex));
      expect(
        srcObjectCalls.any((c) => c['streamId'] == 'stream-1'),
        isTrue,
      );
      final events = hub.diagnostics.events;
      final readyIdx = events.indexWhere((e) => e.contains('renderer ready'));
      final mediaIdx = events.indexWhere((e) => e.contains('local media ready'));
      final answerLogIdx = events.indexWhere((e) => e.contains('answer tx'));
      expect(readyIdx, greaterThanOrEqualTo(0));
      expect(mediaIdx, greaterThan(readyIdx));
      expect(answerLogIdx, greaterThan(mediaIdx));
      expect(signals.any((s) => s['type'] == 'call.answer'), isTrue);
    });

    test('hangup during getUserMedia never binds/offers and stops tracks',
        () async {
      installMock();
      userMediaGate = Completer<Map<String, dynamic>>();
      final hub = CallEngineHub();
      final signals = <Map<String, dynamic>>[];
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r2',
        incoming: false,
        videoRequested: false,
        initialCallId: 'call-race',
        ringtonePlayer: _RecordingRingtone(),
        micPermissionStatusRequester: () async => PermissionStatus.granted,
        foregroundChecker: () => true,
        events: const Stream<Map<String, dynamic>>.empty(),
        signalSender: (body) async {
          signals.add(body);
          return <String, dynamic>{'ok': true};
        },
        iceConfigLoader: () async => (
          servers: kDefaultIceServers,
          hasTurn: false,
          iceProvider: 'stun',
        ),
      );
      engine.attachView(dioGetter: () => null, onChanged: () {});
      engine.startIfNeeded();
      // Wait until getUserMedia is in flight, then hang up.
      for (var i = 0; i < 80 && !methodLog.contains('getUserMedia'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(methodLog.contains('getUserMedia'), isTrue);
      await engine.userHangup();
      // Now the camera/mic capture resolves after hangup.
      userMediaGate!.complete(<String, dynamic>{
        'streamId': 'stream-race',
        'audioTracks': [
          {
            'id': 'race-audio',
            'label': 'mic',
            'kind': 'audio',
            'enabled': true,
          }
        ],
        'videoTracks': <dynamic>[],
      });
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(
        srcObjectCalls.any((c) => c['streamId'] == 'stream-race'),
        isFalse,
        reason: 'stale getUserMedia must never bind to a hung-up call',
      );
      expect(stoppedTracks, contains('race-audio'));
      expect(methodLog.contains('createOffer'), isFalse);
      expect(engine.localStream, isNull);
      expect(engine.mediaReady, isFalse);
      expect(signals.any((s) => s['type'] == 'call.offer'), isFalse);
    });
  });
}

class _RouteObserver extends NavigatorObserver {
  final List<Route<dynamic>> pushedRoutes = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushedRoutes.add(route);
    super.didPush(route, previousRoute);
  }
}
