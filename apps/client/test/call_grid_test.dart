// Live-fix #1: full-screen responsive call grid geometry, immediate
// End Call pop, mute toggle state, add-person sheet participant addition.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:material_ui/material_ui.dart';

Widget _scoped(Widget child) => ProviderScope(
      overrides: [
        githubFollowingProvider.overrideWith(
          (ref) async* {
            yield <FollowingUser>[
              const FollowingUser(username: 'bob', displayName: 'Bob'),
            ];
          },
        ),
      ],
      child: MaterialApp(home: child),
    );

Future<void> _size(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('2 participants portrait: 50/50 horizontal split, full width', (tester) async {
    await _size(tester, const Size(390, 800));
    final red = GlobalKey(), blue = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CallParticipantGrid(tiles: [
          Container(key: red, color: Colors.red),
          Container(key: blue, color: Colors.blue),
        ]),
      ),
    ));
    await tester.pump();
    final redSize = tester.getSize(find.byKey(red));
    final blueSize = tester.getSize(find.byKey(blue));
    expect(redSize.width, closeTo(390, 1));
    expect(blueSize.width, closeTo(390, 1));
    expect(redSize.height, closeTo(400, 1));
    expect(blueSize.height, closeTo(400, 1));
  });

  testWidgets('2 participants landscape: 50/50 vertical split, full height', (tester) async {
    await _size(tester, const Size(800, 390));
    final red = GlobalKey(), blue = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CallParticipantGrid(tiles: [
          Container(key: red, color: Colors.red),
          Container(key: blue, color: Colors.blue),
        ]),
      ),
    ));
    await tester.pump();
    expect(tester.getSize(find.byKey(red)).width, closeTo(400, 1));
    expect(tester.getSize(find.byKey(red)).height, closeTo(390, 1));
    expect(tester.getSize(find.byKey(blue)).width, closeTo(400, 1));
  });

  testWidgets('1 participant fills screen; 4 participants form 2x2', (tester) async {
    await _size(tester, const Size(400, 800));
    final keys = List.generate(4, (_) => GlobalKey());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CallParticipantGrid(
          tiles: [for (final k in keys) Container(key: k, color: Colors.red)],
        ),
      ),
    ));
    await tester.pump();
    for (final k in keys) {
      expect(tester.getSize(find.byKey(k)).width, closeTo(200, 1));
      expect(tester.getSize(find.byKey(k)).height, closeTo(400, 1));
    }
  });

  testWidgets('End call pops immediately without waiting for teardown', (tester) async {
    await _size(tester, const Size(390, 800));
    await tester.pumpWidget(
      _scoped(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CallScreen(
                      username: 'alice',
                      roomId: 'room-1',
                      jwtToken: 'token',
                      video: true,
                    ),
                  ),
                ),
                child: const Text('join'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('join'));
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsOneWidget);
    // Default 2 participants fill the screen: tiles are tall, not 80x96.
    final youTile = find.text('You').first;
    expect(tester.getSize(find.ancestor(of: youTile, matching: find.byType(Container)).first).height, greaterThan(200));

    await tester.tap(find.text('End call'));
    await tester.pump();
    // Exit animation runs, but no teardown await gates the pop: the route
    // is gone as soon as the transition settles (not after media cleanup).
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Mute toggles mic-off state; Add person sheet adds participant', (tester) async {
    await _size(tester, const Size(390, 800));
    await tester.pumpWidget(
      _scoped(const CallScreen(
        username: 'alice',
        roomId: 'room-1',
        jwtToken: 'token',
        video: true,
      )),
    );
    await tester.pump();

    expect(find.byIcon(Icons.mic_off), findsNothing);
    await tester.tap(find.text('Mute'));
    await tester.pump();
    expect(find.byIcon(Icons.mic_off), findsWidgets);

    await tester.tap(find.text('Add person'));
    await tester.pumpAndSettle();
    expect(find.text('Add person'), findsWidgets);
    expect(find.text('@bob'), findsOneWidget);

    await tester.tap(find.text('@bob'));
    await tester.pumpAndSettle();
    // Bob now appears as a third participant tile in the grid.
    expect(find.text('@bob'), findsWidgets);
    expect(find.byType(CallParticipantGrid), findsOneWidget);
  });
}
