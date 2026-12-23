import 'package:flutter/material.dart';

/// Shared visual design system inspired by refined jewellery business software:
/// - Ivory / warm off-white page surfaces
/// - Deep navy / charcoal navigation
/// - Restrained champagne gold accents
/// - Crisp white cards with subtle warm borders
abstract final class AppTheme {
  // Core brand palette
  static const Color navy = Color(0xFF162332);
  static const Color navyLight = Color(0xFF223449);
  static const Color champagneGold = Color(0xFFB89352);
  static const Color champagneGoldSoft = Color(0xFFF6EFE0);
  static const Color ivoryBackground = Color(0xFFF8F6F1);
  static const Color cardBorder = Color(0xFFE5E0D6);
  static const Color textPrimary = Color(0xFF1A2430);
  static const Color textSecondary = Color(0xFF5B6470);
  static const Color warningColor = Color(0xFFB45309);
  static const Color successColor = Color(0xFF0F766E);
  static const Color dangerColor = Color(0xFF991B1B);

  static ThemeData get light {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: navy,
      primary: navy,
      secondary: champagneGold,
      brightness: Brightness.light,
      surface: ivoryBackground,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: ivoryBackground,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 1,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: cardBorder),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: navy,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: navy,
          side: const BorderSide(color: Color(0xFFCFC8BA)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFD4CEC2)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Color(0xFFD4CEC2)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: champagneGold, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
      ),
      dividerTheme: const DividerThemeData(color: cardBorder, thickness: 1),
      tabBarTheme: const TabBarThemeData(
        labelColor: navy,
        unselectedLabelColor: textSecondary,
        indicatorColor: champagneGold,
      ),
    );
  }

  static ThemeData get dark {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: champagneGold,
      brightness: Brightness.dark,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
    );
  }
}
