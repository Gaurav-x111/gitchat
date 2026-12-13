// apps/client/lib/features/code/widgets/github_readme_card.dart
import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/chat_links.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../di/providers.dart';

bool _isSafeUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
}


/// Shields.io badge URLs often omit the `.svg` suffix (query-driven SVG),
/// and serve SVG by default — those must go through flutter_svg, not
/// Image.network (which renders SVG bytes as a broken raster).
bool _isSvgUrl(Uri uri) {
  return uri.host == 'img.shields.io' ||
      uri.path.toLowerCase().endsWith('.svg') ||
      uri.queryParameters['format'] == 'svg';
}

/// True when [value] is an SVG image URL (used by tests + image builders).
bool isSvgImageUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null && _isSvgUrl(uri);
}

/// Shields.io badges are inline pills: fixed 20px height with a
/// proportional width derived from the SVG viewBox aspect ratio.
const double readmeBadgeHeight = 20;

/// Marker alt-text used by the sanitizer for inline video embeds.
const String readmeVideoAltMarker = '__gitchat_video__';

/// True for shields.io badge URLs (any format).
bool isShieldsBadgeUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null && uri.host == 'img.shields.io';
}

/// True for animated GIF URLs (must render via raster Image, never SVG).
bool isGifImageUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null && uri.path.toLowerCase().endsWith('.gif');
}

/// True for streamable video URLs (.mp4/.webm/.mov or GitHub attachments).
bool isVideoUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null) return false;
  final path = uri.path.toLowerCase();
  return path.endsWith('.mp4') ||
      path.endsWith('.webm') ||
      path.endsWith('.mov') ||
      path.endsWith('.m4v') ||
      (uri.host == 'github.com' && path.contains('/user-attachments/assets/'));
}

/// Intrinsic SVG size parsed from viewBox (preferred) or width/height attrs.
({double w, double h})? parseSvgSize(String xml) {
  final viewBox = RegExp(r'''viewBox\s*=\s*["'][\s,]*[\d.\-]+[\s,]+([\d.\-]+)[\s,]+([\d.\-]+)[\s,]+([\d.\-]+)''')
      .firstMatch(xml);
  if (viewBox != null) {
    final w = double.tryParse(viewBox.group(2)!);
    final h = double.tryParse(viewBox.group(3)!);
    if (w != null && h != null && w > 0 && h > 0) return (w: w, h: h);
  }
  final wAttr = RegExp(r'''\bwidth\s*=\s*["']?\s*([\d.]+)(?:px|pt)?["']?''')
      .firstMatch(xml);
  final hAttr = RegExp(r'''\bheight\s*=\s*["']?\s*([\d.]+)(?:px|pt)?["']?''')
      .firstMatch(xml);
  final w = double.tryParse(wAttr?.group(1) ?? '');
  final h = double.tryParse(hAttr?.group(1) ?? '');
  if (w != null && h != null && w > 0 && h > 0) return (w: w, h: h);
  return null;
}

/// Injects `viewBox="0 0 W H"` into the opening `<svg>` tag when absent.
///
/// Shields.io serves `<svg width="124" height="28">` **without** a viewBox:
/// flutter_svg then uses the raw 124×28 coordinate space inside the small
/// badge box and crops it. With a viewBox matching the intrinsic size, the
/// badge scales proportionally to [readmeBadgeHeight] with no clipping.
/// Returns the input unchanged when it already has a viewBox, has no
/// parseable size, or contains no `<svg` tag.
String injectSvgViewBox(String xml) {
  final svgTag = RegExp(r'<svg\b[^>]*>', caseSensitive: false).firstMatch(xml);
  if (svgTag == null) return xml;
  final tag = svgTag.group(0)!;
  if (RegExp(r'\bviewBox\s*=', caseSensitive: false).hasMatch(tag)) return xml;
  final size = parseSvgSize(tag);
  if (size == null) return xml;
  String fmt(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : v.toString();
  final patched =
      '<svg viewBox="0 0 ${fmt(size.w)} ${fmt(size.h)}"${tag.substring(4)}';
  // tag.substring(4) keeps everything after "<svg" (attrs + '>').
  return xml.replaceRange(svgTag.start, svgTag.end, patched);
}

/// Rewrites a shields.io badge URL to its PNG form: appends `.png` to the
/// path (before any query string) unless it already ends in a raster
/// extension. Shields serves crisp PNGs at the exact `for-the-badge`
/// aspect, avoiding flutter_svg cropping entirely. Non-shields URLs are
/// returned unchanged.
String shieldsPngUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host != 'img.shields.io') return url;
  final lowerPath = uri.path.toLowerCase();
  if (lowerPath.endsWith('.png') ||
      lowerPath.endsWith('.jpg') ||
      lowerPath.endsWith('.jpeg') ||
      lowerPath.endsWith('.webp') ||
      lowerPath.endsWith('.gif')) {
    return url;
  }
  return uri.replace(path: '${uri.path}.png').toString();
}

