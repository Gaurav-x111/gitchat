import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';

void main() {
  testWidgets('Call screen renders without crashing',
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

    // Verify the screen loads
    expect(find.byType(CallScreen), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);

    // Look for bottom control buttons
    expect(find.text('Mute'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Add person'), findsOneWidget);
    expect(find.text('End call'), findsOneWidget);

    // Look for top bar text
    expect(find.text('Call'), findsOneWidget);
  });

  testWidgets('Call screen bottom buttons are tappable',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CallScreen(
          username: 'user1',
          roomId: 'room1',
          jwtToken: 'token',
        ),
      ),
    );

    // Tap End call button
    await tester.tap(find.text('End call'));
    await tester.pump(const Duration(milliseconds: 100));

    // Tap Mute button
    await tester.tap(find.text('Mute'));
    await tester.pump(const Duration(milliseconds: 100));

    // Tap Camera button
    await tester.tap(find.text('Camera'));
    await tester.pump(const Duration(milliseconds: 100));

    // Tap Add person button
    await tester.tap(find.text('Add person'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(true, isTrue);
  });
}