import 'package:flutter/material.dart';

/// Shared visual language: Toss·Apple-style clean blue/grey with crisp Pretendard type.
abstract final class FridgeTheme {
  static const fontFamily = 'Pretendard';

  static const ink = Color(0xFF191F28);
  static const sage = Color(0xFF1B64DA);
  static const emeraldDeep = Color(0xFF1B64DA);
  static const emeraldMid = Color(0xFF2272EB);
  static const sageSoft = Color(0xFFE8F3FF);
  static const cream = Color(0xFFF2F4F6);
  static const ivory = Color(0xFFE5E8EB);
  static const champagne = Color(0xFFD1D6DB);
  static const muted = Color(0xFF4E5968);
  static const line = Color(0xFFE5E8EB);
  static const terracotta = Color(0xFFD0222F);
  static const terracottaSoft = Color(0xFFFFEEEE);
  static const amber = Color(0xFFA34F00);
  static const amberSoft = Color(0xFFFFF4E5);
  static const frost = Color(0xFF16708C);
  static const frostSoft = Color(0xFFE6F6FA);
  static const surfaceElevated = Color(0xFFFFFFFF);
  static const shadow = Color(0x0E191F28);

  static ThemeData get light {
    final scheme = ColorScheme.fromSeed(
      seedColor: sage,
      brightness: Brightness.light,
      surface: cream,
    ).copyWith(
      primary: sage,
      onPrimary: Colors.white,
      secondary: sageSoft,
      onSecondary: ink,
      secondaryContainer: sageSoft,
      onSecondaryContainer: ink,
      onSurface: ink,
      onSurfaceVariant: muted,
      surfaceContainerLow: const Color(0xFFECEEF1),
      surfaceContainerLowest: surfaceElevated,
      outline: line,
      outlineVariant: const Color(0xFFD1D8DE),
      error: terracotta,
    );
    return ThemeData(
      useMaterial3: true,
      fontFamily: fontFamily,
      colorScheme: scheme,
      scaffoldBackgroundColor: cream,
      appBarTheme: const AppBarTheme(
        backgroundColor: cream,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 20,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          color: ink,
          fontSize: 20.5,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
      ),
      cardTheme: CardThemeData(
        color: surfaceElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0xFFDDE2E6)),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceElevated,
        selectedColor: sageSoft,
        side: const BorderSide(color: Color(0xFFD3DAE0)),
        labelStyle: const TextStyle(
          fontFamily: fontFamily,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: ink,
          letterSpacing: -0.1,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
      ),
      textTheme: const TextTheme(
        headlineLarge: TextStyle(
          fontSize: 27,
          height: 1.24,
          fontWeight: FontWeight.w800,
          color: ink,
          letterSpacing: -0.8,
        ),
        headlineMedium: TextStyle(
          fontSize: 22.5,
          height: 1.28,
          fontWeight: FontWeight.w800,
          color: ink,
          letterSpacing: -0.6,
        ),
        headlineSmall: TextStyle(
          fontSize: 20.5,
          height: 1.3,
          fontWeight: FontWeight.w700,
          color: ink,
          letterSpacing: -0.5,
        ),
        titleLarge: TextStyle(
          fontSize: 18.5,
          height: 1.35,
          fontWeight: FontWeight.w700,
          color: ink,
          letterSpacing: -0.35,
        ),
        titleMedium: TextStyle(
          fontSize: 15.5,
          height: 1.4,
          fontWeight: FontWeight.w700,
          color: ink,
          letterSpacing: -0.2,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          height: 1.4,
          fontWeight: FontWeight.w700,
          color: ink,
          letterSpacing: -0.1,
        ),
        bodyLarge: TextStyle(
          fontSize: 15,
          height: 1.52,
          color: ink,
          letterSpacing: -0.1,
        ),
        bodyMedium: TextStyle(
          fontSize: 13.5,
          height: 1.5,
          color: ink,
          letterSpacing: -0.05,
        ),
        bodySmall: TextStyle(fontSize: 12, height: 1.45, color: muted),
        labelLarge: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.15,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: sage,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: surfaceElevated,
          foregroundColor: ink,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: const BorderSide(color: Color(0xFFCCD3DA)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: sage,
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceElevated,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        hintStyle: const TextStyle(color: muted, fontSize: 13.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFFD2D8DE)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFFD2D8DE)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: sage, width: 1.8),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surfaceElevated,
        surfaceTintColor: Colors.transparent,
        indicatorColor: sageSoft,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        height: 68,
        elevation: 0,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 22,
            color: states.contains(WidgetState.selected) ? sage : muted,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontFamily: fontFamily,
            fontSize: 11.5,
            color: states.contains(WidgetState.selected) ? ink : muted,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            letterSpacing: -0.1,
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: line,
        thickness: 1,
        space: 20,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: emeraldDeep,
        contentTextStyle: const TextStyle(
          fontFamily: fontFamily,
          color: cream,
          fontSize: 13.5,
        ),
        actionTextColor: const Color(0xFFB9CDE6),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }
}
