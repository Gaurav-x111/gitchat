import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/screens/post_detail_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('posted comment shows instantly even when refetch is empty/slow', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'access_token': 'test-jwt',
      'username': 'alice',
      'auth_kind': 'github',
      'github_id': 1001,
    });
    final prefs = await SharedPreferences.getInstance();
    const commentJson = {
      'id': 'c1',
      'post_id': 'p1',
      'author_username': 'alice',
      'body': '1st comment',
      'content': '1st comment',
      'created_at': '2026-12-12T16:48:26.000Z',
    };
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
      if (options.path.contains('/comments') && options.method == 'POST') {
        return {'success': true, 'comment_count': 1, 'comments_count': 1, 'comment': commentJson};
      }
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
        ],
        child: const MaterialApp(
          home: PostDetailPage(postId: 'p1', authorUsername: 'alice'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();


    await tester.enterText(find.byType(TextField), '1st comment');
    await tester.tap(find.byTooltip('Post comment'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    // Tile from the optimistic overlay (refetch returned []): exactly the
    // posted comment tile, and no spinner blanking the comments area.
    expect(find.text('1st comment'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
