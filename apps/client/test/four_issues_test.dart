// Four-issue regression: (1) like/comment counts surviving reload
// (server-wins merge + camelCase parsing + persisted snapshot),
// (2) comment media model, (3) DoH cache persistence primitives,
// (4) README spaced destinations, nested badges, relative links,
// inline icon sizing, and profile portfolio URL normalization.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/core/api/dio_client.dart';
import 'package:gitchat/core/network/doh_resolver.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/profile/widgets/user_profile_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FeedAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    final body = switch ((options.method, path)) {
      ('GET', '/explore/posts') => jsonEncode({
          'posts': [
            {
              'id': 'p1',
              'author_username': 'bob',
              'body': 'server post',
              'created_at': '2026-01-01T00:00:00.000Z',
              'likesCount': 7,
              'likedByMe': true,
              'commentsCount': 3,
            },
          ],
        }),
      ('POST', '/explore/posts/p1/like') =>
        jsonEncode({'ok': true, 'liked': false, 'likesCount': 6}),
      _ => '{}',
    };
    return ResponseBody.fromString(
      body,
      200,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<ProviderContainer> _feedContainer() async {
  final stale = ExplorePost(
    id: 'p1',
    authorUsername: 'bob',
    content: 'stale cached',
    createdAt: DateTime.utc(2026),
    likesCount: 0,
    commentsCount: 0,
    isLiked: false,
  );
  SharedPreferences.setMockInitialValues({
    'local_explore_posts_v1': jsonEncode([stale.toJson()]),
    'username': 'alice',
  });
  final prefs = await SharedPreferences.getInstance();
  final client = DioClient(
    baseUrl: 'https://example.test',
    dio: Dio(),
    httpClientAdapter: _FeedAdapter(),
  );
  final container = ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(prefs),
    dioClientProvider.overrideWithValue(client),
  ]);
  addTearDown(container.dispose);
  addTearDown(client.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('feed counts persist across reload (server wins over stale cache)', () {
    test('stale snapshot counts are replaced by server counts', () async {
      final container = await _feedContainer();
      final notifier = container.read(exploreFeedNotifierProvider.notifier);
      // Constructor kicks fetchFeed; let the fake adapter answer.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final post = container
          .read(exploreFeedNotifierProvider)
          .posts
          .singleWhere((p) => p.id == 'p1');
      expect(post.likesCount, 7);
      expect(post.isLiked, isTrue);
      expect(post.commentsCount, 3);

      await notifier.toggleLike('p1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        container.read(exploreFeedNotifierProvider).posts.single.likesCount,
        6,
      );

      // Persisted snapshot now holds the confirmed server count, so an
      // instant cache-first render after restart does not reset to 0.
      final prefs = await SharedPreferences.getInstance();
      final snapshot = jsonDecode(prefs.getString('local_explore_posts_v1')!);
      final saved = (snapshot as List).cast<Map>().first;
      expect(saved['likes_count'], 6);
      expect(saved['is_liked'], isFalse);
    });

    test('camelCase + snake_case counts both parse', () {
      final post = ExplorePost.fromJson({
        'id': 'x',
        'author_username': 'bob',
        'body': 'hi',
        'created_at': '2026-01-01T00:00:00.000Z',
        'likesCount': 4,
        'commentsCount': 2,
        'likedByMe': true,
      });
      expect(post.likesCount, 4);
      expect(post.commentsCount, 2);
      expect(post.isLiked, isTrue);
    });
  });

  group('comment media model', () {
    test('media fields parse in snake and camel case', () {
      final c = PostComment.fromJson({
        'id': 'c1',
        'post_id': 'p1',
        'author_username': 'bob',
        'body': 'pic',
        'created_at': '2026-01-01T00:00:00.000Z',
        'media_url': '/media/abc',
        'media_type': 'photo',
        'media_name': 'shot.png',
      });
      expect(c.hasImageMedia, isTrue);
      expect(c.mediaType, 'image');
      expect(resolveServerMediaUrl(c.mediaUrl!), endsWith('/media/abc'));
      expect(
        resolveServerMediaUrl('https://cdn.example/x.png'),
        'https://cdn.example/x.png',
      );
    });
  });

  group('DoH cache persistence', () {
    test('persisted IPs seed a fresh resolver within TTL', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final first = DohResolver(fetcher: (uri) async => {
            'Answer': [
              {'type': 1, 'data': '104.21.5.9'},
            ],
          });
      first.attachPersistence(prefs);
      expect(await first.resolveAll('gitchat-server.workers.dev'),
          ['104.21.5.9']);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final second = DohResolver(fetcher: (_) async => null);
      second.attachPersistence(prefs);
      expect(second.cachedIpv4('gitchat-server.workers.dev'), '104.21.5.9');
    });
  });

  group('README link preprocessing', () {
    test('spaces inside destinations are percent-encoded', () {
      expect(
        encodeMarkdownDestSpaces(
            '[site](https://karkikaruna1.com.np/my portfolio)'),
        '[site](https://karkikaruna1.com.np/my%20portfolio)',
      );
      // A quoted title keeps its separating space.
      expect(
        encodeMarkdownDestSpaces('[t](https://x.test/a b "Title Here")'),
        '[t](https://x.test/a%20b "Title Here")',
      );
    });

    test('nested social badge with spaced href survives sanitization', () {
      final out = sanitizeReadmeMarkdown(
        '[![in](https://cdn.example/icons/linkedin.svg)]'
        '(https://linkedin.com/in/karuna karki)',
        owner: 'karkikaruna',
        repo: 'karkikaruna',
      );
      expect(out, contains('![in](https://cdn.example/icons/linkedin.svg)'));
      expect(out, contains('(https://linkedin.com/in/karuna%20karki)'));
      expect(out, isNot(contains('karuna karki')));
      expect(out, isNot(contains('@@GITCHAT_BADGE')));
    });

    test('inline icon URLs are detected, screenshots are not', () {
      expect(
        isInlineIconImageUrl(
            'https://cdn.jsdelivr.net/gh/devicons/devicon/icons/linkedin/linkedin-original.svg'),
        isTrue,
      );
      expect(
        isInlineIconImageUrl('https://example.com/screenshot.png'),
        isFalse,
      );
    });

    test('relative README links resolve against the repo blob URL', () {
      expect(
        resolveReadmeLinkHref('docs/guide.md',
            owner: 'karkikaruna', repo: 'karkikaruna'),
        'https://github.com/karkikaruna/karkikaruna/blob/main/docs/guide.md',
      );
      expect(
        resolveReadmeLinkHref('https://karkikaruna1.com.np/',
            owner: 'o', repo: 'r'),
        'https://karkikaruna1.com.np/',
      );
    });
  });

  group('profile portfolio URL normalization', () {
    test('bare domain gains https://, absolute passes, garbage rejected', () {
      expect(normalizeExternalUrl('karkikaruna1.com.np'),
          'https://karkikaruna1.com.np');
      expect(normalizeExternalUrl('https://karkikaruna1.com.np/'),
          'https://karkikaruna1.com.np/');
      expect(normalizeExternalUrl('not a url'), isNull);
      expect(normalizeExternalUrl(''), isNull);
      expect(normalizeExternalUrl(null), isNull);
    });
  });
}
