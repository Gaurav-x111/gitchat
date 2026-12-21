// Explore media viewer: multi-photo swipe carousel, tap-to-open uncropped
// full-screen viewer, and multi-media parsing from arrays/JSON/strings.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/core/widgets/local_media_image.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/widgets/post_card.dart';
import 'package:gitchat/features/explore/widgets/post_media_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bot_test_fakes.dart';

const String _tinyPng =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

List<PostMediaItem> _items(int count) => [
      for (var i = 0; i < count; i++)
        PostMediaItem(url: _tinyPng, type: 'image', width: 800, height: 600),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PostMediaView renders swipeable PageView with page indicator',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: PostMediaView(media: _items(3)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(PostMediaCarousel), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('2/3'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('3/3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping media opens uncropped full-screen viewer and swipes',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 360,
              child: PostMediaView(media: _items(2)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Tapping the inline preview opens the full-screen viewer.
    await tester.tap(find.byType(LocalMediaImage).first);
    await tester.pumpAndSettle();

    final viewer = find.byType(FullScreenMediaViewer);
    expect(viewer, findsOneWidget);
    expect(
      find.descendant(of: viewer, matching: find.byType(InteractiveViewer)),
      findsWidgets,
    );

    final scaffold = tester.widget<Scaffold>(
      find.descendant(of: viewer, matching: find.byType(Scaffold)),
    );
    expect(scaffold.backgroundColor, Colors.black);

    // Viewer image is uncropped (BoxFit.contain), unlike the feed preview.
    final viewerImages = tester
        .widgetList<LocalMediaImage>(
          find.descendant(of: viewer, matching: find.byType(LocalMediaImage)),
        )
        .toList();
    expect(viewerImages, isNotEmpty);
    expect(viewerImages.first.fit, BoxFit.contain);
    expect(
      find.descendant(of: viewer, matching: find.text('1/2')),
      findsOneWidget,
    );

    // Swipe to the next photo inside the full-screen viewer.
    final viewerPageView = find.descendant(
      of: viewer,
      matching: find.byType(PageView),
    );
    await tester.fling(viewerPageView, const Offset(-500, 0), 1200);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: viewer, matching: find.text('2/2')),
      findsOneWidget,
    );

    // Close button dismisses the viewer.
    expect(
      find.descendant(of: viewer, matching: find.byIcon(Icons.close)),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: viewer, matching: find.byIcon(Icons.close)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FullScreenMediaViewer), findsNothing);
    expect(find.byType(PostMediaView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PostCard shows multi-photo carousel for multiple media items',
      (tester) async {
    final post = ExplorePost(
      id: 'p1',
      authorUsername: 'alice',
      content: 'multi photo post',
      createdAt: DateTime.utc(2026, 12, 21),
      media: _items(3),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: PostCard(post: post)),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(PostMediaView), findsOneWidget);
    expect(find.byType(PageView), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('ExplorePost parses multi-media arrays, JSON strings, and delimiters',
      () {
    final fromArray = ExplorePost.fromJson(<String, dynamic>{
      'id': 'p1',
      'author_username': 'alice',
      'content': 'arr',
      'media': <dynamic>[
        <String, dynamic>{'url': 'https://cdn.example/1.png', 'type': 'image'},
        <String, dynamic>{'url': 'https://cdn.example/2.png', 'type': 'image'},
      ],
    });
    expect(fromArray.media, hasLength(2));
    expect(fromArray.media[1].url, 'https://cdn.example/2.png');

    final fromJsonString = ExplorePost.fromJson(<String, dynamic>{
      'id': 'p2',
      'author_username': 'alice',
      'content': 'json string',
      'media': '["https://cdn.example/1.png","https://cdn.example/2.png"]',
    });
    expect(fromJsonString.media, hasLength(2));

    final fromCommaString = ExplorePost.fromJson(<String, dynamic>{
      'id': 'p3',
      'author_username': 'alice',
      'content': 'comma',
      'media': 'https://cdn.example/1.png, https://cdn.example/2.png',
    });
    expect(fromCommaString.media, hasLength(2));
    expect(fromCommaString.effectiveMedia, hasLength(2));

    final fromDataUri = ExplorePost.fromJson(<String, dynamic>{
      'id': 'p4',
      'author_username': 'alice',
      'content': 'data uri comma stays intact',
      'media': _tinyPng,
    });
    expect(fromDataUri.media, hasLength(1));
    expect(fromDataUri.media.single.url, _tinyPng);
  });

  test('createPost sends the ordered media array to the server', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'access_token': 'test-jwt',
      'username': 'alice',
      'auth_kind': 'github',
      'github_id': 1001,
    });
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic>? postedBody;
    final dio = fakeDioClient((options) {
      if (options.method == 'POST' && options.path == '/explore/posts') {
        postedBody = (options.data as Map).cast<String, dynamic>();
        return {
          'success': true,
          'post': {
            'id': 'new-post',
            'author_username': 'alice',
            'content': 'two photos',
            'created_at': '2026-12-21T00:00:00Z',
            'media': postedBody!['media'],
          },
        };
      }
      return {'posts': <dynamic>[], 'total': 0};
    });
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      dioClientProvider.overrideWithValue(dio),
    ]);
    addTearDown(container.dispose);

    final created =
        await container.read(exploreFeedNotifierProvider.notifier).createPost(
      content: 'two photos',
      media: const <PostMediaItem>[
        PostMediaItem(url: 'https://cdn.example/1.png', type: 'image'),
        PostMediaItem(url: 'https://cdn.example/2.png', type: 'image'),
      ],
    );

    expect(created, isNotNull);
    expect(postedBody, isNotNull);
    expect(postedBody!['media_type'], 'photo');
    expect(postedBody!['media_url'], 'https://cdn.example/1.png');
    expect(postedBody!['media'], hasLength(2));
    expect(created!.media, hasLength(2));
  });
}
