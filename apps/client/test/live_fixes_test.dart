// Live hardware-test fixes: repo screen order + README badges render,
// Explore post image/like/delete UI, tolerant JSON parsing fallbacks.
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/features/code/screens/repo_browser_screen.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/widgets/post_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ExplorePost.fromJson tolerates server key variants', () {
    final post = ExplorePost.fromJson(<String, dynamic>{
      'id': 'p1',
      'author_username': 'alice',
      'body': 'hello',
      'media_type': 'photo',
      'media_url': 'https://example.com/shot.png',
      'like_count': 3,
      'comment_count': 2,
      'liked_by_me': true,
      'created_at': 1700000000000,
    });
    expect(post.content, 'hello');
    expect(post.imageUrl, 'https://example.com/shot.png');
    expect(post.likesCount, 3);
    expect(post.commentsCount, 2);
    expect(post.isLiked, isTrue);

    final comment = PostComment.fromJson(<String, dynamic>{
      'id': 'c1',
      'post_id': 'p1',
      'author_username': 'bob',
      'body': 'from body key',
      'created_at': '2026-01-01T00:00:00.000Z',
    });
    expect(comment.content, 'from body key');
  });

  testWidgets('PostCard renders attached image; like + delete flows', (tester) async {
    var liked = 0;
    var deleted = 0;
    final post = ExplorePost(
      id: 'p1',
      authorUsername: 'alice',
      content: 'with image',
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      // 1x1 transparent PNG data URI
      imageUrl:
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      likesCount: 4,
      commentsCount: 1,
      isLiked: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PostCard(
              post: post,
              onLike: () => liked++,
              onDelete: () => deleted++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Attached image renders as an Image widget (data URI decoded).
    expect(find.byType(Image), findsWidgets);
    expect(find.text('4'), findsOneWidget);

    // Heart icon toggles the like (the count now opens "Liked by").
    await tester.tap(find.byIcon(Icons.favorite));
    await tester.pump();
    expect(liked, 1);

    // Delete: confirmation dialog gates the callback.
    await tester.tap(find.byTooltip('Delete post'));
    await tester.pumpAndSettle();
    expect(find.text('Delete post?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deleted, 0);

    await tester.tap(find.byTooltip('Delete post'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(deleted, 1);
  });

  testWidgets('Repo screen: file list first, README card at bottom with badges',
      (tester) async {
    badgeFetcherOverride = (url) async =>
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 118 28" width="118" height="28"></svg>';
    addTearDown(() => badgeFetcherOverride = null);
    tester.view.physicalSize = const Size(390, 1200);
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
              description: 'test repo',
            ),
          ),
          githubRepoReadmeProvider.overrideWith(
            (ref, key) async =>
                '# Hello README\n\n[![Flutter](https://img.shields.io/badge/Flutter-%2302569B)](https://flutter.dev)\n\nSee [the docs](https://example.com/docs).',
          ),
        ],
        child: const MaterialApp(
          home: RepoBrowserScreen(owner: 'alice', name: 'gitchat'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();

    // Files area (contents call fails in tests -> error + Retry, never a
    // silent empty tree) renders above README.
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Could not load files'), findsWidgets);
    expect(find.text('Retry'), findsWidgets);
    expect(find.text('README.md'), findsOneWidget);
    final filesDy =
        tester.getTopLeft(find.textContaining('Could not load files')).dy;
    final readmeDy = tester.getTopLeft(find.text('README.md')).dy;
    expect(readmeDy, greaterThan(filesDy));

    // Badge markdown is not leaked as raw text.
    expect(find.textContaining('img.shields.io'), findsNothing);
    expect(find.textContaining('[![Flutter]'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
