import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/di/providers.dart';

Widget _scoped(Widget child) => ProviderScope(
      overrides: [
        githubFollowingProvider
            .overrideWith((ref) async* { yield const <FollowingUser>[]; }),
      ],
      child: MaterialApp(home: child),
    );

void main() {
  testWidgets('Video call renders with camera controls',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      _scoped(const CallScreen(
          username: 'testuser',
          roomId: 'test-room-123',
          jwtToken: 'fake-jwt-token',
          video: true,
        )),
    );

    expect(find.byType(CallScreen), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Add person'), findsOneWidget);
    expect(find.text('End call'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
  });

  testWidgets('Audio call has no camera control or video preview',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      _scoped(const CallScreen(
          username: 'testuser',
          roomId: 'test-room-123',
          jwtToken: 'fake-jwt-token',
        )),
    );

    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Camera'), findsNothing);
    expect(find.text('Add person'), findsOneWidget);
    expect(find.text('End call'), findsOneWidget);
  });

  testWidgets('Call screen bottom buttons are tappable',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      _scoped(const CallScreen(
          username: 'user1',
          roomId: 'room1',
          jwtToken: 'token',
          video: true,
        )),
    );

    await tester.tap(find.text('Mute'));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Camera'));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Add person'));
    await tester.pumpAndSettle();
    // Dismiss the add-person sheet via its barrier.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('End call'));
    await tester.pump(const Duration(milliseconds: 100));
    // Let the bounded async teardown timer fire so no timers leak.
    await tester.pump(const Duration(seconds: 4));

    expect(true, isTrue);
  });
}
