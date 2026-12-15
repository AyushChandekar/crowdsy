import 'package:flutter/material.dart';

// Brand — Deep Petrol & Chartreuse
const Color _primary = Color(0xFFB5B96D); // Chartreuse highlight
const Color _onPrimary = Color(0xFF19292A); // Deep petrol text on chartreuse
const Color _secondary = Color(0xFF668883); // Muted teal
const Color _errorRed = Color(0xFFEF5350);

// Shared brand surfaces
const Color _deepPetrol = Color(0xFF19292A); // Deep petrol base
const Color _petrolRaised = Color(0xFF233738); // Sidebar / header / cards
const Color _petrolLighter = Color(0xFF304748); // Nested rows
const Color _offWhite = Color(0xFFE9EDE2); // Off-white text
const Color _parchment = Color(0xFFE9EDE2); // Soft parchment base

// Dark surfaces
const Color _scaffoldDark = _deepPetrol;
const Color _surfaceDark = _petrolRaised;
const Color _cardDark = _petrolRaised;
const Color _dividerDark = Color(0xFF3A5254);

// Light surfaces
const Color _scaffoldLight = _parchment;
const Color _surfaceLight = Color(0xFFFFFFFF);
const Color _cardLight = Color(0xFFFFFFFF);
const Color _dividerLight = Color(0xFFD5DBCD);

/// Brand colours that screens reference directly when they need an accent
/// outside of the theme-managed widgets. Kept in sync with the palettes above.
class AppColors {
  const AppColors._();

  /// Chartreuse highlight — primary accent for brand marks and CTAs.
  static const Color accent = _primary;

  /// Muted teal — secondary accent for icons, links and info highlights.
  static const Color accentTeal = _secondary;

  /// Deep petrol — foreground used on top of the chartreuse accent.
  static const Color onAccent = _onPrimary;
}

/// Semantic colours that screens use for their own backgrounds, panels, borders
/// and text. Provided as a [ThemeExtension] so a single widget tree can switch
/// between the dark and light palettes without hardcoding literals.
class AppPalette extends ThemeExtension<AppPalette> {
  /// Full-page background behind cards/panels.
  final Color pageBg;

  /// Raised panel/card background.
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
    pageBg: _deepPetrol,
    panel: _petrolRaised,
    panelAlt: _petrolLighter,
    border: _dividerDark,
    textPrimary: _offWhite,
    textSecondary: Color(0xFFA7B9B3),
    textFaint: Color(0xFF6E8880),
  );

  static const AppPalette light = AppPalette(
    pageBg: _parchment,
    panel: Color(0xFFFFFFFF),
    panelAlt: Color(0xFFF1F4EA),
    border: _dividerLight,
    textPrimary: _deepPetrol,
    textSecondary: Color(0xFF4A5D5A),
    textFaint: Color(0xFF8B9990),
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
  const ColorScheme colorScheme = ColorScheme.dark(
    primary: _primary,
    onPrimary: _onPrimary,
    secondary: _secondary,
    onSecondary: _offWhite,
    surface: _surfaceDark,
    onSurface: _offWhite,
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
      foregroundColor: _offWhite,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: _offWhite,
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
      selectedIconTheme: const IconThemeData(color: _primary, size: 24),
      unselectedIconTheme:
          IconThemeData(color: _offWhite.withValues(alpha: 0.6), size: 24),
      selectedLabelTextStyle: const TextStyle(
        color: _primary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: TextStyle(
        color: _offWhite.withValues(alpha: 0.6),
        fontSize: 12,
      ),
      indicatorColor: _primary.withValues(alpha: 0.15),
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
        borderSide: const BorderSide(color: _primary, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: TextStyle(color: _offWhite.withValues(alpha: 0.4)),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: _primary,
        foregroundColor: _onPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: _primary,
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
      headingRowColor: WidgetStateProperty.all(_petrolLighter),
      dataRowColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered)) {
          return _primary.withValues(alpha: 0.08);
        }
        return Colors.transparent;
      }),
      headingTextStyle: TextStyle(
        color: _offWhite.withValues(alpha: 0.7),
        fontWeight: FontWeight.w600,
        fontSize: 13,
      ),
      dataTextStyle: const TextStyle(color: _offWhite, fontSize: 14),
      dividerThickness: 0.5,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: _surfaceDark,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: const TextStyle(
        color: _offWhite,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: _petrolLighter,
      contentTextStyle: const TextStyle(color: _offWhite),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      behavior: SnackBarBehavior.floating,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: _petrolLighter,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: _dividerDark),
      ),
      textStyle: const TextStyle(color: _offWhite, fontSize: 12),
    ),
  );
}

ThemeData buildLightTheme() {
  const ColorScheme colorScheme = ColorScheme.light(
    primary: _primary,
    onPrimary: _onPrimary,
    secondary: _secondary,
    onSecondary: Colors.white,
    surface: _surfaceLight,
    onSurface: _deepPetrol,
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
      foregroundColor: _deepPetrol,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: _deepPetrol,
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
      selectedIconTheme: const IconThemeData(color: _primary, size: 24),
      unselectedIconTheme:
          const IconThemeData(color: Color(0xFF4A5D5A), size: 24),
      selectedLabelTextStyle: const TextStyle(
        color: _deepPetrol,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: const TextStyle(
        color: Color(0xFF4A5D5A),
        fontSize: 12,
      ),
      indicatorColor: _primary.withValues(alpha: 0.28),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: _surfaceLight,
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
        borderSide: const BorderSide(color: _primary, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      hintStyle: const TextStyle(color: Color(0xFF8B9990)),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: _primary,
        foregroundColor: _onPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: _deepPetrol,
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
      headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F4EA)),
      dataRowColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered)) {
          return _primary.withValues(alpha: 0.12);
        }
        return Colors.transparent;
      }),
      headingTextStyle: const TextStyle(
        color: Color(0xFF4A5D5A),
        fontWeight: FontWeight.w600,
        fontSize: 13,
      ),
      dataTextStyle: const TextStyle(color: _deepPetrol, fontSize: 14),
      dividerThickness: 0.5,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: _surfaceLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titleTextStyle: const TextStyle(
        color: _deepPetrol,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF19292A),
      contentTextStyle: const TextStyle(color: _offWhite),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      behavior: SnackBarBehavior.floating,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xFF19292A),
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: const TextStyle(color: _offWhite, fontSize: 12),
    ),
  );
}
