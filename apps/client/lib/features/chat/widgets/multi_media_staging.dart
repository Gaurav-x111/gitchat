// apps/client/lib/features/chat/widgets/multi_media_staging.dart
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/local_media.dart';
import '../../../core/widgets/local_media_image.dart';

const int kMaxMultiMediaItems = 10;

/// Swipeable staging strip for up to 10 selected photos/GIFs. Items can be
/// reordered by drag and removed individually. The composer's text field
/// remains the single shared caption input; the count pill shows `n/10`.
class MultiMediaStagingStrip extends StatelessWidget {
  const MultiMediaStagingStrip({
    super.key,
    required this.items,
    required this.onRemove,
    required this.onReorder,
    this.maxItems = kMaxMultiMediaItems,
  });

  final List<LocalMedia> items;
  final void Function(int index) onRemove;
  final void Function(int oldIndex, int newIndex) onReorder;
  final int maxItems;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF1E2530)
        : const Color(0xFFF6F8FA);
    return Container(
      key: const Key('multi-media-staging'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: colors,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF263854)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.collections_outlined, size: 14),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Attachments',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
              Container(
                key: const Key('multi-media-count'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF263854),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${items.length}/$maxItems',
                  style: const TextStyle(
                    color: Color(0xFF5CAEFF),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 78,
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              buildDefaultDragHandles: false,
              itemCount: items.length,
              // ignore: deprecated_member_use
              onReorder: (oldIndex, newIndex) {
                var target = newIndex;
                if (target > oldIndex) target -= 1;
                onReorder(oldIndex, target);
              },
              itemBuilder: (context, index) {
                final item = items[index];
                final isGif = item.dataUri.startsWith('data:image/gif');
                return ReorderableDelayedDragStartListener(
                  key: ValueKey('staged-${item.name}-$index'),
                  index: index,
                  child: Container(
                    width: 76,
                    margin: const EdgeInsets.only(right: 6),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LocalMediaImage(
                            source: item.dataUri,
                            width: 76,
                            height: 76,
                            fit: BoxFit.cover,
                          ),
                        ),
                        if (isGif)
                          Positioned(
                            left: 4,
                            bottom: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'GIF',
                                style: TextStyle(
                                    color: Colors.white, fontSize: 8),
                              ),
                            ),
                          ),
                        Positioned(
                          top: -6,
                          right: -6,
                          child: InkWell(
                            key: ValueKey('remove-media-$index'),
                            onTap: () => onRemove(index),
                            customBorder: const CircleBorder(),
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: const BoxDecoration(
                                color: Colors.black87,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.close,
                                  size: 13, color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Reorder helper keeping bounds safe for callers/tests.
List<T> reorderList<T>(List<T> source, int oldIndex, int newIndex) {
  if (oldIndex < 0 || oldIndex >= source.length) return List<T>.of(source);
  final copy = List<T>.of(source);
  var target = newIndex;
  if (target < 0) target = 0;
  if (target > copy.length) target = copy.length;
  final item = copy.removeAt(oldIndex);
  if (target > copy.length) target = copy.length;
  copy.insert(target, item);
  return copy;
}
