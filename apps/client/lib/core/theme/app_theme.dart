/*
 * apps/client/lib/core/theme/app_theme.dart
 *
 * GitHub Dark Dimmed / Linear-inspired design tokens for GitChat.
 * UI type uses Inter; code, slashes and node IDs use JetBrains Mono.
 */

import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import 'app_spacing.dart';

class AppColors {
  const AppColors({
    required this.bgCanvas,
    required this.bgSurface,
    required this.bgElevated,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.accentBlue,
    required this.statusOnline,
    required this.statusOffline,
    required this.accentPurple,
    required this.dangerRed,
    required this.successGreen,
  });

  final Color bgCanvas;
  final Color bgSurface;
  final Color bgElevated;
  final Color borderSubtle;
  final Color textPrimary;
  final Color textSecondary;
  final Color accentBlue;
  final Color statusOnline;
  final Color statusOffline;
  final Color accentPurple;
  final Color dangerRed;
  final Color successGreen;

  static const AppColors dark = AppColors(
    bgCanvas: Color(0xFF0D1117),
    bgSurface: Color(0xFF161B22),
    bgElevated: Color(0xFF21262D),
    borderSubtle: Color(0xFF30363D),
    textPrimary: Color(0xFFE6EDF3),
    textSecondary: Color(0xFF8B949E),
    accentBlue: Color(0xFF58A6FF),
    statusOnline: Color(0xFF3FB950),
    statusOffline: Color(0xFF6E7681),
    accentPurple: Color(0xFFBC8CFF),
    dangerRed: Color(0xFFF85149),
    successGreen: Color(0xFF238636),
  );

  static const AppColors light = AppColors(
    bgCanvas: Color(0xFFFFFFFF),
    bgSurface: Color(0xFFF6F8FA),
    bgElevated: Color(0xFFEEF1F5),
    borderSubtle: Color(0xFFD0D7DE),
    textPrimary: Color(0xFF1F2328),
    textSecondary: Color(0xFF656D76),
    accentBlue: Color(0xFF0969DA),
    statusOnline: Color(0xFF2DA44E),
    statusOffline: Color(0xFF6E7681),
    accentPurple: Color(0xFF8250DF),
    dangerRed: Color(0xFFCF222E),
    successGreen: Color(0xFF2DA44E),
  );

  bool get isDark => identical(this, dark);
}

