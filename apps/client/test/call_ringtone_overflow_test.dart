// Regression: (1) audioplayers IllegalStateException during ringback must
// never fail call startup or render an error banner/stack trace;
// (2) CallScreen participant tiles + control labels must not overflow at
// 360x780; (3) inline notification Reply must post and cancel the
// notification so Android's reply spinner stops.
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/core/notifications/push_notification_service.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:material_ui/material_ui.dart';

class _ThrowingRingtone implements RingtonePlayer {
  int plays = 0;
  int stops = 0;

  Object _boom() => PlatformException(
        code: 'AndroidAudioError',
        message: 'IllegalStateException: MediaPlayerWrapper.prepare',
      );

  @override
  Future<void> playLoop() async {
    plays++;
    throw _boom();
  }

  @override
  Future<void> stop() async {
    stops++;
    throw _boom();
  }

  @override
  Future<void> dispose() async => throw _boom();
}

Widget _scoped(Widget child) => ProviderScope(
      overrides: [
        githubFollowingProvider.overrideWith(
          (ref) async* {
            yield const <FollowingUser>[];
          },
        ),
      ],
      child: MaterialApp(home: child),
    );

Future<void> _size360x780(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets(
      'ringback PlatformException does not fail startup or show a banner',
      (tester) async {
    await _size360x780(tester);
    final ringtone = _ThrowingRingtone();
    await tester.pumpWidget(_scoped(CallScreen(
      username: 'andsnap',
      roomId: 'room-1',
      jwtToken: 'token',
      video: true,
      ringtonePlayer: ringtone,
    )));
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));

    expect(find.byType(CallScreen), findsOneWidget);
    expect(ringtone.plays, greaterThanOrEqualTo(1));
    // No ringtone error text, no raw exception/stack trace on screen.
    expect(find.textContaining('Ringtone unavailable'), findsNothing);
    expect(find.textContaining('IllegalStateException'), findsNothing);
    expect(find.textContaining('PlatformException'), findsNothing);
    expect(find.textContaining('AndroidAudioError'), findsNothing);
    expect(tester.takeException(), isNull);
    // End the call so the serialized teardown (also throwing) runs clean.
    await tester.tap(find.text('End call'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact 360x780: both tiles render, zero overflow, labels fit',
      (tester) async {
    await _size360x780(tester);
    await tester.pumpWidget(_scoped(const CallScreen(
      username: 'andsnap',
      roomId: 'room-1',
      jwtToken: 'token',
      video: true,
    )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('You'), findsWidgets);
    expect(find.text('@andsnap'), findsWidgets);
    for (final label in ['Mute', 'Camera', 'Flip', 'Speaker', 'Invite', 'End call']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // A RenderFlex overflow would surface here as a FlutterError.
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('End call'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  test('inline reply posts then cancels the notification (spinner stops)',
      () async {
    final posted = <String>[];
    final cancelled = <int>[];
    final response = NotificationResponse(
      notificationResponseType: NotificationResponseType.selectedNotificationAction,
      id: 4242,
      actionId: kReplyActionId,
      input: 'hi back',
      payload: encodeNotificationPayload(
        senderLogin: 'andsnap',
        senderId: 'u-andsnap',
        messageId: 'm-1',
      ),
    );
    final ok = await processNotificationResponse(
      response,
      postReply: (text, sender) async {
        posted.add('$sender:$text');
        return true;
      },
      cancelNotification: (id) async => cancelled.add(id),
    );
    expect(ok, isTrue);
    expect(posted, ['andsnap:hi back']);
    expect(cancelled, contains(4242));
  });

  test('inline reply cancels even when the post fails', () async {
    final cancelled = <int>[];
    final response = NotificationResponse(
      notificationResponseType: NotificationResponseType.selectedNotificationAction,
      id: 99,
      actionId: kReplyActionId,
      input: 'will fail',
      payload: encodeNotificationPayload(senderLogin: 'bob', messageId: 'm-2'),
    );
    final ok = await processNotificationResponse(
      response,
      postReply: (text, sender) async => throw Exception('offline'),
      cancelNotification: (id) async => cancelled.add(id),
    );
    expect(ok, isFalse);
    expect(cancelled, contains(99));
  });
}