/// Proportional badge width for [readmeBadgeHeight] from the SVG aspect.
double badgeTargetWidth(double svgW, double svgH) {
  if (svgH <= 0) return readmeBadgeHeight * 4;
  return (svgW / svgH * readmeBadgeHeight).clamp(24.0, 400.0);
}

final Map<String, String> _badgeSvgCache = <String, String>{};

/// Test seam for badge SVG fetching (defaults to a plain Dio GET).
@visibleForTesting
Future<String> Function(String url)? badgeFetcherOverride;

Future<String> _fetchBadgeSvg(String url) async {
  final override = badgeFetcherOverride;
  if (override != null) return override(url);
  final response = await Dio().get<String>(
    url,
    options: Options(responseType: ResponseType.plain),
  );
  final xml = response.data;
  if (xml == null || xml.isEmpty) throw StateError('empty svg');
  return xml;
}

/// Shields.io badge: fetches the SVG text, pins both dimensions from its
/// viewBox aspect (height alone makes flutter_svg blow up `for-the-badge`
/// SVGs), and falls back to a styled pill chip with the alt text.
class ReadmeBadgeImage extends StatefulWidget {
  const ReadmeBadgeImage({
    super.key,
    required this.url,
    this.alt,
    this.placeholderColor,
  });

  final String url;
  final String? alt;
  final Color? placeholderColor;

  @override
  State<ReadmeBadgeImage> createState() => _ReadmeBadgeImageState();
}

class _ReadmeBadgeImageState extends State<ReadmeBadgeImage> {
  String? _svgXml;
  bool _failed = false;
  bool _pngFailed = false;

  /// Shields.io badges render fastest/cleanest as native PNGs.
  bool get _preferPng =>
      isShieldsBadgeUrl(widget.url) && !_pngFailed;

  @override
  void initState() {
    super.initState();
    if (_preferPng) return; // PNG path needs no SVG fetch
    final cached = _badgeSvgCache[widget.url];
    if (cached != null) {
      _svgXml = cached;
    } else {
      unawaited(_fetch());
    }
  }

