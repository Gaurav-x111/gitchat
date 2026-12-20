// STUN-only calling: NAT classification, floating caution pill logic,
// mic/camera permission edge cases (permanent denial, foreground gate,
// audio-only degradation).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:gitchat/features/call/call_engine_controller.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/di/providers.dart';

class _FakeRingtone implements RingtonePlayer {
  @override
  Future<void> playLoop() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

List<String> _flattenUrls(List<Map<String, dynamic>> servers) => [
      for (final s in servers)
        ...switch (s['urls']) {
          List l => l.map((e) => e.toString()),
          String str => [str],
          _ => const <String>[],
        },
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('srflx NAT classification', () {
    test('same foundation/relatedPort, different mapped ports -> symmetric',
        () {
      final nat = classifyNatType(const [
        'candidate:1 1 udp 2122260223 203.0.113.10 50001 typ srflx raddr 192.168.1.5 rport 50001 generation 0',
        'candidate:1 1 udp 2122194687 203.0.113.10 50002 typ srflx raddr 192.168.1.5 rport 50001 generation 0',
      ]);
      expect(nat, 'symmetric');
      expect(detectNatType(const [
        {
          'candidate':
              'candidate:2 1 udp 1 203.0.113.10 61001 typ srflx raddr 10.0.0.2 rport 40000',
        },
        {
          'candidate':
              'candidate:2 1 udp 1 203.0.113.10 61002 typ srflx raddr 10.0.0.2 rport 40000',
        },
      ]), 'symmetric');
    });

    test('consistent mapping -> cone; zero srflx -> blocked/unknown', () {
      expect(
        classifyNatType(const [
          'candidate:1 1 udp 2122260223 203.0.113.10 50001 typ srflx raddr 192.168.1.5 rport 50001',
          'candidate:2 1 udp 2122260222 203.0.113.10 50001 typ srflx raddr 192.168.1.5 rport 50001',
        ]),
        'cone',
      );
      expect(classifyNatType(const []), 'blocked');
      expect(classifyNatType(const [], gatheringComplete: false), 'unknown');
      expect(
        classifyNatType(const [
          'candidate:1 1 udp 2122260223 192.168.1.5 50001 typ host',
        ]),
        'blocked',
      );
    });

    test('real-world Wi-Fi pattern: shared foundation, differing mapped ports -> symmetric',
        () {
      // Synthetic addresses only (pattern mirrors a real Trickle-ICE run:
      // host candidates plus two srflx mappings of the same local socket).
      final nat = classifyNatType(const [
        'candidate:1 1 udp 2122260223 192.168.1.147 57206 typ host generation 0',
        'candidate:2 1 udp 2122194688 2001:db8::10 57206 typ host generation 0',
        'candidate:1342036755 1 udp 2122260223 198.51.100.10 24043 typ srflx raddr 192.168.1.147 rport 57206 generation 0',
        'candidate:1342036755 1 udp 2122194687 198.51.100.10 28987 typ srflx raddr 192.168.1.147 rport 57206 generation 0',
      ]);
      expect(nat, 'symmetric');
      expect(parseSrflxCandidate(
              'candidate:1342036755 1 udp 1 198.51.100.10 24043 typ srflx raddr 192.168.1.147 rport 57206')
          ?.mappedPort,
          24043);
      expect(
          parseSrflxCandidate(
              'candidate:1 1 udp 1 192.168.1.147 57206 typ host'),
          isNull);
    });

    test('unknown when srflx mapping port cannot be determined', () {
      expect(
        classifyNatType(const [
          'candidate:9 1 udp 1 198.51.100.10 typ srflx raddr 192.168.1.147 rport 57206',
        ]),
        'unknown',
      );
      expect(classifyNatType(const [], gatheringComplete: false), 'unknown');
    });

    test('poll decode surfaces offerSdp for callee recovery + iceProvider', () {
      final fx = decodeCallPoll(
        <String, dynamic>{
          'state': 'calling',
          'offerSdp': 'v=0 late-offer',
          'iceProvider': 'stun',
          'hasTurn': false,
          'iceCandidates': <dynamic>[],
          'lastIceId': 3,
        },
        myRole: 'callee',
        lastIceId: 0,
      );
      expect(fx.offerSdp, 'v=0 late-offer');
      expect(fx.iceProvider, 'stun');
      expect(fx.hasTurn, isFalse);
    });

    test('diagnostic snapshot carries provider/natType and copy redacts SDP', () {
      final hub = CallEngineHub();
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r1',
        incoming: false,
        videoRequested: false,
      );
      engine.iceProvider = 'stun';
      engine.natType = 'symmetric';
      final snap = engine.snapshot();
      expect(snap.iceProvider, 'stun');
      expect(snap.natType, 'symmetric');
      expect(snap.describe(), contains('iceProvider: stun'));
      expect(snap.describe(), contains('natType: symmetric'));
      hub.diagnostics.record(
          'offer rx sdp=v=0 longsdpsecret0123456789abcdefghij');
      final copy = hub.diagnostics.copyText(snap.describe());
      expect(copy, isNot(contains('longsdpsecret0123456789abcdefghij')));
    });

    test('offline fallback is Cloudflare + Google STUN, provider parsed', () {
      final fallback = parseIceConfigJson(null);
      expect(fallback.hasTurn, isFalse);
      expect(fallback.iceProvider, 'stun');
      final urls = _flattenUrls(fallback.servers);
      expect(urls, contains('stun:stun.cloudflare.com:3478'));
      expect(urls, contains('stun:stun.l.google.com:19302'));

      final parsed = parseIceConfigJson({
        'iceServers': [
          {'urls': ['stun:stun.cloudflare.com:3478']},
        ],
        'hasTurn': false,
        'iceProvider': 'stun',
      });
      expect(parsed.iceProvider, 'stun');
      expect(parsed.hasTurn, isFalse);
    });
  });

