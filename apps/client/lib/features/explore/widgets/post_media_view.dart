// Multi-photo timeline carousel + full-screen lightbox viewer.
// Single-image posts render a cropped preview; multi-photo posts swipe
// horizontally with dot indicators and a `1/N` badge. Tapping any image
// opens the uncropped full-screen viewer (pinch/double-tap zoom,
// swipe-down to dismiss, counter, close button).
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../di/providers.dart';

/// Backwards-compatible public name for the post media widget. Renders the
/// compact inline preview (cropped single image or swipeable PageView
/// carousel for multiple attachments) and opens [FullScreenMediaViewer] on tap.
class PostMediaView extends StatelessWidget {
  const PostMediaView({
    super.key,
    required this.media,
    this.heroTagPrefix,
  });

  final List<PostMediaItem> media;
  final String? heroTagPrefix;

  @override
  Widget build(BuildContext context) => PostMediaCarousel(
        media: media,
        heroTagPrefix: heroTagPrefix,
      );
}

/// Timeline media: cropped preview, swipeable when >1 item.
class PostMediaCarousel extends StatefulWidget {
  const PostMediaCarousel({
    super.key,
    required this.media,
    this.heroTagPrefix,
  });

  final List<PostMediaItem> media;
  final String? heroTagPrefix;

  @override
  State<PostMediaCarousel> createState() => _PostMediaCarouselState();
}

class _PostMediaCarouselState extends State<PostMediaCarousel> {
  final PageController _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<String>? _heroTags() {
    final prefix = widget.heroTagPrefix;
    if (prefix == null || prefix.isEmpty) return null;
    return [for (var i = 0; i < widget.media.length; i++) '$prefix-$i'];
  }

  void _openViewer(int initial) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FullScreenMediaViewer(
          media: widget.media,
          initialIndex: initial,
          heroTags: _heroTags(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.media;
    if (items.isEmpty) return const SizedBox.shrink();
    double? aspectRatioOf(PostMediaItem item) {
      final w = item.width;
      final h = item.height;
      if (w == null || h == null || w <= 0 || h <= 0) return null;
      return (w / h).clamp(0.75, 1.91).toDouble();
    }

    if (items.length == 1) {
      final ratio = aspectRatioOf(items.first);
      final mediaWidget = ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
        child: Container(
          color: Colors.black.withValues(alpha: 0.2),
          child: LayoutBuilder(
            builder: (context, constraints) => LocalMediaImage(
              source: resolveServerMediaUrl(items.first.url),
              fit: BoxFit.contain,
              height: ratio != null ? constraints.maxHeight : null,
              width: constraints.maxWidth > 1080 ? 1080 : constraints.maxWidth,
            ),
          ),
        ),
      );
      Widget image = GestureDetector(
        onTap: () => _openViewer(0),
        child: ratio != null
            ? _MediaPreviewFrame(aspectRatio: ratio, child: mediaWidget)
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 460),
                child: mediaWidget,
              ),
      );
      final tags = _heroTags();
      if (tags != null) image = Hero(tag: tags.first, child: image);
      return image;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MediaPreviewFrame(
          aspectRatio: aspectRatioOf(items.first),
          child: Stack(
            children: [
              PageView.builder(
                controller: _controller,
                itemCount: items.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) {
                  Widget image = ClipRRect(
                    borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.2),
                      child: LayoutBuilder(
                        builder: (context, constraints) => LocalMediaImage(
                          source: resolveServerMediaUrl(items[i].url),
                          fit: BoxFit.contain,
                          height: constraints.maxHeight,
                          width: constraints.maxWidth > 1080
                              ? 1080
                              : constraints.maxWidth,
                        ),
                      ),
                    ),
                  );
                  final tags = _heroTags();
                  if (tags != null && i < tags.length) {
                    image = Hero(tag: tags[i], child: image);
                  }
                  return GestureDetector(
                    onTap: () => _openViewer(i),
                    child: image,
                  );
                },
              ),
              Positioned(
                top: AppSpacing.sm,
                right: AppSpacing.sm,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text('${_index + 1}/${items.length}',
                      style:
                          const TextStyle(color: Colors.white, fontSize: 11)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++)
              Container(
                width: i == _index ? 18 : 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: i == _index
                      ? Theme.of(context).colorScheme.primary
                      : Colors.grey.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Compact 4:3 preview framing, capped so tall/wide feed cards stay easy to
/// scroll while the full uncropped image is shown in [FullScreenMediaViewer].
class _MediaPreviewFrame extends StatelessWidget {
  const _MediaPreviewFrame({
    required this.child,
    this.aspectRatio,
  });

  final Widget child;
  final double? aspectRatio;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final ratio = (aspectRatio ?? (4 / 3)).clamp(0.75, 1.91).toDouble();
          final height = width.isFinite
              ? (width / ratio).clamp(160.0, 460.0).toDouble()
              : 280.0;
          return SizedBox(
            width: double.infinity,
            height: height,
            child: child,
          );
        },
      );
}

/// Full-screen uncropped viewer starting at [initialIndex].
class FullScreenMediaViewer extends StatefulWidget {
  const FullScreenMediaViewer({
    super.key,
    required this.media,
    this.initialIndex = 0,
    this.heroTags,
  });

