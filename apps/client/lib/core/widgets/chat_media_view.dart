// apps/client/lib/core/widgets/chat_media_view.dart
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'local_media_image.dart';

const double kMinMediaAspectRatio = 0.5;
const double kMaxMediaAspectRatio = 2.2;
const int kHdImageThresholdPx = 1200;

/// Pure layout helpers for chat image/video thumbnails.
class ChatMediaLayout {
  const ChatMediaLayout._();

  /// Safe aspect ratio clamped to [0.5, 2.2] so tall screenshots or wide
  /// panoramas never blow up the chat layout. Unknown dimensions fall back
  /// to 4:3.
  static double aspectRatio({int? width, int? height}) {
    if (width == null || height == null || width <= 0 || height <= 0) {
      return 4 / 3;
    }
    final raw = width / height;
    if (raw.isNaN || raw.isInfinite) return 4 / 3;
    return raw.clamp(kMinMediaAspectRatio, kMaxMediaAspectRatio).toDouble();
  }

  /// Crisp HD badge when the longest edge is >= 1200px.
  static bool isHd({int? width, int? height, bool originalUncompressed = false}) {
    if (originalUncompressed) return true;
    if (width == null || height == null) return false;
    return math.max(width, height) >= kHdImageThresholdPx;
  }

  static String heroTag(String messageId, {int index = 0}) =>
      'chat-media-$messageId-$index';
}

/// Hero-wrapped, aspect-ratio-safe chat media thumbnail with optional HD
/// badge. Opens the full-screen viewer via [onTap].
class ChatMediaThumbnail extends StatelessWidget {
  const ChatMediaThumbnail({
    super.key,
    required this.source,
    required this.onTap,
    this.heroTag,
    this.width,
    this.height,
    this.maxHeight = 320,
    this.isGif = false,
    this.showTimeOverlay,
  });

  final String source;
  final VoidCallback onTap;
  final String? heroTag;
  final int? width;
  final int? height;
  final double maxHeight;
  final bool isGif;
  final Widget? showTimeOverlay;

  @override
  Widget build(BuildContext context) {
    final ratio = ChatMediaLayout.aspectRatio(width: width, height: height);
    final hd = ChatMediaLayout.isHd(width: width, height: height);
    Widget image = AspectRatio(
      aspectRatio: ratio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          LocalMediaImage(
            source: source,
            fit: BoxFit.cover,
            width: double.infinity,
          ),
          if (hd)
            Positioned(
              top: 6,
              left: 6,
              child: Container(
                key: const Key('hd-badge'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.white24),
                ),
                child: const Text(
                  'HD',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
          if (showTimeOverlay != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 5),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0),
                      Colors.black.withValues(alpha: 0.5),
                    ],
                  ),
                ),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: DefaultTextStyle(
                    style: const TextStyle(fontSize: 10, color: Colors.white),
                    child: showTimeOverlay!,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    image = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: image,
      ),
    );
    if (heroTag != null && heroTag!.isNotEmpty) {
      image = Hero(tag: heroTag!, child: image);
    }
    return GestureDetector(onTap: onTap, child: image);
  }
}