  group('floating caution pill logic', () {
    String? caution({
      bool hasTurn = false,
      String natType = 'symmetric',
      String phase = 'connecting',
      String ice = 'checking',
      Duration for_ = const Duration(seconds: 10),
      bool direct = false,
      bool restart = false,
      String pair = '',
    }) =>
        strictNetworkCautionMessage(
          hasTurn: hasTurn,
          natType: natType,
          phase: phase,
          iceConnectionState: ice,
          connectingFor: for_,
          connectedDirectly: direct,
          iceRestartAttempted: restart,
          selectedPairType: pair,
        );

    test('stays hidden once connected directly, and when TURN exists', () {
      expect(caution(phase: 'connected', pair: 'host/srflx'), isNull);
      expect(caution(direct: true), isNull);
      expect(caution(hasTurn: true), isNull);
    });

    test('shows strict-Wi-Fi guidance when stuck >4s on symmetric/blocked',
        () {
      expect(caution(), contains('Strict Wi-Fi/NAT detected'));
      expect(caution(natType: 'blocked'), contains('open home Wi-Fi'));
      expect(caution(for_: const Duration(seconds: 2)), isNull);
      expect(caution(natType: 'cone'), isNull);
    });

    test('shows failed guidance only after an ICE restart', () {
      expect(
        caution(ice: 'failed', restart: true, natType: 'cone'),
        contains('Could not connect directly'),
      );
      expect(
        caution(ice: 'failed', restart: true, natType: 'cone'),
        contains('TURN relay'),
      );
      expect(caution(ice: 'failed', restart: false, natType: 'cone'), isNull);
    });
  });

  group('permission edge cases', () {
    test('mic permanentlyDenied: no loop, reject sent, settings action',
        () async {
      final hub = CallEngineHub();
      final signals = <Map<String, dynamic>>[];
      var statusCalls = 0;
      var settingsCalls = 0;
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r-perm',
        incoming: true,
        videoRequested: false,
        initialCallId: 'call-perm',
        ringtonePlayer: _FakeRingtone(),
        micPermissionStatusRequester: () async {
          statusCalls++;
          return PermissionStatus.permanentlyDenied;
        },
        appSettingsOpener: () async => settingsCalls++,
        signalSender: (body) async {
          signals.add(body);
          return <String, dynamic>{'ok': true};
        },
      );
      engine.attachView(dioGetter: () => null, onChanged: () {});
      engine.startIfNeeded();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(statusCalls, 1, reason: 'permanent denial must not re-request');
      expect(engine.micPermissionPermanentlyDenied, isTrue);
      expect(engine.showOpenAppSettingsAction, isTrue);
      expect(
        signals.any((s) =>
            s['type'] == 'call.reject' &&
            s['end_reason'] == 'permission_denied'),
        isTrue,
      );
      await engine.openAppSettingsAction();
      expect(settingsCalls, 1);
    });

    test('camera denial on a video call downgrades to audio-only', () async {
      final hub = CallEngineHub();
      String? notice;
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r-cam',
        incoming: false,
        videoRequested: true,
        ringtonePlayer: _FakeRingtone(),
        micPermissionStatusRequester: () async =>
            PermissionStatus.granted,
        cameraPermissionStatusRequester: () async =>
            PermissionStatus.permanentlyDenied,
      );
      engine.attachView(
        dioGetter: () => null,
        onChanged: () {},
        onMediaNotice: (m) => notice = m,
      );
      engine.startIfNeeded();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(engine.effectiveVideo, isFalse);
      expect(engine.cameraPermissionPermanentlyDenied, isTrue);
      expect(notice, contains('audio-only'));
    });