  final List<PostMediaItem> media;
  final int initialIndex;
  final List<String>? heroTags;

  @override
  State<FullScreenMediaViewer> createState() => _FullScreenMediaViewerState();
}

class _FullScreenMediaViewerState extends State<FullScreenMediaViewer> {
  late final PageController _controller =
      PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  final Map<int, TransformationController> _transforms =
      <int, TransformationController>{};
  double _dragDy = 0;

  TransformationController _transformFor(int i) =>
      _transforms.putIfAbsent(i, TransformationController.new);

  void _toggleZoom(int i) {
    final controller = _transformFor(i);
    final scaled = controller.value.getMaxScaleOnAxis() > 1.5;
    controller.value = scaled
        ? Matrix4.identity()
        : (Matrix4.identity()..scaleByDouble(2.2, 2.2, 1.0, 1.0));
  }

  @override
  void dispose() {
    _controller.dispose();
    for (final c in _transforms.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.media;
    if (items.isEmpty) return const SizedBox.shrink();
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          GestureDetector(
            onVerticalDragUpdate: (d) =>
                setState(() => _dragDy += d.primaryDelta ?? 0),
            onVerticalDragEnd: (d) {
              if (_dragDy.abs() > 120) {
                Navigator.of(context).pop();
              } else {
                setState(() => _dragDy = 0);
              }
            },
            child: Transform.translate(
              offset: Offset(0, _dragDy.clamp(-200, 200)),
              child: PageView.builder(
                controller: _controller,
                itemCount: items.length,
                onPageChanged: (i) => setState(() {
                  _index = i;
                  _dragDy = 0;
                }),
                itemBuilder: (context, i) => InteractiveViewer(
                  transformationController: _transformFor(i),
                  minScale: 0.5,
                  maxScale: 5,
                  child: GestureDetector(
                    onDoubleTap: () => _toggleZoom(i),
                    child: Center(
                      child: (widget.heroTags != null &&
                              i < widget.heroTags!.length &&
                              widget.heroTags![i].isNotEmpty)
                          ? Hero(
                              tag: widget.heroTags![i],
                              child: LocalMediaImage(
                                  source: resolveServerMediaUrl(items[i].url),
                                  fit: BoxFit.contain),
                            )
                          : LocalMediaImage(
                              source: resolveServerMediaUrl(items[i].url),
                              fit: BoxFit.contain),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + AppSpacing.sm,
            left: AppSpacing.md,
            child: IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + AppSpacing.md,
            right: AppSpacing.md,
            child: Text('${_index + 1}/${items.length}',
                style: const TextStyle(color: Colors.white, fontSize: 13)),
          ),
          if (items.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom + AppSpacing.lg,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < items.length; i++)
                    Container(
                      width: i == _index ? 18 : 6,
                      height: 6,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: i == _index ? Colors.white : Colors.white38,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
