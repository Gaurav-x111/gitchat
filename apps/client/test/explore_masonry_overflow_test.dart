// Regression: Explore now always renders posts in a single-column Timeline.
// A PostCard in that narrow unbounded-height list must size organically and
// never overflow (the old Masonry GridView square-cell overflow bug).
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/widgets/post_card.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('PostCard in Timeline layout sizes organically without overflow',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final post = ExplorePost(
      id: 'p1',
      authorUsername: 'alice',
      content:
          'A fairly long post body that wraps over several lines in a narrow '
          'timeline column, with an attached image and a link preview below.',
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      imageUrl:
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
      linkMeta: const LinkMeta(
        url: 'https://github.com/flutter/flutter',
        title: 'flutter/flutter',
        description: 'Flutter makes it easy to build UIs.',
      ),
      likesCount: 4,
      commentsCount: 1,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        home: Scaffold(
          body: ListView(
            children: [PostCard(post: post)],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byType(PostCard));
    // Natural card height, not constrained to the old square grid cell (162px).
    expect(size.height, greaterThan(162));
    expect(size.width, lessThanOrEqualTo(360));
  });
}
