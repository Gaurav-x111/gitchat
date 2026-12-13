// Phase 3 UI: Bots section (no @github), bot thread screen (bridged badge,
// no call/invite actions, stubbed command snackbar), settings link/mute,
// and suggestion-field retirement of slash commands in human chats.
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/core/widgets/suggestion_field.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/features/bots/bot_providers.dart';
import 'package:gitchat/features/bots/screens/bot_thread_screen.dart';
import 'package:gitchat/features/bots/widgets/bot_thread_tile.dart';
import 'package:gitchat/features/bots/widgets/git_hub_bots_settings.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/core/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

Future<ProviderContainer> _container(AppDatabase db, BotApiHandler handler) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'access_token': 'test-jwt',
    'username': 'alice',
    'auth_kind': 'github',
    'github_id': 1001,
  });
  final prefs = await SharedPreferences.getInstance();
  final socket = FakeBotSocket();
  final container = ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
    appDatabaseProvider.overrideWithValue(db),
    dioClientProvider.overrideWithValue(fakeDioClient(handler)),
    botSocketConnectorProvider.overrideWithValue((uri) => socket),
  ]);
  return container;
}

Widget _app(Widget child, Brightness brightness) => MaterialApp(
      theme: ThemeData(
        brightness: brightness,
        scaffoldBackgroundColor: brightness == Brightness.dark
            ? AppColors.dark.bgCanvas
            : AppColors.light.bgCanvas,
      ),
      home: Scaffold(body: child),
    );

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
        unreadCount: const Value(2),
        lastMessageAt: const Value(1700000001000),
        createdAt: 1700000000000,
      ));
  await db.into(db.botMessages).insert(BotMessagesCompanion.insert(
        id: 'msg-1',
        threadId: 'thread-1',
        botLogin: 'dependabot[bot]',
        repoFullName: 'alice/repo',
        kind: 'pr_opened',
        title: const Value('Bump lodash to 4.17.21'),
        url: const Value('https://github.com/alice/repo/pull/7'),
        number: const Value(7),
        state: const Value('open'),
        bodyMd: const Value('Bumps lodash.'),
        metaJson: const Value('{"additions": 2, "deletions": 2}'),
        actionsJson: const Value(
            '[{"id":"rebase","label":"Rebase","command":"rebase","destructive":false},'
            '{"id":"merge","label":"Merge","command":"merge","destructive":true}]'),
        githubEventId: const Value('delivery-1'),
        createdAt: 1700000001000,
      ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bots section shows bot threads and no @github bot', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seedThread(db);
    final container = await _container(db, (options) => {
          'threads': <dynamic>[],
          'messages': <dynamic>[],
          'next_cursor': null,
          'repos': <dynamic>[],
        });
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _app(
          const SingleChildScrollView(
            child: BotsSection(colors: AppColors.dark, autoExpand: true),
          ),
          Brightness.dark,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();

    expect(find.text('Bots'), findsOneWidget);
    expect(find.text('Bridged GitHub Activity'), findsOneWidget);
    expect(find.text('Dependabot'), findsOneWidget);
    expect(find.text('alice/repo'), findsOneWidget);
    expect(find.text('@github'), findsNothing);
    expect(find.text('/repos'), findsNothing);
    expect(find.text('/workflows'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BotThreadScreen: bridged badge, no calls/invite, chip snackbar', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seedThread(db);
    final container = await _container(db, (options) => {
          'threads': [botThreadJson()],
          'messages': [botMessageJson()],
          'next_cursor': null,
          'repos': <dynamic>[],
        });
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          home: const BotThreadScreen(threadId: 'thread-1'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();

    expect(find.text('Bridged GitHub Activity'), findsOneWidget);
    expect(find.text('Dependabot'), findsWidgets);
    expect(find.text('alice/repo'), findsWidgets);
    expect(find.byIcon(Icons.call_outlined), findsNothing);
    expect(find.byIcon(Icons.videocam_outlined), findsNothing);
    expect(find.text('Copy Invite'), findsNothing);
    expect(find.text('Bump lodash to 4.17.21'), findsOneWidget);
    expect(find.text('Rebase'), findsOneWidget);
    expect(find.text('Merge'), findsOneWidget);

    // Merge is destructive: confirmation sheet appears first (Phase 4).
    await tester.tap(find.text('Merge'));
    await tester.pumpAndSettle();
    expect(find.text('Merge pull request'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Merge pull request'), findsNothing);
    expect(
      find.text('Command execution will be enabled in Phase 4'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('SuggestionField: no slash-command bot suggestions in human chats', (tester) async {
    final container = ProviderContainer(overrides: [
      githubFollowingProvider.overrideWith((ref) async* { yield const <FollowingUser>[]; }),
      githubUserSearchProvider.overrideWith(
        (ref, query) async => const <FollowingUser>[],
      ),
    ]);
    addTearDown(container.dispose);
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Scaffold(body: SuggestionField(controller: controller)),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(find.byType(TextField), '/re');
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('/repos'), findsNothing);
    expect(find.text('/help'), findsNothing);

    await tester.enterText(find.byType(TextField), '@git');
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('@github'), findsNothing);
  });

  testWidgets('Settings: linked repos, mute toggle, unlink', (tester) async {
    tester.view.physicalSize = const Size(420, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    var linked = true;
    final requests = <String>[];
    final container = await _container(db, (options) {
      requests.add('${options.method} ${options.path}');
      if (options.path == '/bots/repos' && options.method == 'GET') {
        return {
          'repos': linked
              ? [
                  {
                    'id': 'link-1',
                    'user_id': 'u-alice',
                    'installation_id': 4242,
                    'repo_id': 123,
                    'repo_full_name': 'alice/repo',
                    'added_at': 1700000000000,
                  }
                ]
              : <dynamic>[],
        };
      }
      if (options.path.startsWith('/bots/repos/') && options.method == 'DELETE') {
        linked = false;
        return {'ok': true, 'removed': 1};
      }
      return {'threads': <dynamic>[], 'repos': <dynamic>[]};
    });
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: _app(
          const SingleChildScrollView(
            child: GitHubBotsSettings(colors: AppColors.light),
          ),
          Brightness.light,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();

    expect(find.text('Linked repositories'), findsOneWidget);
    expect(find.text('alice/repo'), findsOneWidget);
    expect(find.text('Dependabot'), findsOneWidget);
    expect(find.text('GitHub Copilot'), findsOneWidget);
    expect(find.text('Notification digest'), findsOneWidget);

    // Toggle Dependabot mute (first bot-mute switch with that semantics).
    final dependabotSwitch = find.byWidgetPredicate((w) {
      if (w is Switch) return true;
      return false;
    });
    expect(dependabotSwitch, findsWidgets);
    // Repo mute switch is first; bot switches follow. Tap the Dependabot one
    // by locating its row label first.
    await tester.ensureVisible(find.text('Dependabot').last);
    await tester.pump();
    final switches = find.byType(Switch).evaluate().toList();
    // switches: [repo, dependabot, copilot, actions, renovate]
    await tester.tap(find.byWidget(switches[1].widget));
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      container.read(botPreferencesProvider).isBotMuted('dependabot[bot]'),
      isTrue,
    );

    // Unlink the repository.
    await tester.tap(find.byIcon(Icons.link_off_outlined));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();
    expect(requests.any((r) => r.startsWith('DELETE /bots/repos/')), isTrue);
    expect(find.text('alice/repo'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
