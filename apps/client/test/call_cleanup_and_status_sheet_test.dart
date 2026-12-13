// (1) Call-end media release order, (2) Chat status sheet keyboard overflow.
import 'package:flutter/material.dart' hide ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart' as mui;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/profile/widgets/chat_status_sheet.dart';

class _FakeTrack implements MediaStreamTrack {
  _FakeTrack(this.name, this.log);
  final String name;
  final List<String> log;
  bool _enabled = true;
  bool stopped = false;

  @override
  bool get enabled => _enabled;

  @override
  set enabled(bool value) {
    _enabled = value;
    log.add('$name.enabled=$value');
  }

  @override
  Future<void> stop() async {
    stopped = true;
    log.add('$name.stop');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStream implements MediaStream {
  _FakeStream(this.name, this.tracks, this.log);
  final String name;
  final List<MediaStreamTrack> tracks;
  final List<String> log;
  bool disposed = false;

  @override
  List<MediaStreamTrack> getTracks() => tracks;

  @override
  Future<void> dispose() async {
    disposed = true;
    log.add('$name.dispose');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePeerConnection implements RTCPeerConnection {
  _FakePeerConnection(this.log);
  final List<String> log;

  @override
  Future<void> close() async => log.add('pc.close');

  @override
  Future<void> dispose() async => log.add('pc.dispose');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('cleanupCallMedia', () {
    test('stops+disables every local track before disposing anything, in order',
        () async {
      final log = <String>[];
      final mic = _FakeTrack('mic', log);
      final cam = _FakeTrack('cam', log);
      final remoteTrack = _FakeTrack('remote', log);
      final local = _FakeStream('local', [mic, cam], log);
      final remote = _FakeStream('remote', [remoteTrack], log);
      final pc = _FakePeerConnection(log);
      bool? speaker;
      var callkitEnded = false;

      await cleanupCallMedia(
        localStream: local,
        remoteStream: remote,
        peerConnection: pc,
        setSpeakerphoneOn: (on) async {
          speaker = on;
          log.add('speaker=$on');
        },
        endAllCalls: () async {
          callkitEnded = true;
          log.add('callkit.endAllCalls');
        },
      );

      // Every local track disabled then stopped; streams disposed.
      expect(mic.stopped, isTrue);
      expect(cam.stopped, isTrue);
      expect(mic.enabled, isFalse);
      expect(local.disposed, isTrue);
      expect(remoteTrack.stopped, isTrue);
      expect(remote.disposed, isTrue);
      expect(speaker, isFalse);
      expect(callkitEnded, isTrue);

      // Exact teardown order: local tracks -> local dispose -> remote
      // tracks -> remote dispose -> pc close -> pc dispose -> speaker
      // reset -> CallKit dismissal.
      int idxOf(String entry) => log.indexOf(entry);
      expect(idxOf('mic.enabled=false'), lessThan(idxOf('mic.stop')));
      expect(idxOf('cam.stop'), lessThan(idxOf('local.dispose')));
      expect(idxOf('local.dispose'), lessThan(idxOf('remote.stop')));
      expect(idxOf('remote.dispose'), lessThan(idxOf('pc.close')));
      expect(idxOf('pc.close'), lessThan(idxOf('pc.dispose')));
      expect(idxOf('pc.dispose'), lessThan(idxOf('speaker=false')));
      expect(idxOf('speaker=false'),
          lessThan(idxOf('callkit.endAllCalls')));
    });

    test('tolerates all-null inputs (dispose safety guard path)', () async {
      var speakerCalled = false;
      await cleanupCallMedia(
        setSpeakerphoneOn: (_) async => speakerCalled = true,
        endAllCalls: () async {},
      );
      expect(speakerCalled, isTrue);
    });
  });

  group('ChatStatusSheet keyboard', () {
    testWidgets(
        'with viewInsets.bottom=300 renders without overflow exception',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: mui.MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(400, 640),
                viewInsets: EdgeInsets.only(bottom: 300),
              ),
              child: const mui.Scaffold(
                body: ChatStatusSheet(username: 'alice'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Chat status'), findsOneWidget);
      // Buttons remain reachable (scrollable into view), not overflowed.
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('CLEAR STATUS'), findsOneWidget);
    });

  });
}
