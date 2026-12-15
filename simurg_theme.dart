import 'package:flutter/material.dart';

class SimurgColors {
  SimurgColors._();

  static const Color obsidianBase = Color(0xFF0A0A0C);
  static const Color anthraciteSurface = Color(0xFF141418);
  static const Color elevatedSlate = Color(0xFF1C1C22);
  static const Color hairlineBorder = Color(0xFF26262E);
  static const Color brushedTitanium = Color(0xFF8E8E93);
  static const Color silkIvory = Color(0xFFF2F2F7);
  static const Color champagneGold = Color(0xFFC9A86A);
  static const Color deepCrimson = Color(0xFF8E2A36);
}

class SimurgTheme {
  SimurgTheme._();

  static ThemeData build() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: SimurgColors.obsidianBase,
      colorScheme: const ColorScheme.dark(
        surface: SimurgColors.anthraciteSurface,
        primary: SimurgColors.champagneGold,
        secondary: SimurgColors.brushedTitanium,
        error: SimurgColors.deepCrimson,
        onSurface: SimurgColors.silkIvory,
        onPrimary: SimurgColors.obsidianBase,
      ),
      dividerTheme: const DividerThemeData(
        color: SimurgColors.hairlineBorder,
        thickness: 0.5,
        space: 0.5,
      ),
      textTheme: const TextTheme(
        displaySmall: TextStyle(
          fontFamily: 'CormorantGaramond',
          fontSize: 30,
          fontWeight: FontWeight.w500,
          letterSpacing: 1.8,
          color: SimurgColors.silkIvory,
        ),
        titleMedium: TextStyle(
          fontFamily: 'CormorantGaramond',
          fontSize: 20,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.8,
          color: SimurgColors.silkIvory,
        ),
        bodyMedium: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          height: 1.45,
          color: SimurgColors.silkIvory,
        ),
        labelSmall: TextStyle(
          fontFamily: 'JetBrainsMono',
          fontSize: 11,
          letterSpacing: 1.1,
          color: SimurgColors.brushedTitanium,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
