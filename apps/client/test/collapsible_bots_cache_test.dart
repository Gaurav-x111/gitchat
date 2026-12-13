// Collapsible BotsSection (collapsed by default, arrow toggle, persisted,
// auto-expand on Bots pill) + cache-first Explore/activity providers.
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/core/theme/app_theme.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/features/bots/bot_providers.dart';
import 'package:gitchat/features/bots/widgets/bot_thread_tile.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/state/github_activity_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

Future<ProviderContainer> _container(
  AppDatabase db,
  SharedPreferences prefs,
) async {
  final socket = FakeBotSocket();
  final container = ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
    appDatabaseProvider.overrideWithValue(db),
    dioClientProvider.overrideWithValue(fakeDioClient((options) => {
          'threads': <dynamic>[],
          'items': <dynamic>[],
          'messages': <dynamic>[],
          'repos': <dynamic>[],
          'posts': <dynamic>[],
          'events': <dynamic>[],
          'recommended': <dynamic>[],
        })),
    botSocketConnectorProvider.overrideWithValue((uri) => socket),
  ]);
  return container;
}

Future<SharedPreferences> _prefs([Map<String, Object> extra = const {}]) async {
  SharedPreferences.setMockInitialValues({
    'access_token': 'test-jwt',
    'username': 'alice',
    'auth_kind': 'github',
    'github_id': 1001,
    ...extra,
  });
  return SharedPreferences.getInstance();
}

Future<void> _seedThread(AppDatabase db) async {
  await db.into(db.bots).insert(BotsCompanion.insert(
        login: 'dependabot[bot]',
        displayName: 'Dependabot',
        createdAt: 1700000000000,
      ));
  await db.into(db.botThreads).insert(BotThreadsCompanion.insert(
        id: 'thread-1',
        username: 'alice',
        repoId: 123,
        repoFullName: 'alice/repo',
        botLogin: 'dependabot[bot]',
        unreadCount: const Value(3),
        lastMessageAt: const Value(1700000001000),
        createdAt: 1700000000000,
      ));
}

Widget _app(ProviderContainer container, {bool autoExpand = false}) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: SingleChildScrollView(
            child: BotsSection(colors: AppColors.dark, autoExpand: autoExpand),
          ),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('BotsSection starts collapsed, toggles, persists expansion',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seedThread(db);
    final prefs = await _prefs();
    final container = await _container(db, prefs);
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    // Collapsed: header + summary only, no thread rows filling the screen.
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
    expect(find.text('Bots'), findsOneWidget);
    expect(find.text('Bridged GitHub Activity'), findsOneWidget);
    expect(find.text('1 threads'), findsOneWidget);
    expect(find.text('3 unread'), findsOneWidget);
    expect(find.text('Dependabot'), findsNothing);
    expect(tester.takeException(), isNull);

    // Expand via the arrow button.
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
    expect(find.text('Dependabot'), findsOneWidget);
    expect(find.text('alice/repo'), findsOneWidget);
    expect(prefs.getBool('bots_section_expanded'), isTrue);

    // Collapse via the arrow button again.
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
    expect(find.text('Dependabot'), findsNothing);
    expect(prefs.getBool('bots_section_expanded'), isFalse);

    // Re-expand, remount: persisted preference restores expanded state.
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpWidget(_app(container));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
    expect(find.text('Dependabot'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BotsSection auto-expands when Bots pill selects it',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seedThread(db);
    final prefs = await _prefs();
    final container = await _container(db, prefs);
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);

    // Same widget, autoExpand flips true (filter All -> Bots).
    await tester.pumpWidget(_app(container, autoExpand: true));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
    expect(find.text('Dependabot'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Explore feed seeds cached posts synchronously (cache-first)', () async {
    final cachedPost = {
      'id': 'cached-1',
      'author_username': 'carol',
      'body': 'cached post body',
      'created_at': '2026-12-01T10:00:00Z',
      'like_count': 5,
      'comment_count': 2,
    };
    final prefs = await _prefs({
      'local_explore_posts_v1': jsonEncode([cachedPost]),
    });
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = await _container(db, prefs);
    addTearDown(container.dispose);

    // First read: snapshot is already the state, no loading gate.
    final state = container.read(exploreFeedNotifierProvider);
    expect(state.posts.map((p) => p.id), contains('cached-1'));
    expect(state.isLoading, isFalse);
  });

  test('Activity provider seeds cached snapshot synchronously', () async {
    final prefs = await _prefs({
      'github_activity_snapshot_v1': jsonEncode({
        'events': [
          {
            'id': 'e1',
            'type': 'WatchEvent',
            'text': 'bob starred a repository',
            'actor': {'login': 'bob'},
            'repo': {'name': 'repo-x', 'full_name': 'carol/repo-x'},
            'created_at': '2026-12-01T10:00:00Z',
          },
        ],
        'recommended': [],
      }),
    });
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = await _container(db, prefs);
    addTearDown(container.dispose);

    final value = container.read(githubActivityProvider);
    expect(value.hasValue, isTrue);
    expect(value.value!.events.single.text, 'bob starred a repository');
  });
}
