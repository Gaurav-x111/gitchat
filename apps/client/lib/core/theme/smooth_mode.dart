// apps/client/lib/core/theme/smooth_mode.dart
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

enum SmoothMode {
  auto,
  on,
  off;

  String get storageValue => name;

  String get label => switch (this) {
        SmoothMode.auto => 'Auto',
        SmoothMode.on => 'On',
        SmoothMode.off => 'Off',
      };

  String get description => switch (this) {
        SmoothMode.auto => 'Use blur normally and suggest Smooth Mode if frames drop',
        SmoothMode.on => 'Reduce blur with solid obsidian surfaces for smoother frames',
        SmoothMode.off => 'Always render blur and glass effects',
      };

  static SmoothMode parse(String? value) {
    switch (value) {
      case 'on':
        return SmoothMode.on;
      case 'off':
        return SmoothMode.off;
      case 'auto':
      default:
        return SmoothMode.auto;
    }
  }
}

const String kSmoothModePrefsKey = 'smooth_mode_v1';
const Color kObsidianCanvas = Color(0xFF0E131B);
const Color kObsidianSurface = Color(0xFF1E2530);
const Color kObsidianBorder = Color(0xFF263854);

/// Shared surface/backdrop wrapper. When Smooth Mode is active it replaces
/// `BackdropFilter` blur with a solid/translucent obsidian surface.
class AdaptiveBlur extends StatelessWidget {
  const AdaptiveBlur({
    super.key,
    required this.smooth,
    required this.child,
    this.blurSigma = 18,
    this.backgroundColor = const Color(0xCC0E131B),
    this.borderRadius,
    this.border,
  });

  final bool smooth;
  final Widget child;
  final double blurSigma;
  final Color backgroundColor;
  final BorderRadius? borderRadius;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    if (smooth) {
      final box = Container(
        key: const Key('smooth-solid-surface'),
        decoration: BoxDecoration(
          color: kObsidianSurface,
          borderRadius: borderRadius,
          border: border,
        ),
        child: child,
      );
      return box;
    }
    final blurred = BackdropFilter(
      key: const Key('smooth-blur-surface'),
      filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
      child: Container(
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: borderRadius,
          border: border,
        ),
        child: child,
      ),
    );
    if (borderRadius == null) return blurred;
    return ClipRRect(borderRadius: borderRadius!, child: blurred);
  }
}

/// App-wide wrapper that reads the persisted Smooth Mode preference.
class GitChatSurface extends StatelessWidget {
  const GitChatSurface({
    super.key,
    required this.smooth,
    required this.child,
    this.blurSigma = 18,
    this.backgroundColor = const Color(0xCC0E131B),
    this.borderRadius,
    this.border,
  });

  final bool smooth;
  final Widget child;
  final double blurSigma;
  final Color backgroundColor;
  final BorderRadius? borderRadius;
  final BoxBorder? border;

  bool get effectiveSmooth => smooth;

  @override
  Widget build(BuildContext context) => AdaptiveBlur(
        smooth: effectiveSmooth,
        blurSigma: blurSigma,
        backgroundColor: backgroundColor,
        borderRadius: borderRadius,
        border: border,
        child: child,
      );
}
