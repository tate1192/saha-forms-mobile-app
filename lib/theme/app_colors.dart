import 'package:material_ui/material_ui.dart';

/// Design tokens for the field app.
///
/// One place for the brand teal and for the light/dark surfaces: screens ask
/// for a token, never for a raw `Color(0x...)`, so dark mode cannot drift.
class AppColors {
  // Brand
  static const Color primary = Color(0xFF0F766E); // teal 700
  static const Color primaryBright = Color(0xFF14B8A6); // teal 500
  static const Color primaryDark = Color(0xFF115E59); // teal 800
  static const Color primaryLight = Color(0xFF5EEAD4); // teal 300 (dark mode)

  // Semantic
  static const Color success = Color(0xFF059669);
  static const Color successLight = Color(0xFFD1FAE5);
  static const Color successDark = Color(0xFF064E3B);
  static const Color warning = Color(0xFFD97706);
  static const Color warningLight = Color(0xFFFEF3C7);
  static const Color warningDark = Color(0xFF78350F);
  static const Color danger = Color(0xFFE11D48);
  static const Color dangerLight = Color(0xFFFFE4E6);
  static const Color dangerDark = Color(0xFF881337);
  static const Color dangerText = Color(0xFFBE123C);

  // Light surfaces
  static const Color lightBg = Color(0xFFF4F8F7);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceAlt = Color(0xFFECF3F2);
  static const Color lightTextPrimary = Color(0xFF0F172A);
  static const Color lightTextSecondary = Color(0xFF475569);
  static const Color lightBorder = Color(0xFFDCE5E3);

  // Dark surfaces (midnight teal-slate)
  static const Color darkBg = Color(0xFF0A1211);
  static const Color darkSurface = Color(0xFF121E1D);
  static const Color darkSurfaceAlt = Color(0xFF1B2B29);
  static const Color darkTextPrimary = Color(0xFFF1F6F5);
  static const Color darkTextSecondary = Color(0xFF9BADAA);
  static const Color darkBorder = Color(0xFF273936);
}
