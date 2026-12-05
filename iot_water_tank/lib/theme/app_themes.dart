import 'package:flutter/material.dart';
import '../config/build_config.dart';

/// One small design system for the whole app: neutral surfaces, hairline
/// borders, one accent colour, three status colours. Light and dark.
class AppThemes {
  // Status colours (same in both themes)
  static const Color good = Color(0xFF16A34A);
  static const Color bad = Color(0xFFDC2626);
  static const Color warn = Color(0xFFD97706);
  static const Color idle = Color(0xFF9CA3AF);

  static const double radius = 12;

  static ThemeData get lightTheme => _build(
        brightness: Brightness.light,
        background: const Color(0xFFF7F7F8),
        surface: Colors.white,
        border: const Color(0xFFE6E6E9),
        text: const Color(0xFF16161A),
        muted: const Color(0xFF6B6B76),
        primary: BuildConfig.current.primary ?? const Color(0xFF0E7490),
        onPrimary: _on(BuildConfig.current.primary, Colors.white),
        secondary: BuildConfig.current.accent,
      );

  static ThemeData get darkTheme => _build(
        brightness: Brightness.dark,
        background: const Color(0xFF0B0B0D),
        surface: const Color(0xFF151518),
        border: const Color(0xFF26262B),
        text: const Color(0xFFEDEDF0),
        muted: const Color(0xFF9A9AA5),
        // Brand colour a little lighter so it reads on the dark background
        primary: _lighter(BuildConfig.current.primary) ?? const Color(0xFF22D3EE),
        onPrimary: _on(_lighter(BuildConfig.current.primary), Colors.black),
        secondary: _lighter(BuildConfig.current.accent),
      );

  static Color? _lighter(Color? c) => c == null ? null : Color.lerp(c, Colors.white, 0.25);

  /// Text colour on [c]: black or white by brightness ([fallback] when no colour)
  static Color _on(Color? c, Color fallback) =>
      c == null ? fallback : (c.computeLuminance() > 0.45 ? Colors.black : Colors.white);

  static ThemeData _build({
    required Brightness brightness,
    required Color background,
    required Color surface,
    required Color border,
    required Color text,
    required Color muted,
    required Color primary,
    required Color onPrimary,
    Color? secondary,
  }) {
    final second = secondary ?? primary;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      secondary: second,
      onSecondary: secondary == null ? onPrimary : _on(second, onPrimary),
      error: bad,
      onError: Colors.white,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: muted,
      outline: border,
      outlineVariant: border,
      surfaceContainerLowest: background,
      surfaceContainerLow: background,
      surfaceContainer: surface,
      surfaceContainerHigh: surface,
      surfaceContainerHighest: border,
      primaryContainer: primary.withValues(alpha: 0.12),
      onPrimaryContainer: text,
      secondaryContainer: second.withValues(alpha: 0.12),
      onSecondaryContainer: text,
      errorContainer: bad.withValues(alpha: 0.12),
      onErrorContainer: text,
    );

    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    final base = ThemeData(useMaterial3: true, brightness: brightness, colorScheme: scheme);

    return base.copyWith(
      scaffoldBackgroundColor: background,
      dividerColor: border,
      textTheme: base.textTheme.apply(bodyColor: text, displayColor: text).copyWith(
            bodySmall: base.textTheme.bodySmall?.copyWith(color: muted),
          ),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: text),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: border),
        ),
      ),
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
      listTileTheme: ListTileThemeData(
        iconColor: muted,
        subtitleTextStyle: TextStyle(fontSize: 13, color: muted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(radius), borderSide: BorderSide(color: border)),
        enabledBorder:
            OutlineInputBorder(borderRadius: BorderRadius.circular(radius), borderSide: BorderSide(color: border)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius), borderSide: BorderSide(color: primary, width: 1.5)),
        labelStyle: TextStyle(color: muted),
        hintStyle: TextStyle(color: muted),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: shape,
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: shape,
          foregroundColor: text,
          side: BorderSide(color: border),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: shape),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: onPrimary,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: shape,
      ),
      chipTheme: ChipThemeData(
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        backgroundColor: surface,
        selectedColor: primary.withValues(alpha: 0.14),
        showCheckmark: false,
        labelStyle: TextStyle(fontSize: 13, color: text),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: BorderSide(color: border)),
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: primary),
    );
  }
}
