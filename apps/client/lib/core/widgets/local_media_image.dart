// apps/client/lib/core/widgets/local_media_image.dart
import 'package:material_ui/material_ui.dart';

import '../utils/local_media.dart';

/// Renders a locally picked image/GIF (data URI) or a remote media URL.
class LocalMediaImage extends StatelessWidget {
  const LocalMediaImage({
    super.key,
    required this.source,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
  });

  final String source;
  final double? width;
  final double? height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final bytes = decodeDataImage(source);
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: true,
      );
    }
    return Image.network(
      source,
      width: width,
      height: height,
      fit: fit,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => Container(
        width: width,
        height: height,
        color: Colors.grey.shade800,
        child: const Icon(Icons.broken_image_outlined),
      ),
    );
  }
}
