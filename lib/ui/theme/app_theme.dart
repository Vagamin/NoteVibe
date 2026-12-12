import 'package:flutter/material.dart';

/// Shared visual style for mobile and desktop.
class AppTheme {
  static const seed = Color(0xFF3B82F6);

  static ThemeData light({bool economy = false}) => _build(Brightness.light, economy: economy);
  static ThemeData dark({bool economy = false}) => _build(Brightness.dark, economy: economy);

  static ThemeData _build(Brightness b, {required bool economy}) {
    final isDark = b == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: b,
    );
    final background = isDark ? const Color(0xFF0F1216) : const Color(0xFFF8FAFC);
    final card = isDark ? const Color(0xFF1A212A) : Colors.white;
    final outlineBorder = isDark
        ? const Color(0xFF2B3441)
        : scheme.outlineVariant.withValues(alpha: 0.5);
    return ThemeData(
      useMaterial3: true,
      splashFactory: economy ? NoSplash.splashFactory : InkRipple.splashFactory,
      highlightColor: economy ? Colors.transparent : null,
      splashColor: economy ? Colors.transparent : null,
      hoverColor: economy ? Colors.transparent : null,
      // Keyboard focus remains visible even when pointer effects are reduced.
      focusColor: scheme.primary.withValues(alpha: 0.12),
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      appBarTheme: AppBarTheme(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 24),
        actionsIconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 24),
        shape: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4))),
        titleTextStyle: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
      ),
        cardTheme: CardThemeData(
        elevation: 0,
        color: card,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: economy ? BorderSide.none : BorderSide(color: outlineBorder),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
      ),
        popupMenuTheme: PopupMenuThemeData(
        color: card,
        surfaceTintColor: Colors.transparent,
          elevation: economy ? 0 : 6,
        shadowColor: Colors.black.withValues(alpha: 0.16),
        menuPadding: const EdgeInsets.all(8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: outlineBorder),
        ),
        textStyle: TextStyle(fontSize: 14, color: scheme.onSurface),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: card,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: outlineBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: outlineBorder),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        elevation: 3,
        highlightElevation: 5,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      listTileTheme: ListTileThemeData(
        minVerticalPadding: 12,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: 0.4)),
    );
  }
}

/// Breakpoint between the phone (single pane) and desktop (two panes) layout.
const double kWideLayout = 840;
