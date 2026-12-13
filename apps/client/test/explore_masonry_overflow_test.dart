// Regression: _MasonryFeed used GridView (default childAspectRatio 1.0,
// ~174x162 cells) -> "A RenderFlex overflowed by 213 pixels" in
// PostCard's Column (post_card.dart:63). Cards must get unbounded height
// in a two-column scroll layout.
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/features/di/providers.dart';
import 'package:gitchat/features/explore/widgets/post_card.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('PostCard in masonry two-column layout does not overflow',
      (tester) async {
    final post = ExplorePost(
      id: 'p1',
      authorUsername: 'alice',
      content:
          'A fairly long post body that wraps over several lines in a narrow '
          'masonry column, with an attached image and a link preview below.',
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

    // Mirrors _MasonryFeed: one scroll view, two natural-height columns.
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Column(children: [PostCard(post: post)])),
                const SizedBox(width: 16),
                const Expanded(child: SizedBox.shrink()),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byType(PostCard));
    // Taller than the old square grid cell (162px) that caused the overflow.
    expect(size.height, greaterThan(162));
  });
}