    test('capture waits for the foreground before requesting mic', () async {
      final hub = CallEngineHub();
      var foreground = false;
      bool? micSawForeground;
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r-fg',
        incoming: false,
        videoRequested: false,
        ringtonePlayer: _FakeRingtone(),
        foregroundChecker: () => foreground,
        micPermissionStatusRequester: () async {
          micSawForeground = foreground;
          return PermissionStatus.granted;
        },
      );
      engine.attachView(dioGetter: () => null, onChanged: () {});
      engine.startIfNeeded();
      Timer(const Duration(milliseconds: 60), () => foreground = true);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(micSawForeground, isTrue);
    });
  });

  group('caution pill widget', () {
    // Synchronous on purpose: inside testWidgets the zone is fake-async, so
    // awaiting a real Future.delayed here would deadlock. Callers advance
    // fake time with tester.pump(...) after starting the engine.
    CallSessionEngine startedEngine(
      ProviderContainer container,
      String roomId,
    ) {
      final hub = container.read(callEngineHubProvider);
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: roomId,
        incoming: false,
        videoRequested: false,
        ringtonePlayer: _FakeRingtone(),
        micPermissionRequester: () async => false,
      );
      engine.attachView(dioGetter: () => null, onChanged: () {});
      engine.startIfNeeded();
      hub.activeEngine = engine;
      return engine;
    }

    ProviderContainer makeContainer() {
      final container = ProviderContainer(overrides: [
        githubFollowingProvider
            .overrideWith((ref) async* { yield const <FollowingUser>[]; }),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    Widget app(ProviderContainer container, String roomId) =>
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: CallScreen(
              username: 'bob',
              roomId: roomId,
              jwtToken: 'token',
              video: false,
              signalSender: (body) async => <String, dynamic>{'ok': true},
              events: const Stream<Map<String, dynamic>>.empty(),
            ),
          ),
        );

    testWidgets('shows when stuck on symmetric NAT, dismissible',
        (tester) async {
      final container = makeContainer();
      final engine = startedEngine(container, 'room-stuck');
      await tester.pump(const Duration(milliseconds: 100));
      final hub = container.read(callEngineHubProvider);
      hub.hasTurn = false;
      engine.phase = CallPhase.connecting;
      engine.natType = 'symmetric';
      engine.iceConnectionState = 'checking';
      engine.connectingSince =
          DateTime.now().subtract(const Duration(seconds: 10));

      await tester.pumpWidget(app(container, 'room-stuck'));
      await tester.pump();
      expect(find.textContaining('Strict Wi-Fi/NAT detected'), findsOneWidget);
      expect(engine.ended, isFalse, reason: 'pill must never abort the call');

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(find.textContaining('Strict Wi-Fi/NAT detected'), findsNothing);
    });

    testWidgets('stays hidden once connected directly', (tester) async {
      final container = makeContainer();
      final engine = startedEngine(container, 'room-connected');
      await tester.pump(const Duration(milliseconds: 100));
      final hub = container.read(callEngineHubProvider);
      hub.hasTurn = false;
      engine.phase = CallPhase.connected;
      engine.selectedPairType = 'host/srflx';
      engine.natType = 'symmetric';
      engine.connectingSince =
          DateTime.now().subtract(const Duration(seconds: 30));

      await tester.pumpWidget(app(container, 'room-connected'));
      await tester.pump();
      expect(find.textContaining('Strict Wi-Fi/NAT detected'), findsNothing);
      expect(find.textContaining('Could not connect directly'), findsNothing);
    });

    testWidgets('mic permanent denial surfaces Open App Settings action',
        (tester) async {
      final container = makeContainer();
      var settingsCalls = 0;
      final hub = container.read(callEngineHubProvider);
      // The engine-level permanently-denied path (status seam -> reject ->
      // flag) is covered by the real-zone test above; here we preset the
      // flag on a live engine (widget-test platform channels for WebRTC
      // renderer init never reply) and verify the UI action.
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'room-permdenied',
        incoming: true,
        videoRequested: false,
        initialCallId: 'call-permdenied',
        ringtonePlayer: _FakeRingtone(),
        micPermissionStatusRequester: () async =>
            PermissionStatus.permanentlyDenied,
        appSettingsOpener: () async => settingsCalls++,
      );
      engine.attachView(dioGetter: () => null, onChanged: () {});
      engine.startIfNeeded();
      hub.activeEngine = engine;
      engine.micPermissionPermanentlyDenied = true;

      await tester.pumpWidget(app(container, 'room-permdenied'));
      await tester.pump();
      expect(find.text('Open App Settings'), findsOneWidget);
      await tester.tap(find.text('Open App Settings'));
      await tester.pump();
      expect(settingsCalls, 1);
    });
  });
}
