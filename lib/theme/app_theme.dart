import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// Light and dark themes built from the design tokens.
///
/// The schemes are written out instead of `fromSeed` so the dark surfaces and
/// the on-colours are deliberate: a seeded scheme picks its own dark green and
/// the warning/danger chips then fail contrast.
class AppTheme {
  static const List<String> _fallback = ['Inter', 'Roboto', 'Segoe UI'];

  static ThemeData light() {
    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: AppColors.primary,
      onPrimary: Colors.white,
      primaryContainer: AppColors.lightSurfaceAlt,
      onPrimaryContainer: AppColors.primaryDark,
      secondary: AppColors.primaryDark,
      onSecondary: Colors.white,
      tertiary: AppColors.success,
      onTertiary: Colors.white,
      surface: AppColors.lightSurface,
      onSurface: AppColors.lightTextPrimary,
      surfaceContainerLowest: AppColors.lightSurface,
      surfaceContainerLow: AppColors.lightBg,
      surfaceContainer: AppColors.lightSurfaceAlt,
      surfaceContainerHigh: Color(0xFFE2EBE9),
      surfaceContainerHighest: Color(0xFFD3E0DD),
      error: AppColors.danger,
      onError: Colors.white,
      errorContainer: AppColors.dangerLight,
      onErrorContainer: AppColors.dangerText,
      outline: AppColors.lightBorder,
      outlineVariant: Color(0xFFE7EEEC),
    );
    return _build(scheme, isDark: false);
  }

  static ThemeData dark() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: AppColors.primaryLight,
      onPrimary: Color(0xFF04302C),
      primaryContainer: Color(0xFF0F3D38),
      onPrimaryContainer: Color(0xFFC8F5EE),
      secondary: Color(0xFF8FD8D0),
      onSecondary: Color(0xFF04302C),
      tertiary: Color(0xFF6EE7B7),
      onTertiary: Color(0xFF022C22),
      surface: AppColors.darkSurface,
      onSurface: AppColors.darkTextPrimary,
      surfaceContainerLowest: AppColors.darkBg,
      surfaceContainerLow: Color(0xFF0E1918),
      surfaceContainer: AppColors.darkSurfaceAlt,
      surfaceContainerHigh: Color(0xFF243634),
      surfaceContainerHighest: Color(0xFF2E4441),
      error: Color(0xFFFCA5A5),
      onError: Color(0xFF450A0A),
      errorContainer: AppColors.dangerDark,
      onErrorContainer: Color(0xFFFECDD3),
      outline: AppColors.darkBorder,
      outlineVariant: Color(0xFF334744),
    );
    return _build(scheme, isDark: true);
  }

  static ThemeData _build(ColorScheme scheme, {required bool isDark}) {
    final text = isDark
        ? AppColors.darkTextPrimary
        : AppColors.lightTextPrimary;
    final muted = isDark
        ? AppColors.darkTextSecondary
        : AppColors.lightTextSecondary;
    final base = Typography.material2021().black;

    return ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? AppColors.darkBg : AppColors.lightBg,
      fontFamilyFallback: _fallback,
      textTheme: base.copyWith(
        headlineMedium: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          color: text,
          letterSpacing: -0.4,
        ),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        titleMedium: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: text,
        ),
        bodyLarge: TextStyle(fontSize: 14, color: text, height: 1.4),
        bodyMedium: TextStyle(fontSize: 13, color: text, height: 1.4),
        bodySmall: TextStyle(fontSize: 12, color: muted, height: 1.3),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: isDark
            ? AppColors.darkSurface
            : AppColors.lightSurface,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      cardTheme: CardThemeData(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        elevation: isDark ? 0 : 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outline),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainer,
        side: BorderSide(color: scheme.outline),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outline),
        ),
        filled: true,
        fillColor: scheme.surfaceContainerLow,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? AppColors.darkSurfaceAlt
            : const Color(0xFF1F2937),
      ),
    );
  }
}
