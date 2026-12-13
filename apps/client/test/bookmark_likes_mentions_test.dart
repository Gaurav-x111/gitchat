// @mention popup in edit dialogs + comment composer, 🔖 Save toggle +
// Saved tab, and the Liked-by sheet (count tap distinct from heart tap).
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/core/widgets/edit_text_dialog.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/screens/explore_screen.dart';
import 'package:gitchat/features/explore/screens/post_detail_page.dart';
import 'package:gitchat/features/explore/widgets/post_card.dart';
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

List<Override> _followingOverrides() => [
      githubFollowingProvider.overrideWith(
        (ref) async* {
          yield const [
            FollowingUser(username: 'bob', displayName: 'Bob B'),
            FollowingUser(username: 'bobby', displayName: 'Bobby Tables'),
          ];
        },
      ),
      githubUserSearchProvider.overrideWith((ref, key) async => const []),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('@mention popup appears in the edit dialog', (tester) async {
    final prefs = await _prefs();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          ..._followingOverrides(),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showEditTextDialog(
                  context,
                  title: 'Edit post',
                  initial: 'momo ',
                ),
                child: const Text('Open edit'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open edit'));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byType(TextField).last, 'momo @bo');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(find.text('@bob'), findsWidgets);
    expect(find.text('Bob B'), findsWidgets);

    // Tapping a suggestion inserts it.
    await tester.tap(find.text('@bob').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.controller!.text, contains('@bob '));

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('@mention popup appears in the comment composer', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final prefs = await _prefs();
    const postJson = {
      'id': 'p1',
      'author_username': 'alice',
      'body': 'hello post',
      'content': 'hello post',
      'created_at': '2026-12-12T16:00:00.000Z',
      'like_count': 0,
      'comment_count': 0,
      'comments_count': 0,
    };
    final dio = fakeDioClient((options) {
      if (options.path.contains('/comments')) {
        return {'comments': <dynamic>[], 'total': 0};
      }
      if (options.path.endsWith('/posts/p1')) {
        return {'post': postJson, 'comments': <dynamic>[], 'total': 0};
      }
      return {'posts': [postJson], 'total': 1};
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          dioClientProvider.overrideWithValue(dio),
          ..._followingOverrides(),
        ],
        child: const MaterialApp(
          home: PostDetailPage(postId: 'p1', authorUsername: 'alice'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    await tester.enterText(find.byType(TextField).last, '@bo');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('@bob'), findsWidgets);

    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Save toggle + Saved tab empty state', (tester) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final prefs = await _prefs();
    var saved = false;
    final calls = <String>[];
    Map<String, dynamic> postJson() => {
          'id': 'p1',
          'author_username': 'carol',
          'body': 'bookmarkable post',
          'content': 'bookmarkable post',
          'created_at': '2026-12-12T16:00:00.000Z',
          'like_count': 0,
          'comment_count': 0,
          'comments_count': 0,
          'saved_by_me': saved,
        };
    final dio = fakeDioClient((options) {
      calls.add('${options.method} ${options.path}');
      if (options.path.endsWith('/save') && options.method == 'POST') {
        saved = true;
        return {'ok': true, 'saved': true};
      }
      if (options.path.endsWith('/save') && options.method == 'DELETE') {
        saved = false;
        return {'ok': true, 'saved': false};
      }
      if (options.path.contains('/saved')) {
        return saved
            ? {'ok': true, 'posts': [postJson()], 'total': 1}
            : {'ok': true, 'posts': <dynamic>[], 'total': 0};
      }
      return {'posts': [postJson()], 'total': 1};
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

    // Bookmark toggle on the feed card.
    expect(find.byIcon(Icons.bookmark_border), findsWidgets);
    await tester.tap(find.byTooltip('Save post'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(calls.any((c) => c.startsWith('POST') && c.contains('/save')),
        isTrue);
    expect(find.byIcon(Icons.bookmark), findsWidgets);

    // Saved tab shows the saved post.
    await tester.tap(find.text('Saved'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.textContaining('bookmarkable post'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping like count opens Liked by sheet (not the heart)',
      (tester) async {
    final prefs = await _prefs();
    var liked = 0;
    final dio = fakeDioClient((options) {
      if (options.path.contains('/likes')) {
        return {
          'ok': true,
          'likes': [
            {
              'user_id': 'u-bob',
              'login': 'bob',
              'name': 'Bob B',
              'avatar_url': null,
              'created_at': '2026-12-12T16:00:00.000Z',
            },
          ],
          'total': 1,
        };
      }
      return {'posts': <dynamic>[], 'total': 0};
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          dioClientProvider.overrideWithValue(dio),
        ],
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PostCard(
                post: ExplorePost(
                  id: 'p1',
                  authorUsername: 'alice',
                  content: 'likeable',
                  createdAt: DateTime.utc(2026, 12, 12),
                  likesCount: 7,
                  commentsCount: 2,
                ),
                onLike: () => liked++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('7'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.text('Liked by'), findsOneWidget);
    expect(find.text('@bob'), findsOneWidget);
    expect(find.text('Bob B'), findsOneWidget);
    // Count tap must not toggle the like itself.
    expect(liked, 0);
    expect(tester.takeException(), isNull);
  });
}
