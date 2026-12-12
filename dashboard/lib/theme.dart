import 'package:flutter/material.dart';

const Color _primaryBlue = Color(0xFF1565C0);
const Color _secondaryBlue = Color(0xFF42A5F5);
const Color _errorRed = Color(0xFFEF5350);

// Dark surfaces
const Color _scaffoldDark = Color(0xFF0A1929);
const Color _surfaceDark = Color(0xFF0D2137);
const Color _cardDark = Color(0xFF112A45);
const Color _dividerDark = Color(0xFF1E3A5F);

// Light surfaces
const Color _scaffoldLight = Color(0xFFF4F6F9);
const Color _surfaceLight = Color(0xFFFFFFFF);
const Color _cardLight = Color(0xFFFFFFFF);
const Color _dividerLight = Color(0xFFD9E1E8);

/// Semantic colours that screens use for their own backgrounds, panels, borders
/// and text. Provided as a [ThemeExtension] so a single widget tree can switch
/// between the dark and light palettes without hardcoding literals.
class AppPalette extends ThemeExtension<AppPalette> {
  /// Full-page background behind cards/panels.
  final Color pageBg;

  /// Raised panel/card background (the `0xFF1A2632` surface).
  final Color panel;

  /// A slightly offset panel used for nested rows, table headers, etc.
  final Color panelAlt;

  /// Hairline borders and dividers inside panels.
  final Color border;

  /// Primary text and icons.
  final Color textPrimary;

  /// Muted secondary text (labels, captions).
  final Color textSecondary;

  /// Faint text (hints, disabled, trailing meta).
  final Color textFaint;

  const AppPalette({
    required this.pageBg,
    required this.panel,
    required this.panelAlt,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textFaint,
  });

  static const AppPalette dark = AppPalette(
    pageBg: Color(0xFF0F1923),
    panel: Color(0xFF1A2632),
    panelAlt: Color(0xFF223344),
    border: Color(0xFF2A3A4A),
    textPrimary: Colors.white,
    textSecondary: Color(0xFFB0BEC5),
    textFaint: Color(0xFF7A8A99),
  );

  static const AppPalette light = AppPalette(
    pageBg: Color(0xFFF4F6F9),
    panel: Color(0xFFFFFFFF),
    panelAlt: Color(0xFFEEF2F6),
    border: Color(0xFFD9E1E8),
    textPrimary: Color(0xFF0F2233),
    textSecondary: Color(0xFF5A6B7B),
    textFaint: Color(0xFF9AA7B4),
  );

  @override
  AppPalette copyWith({
    Color? pageBg,
    Color? panel,
    Color? panelAlt,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textFaint,
  }) {
    return AppPalette(
      pageBg: pageBg ?? this.pageBg,
      panel: panel ?? this.panel,
      panelAlt: panelAlt ?? this.panelAlt,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textFaint: textFaint ?? this.textFaint,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      pageBg: Color.lerp(pageBg, other.pageBg, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      panelAlt: Color.lerp(panelAlt, other.panelAlt, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textFaint: Color.lerp(textFaint, other.textFaint, t)!,
    );
  }
}

/// Convenience accessor: `context.palette.panel`.
extension AppPaletteContext on BuildContext {
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.dark;
}

/// Resolves the [AppPalette] for the current [brightness].
AppPalette paletteFor(Brightness brightness) =>
    brightness == Brightness.dark ? AppPalette.dark : AppPalette.light;

ThemeData buildDarkTheme() {
  final ColorScheme colorScheme = ColorScheme.dark(
    primary: _primaryBlue,
    onPrimary: Colors.white,
    secondary: _secondaryBlue,
    onSecondary: Colors.white,
    surface: _surfaceDark,
    onSurface: Colors.white,
    error: _errorRed,
    onError: Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: _scaffoldDark,
    fontFamily: 'Roboto',
    extensions: const <ThemeExtension<dynamic>>[AppPalette.dark],
    appBarTheme: const AppBarTheme(
      backgroundColor: _surfaceDark,
      foregroundColor: Colors.white,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
      ),
    ),
    cardTheme: CardThemeData(
      color: _cardDark,
      elevation: 2,
      shadowColor: Colors.black45,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: _dividerDark, width: 0.5),
      ),
      margin: const EdgeInsets.all(8),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: _surfaceDark,
      selectedIconTheme: const IconThemeData(color: _primaryBlue, size: 24),
      unselectedIconTheme:
          IconThemeData(color: Colors.white.withValues(alpha: 0.6), size: 24),
      selectedLabelTextStyle: const TextStyle(
        color: _primaryBlue,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: TextStyle(
        color: Colors.white.withValues(alpha: 0.6),
        fontSize: 12,
      ),
      indicatorColor: _primaryBlue.withValues(alpha: 0.15),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: _cardDark,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _dividerDark),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _dividerDark),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _primaryBlue, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4)),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: _primaryBlue,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: _primaryBlue,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: _cardDark,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      side: BorderSide.none,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    ),
    dividerTheme: const DividerThemeData(
      color: _dividerDark,
      thickness: 1,
      space: 1,
    ),
    dataTableTheme: DataTableThemeData(
      headingRowColor: WidgetStateProperty.all(_surfaceDark),
      dataRowColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered)) {
          return _primaryBlue.withValues(alpha: 0.08);
        }
        return Colors.transparent;
      }),
      headingTextStyle: const TextStyle(
        color: Colors.white70,
        fontWeight: FontWeight.w600,
        fontSize: 13,
      ),
      dataTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      dividerThickness: 0.5,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: _surfaceDark,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: _cardDark,
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      behavior: SnackBarBehavior.floating,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: _cardDark,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: _dividerDark),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
    ),
  );
}

