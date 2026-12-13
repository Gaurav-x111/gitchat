// Round-3: Shields PNG fast-path + decimal viewBox, README relative/blob
// media resolution (gif/video/html), repo picker grouping data, and bot
// thread hydration/sync triggers.
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gitchat/core/theme/app_theme.dart';
import 'package:gitchat/data/database/app_database.dart';
import 'package:gitchat/features/bots/bot_models.dart';
import 'package:gitchat/features/bots/bot_providers.dart';
import 'package:gitchat/features/bots/widgets/bot_thread_tile.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';
import 'package:gitchat/features/di/message_providers.dart';
import 'package:gitchat/features/di/providers.dart';

import 'bot_test_fakes.dart';

void main() {
  group('shieldsPngUrl', () {
    test('appends .png before the query string', () {
      expect(
        shieldsPngUrl(
            'https://img.shields.io/badge/Flutter-3.22%2B-02569B?style=for-the-badge&logo=flutter'),
        'https://img.shields.io/badge/Flutter-3.22%2B-02569B.png?style=for-the-badge&logo=flutter',
      );
    });

    test('already-raster and non-shields URLs unchanged', () {
      const png = 'https://img.shields.io/badge/a-b.png?style=flat';
      expect(shieldsPngUrl(png), png);
      const gif = 'https://img.shields.io/badge/a-b.gif';
      expect(shieldsPngUrl(gif), gif);
      const other = 'https://example.com/badge.svg';
      expect(shieldsPngUrl(other), other);
    });
  });

  group('injectSvgViewBox decimals/units', () {
    test('decimal width/height', () {
      final patched = injectSvgViewBox(
          '<svg width="124.5" height="28.5"><rect width="124.5" height="28.5"/></svg>');
      expect(patched, contains('viewBox="0 0 124.5 28.5"'));
    });

    test('px-suffixed width/height', () {
      final patched =
          injectSvgViewBox('<svg width="124px" height="28px"></svg>');
      expect(patched, contains('viewBox="0 0 124 28"'));
    });
  });

  testWidgets('shields badge renders via PNG Image.network fast-path',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReadmeBadgeImage(
            url: 'https://img.shields.io/badge/Flutter-3.22%2B-02569B?style=for-the-badge',
            alt: 'Flutter',
          ),
        ),
      ),
    );
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image).first);
    final provider = image.image as NetworkImage;
    expect(provider.url, contains('.png?style=for-the-badge'));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 30));
  });

  group('resolveRepoMediaUrl', () {
    const o = 'sudipnext';
    const r = 'glasstoys';

    test('relative paths resolve to raw.githubusercontent.com', () {
      expect(
        resolveRepoMediaUrl('demo.gif', owner: o, repo: r, branch: 'dev'),
        'https://raw.githubusercontent.com/sudipnext/glasstoys/dev/demo.gif',
      );
      expect(
        resolveRepoMediaUrl('./assets/demo.gif', owner: o, repo: r),
        'https://raw.githubusercontent.com/sudipnext/glasstoys/main/assets/demo.gif',
      );
      expect(
        resolveRepoMediaUrl('/docs/preview.gif', owner: o, repo: r),
        'https://raw.githubusercontent.com/sudipnext/glasstoys/main/docs/preview.gif',
      );
      expect(
        resolveRepoMediaUrl('a/../b.png', owner: o, repo: r),
        'https://raw.githubusercontent.com/sudipnext/glasstoys/main/b.png',
      );
    });

    test('github blob URLs become raw for media, stay blob for links', () {
      const blob =
          'https://github.com/sudipnext/glasstoys/blob/main/assets/demo.gif';
      expect(
        resolveRepoMediaUrl(blob, owner: o, repo: r),
        'https://raw.githubusercontent.com/sudipnext/glasstoys/main/assets/demo.gif',
      );
      expect(resolveRepoMediaUrl(blob, owner: o, repo: r, media: false), blob);
    });

    test('absolute/data/anchor/missing-owner pass through', () {
      expect(
        resolveRepoMediaUrl('https://example.com/x.gif', owner: o, repo: r),
        'https://example.com/x.gif',
      );
      expect(resolveRepoMediaUrl('demo.gif'), 'demo.gif');
      expect(resolveRepoMediaUrl('#frag', owner: o, repo: r), '#frag');
      expect(
        resolveRepoMediaUrl('data:image/gif;base64,AAAA', owner: o, repo: r),
        'data:image/gif;base64,AAAA',
      );
    });
  });

  group('sanitizeReadmeMarkdown media resolution', () {
    test('multiline HTML img with relative gif resolves', () {
      final out = sanitizeReadmeMarkdown(
        '<p align="center">\n<img\n  src="assets/demo.gif"\n  alt="dance"\n>\n</p>',
        owner: 'sudipnext',
        repo: 'glasstoys',
        branch: 'dev',
      );
      expect(
        out,
        contains(
            '![dance](https://raw.githubusercontent.com/sudipnext/glasstoys/dev/assets/demo.gif)'),
      );
    });

    test('markdown relative gif + blob img resolve', () {
      final out = sanitizeReadmeMarkdown(
        '![d](./demo.gif)\n![b](https://github.com/sudipnext/glasstoys/blob/main/assets/x.png)',
        owner: 'sudipnext',
        repo: 'glasstoys',
      );
      expect(
        out,
        contains(
            'https://raw.githubusercontent.com/sudipnext/glasstoys/main/demo.gif'),
      );
      expect(
        out,
        contains(
            'https://raw.githubusercontent.com/sudipnext/glasstoys/main/assets/x.png'),
      );
    });

    test('video tag, source tag, user-attachments, md-link video -> player',
        () {
      final out = sanitizeReadmeMarkdown(
        '<video src="clip.webm" controls></video>\n'
        '<video controls><source src="https://github.com/user-attachments/assets/abc123"></video>\n'
        '[watch](https://example.com/movie.m4v)\n'
        'https://github.com/user-attachments/assets/xyz789',
        owner: 'sudipnext',
        repo: 'glasstoys',
        branch: 'dev',
      );
      expect(
        out,
        contains(
            '![$readmeVideoAltMarker](https://raw.githubusercontent.com/sudipnext/glasstoys/dev/clip.webm)'),
      );
      expect(
          out,
          contains(
              '![$readmeVideoAltMarker](https://github.com/user-attachments/assets/abc123)'));
      expect(
          out,
          contains(
              '![$readmeVideoAltMarker](https://example.com/movie.m4v)'));
      expect(
          out,
          contains(
              '![$readmeVideoAltMarker](https://github.com/user-attachments/assets/xyz789)'));
    });
  });

  group('video detection + headers', () {
    test('isVideoUrl covers m4v + assets + mp4 query', () {
      expect(isVideoUrl('https://x.dev/a.m4v'), isTrue);
      expect(isVideoUrl('https://x.dev/a.mp4?token=1'), isTrue);
      expect(
          isVideoUrl('https://github.com/user-attachments/assets/1'), isTrue);
      expect(isVideoUrl('https://x.dev/a.png'), isFalse);
    });

    test('controller headers carry GitChat-App UA', () {
      expect(readmeVideoHttpHeaders, {
        'User-Agent': 'GitChat-App',
        'Accept': '*/*',
      });
    });
  });

  group('LinkableRepo flags + grouping', () {
    test('fromJson parses owner/linked/app_installed', () {
      final repo = LinkableRepo.fromJson(const {
        'repo_id': 7,
        'repo_full_name': 'alice/repo',
        'owner': 'alice',
        'linked': true,
        'app_installed': false,
      });
      expect(repo.owner, 'alice');
      expect(repo.linked, isTrue);
      expect(repo.appInstalled, isFalse);
      expect(repo.isOwnedBy('@Alice'), isTrue);
    });

    test('groupLinkableRepos splits yours first vs orgs', () {
      const repos = [
        LinkableRepo(repoId: 1, repoFullName: 'acme/widgets'),
        LinkableRepo(repoId: 2, repoFullName: 'alice/mine'),
        LinkableRepo(repoId: 3, repoFullName: 'bob/shared'),
      ];
      final groups = groupLinkableRepos(repos, 'alice');
      expect(groups.yours.map((r) => r.repoFullName), ['alice/mine']);
      expect(groups.orgs.map((r) => r.repoFullName),
          ['acme/widgets', 'bob/shared']);
    });
  });

  group('bot thread hydration + sync', () {
    Future<ProviderContainer> container(
      AppDatabase db,
      BotApiHandler handler,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'access_token': 'test-jwt',
        'username': 'alice',
        'auth_kind': 'github',
        'github_id': 1001,
      });
      final prefs = await SharedPreferences.getInstance();
      final socket = FakeBotSocket();
      return ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
        dioClientProvider.overrideWithValue(fakeDioClient(handler)),
        botSocketConnectorProvider.overrideWithValue((uri) => socket),
      ]);
    }

    test('linking a repo refreshes bot threads immediately', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final calls = <String>[];
      final c = await container(db, (options) {
        calls.add('${options.method} ${options.path}');
        if (options.path.contains('/bots/repos/link')) {
          return {
            'ok': true,
            'link': {
              'id': 'link-1',
              'repo_id': 123,
              'repo_full_name': 'alice/repo',
              'installation_id': null,
              'active': 1,
            },
          };
        }
        if (options.path.contains('/bots/repos')) {
          return {
            'repos': [
              {
                'id': 'link-1',
                'repo_id': 123,
                'repo_full_name': 'alice/repo',
                'linked': true,
                'app_installed': false,
              }
            ],
            'linkable': [],
          };
        }
        if (options.path.contains('/bots/threads')) {
          return {
            'threads': [botThreadJson()],
          };
        }
        return <String, dynamic>{};
      });
      addTearDown(c.dispose);

      await c.read(linkedBotReposProvider.notifier).link(
            const LinkableRepo(
                repoId: 123, repoFullName: 'alice/repo'),
          );

      final threads = await db.select(db.botThreads).get();
      expect(threads.length, 1,
          reason: 'threads synced right after link, no manual refresh');
      expect(calls.any((s) => s.startsWith('GET') && s.contains('/bots/threads')),
          isTrue);
    });

    testWidgets('BotsSection shows Sync button and posts /bots/sync',
        (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final calls = <String>[];
      final c = await container(db, (options) {
        calls.add('${options.method} ${options.path}');
        if (options.path.contains('/bots/threads')) {
          return {
            'threads': [botThreadJson()],
          };
        }
        return {'ok': true, 'synced': 1, 'results': []};
      });
      addTearDown(c.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: ThemeData(
              scaffoldBackgroundColor: AppColors.dark.bgCanvas,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                // autoExpand: thread rows are collapsed by default now.
                child: BotsSection(colors: AppColors.dark, autoExpand: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Bridged GitHub Activity'), findsOneWidget);
      expect(find.byTooltip('Sync bot activity'), findsOneWidget);
      // Hydrated from GET /bots/threads on mount.
      expect(find.textContaining('alice/repo'), findsWidgets);

      await tester.tap(find.byTooltip('Sync bot activity'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(calls.any((s) => s.startsWith('POST') && s.contains('/bots/sync')),
          isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