  Future<void> _fetch() async {
    try {
      final xml = await _fetchBadgeSvg(widget.url);
      _badgeSvgCache[widget.url] = xml;
      if (mounted) setState(() => _svgXml = xml);
    } on Object catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Widget _pillChip() => Container(
        height: readmeBadgeHeight,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.grey.shade800,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          (widget.alt?.isNotEmpty ?? false) ? widget.alt! : 'Badge',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: 11, color: widget.placeholderColor ?? Colors.grey),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(widget.url);
    final Widget child;
    if (_preferPng) {
      // Fast path: shields.io serves an exact-aspect PNG; raster avoids
      // every flutter_svg sizing/cropping edge case.
      child = Image.network(
        shieldsPngUrl(widget.url),
        height: readmeBadgeHeight,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) {
          if (mounted && !_pngFailed) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                setState(() => _pngFailed = true);
                unawaited(_fetch());
              }
            });
          }
          return _pillChip();
        },
      );
    } else if (_svgXml != null) {
      final size = parseSvgSize(_svgXml!);
      final targetWidth =
          size == null ? null : badgeTargetWidth(size.w, size.h);
      child = SizedBox(
        // Explicit box: Wrap/flutter_svg must never stretch or clip the
        // SVG beyond its intrinsic aspect at 20px height.
        width: targetWidth,
        height: readmeBadgeHeight,
        child: SvgPicture.string(
          // SVGs lacking viewBox (width/height only) -> flutter_svg crops;
          // inject a matching viewBox so contain-scaling works.
          injectSvgViewBox(_svgXml!),
          width: targetWidth,
          height: readmeBadgeHeight,
          fit: BoxFit.contain,
        ),
      );
    } else if (_failed || uri == null || !_isSvgUrl(uri)) {
      // Raster badge (rare) or failed fetch: raster image / pill fallback.
      child = _failed
          ? _pillChip()
          : Image.network(
              widget.url,
              height: readmeBadgeHeight,
                    fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => _pillChip(),
            );
    } else {
      child = _pillChip();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(height: readmeBadgeHeight, child: child),
    );
  }
}

/// Inline README video: 16:9 card with play/pause, progress, mute, and a
/// fullscreen dialog. Falls back to launching externally on codec errors.
class ReadmeVideoPlayer extends StatefulWidget {
  const ReadmeVideoPlayer({super.key, required this.url, this.title});

  final String url;
  final String? title;

  @override
  State<ReadmeVideoPlayer> createState() => _ReadmeVideoPlayerState();
}

/// Headers sent with every inline README video request: GitHub's
/// user-attachments CDN redirects and rejects header-less ExoPlayer
/// requests more often than browser-like ones.
const Map<String, String> readmeVideoHttpHeaders = <String, String>{
  'User-Agent': 'GitChat-App',
  'Accept': '*/*',
};

class _ReadmeVideoPlayerState extends State<ReadmeVideoPlayer> {
  VideoPlayerController? _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  void _onControllerTick() {
    final controller = _controller;
    if (controller != null &&
        controller.value.hasError &&
        !_failed &&
        mounted) {
      setState(() => _failed = true);
    }
  }