ThemeData buildLightTheme() {
  const ColorScheme colorScheme = ColorScheme.light(
    primary: _primaryBlue,
    onPrimary: Colors.white,
    secondary: _secondaryBlue,
    onSecondary: Colors.white,
    surface: _surfaceLight,
    onSurface: Color(0xFF0F2233),
    error: _errorRed,
    onError: Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: _scaffoldLight,
    fontFamily: 'Roboto',
    extensions: const <ThemeExtension<dynamic>>[AppPalette.light],
    appBarTheme: const AppBarTheme(
      backgroundColor: _surfaceLight,
      foregroundColor: Color(0xFF0F2233),
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: Color(0xFF0F2233),
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
      ),
    ),
    cardTheme: CardThemeData(
      color: _cardLight,
      elevation: 1,
      shadowColor: Colors.black12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: _dividerLight, width: 0.5),
      ),
      margin: const EdgeInsets.all(8),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: _surfaceLight,
      selectedIconTheme: const IconThemeData(color: _primaryBlue, size: 24),
      unselectedIconTheme:
          const IconThemeData(color: Color(0xFF5A6B7B), size: 24),
      selectedLabelTextStyle: const TextStyle(
        color: _primaryBlue,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: const TextStyle(
        color: Color(0xFF5A6B7B),
        fontSize: 12,
      ),
      indicatorColor: _primaryBlue.withValues(alpha: 0.12),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: _scaffoldLight,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _dividerLight),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _dividerLight),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _primaryBlue, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: const TextStyle(color: Color(0xFF9AA7B4)),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: _primaryBlue,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: _primaryBlue,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: _scaffoldLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      side: BorderSide.none,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    ),
    dividerTheme: const DividerThemeData(
      color: _dividerLight,
      thickness: 1,
      space: 1,
    ),
    dataTableTheme: DataTableThemeData(
      headingRowColor: WidgetStateProperty.all(const Color(0xFFEEF2F6)),
      dataRowColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered)) {
          return _primaryBlue.withValues(alpha: 0.06);
        }
        return Colors.transparent;
      }),
      headingTextStyle: const TextStyle(
        color: Color(0xFF5A6B7B),
        fontWeight: FontWeight.w600,
        fontSize: 13,
      ),
      dataTextStyle: const TextStyle(color: Color(0xFF0F2233), fontSize: 14),
      dividerThickness: 0.5,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: _surfaceLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: const TextStyle(
        color: Color(0xFF0F2233),
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF243447),
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      behavior: SnackBarBehavior.floating,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xFF243447),
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 12),
    ),
  );
}
