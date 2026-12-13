// apps/client/lib/core/widgets/local_media_image.dart
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../utils/local_media.dart';

/// Sniffs fetched bytes: many image URLs (readme-stats cards, camo-proxied
/// README images, shields variants) serve SVG without a `.svg` suffix, and
/// feeding those to the raster decoder logs "Unsupported image format
/// svg+xml" and renders broken. Returns true when the head looks like SVG.
bool looksLikeSvgBytes(Uint8List bytes) {
  final head = String.fromCharCodes(bytes.take(1024)).toLowerCase();
  return head.contains('<svg');
}

/// True for URLs that serve SVG bytes (incl. query-driven shields.io
/// badges) — those must go through flutter_svg, never the raster decoder.
bool isSvgMediaUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null) return false;
  return uri.host == 'img.shields.io' ||
      uri.path.toLowerCase().endsWith('.svg') ||
      uri.queryParameters['format'] == 'svg';
}

/// Renders a locally picked image/GIF (data URI), an SVG URL, or a remote
/// raster media URL.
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

  Widget _broken() => Container(
        width: width,
        height: height,
        color: Colors.grey.shade800,
        child: const Icon(Icons.broken_image_outlined),
      );

  @override
  Widget build(BuildContext context) {
    // Decode at display resolution instead of full camera-sensor size:
    // without cacheWidth a 3072x4096 photo is rasterized whole (jank/OOM).
    final dpr = MediaQuery.devicePixelRatioOf(context);
    int? cacheExtent(double? extent) =>
        (extent == null || !extent.isFinite)
            ? null
            : (extent * dpr).round().clamp(1, 4096);
    final cacheW = cacheExtent(width);
    final cacheH = cacheExtent(height);
    final bytes = decodeDataImage(source);
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: width,
        height: height,
        fit: fit,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) => _broken(),
      );
    }
    if (isSvgMediaUrl(source)) {
      return SvgPicture.network(
        source,
        width: width,
        height: height,
        fit: fit,
        placeholderBuilder: (_) => _broken(),
      );
    }
    // Unknown remote URL: fetch bytes and sniff SVG vs raster, since the
    // URL alone often doesn't reveal the content type.
    return _SniffedNetworkImage(
      source: source,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: cacheW,
      cacheHeight: cacheH,
      broken: _broken(),
    );
  }
}

class _SniffedNetworkImage extends StatefulWidget {
  const _SniffedNetworkImage({
    required this.source,
    required this.width,
    required this.height,
    required this.fit,
    required this.cacheWidth,
    required this.cacheHeight,
    required this.broken,
  });

  final String source;
  final double? width;
  final double? height;
  final BoxFit fit;
  final int? cacheWidth;
  final int? cacheHeight;
  final Widget broken;

  @override
  State<_SniffedNetworkImage> createState() => _SniffedNetworkImageState();
}

class _SniffedNetworkImageState extends State<_SniffedNetworkImage> {
  late Future<Uint8List> _future;

  Future<Uint8List> _load() async {
    final response = await Dio().get<List<int>>(
      widget.source,
      options: Options(
        responseType: ResponseType.bytes,
        validateStatus: (_) => true,
        headers: const {'User-Agent': 'GitChat'},
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300 || response.data == null) {
      throw StateError('HTTP $status');
    }
    return Uint8List.fromList(response.data!);
  }

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(_SniffedNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) _future = _load();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return widget.broken;
        final bytes = snapshot.data;
        if (bytes == null) {
          return SizedBox(
            width: widget.width,
            height: widget.height,
            child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        if (looksLikeSvgBytes(bytes)) {
          return SvgPicture.memory(
            bytes,
            width: widget.width,
            height: widget.height,
            fit: widget.fit,
            placeholderBuilder: (_) => widget.broken,
          );
        }
        return Image.memory(
          bytes,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          cacheWidth: widget.cacheWidth,
          cacheHeight: widget.cacheHeight,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => widget.broken,
        );
      },
    );
  }
}
