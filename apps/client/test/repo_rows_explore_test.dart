// Explore 360dp single-line segment labels + clean header contract (no inline
// composer, no Timeline/Masonry toggle, Trending Repositories only inside the
// Activity tab), and Repository Detail rows opening their sheets (Releases+APK,
// Issues, Pull Requests, Actions, Agents/Bots, Branch switch, Commits).
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/features/bots/bot_providers.dart';
import 'package:gitchat/features/code/screens/repo_browser_screen.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/screens/explore_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

Future<SharedPreferences> _prefs() async {
  SharedPreferences.setMockInitialValues({
    'access_token': 'test-jwt',
    'username': 'alice',
    'auth_kind': 'github',
    'github_id': 1001,
  });
  return SharedPreferences.getInstance();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Explore clean header: labels one line, no composer/toggle, '
      'Trending only on Activity', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final prefs = await _prefs();
    final dio = fakeDioClient((options) => {
          'posts': <dynamic>[],
          'total': 0,
          'events': <dynamic>[],
          'recommended': <dynamic>[],
        });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          dioClientProvider.overrideWithValue(dio),
        ],
        child: const MaterialApp(home: ExploreScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    final mentions = tester.widget<Text>(find.text('Mentions'));
    expect(mentions.maxLines, 1);
    expect(mentions.softWrap, isFalse);
    expect(mentions.overflow, TextOverflow.ellipsis);
    expect(mentions.style!.fontSize, 12.5);

    // No inline composer: the FAB is the single create-post trigger.
    expect(find.text('Share code, images, GIFs, or updates...'), findsNothing);
    expect(find.byTooltip('Create post'), findsOneWidget);

    // No Timeline/Masonry layout toggle; Feed renders in Timeline by default.
    expect(find.text('Timeline'), findsNothing);
    expect(find.text('Masonry'), findsNothing);
    expect(find.text('Nothing here yet'), findsOneWidget);

    // Trending Repositories is not in the main Explore header.
    expect(find.text('Trending Repositories'), findsNothing);

    // It lives only inside the Activity tab.
    await tester.tap(find.text('Activity'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('Trending Repositories'), findsOneWidget);

    await tester.tap(find.text('Feed'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump();
    expect(find.text('Trending Repositories'), findsNothing);

    await tester.tap(find.text('Mentions'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump();
    expect(find.text('Trending Repositories'), findsNothing);

    await tester.tap(find.text('Saved'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump();
    expect(find.text('Trending Repositories'), findsNothing);

    expect(tester.takeException(), isNull);
    // Dispose the tree so bot-socket/retry timers don't hang the test.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  });

  Future<void> pumpRepo(WidgetTester tester) async {
    badgeFetcherOverride = (url) async =>
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 118 28" width="118" height="28"></svg>';
    addTearDown(() => badgeFetcherOverride = null);
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final prefs = await _prefs();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final dio = fakeDioClient((options) {
      final path = options.path.split('?').first;
      if (path.endsWith('/releases')) {
        return {
          'ok': true,
          'releases': [
            {
              'id': 1,
              'tag_name': 'v2.0.0',
              'name': 'Two',
              'body': 'release notes here',
              'prerelease': false,
              'published_at': '2026-12-01T00:00:00Z',
              'html_url':
                  'https://github.com/alice/gitchat/releases/tag/v2.0.0',
              'assets': [
                {
                  'id': 9,
                  'name': 'app-release.apk',
                  'size': 44826624,
                  'download_count': 12,
                  'content_type': 'application/vnd.android.package-archive',
                  'browser_download_url':
                      'https://github.com/alice/gitchat/releases/download/v2.0.0/app-release.apk',
                },
              ],
            },
          ],
        };
      }
      if (path.contains('/issues/7/comments')) {
        return {'ok': true, 'comments': <dynamic>[]};
      }
      if (path.endsWith('/issues')) {
        return {
          'ok': true,
          'issues': [
            {
              'id': 1,
              'number': 7,
              'title': 'Real bug',
              'body': 'it broke',
              'state': 'open',
              'html_url': 'https://github.com/alice/gitchat/issues/7',
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-01T00:00:00Z',
              'comments': 3,
              'labels': [
                {'name': 'bug', 'color': 'd73a4a'},
              ],
              'user': {'login': 'alice', 'avatar_url': null},
            },
          ],
        };
      }
      if (path.endsWith('/pulls')) {
        return {
          'ok': true,
          'pulls': [
            {
              'id': 3,
              'number': 8,
              'title': 'Feature PR',
              'body': 'please merge',
              'state': 'open',
              'draft': false,
              'merged_at': null,
              'html_url': 'https://github.com/alice/gitchat/pull/8',
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-01T00:00:00Z',
              'head': {'ref': 'feat', 'sha': 'abc1234'},
              'base': {'ref': 'main', 'sha': 'def5678'},
              'user': {'login': 'bob', 'avatar_url': null},
            },
          ],
        };
      }
      if (path.endsWith('/actions/runs')) {
        return {
          'ok': true,
          'workflow_runs': [
            {
              'id': 11,
              'name': 'CI',
              'status': 'completed',
              'conclusion': 'success',
              'head_branch': 'main',
              'head_sha': 'abc1234',
              'display_title': 'feat commit',
              'html_url': 'https://github.com/alice/gitchat/actions/runs/11',
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-01T00:00:00Z',
            },
          ],
        };
      }
      if (path.endsWith('/commits')) {
        return {
          'ok': true,
          'commits': [
            {
              'sha': 'abc1234def',
              'html_url': 'https://github.com/alice/gitchat/commit/abc1234def',
              'commit': {
                'message': 'fix: thing',
                'author': {'name': 'Alice', 'date': '2026-12-01T00:00:00Z'},
              },
              'author': {'login': 'alice', 'avatar_url': null},
            },
          ],
        };
      }
      if (path.endsWith('/branches')) {
        return {
          'ok': true,
          'branches': [
            {
              'name': 'main',
              'commit': {'sha': 'aaa'}
            },
            {
              'name': 'dev',
              'commit': {'sha': 'bbb'}
            },
          ],
        };
      }
      if (path.endsWith('/contents')) {
        return {
          'items': [
            {
              'name': 'lib',
              'path': 'lib',
              'type': 'dir',
              'download_url': '',
            },
            {
              'name': 'README.md',
              'path': 'README.md',
              'type': 'file',
              'download_url':
                  'https://raw.githubusercontent.com/alice/gitchat/main/README.md',
            },
          ],
        };
      }
      if (path.contains('/bots/threads') || path.contains('/bots/repos')) {
        return {'threads': <dynamic>[], 'repos': <dynamic>[]};
      }
      return {'posts': <dynamic>[], 'total': 0};
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          dioClientProvider.overrideWithValue(dio),
          githubRepoDetailProvider.overrideWith(
            (ref, key) async => const GithubRepo(
              id: 42,
              name: 'gitchat',
              fullName: 'alice/gitchat',
              description: 'chat about github',
              stars: 123,
              forks: 7,
              language: 'Dart',
              htmlUrl: 'https://github.com/alice/gitchat',
              openIssuesCount: 7,
            ),
          ),
          githubRepoReadmeProvider.overrideWith((ref, key) async => '# Hi'),
        ],
        child: const MaterialApp(
          home: RepoBrowserScreen(owner: 'alice', name: 'gitchat'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  testWidgets('Releases row opens sheet with APK download', (tester) async {
    await pumpRepo(tester);
    await tester.tap(find.text('Releases'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('v2.0.0'), findsWidgets);
    expect(find.text('app-release.apk'), findsOneWidget);
    expect(find.text('APK'), findsOneWidget);
    expect(find.text('Download'), findsWidgets);
    expect(find.textContaining('42.8 MB'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  });

  testWidgets('Issues and Pull Requests rows open their sheets',
      (tester) async {
    await pumpRepo(tester);

    await tester.tap(find.text('Issues'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('Real bug'), findsOneWidget);
    expect(find.textContaining('#7'), findsWidgets);
    // Close sheet.
    await tester.tapAt(const Offset(195, 50));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    await tester.ensureVisible(find.text('Pull Requests'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Pull Requests'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('Feature PR'), findsOneWidget);
    expect(find.textContaining('feat'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  });

  testWidgets('Actions and Agents/Bots rows open their sheets', (tester) async {
    await pumpRepo(tester);

    await tester.ensureVisible(find.text('Actions'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Actions'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('CI'), findsWidgets);
    expect(find.textContaining('feat commit'), findsWidgets);
    await tester.tapAt(const Offset(195, 50));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    await tester.ensureVisible(find.text('Agents / Bots'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Agents / Bots'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('Repository Bots'), findsOneWidget);
    expect(find.textContaining('Link to GitChat Bots'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  });

  testWidgets('Branch row switches branch; Commits row opens history',
      (tester) async {
    await pumpRepo(tester);

    await tester.ensureVisible(find.text('Current branch: main'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Current branch: main'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('Switch branch'), findsOneWidget);
    expect(find.text('dev'), findsWidgets);

    await tester.tap(find.text('dev').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('Current branch: dev'), findsOneWidget);

    await tester.ensureVisible(find.text('Commits'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Commits'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.textContaining('fix: thing'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  });

  testWidgets('Code row scrolls to the root file browser', (tester) async {
    await pumpRepo(tester);
    await tester.ensureVisible(find.text('Code'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Code'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('lib'), findsWidgets);
    expect(find.text('README.md'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
  });
}
