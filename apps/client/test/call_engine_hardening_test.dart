// Call engine hardening: detached engine lifecycle, idempotent accept,
// stale-terminal guards, HTTP poll safety net, permission degradation,
// diagnostics redaction.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:gitchat/features/call/call_engine_controller.dart';
import 'package:gitchat/features/call/call_state_machine.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/di/providers.dart';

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

  group('hub accept idempotency + stale guards', () {
    test('duplicate claimAccept is a safe no-op after the first', () {
      final hub = CallEngineHub();
      expect(hub.claimAccept('call-1'), isTrue);
      expect(hub.claimAccept('call-1'), isFalse);
      hub.markTerminal('call-1');
      expect(hub.claimAccept('call-1'), isFalse);
    });

    test('stale terminal echoes for a previous callId are ignored', () {
      final hub = CallEngineHub();
      hub.activeCallId = 'call-new';
      expect(hub.shouldIgnoreTerminal('call-old'), isTrue);
      expect(hub.shouldIgnoreTerminal('call-new'), isFalse);
      hub.markTerminal('call-new');
      expect(hub.shouldIgnoreTerminal('call-new'), isTrue);
    });

    test('terminal LRU is bounded at 50', () {
      final hub = CallEngineHub();
      for (var i = 0; i < 60; i++) {
        hub.markTerminal('t-$i');
      }
      expect(hub.terminalIds.length, 50);
      expect(hub.terminalIds.first, 't-10');
      expect(hub.terminalIds.last, 't-59');
    });

    test('pending accept intent expires after 45s', () {
      final hub = CallEngineHub();
      hub.recordPendingAccept('c1', nowMs: 1000);
      expect(hub.consumePendingAccept(nowMs: 2000)?.callId, 'c1');
      hub.recordPendingAccept('c2', nowMs: 1000);
      expect(hub.consumePendingAccept(nowMs: 1000 + 46000), isNull);
    });
  });

  group('poll decoding', () {
    test('filters own-role ICE, advances lastIceId, surfaces answer/end', () {
      final fx = decodeCallPoll(
        <String, dynamic>{
          'state': 'connecting',
          'answerSdp': 'v=0 answer',
          'hasTurn': true,
          'lastIceId': 5,
          'iceCandidates': <dynamic>[
            <String, dynamic>{
              'id': 3,
              'role': 'callee',
              'candidate': <String, dynamic>{'candidate': 'candidate:peer'},
            },
            <String, dynamic>{
              'id': 5,
              'role': 'caller',
              'candidate': <String, dynamic>{'candidate': 'candidate:mine'},
            },
          ],
        },
        myRole: 'caller',
        lastIceId: 0,
      );
      expect(fx.answerSdp, 'v=0 answer');
      expect(fx.remoteIce.single.candidate['candidate'], 'candidate:peer');
      expect(fx.lastIceId, 5);
      expect(fx.hasTurn, isTrue);
    });

    test('poll detects rejected/ended while WS is down', () async {
      final hub = CallEngineHub();
      final signals = <Map<String, dynamic>>[];
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r1',
        incoming: false,
        videoRequested: false,
        initialCallId: 'call-poll',
        events: const Stream<Map<String, dynamic>>.empty(),
        sessionLoader: (id, since) async => <String, dynamic>{
          'state': 'ended',
          'endReason': 'rejected',
          'iceCandidates': <dynamic>[],
          'lastIceId': 0,
        },
        signalSender: (body) async {
          signals.add(body);
          return <String, dynamic>{'ok': true};
        },
      );
      engine.callId = 'call-poll';
      hub.activeCallId = 'call-poll';
      String? remoteMsg;
      engine.attachView(
        dioGetter: () => null,
        onRemoteEnd: (m) => remoteMsg = m,
        onChanged: () {},
      );
      await engine.pollNow();
      expect(engine.ended, isTrue);
      expect(engine.endReason, 'rejected');
      expect(remoteMsg, contains('declined'));
      expect(hub.isTerminal('call-poll'), isTrue);
    });
  });

  group('ICE buffering order', () {
    test('candidates wait for remote description, then flush in order', () {
      final buffer = IceCandidateBuffer<String>();
      expect(buffer.add('ice-1'), isEmpty);
      expect(buffer.add('ice-2'), isEmpty);
      expect(buffer.markRemoteDescriptionSet(), ['ice-1', 'ice-2']);
      expect(buffer.add('ice-3'), ['ice-3']);
    });
  });

  group('diagnostics', () {
    test('snapshot warns when hasTurn is false; copy redacts secrets', () {
      final hub = CallEngineHub();
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r1',
        incoming: false,
        videoRequested: false,
      );
      final snap = engine.snapshot();
      expect(snap.hasTurn, isFalse);
      expect(snap.describe(), contains('No TURN server'));
      hub.diagnostics.record('offer rx sdp=v=0 alongtailtoken1234567890abcdefghij');
      hub.diagnostics
          .record('auth Bearer abcdefghijklmnopqrstuvwxyz0123456789');
      final copy = hub.diagnostics.copyText(snap.describe());
      expect(copy, isNot(contains('abcdefghijklmnopqrstuvwxyz0123456789')));
      expect(copy, isNot(contains('longtailtoken1234567890abcdefghij')));
    });
  });

  group('engine permission paths', () {
    test('ringtone stop is recorded BEFORE audio configuration', () async {
      final hub = CallEngineHub();
      final ringtone = _RecordingRingtone();
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r1',
        incoming: false,
        videoRequested: false,
        ringtonePlayer: ringtone,
        micPermissionRequester: () async => false,
      );
      engine.attachView(dioGetter: () => null, onChanged: () {});
      engine.startIfNeeded();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final events = hub.diagnostics.events;
      final stopIdx =
          events.indexWhere((e) => e.contains('ringtone.stop'));
      final configIdx =
          events.indexWhere((e) => e.contains('audio.config'));
      expect(stopIdx, greaterThanOrEqualTo(0));
      expect(configIdx, greaterThan(stopIdx));
      expect(ringtone.calls, contains('stop'));
    });

    test('mic denial on incoming call rejects with permission_denied',
        () async {
      final hub = CallEngineHub();
      final signals = <Map<String, dynamic>>[];
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r1',
        incoming: true,
        videoRequested: false,
        initialCallId: 'call-mic',
        ringtonePlayer: _RecordingRingtone(),
        micPermissionRequester: () async => false,
        signalSender: (body) async {
          signals.add(body);
          return <String, dynamic>{'ok': true};
        },
      );
      engine.attachView(dioGetter: () => null, onChanged: () {});
      engine.startIfNeeded();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(
        signals.any(
          (s) =>
              s['type'] == 'call.reject' &&
              s['end_reason'] == 'permission_denied',
        ),
        isTrue,
      );
      expect(engine.mediaError, isNotNull);
    });

    test('camera denial on a video call degrades to audio-only', () async {
      final hub = CallEngineHub();
      String? notice;
      final engine = CallSessionEngine(
        hub: hub,
        username: 'bob',
        roomId: 'r1',
        incoming: false,
        videoRequested: true,
        ringtonePlayer: _RecordingRingtone(),
        micPermissionRequester: () async => true,
        cameraPermissionRequester: () async => false,
      );
      engine.attachView(
        dioGetter: () => null,
        onChanged: () {},
        onMediaNotice: (m) => notice = m,
      );
      engine.startIfNeeded();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(engine.effectiveVideo, isFalse);
      expect(notice, contains('audio-only'));
      expect(
        hub.diagnostics.events
            .any((e) => e.contains('camera denied')),
        isTrue,
      );
    });
  });

  testWidgets('CallScreen disposal does not terminate the active engine',
      (tester) async {
    final signals = <Map<String, dynamic>>[];
    final container = ProviderContainer(overrides: [
      githubFollowingProvider
          .overrideWith((ref) async* { yield const <FollowingUser>[]; }),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: CallScreen(
            username: 'bob',
            roomId: 'room-dispose',
            jwtToken: 'token',
            video: false,
            signalSender: (body) async {
              signals.add(body);
              return <String, dynamic>{'ok': true};
            },
            events: const Stream<Map<String, dynamic>>.empty(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    final hub = container.read(callEngineHubProvider);
    final engine = hub.activeEngine;
    expect(engine, isNotNull);
    expect(engine!.ended, isFalse);

    // Rebuild the tree without the CallScreen (route transition/dispose).
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));

    expect(engine.ended, isFalse);
    expect(
      signals.any((s) => s['type'] == 'call.hangup'),
      isFalse,
      reason: 'disposal must never hang up a live call',
    );
    expect(
      hub.diagnostics.events
          .any((e) => e.contains('view detached')),
      isTrue,
    );
  });
}
