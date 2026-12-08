// apps/client/lib/core/theme/app_spacing.dart
import 'package:material_ui/material_ui.dart';

/// Spacing and sizing tokens.
///
/// Every screen uses these values instead of raw numbers so the layout stays
/// consistent and anti-congestion rules are enforceable in one place.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  static const double cardRadius = 14.0;
  static const double inputRadius = 12.0;
  static const double buttonRadius = 10.0;

  static const double cardPadding = 20.0;
  static const double navRailWidth = 76.0;
  static const double sidebarWidth = 220.0;
  static const double masterPaneWidth = 340.0;
  static const double feedMaxWidth = 680.0;
  static const double authMaxWidth = 420.0;

  static const double mobileBreakpoint = 640.0;
  static const double desktopBreakpoint = 1024.0;
  static const double masterDetailBreakpoint = 900.0;
}

/// Responsive horizontal page padding: 16 mobile / 24 tablet / 32 desktop.
double pagePadding(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  if (width < AppSpacing.mobileBreakpoint) return AppSpacing.lg;
  if (width < AppSpacing.desktopBreakpoint) return AppSpacing.xl;
  return AppSpacing.xxl;
}

bool isMobile(BuildContext context) =>
    MediaQuery.sizeOf(context).width < AppSpacing.mobileBreakpoint;

bool isTablet(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return width >= AppSpacing.mobileBreakpoint &&
      width < AppSpacing.desktopBreakpoint;
}

bool isDesktop(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= AppSpacing.desktopBreakpoint;

/// Centers single-column content and caps it at [maxWidth] on wide screens.
Widget constrainedPage({
  required Widget child,
  double maxWidth = AppSpacing.feedMaxWidth,
  EdgeInsetsGeometry padding = const EdgeInsets.all(AppSpacing.lg),
}) {
  return Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(padding: padding, child: child),
    ),
  );
}