ThemeData buildTheme(AppColors c, Brightness brightness) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.accentBlue,
    onPrimary: c.bgCanvas,
    primaryContainer: c.bgElevated,
    onPrimaryContainer: c.textPrimary,
    secondary: c.accentPurple,
    onSecondary: c.bgCanvas,
    secondaryContainer: c.bgSurface,
    onSecondaryContainer: c.textPrimary,
    tertiary: c.statusOnline,
    onTertiary: c.bgCanvas,
    error: c.dangerRed,
    onError: c.bgCanvas,
    surface: c.bgSurface,
    onSurface: c.textPrimary,
    surfaceContainerHighest: c.bgElevated,
    onSurfaceVariant: c.textSecondary,
    outline: c.borderSubtle,
    outlineVariant: c.borderSubtle,
    shadow: Colors.black54,
    scrim: Colors.black54,
    inverseSurface: c.textPrimary,
    onInverseSurface: c.bgCanvas,
    inversePrimary: c.accentBlue,
    surfaceTint: Colors.transparent,
  );

  TextStyle ui(double size, FontWeight weight, Color color,
          [double? letterSpacing]) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: weight,
        color: color,
        letterSpacing: letterSpacing,
      );

  // Built manually: google_fonts 6.x still targets deprecated
  // package:flutter/material.dart, whose TextTheme is a distinct type from
  // material_ui's TextTheme in Flutter 3.47+.
  final baseText = TextTheme(
    displayLarge: ui(57, FontWeight.w400, c.textPrimary, -0.25),
    displayMedium: ui(45, FontWeight.w400, c.textPrimary),
    displaySmall: ui(36, FontWeight.w400, c.textPrimary),
    headlineLarge: ui(32, FontWeight.w400, c.textPrimary),
    headlineMedium: ui(28, FontWeight.w400, c.textPrimary),
    headlineSmall: ui(24, FontWeight.w600, c.textPrimary),
    titleLarge: ui(20, FontWeight.w600, c.textPrimary),
    titleMedium: ui(16, FontWeight.w600, c.textPrimary, 0.15),
    titleSmall: ui(14, FontWeight.w600, c.textPrimary, 0.1),
    bodyLarge: ui(16, FontWeight.w400, c.textPrimary, 0.5),
    bodyMedium: ui(14, FontWeight.w400, c.textPrimary, 0.25),
    bodySmall: ui(12, FontWeight.w400, c.textSecondary, 0.4),
    labelLarge: ui(14, FontWeight.w600, c.textPrimary, 0.1),
    labelMedium: ui(12, FontWeight.w500, c.textPrimary, 0.5),
    labelSmall: ui(11, FontWeight.w500, c.textSecondary, 0.5),
  );

  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppSpacing.inputRadius),
        borderSide: BorderSide(color: color, width: width),
      );

  WidgetStateProperty<Color?> thumbColors(Color active, Color inactive) =>
      WidgetStateProperty.resolveWith<Color?>((states) =>
          states.contains(WidgetState.selected) ? active : inactive);

  WidgetStateProperty<Color?> trackColors(Color active, Color inactive) =>
      WidgetStateProperty.resolveWith<Color?>((states) =>
          states.contains(WidgetState.selected) ? active : inactive);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bgCanvas,
    cardColor: c.bgSurface,
    dividerColor: c.borderSubtle,
    fontFamily: GoogleFonts.inter().fontFamily,
    textTheme: baseText,
    dialogTheme: DialogThemeData(
      backgroundColor: c.bgSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        side: BorderSide(color: c.borderSubtle),
      ),
      titleTextStyle: baseText.titleLarge,
      contentTextStyle: baseText.bodyMedium,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bgCanvas,
      foregroundColor: c.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 1,
      centerTitle: false,
      titleSpacing: AppSpacing.lg,
      titleTextStyle: GoogleFonts.inter(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: c.textPrimary,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.bgCanvas,
      contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg, vertical: AppSpacing.md),
      border: inputBorder(c.borderSubtle),
      enabledBorder: inputBorder(c.borderSubtle),
      focusedBorder: inputBorder(c.accentBlue, 1.5),
      errorBorder: inputBorder(c.dangerRed),
      hintStyle: TextStyle(color: c.textSecondary),
      labelStyle: TextStyle(color: c.textSecondary),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: c.successGreen,
        foregroundColor: Colors.white,
        elevation: 0,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        textStyle: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.buttonRadius)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.textPrimary,
        minimumSize: const Size(0, 48),
        side: BorderSide(color: c.borderSubtle),
        textStyle: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w500),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpacing.buttonRadius)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.accentBlue,
        textStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w500),
      ),
    ),
    iconTheme: IconThemeData(color: c.textSecondary, size: 20),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: c.textSecondary),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.bgSurface,
      elevation: 0,
      height: 68,
      indicatorColor: c.bgElevated,
      iconTheme: WidgetStateProperty.resolveWith<IconThemeData?>((states) =>
          IconThemeData(
              color: states.contains(WidgetState.selected)
                  ? c.accentBlue
                  : c.textSecondary,
              size: 22)),
      labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>((states) =>
          GoogleFonts.inter(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
            color: states.contains(WidgetState.selected)
                ? c.accentBlue
                : c.textSecondary,
          )),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: c.bgSurface,
      elevation: 0,
      selectedIconTheme: IconThemeData(color: c.accentBlue, size: 22),
      unselectedIconTheme: IconThemeData(color: c.textSecondary, size: 22),
      selectedLabelTextStyle: GoogleFonts.inter(
          fontSize: 12, fontWeight: FontWeight.w600, color: c.accentBlue),
      unselectedLabelTextStyle:
          GoogleFonts.inter(fontSize: 12, color: c.textSecondary),
      indicatorColor: Colors.transparent,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.successGreen,
      foregroundColor: Colors.white,
      elevation: 2,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.buttonRadius)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.bgElevated,
      labelStyle: GoogleFonts.inter(fontSize: 12, color: c.textPrimary),
      side: BorderSide(color: c.borderSubtle),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.sm)),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.bgElevated,
      contentTextStyle: GoogleFonts.inter(color: c.textPrimary),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpacing.buttonRadius),
        side: BorderSide(color: c.borderSubtle),
      ),
      behavior: SnackBarBehavior.floating,
    ),
    progressIndicatorTheme:
        ProgressIndicatorThemeData(color: c.accentBlue),
    switchTheme: SwitchThemeData(
      thumbColor: thumbColors(c.accentBlue, c.textSecondary),
      trackColor: trackColors(c.accentBlue.withValues(alpha: 0.35), c.borderSubtle),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.textSecondary,
      textColor: c.textPrimary,
      titleTextStyle: GoogleFonts.inter(
          fontSize: 15, fontWeight: FontWeight.w600, color: c.textPrimary),
      subtitleTextStyle: GoogleFonts.inter(
          fontSize: 13, color: c.textSecondary),
      contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(c.borderSubtle),
      radius: const Radius.circular(AppSpacing.xs),
      thickness: WidgetStateProperty.all(6),
    ),
    dividerTheme: const DividerThemeData(thickness: 1, space: 1),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: c.bgElevated,
        borderRadius: BorderRadius.circular(AppSpacing.xs),
        border: Border.all(color: c.borderSubtle),
      ),
      textStyle: GoogleFonts.inter(fontSize: 12, color: c.textPrimary),
    ),
  );
}

ThemeData darkTheme() => buildTheme(AppColors.dark, Brightness.dark);
ThemeData lightTheme() => buildTheme(AppColors.light, Brightness.light);

/// Monospace style for code blocks, slash commands and node IDs.
TextStyle codeTextStyle(BuildContext context, {double size = 13}) =>
    GoogleFonts.jetBrainsMono(
      fontSize: size,
      color: Theme.of(context).colorScheme.onSurface,
    );