  Future<void> _init() async {
    _controller?.removeListener(_onControllerTick);
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(widget.url),
      httpHeaders: readmeVideoHttpHeaders,
    );
    _controller = controller;
    controller.addListener(_onControllerTick);
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _failed = controller.value.hasError);
    } on Object catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _retry() async {
    setState(() => _failed = false);
    final old = _controller;
    _controller = null;
    await old?.dispose();
    if (!mounted) return;
    await _init();
  }

  @override
  void dispose() {
    _controller?.removeListener(_onControllerTick);
    _controller?.dispose();
    super.dispose();
  }

  void _openFullscreen() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: EdgeInsets.zero,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: controller.value.aspectRatio == 0
                    ? 16 / 9
                    : controller.value.aspectRatio,
                child: ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: controller,
                  builder: (context, value, _) => GestureDetector(
                    onTap: () {
                      if (value.isPlaying) {
                        unawaited(controller.pause());
                      } else {
                        unawaited(controller.play());
                      }
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        VideoPlayer(controller),
                        if (!value.isPlaying)
                          const Center(
                            child: Icon(Icons.play_circle_fill,
                                color: Colors.white, size: 64),
                          ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: VideoProgressIndicator(
                            controller,
                            allowScrubbing: true,
                            padding:
                                const EdgeInsets.symmetric(vertical: 8),
                            colors: const VideoProgressColors(
                              playedColor: Colors.white,
                              bufferedColor: Colors.white38,
                              backgroundColor: Colors.white24,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                tooltip: 'Close video',
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_failed) {
      return InkWell(
        onTap: () =>
            unawaited(launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication)),
        child: Container(
          height: 120,
          decoration: BoxDecoration(
            color: Colors.grey.shade900,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.play_circle_outline,
                    color: Colors.white, size: 40),
                const SizedBox(height: 8),
                const Text('Tap to open video',
                    style: TextStyle(color: Colors.white70)),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (controller == null || !controller.value.isInitialized) {
      return Container(
        height: 120,
        decoration: BoxDecoration(
          color: Colors.grey.shade900,
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: controller.value.aspectRatio == 0
            ? 16 / 9
            : controller.value.aspectRatio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            VideoPlayer(controller),
            Positioned.fill(
              child: GestureDetector(
                onTap: () {
                  if (controller.value.isPlaying) {
                    unawaited(controller.pause());
                  } else {
                    unawaited(controller.play());
                  }
                  setState(() {});
                },
                child: ColoredBox(
                  color: controller.value.isPlaying
                      ? Colors.transparent
                      : Colors.black38,
                  child: controller.value.isPlaying
                      ? null
                      : const Center(
                          child: Icon(Icons.play_circle_fill,
                              color: Colors.white, size: 56),
                        ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VideoProgressIndicator(
                    controller,
                    allowScrubbing: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    colors: const VideoProgressColors(
                      playedColor: Colors.white,
                      bufferedColor: Colors.white38,
                      backgroundColor: Colors.white24,
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: controller.value.volume == 0 ? 'Unmute' : 'Mute',
                        icon: Icon(
                          controller.value.volume == 0
                              ? Icons.volume_off
                              : Icons.volume_up,
                          color: Colors.white,
                        ),
                        onPressed: () {
                          unawaited(controller.setVolume(
                              controller.value.volume == 0 ? 1 : 0));
                          setState(() {});
                        },
                      ),
                      IconButton(
                        tooltip: 'Fullscreen',
                        icon: const Icon(Icons.fullscreen, color: Colors.white),
                        onPressed: _openFullscreen,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String? _htmlAttribute(String tag, String name) {
  final pattern = '\\b$name\\s*=\\s*[\\x22\\x27]([^\\x22\\x27]*)[\\x22\\x27]';
  return RegExp(pattern, caseSensitive: false).firstMatch(tag)?.group(1);
}

String _stripHtmlTags(String value) =>
    value.replaceAll(RegExp(r'</?[A-Za-z][^>]*>'), '');

/// Resolves a README media/link URL against its repository:
/// - `github.com/<o>/<r>/blob/<branch>/<path>` -> raw URL (media) or kept
///   as the blob URL for links (routes in-app via openChatUrl).
/// - Relative paths (`demo.gif`, `./a/b.png`, `/docs/p.gif`, `../x.png`)
///   -> `https://raw.githubusercontent.com/<owner>/<repo>/<branch>/<clean>`
///   for media, or the corresponding blob URL for links.
/// - Already-absolute http(s), data:, anchors, and mailto: pass through.
String resolveRepoMediaUrl(
  String url, {
  String? owner,
  String? repo,
  String branch = 'main',
  bool media = true,
}) {
  final trimmed = url.trim();
  if (trimmed.isEmpty ||
      trimmed.startsWith('#') ||
      trimmed.startsWith('data:') ||
      trimmed.startsWith('mailto:') ||
      trimmed.startsWith('tel:')) {
    return trimmed;
  }
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  final uri = Uri.tryParse(trimmed);
  if (uri != null && uri.hasScheme) {
    // github.com blob URL -> raw (media) ; keep blob for links.
    if (!media) return trimmed;
    final segs = uri.pathSegments;
    if (uri.host == 'github.com' &&
        segs.length >= 5 &&
        segs[2] == 'blob') {
      final path = segs.sublist(4).join('/');
      return 'https://raw.githubusercontent.com/${segs[0]}/${segs[1]}/${segs[3]}/$path';
    }
    return trimmed;
  }
  if (owner == null || owner.isEmpty || repo == null || repo.isEmpty) {
    return trimmed;
  }
  // Clean relative path: drop '.'/empty, resolve '..' clamped at repo root.
  final clean = <String>[];
  for (final seg in trimmed.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (clean.isNotEmpty) clean.removeLast();
      continue;
    }
    clean.add(seg);
  }
  if (clean.isEmpty) return trimmed;
  final joined = clean.join('/');
  final ref = branch.isEmpty ? 'main' : branch;
  return media
      ? 'https://raw.githubusercontent.com/$owner/$repo/$ref/$joined'
      : 'https://github.com/$owner/$repo/blob/$ref/$joined';
}

/// Percent-encodes unescaped spaces inside Markdown link/image
/// destinations: `[text](https://example.com/in/karuna karki)` becomes
/// `[text](https://example.com/in/karuna%20karki)` so the destination
/// parses as one URL instead of leaking raw `[` / `](...)` text.
/// A trailing `"title"` part keeps its separating space.
String encodeMarkdownDestSpaces(String source) {
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    final open = source.indexOf('](', i);
    if (open < 0) {
      out.write(source.substring(i));
      break;
    }
    final close = source.indexOf(')', open + 2);
    if (close < 0) {
      out.write(source.substring(i));
      break;
    }
    out.write(source.substring(i, open + 2));
    var dest = source.substring(open + 2, close);
    final titleMatch = RegExp(r'^(.*\S)\s+"[^"]*"\s*$').firstMatch(dest);
    if (titleMatch != null) {
      final titleStart = dest.lastIndexOf('"');
      final title = dest.substring(dest.lastIndexOf(' ', titleStart));
      // Encoded dest + the original separator/title tail unchanged.
      final destOnly = titleMatch.group(1)!;
      final tail =
          dest.substring(destOnly.length);
      dest = '${destOnly.replaceAll(' ', '%20')}$tail';
      // title variable retained for clarity; tail already carries it.
      assert(title.isNotEmpty);
    } else {
      dest = dest.trim().replaceAll(' ', '%20').replaceAll('\t', '%20');
    }
    out.write(dest);
    out.write(')');
    i = close + 1;
  }
  return out.toString();
}

/// Social/icon image URLs (simple-icons, devicon `/icons/…`, icons8,
/// brand-named files): these are inline glyphs, never block images.
bool isInlineIconImageUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null) return false;
  final haystack = '${uri.host}${uri.path}'.toLowerCase();
  if (haystack.contains('/icons/') || haystack.contains('icon')) return true;
  const brands = <String>[
    'linkedin', 'github', 'gitlab', 'twitter', 'instagram', 'facebook',
    'youtube', 'gmail', 'stackoverflow', 'icons8', 'simple-icons',
    'devicon', 'whatsapp', 'telegram', 'discord', 'twitch',
  ];
  return brands.any(haystack.contains);
}

/// Resolve a README link href for tapping: absolute URLs pass through,
/// relative paths resolve against the repo blob URL so taps always open
/// something instead of being dropped as "unsafe".
String resolveReadmeLinkHref(
  String href, {
  String? owner,
  String? repo,
  String branch = 'main',
}) {
  final trimmed = href.trim();
  if (trimmed.isEmpty) return trimmed;
  final uri = Uri.tryParse(trimmed);
  if (uri != null && uri.hasScheme) return trimmed;
  return resolveRepoMediaUrl(trimmed,
      owner: owner, repo: repo, branch: branch, media: false);
}

String sanitizeReadmeMarkdown(
  String source, {
  String? owner,
  String? repo,
  String branch = 'main',
}) {
  String? resolveMedia(String? value) {
    if (value == null) return null;
    final resolved = resolveRepoMediaUrl(value,
        owner: owner, repo: repo, branch: branch);
    return _isSafeUrl(resolved) ? resolved : null;
  }

  String? resolveLink(String? value) {
    if (value == null) return null;
    final resolved = resolveRepoMediaUrl(value,
        owner: owner, repo: repo, branch: branch, media: false);
    return _isSafeUrl(resolved) ? resolved : null;
  }
  var text = source.replaceAll('\r\n', '\n');
  text = text.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  text = text.replaceAll(
    RegExp(r'<svg\b[^>]*>.*?</svg\s*>', caseSensitive: false, dotAll: true),
    '',
  );
  text = text.replaceAll(RegExp(r'<svg\b[^>]*/>', caseSensitive: false), '');
  text = text.replaceAll(
    RegExp(r'<br\s*/?>', caseSensitive: false),
    '\n',
  );
  // <video src>/<source src> embeds become marker-alt markdown images
  // that sizedImageBuilder turns into inline players.
  text = text.replaceAllMapped(
    RegExp(r'<(?:video|source)\b[^>]*>', caseSensitive: false),
    (match) {
      final src = resolveMedia(_htmlAttribute(match.group(0)!, 'src'));
      if (src == null) return '';
      return '![$readmeVideoAltMarker]($src)';
    },
  );
  text = text.replaceAllMapped(
    RegExp(r'<img\b[^>]*>', caseSensitive: false),
    (match) {
      final tag = match.group(0)!;
      final src = resolveMedia(_htmlAttribute(tag, 'src'));
      if (src == null) return '';
      return '![${_htmlAttribute(tag, 'alt') ?? ''}]($src)';
    },
  );
  text = text.replaceAllMapped(
    RegExp(
      r'<a\b[^>]*?href\s*=\s*[\x22\x27]([^\x22\x27]*)[\x22\x27][^>]*>(.*?)</a\s*>',
      caseSensitive: false,
      dotAll: true,
    ),
    (match) {
      final rawHref = match.group(1) ?? match.group(2) ?? match.group(3) ?? '';
      final href = resolveLink(rawHref);
      final label = _stripHtmlTags(match.group(2) ?? '').trim();
      if (href == null || label.isEmpty) return label;
      if (isVideoUrl(href)) return '![$readmeVideoAltMarker]($href)';
      return '[$label]($href)';
    },
  );
  // Block wrappers (<p>/<div>/<h1>-<h6> align=center, ...) must break lines,
  // not vanish: vanishing them after an indented link line makes the
  // Markdown parser treat following lines as an indented code block.
  text = text.replaceAllMapped(
    RegExp(r'</?(?:p|div|h[1-6]|section|article|header|footer|main|center)\b[^>]*>',
        caseSensitive: false),
    (_) => '\n',
  );
  text = _stripHtmlTags(text);
  // Bare standalone video/GitHub-attachment URLs become inline players.
  text = text.replaceAllMapped(
    RegExp(r'^[\s]*?(https?://[^\s)]+)[\s]*$', multiLine: true),
    (match) {
      final url = match.group(1)!;
      return isVideoUrl(url) ? '![$readmeVideoAltMarker]($url)' : match.group(0)!;
    },
  );
  // Encode spaces inside destinations first (e.g.
  // `[in](https://linkedin.com/in/karuna karki)`), otherwise the rewrite
  // below leaks raw `[in](...` text that never launches the browser.
  text = encodeMarkdownDestSpaces(text);
  // Nested badge links `[![alt](img)](href)`: resolve both URLs and park
  // them behind placeholders so the generic pass below (whose label
  // pattern stops at the first `]`) cannot corrupt them.
  final nestedBadges = <String>[];
  text = text.replaceAllMapped(
    RegExp(r'\[!\[([^\]]*)\]\(\s*([^\s)]+)(?:\s+"[^"]*")?\s*\)\]\(\s*([^\s)]+)(?:\s+"[^"]*")?\s*\)'),
    (match) {
      final img = resolveMedia(match.group(2));
      final link = resolveLink(match.group(3));
      if (img == null || link == null) return match.group(0)!;
      if (isVideoUrl(link)) return '![$readmeVideoAltMarker]($link)';
      nestedBadges.add('[![${match.group(1) ?? ''}]($img)]($link)');
      return '@@GITCHAT_BADGE_${nestedBadges.length - 1}@@';
    },
  );
  // Markdown images/links with relative or blob URLs resolve against the
  // repo; markdown *links* to videos become inline players. Images are
  // distinguished by the leading '!'.
  text = text.replaceAllMapped(
    RegExp(r'(!?)\[([^\]]*)\]\(\s*([^\s)]+)(?:\s+"[^"]*")?\s*\)'),
    (match) {
      final bang = match.group(1) ?? '';
      final label = match.group(2) ?? '';
      final rawUrl = match.group(3) ?? '';
      if (bang == '!') {
        final resolved = resolveMedia(rawUrl);
        return resolved == null ? match.group(0)! : '![$label]($resolved)';
      }
      final resolved = resolveLink(rawUrl);
      if (resolved == null) return match.group(0)!;
      if (isVideoUrl(
          resolveRepoMediaUrl(rawUrl, owner: owner, repo: repo, branch: branch))) {
        return '![$readmeVideoAltMarker](${resolveRepoMediaUrl(rawUrl, owner: owner, repo: repo, branch: branch)})';
      }
      return '[$label]($resolved)';
    },
  );
  for (var i = 0; i < nestedBadges.length; i++) {
    text = text.replaceAll('@@GITCHAT_BADGE_$i@@', nestedBadges[i]);
  }
  // Dedent (outside fenced blocks) markdown link/image/heading lines so
  // HTML-wrapped profile READMEs never render as monospace code boxes.
  final lines = text.split('\n');
  var inFence = false;
  for (var i = 0; i < lines.length; i++) {
    final trimmedLeft = lines[i].trimLeft();
    if (trimmedLeft.startsWith('```')) {
      inFence = !inFence;
      continue;
    }
    if (inFence) continue;
    if (trimmedLeft.startsWith('![') ||
        trimmedLeft.startsWith('[') ||
        trimmedLeft.startsWith('#')) {
      lines[i] = trimmedLeft;
    }
  }
  text = lines.join('\n');
  return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

class GitHubReadmeCard extends ConsumerWidget {
  const GitHubReadmeCard({
    super.key,
    required this.owner,
    required this.repo,
    this.branch = 'main',
    this.collapsible = true,
  });

  final String owner;
  final String repo;

  /// Branch the README (and its relative media) belongs to.
  final String branch;
  final bool collapsible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final effectiveBranch = branch.isEmpty ? 'main' : branch;
    final readme =
        ref.watch(githubRepoReadmeProvider('$owner/$repo@$effectiveBranch'));
    final raw = readme.valueOrNull;
    if (raw == null || raw.trim().isEmpty) return const SizedBox.shrink();
    final data = sanitizeReadmeMarkdown(raw,
        owner: owner, repo: repo, branch: effectiveBranch);
    if (data.isEmpty) return const SizedBox.shrink();
    final imageMaxWidth = math.min(
      600.0,
      math.max(160.0, MediaQuery.sizeOf(context).width - 96),
    );

    final body = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 560),
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: MarkdownBody(
            data: data,
            styleSheet: MarkdownStyleSheet(
              p: TextStyle(
                  color: colors.textPrimary, fontSize: 14, height: 1.5),
              h1: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  height: 1.3),
              h2: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  height: 1.3),
              h3: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  height: 1.35),
              h4: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  height: 1.4),
              h5: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.45),
              h6: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.45),
              tableBody: TextStyle(
                  color: colors.textPrimary, fontSize: 14, height: 1.5),
              tableHead: TextStyle(
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
              tableBorder:
                  TableBorder.all(color: colors.borderSubtle, width: 1),
              tableCellsDecoration: BoxDecoration(color: colors.bgElevated),
              a: TextStyle(
                  color: colors.accentBlue,
                  decoration: TextDecoration.underline),
              code: TextStyle(
                color: colors.accentBlue,
                backgroundColor: colors.bgElevated,
                fontFamily: 'JetBrains Mono',
                fontSize: 12,
              ),
              codeblockDecoration: BoxDecoration(
                color: colors.bgCanvas,
                borderRadius: BorderRadius.circular(AppSpacing.sm),
                border: Border.all(color: colors.borderSubtle),
              ),
              blockquoteDecoration: BoxDecoration(
                color: colors.bgElevated,
                border: Border(
                    left: BorderSide(color: colors.borderSubtle, width: 3)),
              ),
              listBullet: TextStyle(color: colors.textPrimary, fontSize: 13),
            ),
            sizedImageBuilder: (config) {
              // Resolve relative/blob URLs against this repo+branch first
              // (markdown images bypass the sanitizer's HTML passes).
              final url = resolveRepoMediaUrl(
                config.uri.toString(),
                owner: owner,
                repo: repo,
                branch: effectiveBranch,
              );
              // Inline video embeds (marker alt or video file/attachment URL).
              if (config.alt == readmeVideoAltMarker || isVideoUrl(url)) {
                return ReadmeVideoPlayer(url: url, title: config.alt);
              }
              // Animated GIFs always raster (Image.network animates frames).
              if (isGifImageUrl(url)) {
                return ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: imageMaxWidth,
                    maxHeight: math.min(280.0, imageMaxWidth * 0.75),
                  ),
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    cacheWidth: 800,
                    gaplessPlayback: true,
                    loadingBuilder: (context, child, progress) =>
                        progress == null
                            ? child
                            : const SizedBox(
                                height: 120,
                                child: Center(
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                ),
                              ),
                    errorBuilder: (_, __, ___) => Text('Image: ${config.alt}'),
                  ),
                );
              }
              // Shields.io badges: inline 20px pills with proportional width.
              if (isShieldsBadgeUrl(url)) {
                return ReadmeBadgeImage(
                  url: url,
                  alt: config.alt,
                  placeholderColor: colors.textSecondary,
                );
              }
              // Social/icon glyphs (LinkedIn 'in', GitHub, …): render at
              // icon size (max 32dp tall) — never stretched to full width.
              if (isInlineIconImageUrl(url)) {
                return Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    height: 32,
                    child: _isSvgUrl(Uri.parse(url))
                        ? SvgPicture.network(
                            url,
                            height: 32,
                            fit: BoxFit.contain,
                            placeholderBuilder: (_) =>
                                Text(config.alt ?? '•'),
                          )
                        : Image.network(
                            url,
                            height: 32,
                            fit: BoxFit.contain,
                            cacheWidth: 128,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) =>
                                Text(config.alt ?? '•'),
                          ),
                  ),
                );
              }
              // Standalone Markdown images: capped block images.
              return ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: imageMaxWidth,
                  maxHeight: math.min(280.0, imageMaxWidth * 0.75),
                ),
                child: _isSvgUrl(Uri.parse(url))
                    ? SvgPicture.network(
                        url,
                        fit: BoxFit.contain,
                        placeholderBuilder: (_) => Text(
                          (config.alt?.isNotEmpty ?? false)
                              ? config.alt!
                              : 'Image',
                          style: TextStyle(color: colors.textSecondary),
                        ),
                      )
                    // Sniffs SVG-bytes vs raster: camo/stats URLs often serve
                    // SVG without a .svg suffix (raster decode warns/fails).
                    : LocalMediaImage(
                        source: url,
                        fit: BoxFit.contain,
                      ),
              );
            },
            onTapLink: (text, href, title) {
              if (href == null) return;
              // Relative hrefs resolve against the repo blob URL instead
              // of being dropped; github.com opens inside GitChat,
              // everything else externally (launchUrl in openChatUrl).
              final resolved = resolveReadmeLinkHref(
                href,
                owner: owner,
                repo: repo,
                branch: effectiveBranch,
              );
              if (!_isSafeUrl(resolved)) return;
              unawaited(openChatUrl(context, resolved));
            },
          ),
        ),
      ),
    );

    if (!collapsible) return body;

    // Material ancestor so the ExpansionTile's ListTile splash isn't
    // hidden by a decorated ancestor (debug assertion in sheets/cards).
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        title: Row(
        children: [
          Icon(Icons.description_outlined, size: 18, color: colors.accentBlue),
          const SizedBox(width: AppSpacing.sm),
          Text(
            'README.md',
            style: TextStyle(
              color: colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
        initiallyExpanded: true,
        tilePadding: EdgeInsets.zero,
        children: [body],
      ),
    );
  }
}
