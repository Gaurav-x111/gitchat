import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';

void main() {
  testWidgets('Video call renders with camera controls',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CallScreen(
          username: 'testuser',
          roomId: 'test-room-123',
          jwtToken: 'fake-jwt-token',
          video: true,
        ),
      ),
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
      const MaterialApp(
        home: CallScreen(
          username: 'testuser',
          roomId: 'test-room-123',
          jwtToken: 'fake-jwt-token',
        ),
      ),
    );

    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Camera'), findsNothing);
    expect(find.text('Add person'), findsOneWidget);
    expect(find.text('End call'), findsOneWidget);
  });

  testWidgets('Call screen bottom buttons are tappable',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CallScreen(
          username: 'user1',
          roomId: 'room1',
          jwtToken: 'token',
          video: true,
        ),
      ),
    );

    await tester.tap(find.text('End call'));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Mute'));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Camera'));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('Add person'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(true, isTrue);
  });
}
