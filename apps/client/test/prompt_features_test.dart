// Coverage for the follow-up prompt features:
// - GuardedNavButton double-tap lock (Message @user without keyReservation)
// - Activity event parsing (WatchEvent -> "starred a repository")
// - Repository Detail GitHub-mobile rows + latest release card
// - Settings cc @Gaurav-x111 footer -> /repo/Gaurav-x111/gitchat
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gitchat/core/widgets/guarded_nav_button.dart';
import 'package:gitchat/features/code/repo_detail_providers.dart';
import 'package:gitchat/features/code/screens/repo_browser_screen.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/state/github_activity_providers.dart';
import 'package:gitchat/features/explore/widgets/star_button.dart';
import 'package:gitchat/features/settings/screens/settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('GuardedNavButton ignores rapid double-tap', (tester) async {
    final tapped = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GuardedNavButton(
            label: 'Message @bob',
            path: '/messages/dm/bob',
            onNavigate: tapped.add,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Message @bob'));
    await tester.pump();
    await tester.tap(find.text('Message @bob'), warnIfMissed: false);
    await tester.pump();
    expect(tapped, ['/messages/dm/bob']);

    // After cooldown (e.g. returning via back) the button works again.
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('Message @bob'));
    await tester.pump();
    expect(tapped, ['/messages/dm/bob', '/messages/dm/bob']);
  });

  test('ActivityEventItem formats WatchEvent / uses server text', () {
    final server = ActivityEventItem.fromJson({
      'id': 'e1',
      'type': 'WatchEvent',
      'text': 'bob starred a repository',
      'actor': {'login': 'bob', 'avatar_url': 'https://x/bob.png'},
      'repo': {
        'id': 9,
        'name': 'repo-x',
        'full_name': 'carol/repo-x',
        'description': 'Shiny',
        'language': 'Dart',
        'stargazers_count': 42,
        'html_url': 'https://github.com/carol/repo-x',
        'owner': {'login': 'carol', 'avatar_url': 'https://x/carol.png'},
      },
      'created_at': '2026-12-01T10:00:00Z',
    });
    expect(server.text, 'bob starred a repository');
    expect(server.actorLogin, 'bob');
    expect(server.repo!.fullName, 'carol/repo-x');
    expect(server.repo!.stars, 42);
    expect(server.repo!.ownerAvatarUrl, 'https://x/carol.png');

    final fallback = ActivityEventItem.fromJson({
      'id': 'e2',
      'type': 'WatchEvent',
      'actor': {'login': 'dave'},
      'repo': {'name': 'dave/new'},
    });
    expect(fallback.text, 'dave starred a repository');

    final data = GithubActivityData.fromJson({
      'events': [],
      'recommended': [
        {'name': 'pop', 'full_name': 'oss/pop', 'stargazers_count': 9000},
      ],
    });
    expect(data.recommended.single.fullName, 'oss/pop');
    expect(data.recommended.single.stars, 9000);
  });

  testWidgets('StarButton renders STARRED state from provider', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repoStarredProvider.overrideWith((ref, key) async => true),
        ],
        child: const MaterialApp(
          home: Scaffold(body: StarButton(fullName: 'oss/pop')),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('STARRED'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Repo detail: icon rows, actions, latest release', (tester) async {
    badgeFetcherOverride = (url) async =>
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 118 28" width="118" height="28"></svg>';
    addTearDown(() => badgeFetcherOverride = null);
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          githubRepoDetailProvider.overrideWith(
            (ref, key) async => const GithubRepo(
              name: 'gitchat',
              fullName: 'alice/gitchat',
              description: 'Chat about GitHub',
              stars: 123,
              forks: 7,
              language: 'Dart',
              htmlUrl: 'https://github.com/alice/gitchat',
              openIssuesCount: 7,
              watchersCount: 3,
            ),
          ),
          githubRepoReadmeProvider.overrideWith((ref, key) async => '# Hi'),
          repoPullRequestCountProvider.overrideWith((ref, key) async => 4),
          repoLatestReleaseProvider.overrideWith(
            (ref, key) async => LatestRelease(
              tag: 'v1.2.3',
              title: 'Release 1.2.3',
              publishedAt: DateTime.now().subtract(const Duration(days: 2)),
              htmlUrl: 'https://github.com/alice/gitchat/releases/tag/v1.2.3',
            ),
          ),
          repoCommitsProvider.overrideWith(
            (ref, key) async => [
              RepoCommit(
                sha: 'abc1234def',
                message: 'fix: thing\n\nbody',
                authorName: 'Alice',
                authorLogin: 'alice',
                date: DateTime.now().subtract(const Duration(hours: 1)),
              ),
            ],
          ),
          repoWatchingProvider.overrideWith((ref, key) async => false),
          repoStarredProvider.overrideWith((ref, key) async => false),
        ],
        child: const MaterialApp(
          home: RepoBrowserScreen(owner: 'alice', name: 'gitchat'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 1));

    // Header + actions
    expect(find.text('@alice'), findsOneWidget);
    expect(find.text('gitchat'), findsWidgets);
    expect(find.textContaining('123 stars'), findsWidgets);
    expect(find.text('STAR'), findsOneWidget);
    expect(find.text('Fork'), findsOneWidget);
    expect(find.text('Message @alice'), findsOneWidget);

    // Icon rows with counts
    expect(find.text('Issues'), findsOneWidget);
    expect(find.text('7'), findsWidgets);
    expect(find.text('Pull Requests'), findsOneWidget);
    expect(find.text('4'), findsWidgets);
    expect(find.text('Actions'), findsOneWidget);
    expect(find.text('Agents / Bots'), findsOneWidget);
    expect(find.text('Releases'), findsOneWidget);

    // Latest release card
    expect(find.text('v1.2.3'), findsWidgets);
    expect(find.text('Release 1.2.3'), findsOneWidget);

    // Branch / Code / Commits rows
    expect(find.text('Current branch: main'), findsOneWidget);
    expect(find.text('Code'), findsOneWidget);
    expect(find.text('Commits'), findsOneWidget);
    expect(find.textContaining('fix: thing'), findsWidgets);

    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings cc @Gaurav-x111 footer opens repo', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    final router = GoRouter(
      initialLocation: '/settings',
      routes: [
        GoRoute(
          path: '/settings',
          builder: (c, s) => const SettingsScreen(),
        ),
        GoRoute(
          path: '/repo/:owner/:name',
          builder: (c, s) => Scaffold(
            body: Text(
              'REPO ${s.pathParameters['owner']}/${s.pathParameters['name']}',
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    final footer = find.textContaining('@Gaurav-x111');
    expect(footer, findsOneWidget);
    await tester.ensureVisible(footer);
    await tester.pump();
    await tester.tap(footer);
    await tester.pumpAndSettle();

    expect(find.text('REPO Gaurav-x111/gitchat'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
