import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

enum AppThemeStyle {
  liquidGlass,
  iosDark,
  iosLight,
  obsidianViolet,
  ocean,
  emerald,
  rose,
  sunset,
  amoled,
}

enum AppFontStyle {
  googleSans,
  plusJakarta,
  system,
}

class RustifyPalette {
  final AppThemeStyle style;
  final bool isLight;
  final bool isLiquidGlass;
  final bool isIos;
  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceGlass;
  final Color accent;
  final Color accentDeep;
  final Color accentGlow;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color navBg;
  final LinearGradient bgGradient;
  final LinearGradient brandGradient;

  const RustifyPalette({
    required this.style,
    required this.isLight,
    required this.isLiquidGlass,
    required this.isIos,
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceGlass,
    required this.accent,
    required this.accentDeep,
    required this.accentGlow,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.navBg,
    required this.bgGradient,
    required this.brandGradient,
  });

  static const Color spotifyGreen = Color(0xFF1DB954);

  /// Palet gelap yang diturunkan dari satu warna aksen dengan kontras bersih.
  static RustifyPalette _tinted(
      AppThemeStyle style, Color accent, Color deep, Color glow,
      {bool black = false}) {
    Color mix(double t) => Color.lerp(const Color(0xFF0B0C10), accent, black ? t * 0.45 : t)!;
    final bg = black ? Colors.black : const Color(0xFF0A0B0F);
    return RustifyPalette(
      style: style,
      isLight: false,
      isLiquidGlass: false,
      isIos: false,
      bg: bg,
      surface: mix(0.06),
      surfaceElevated: mix(0.10),
      surfaceGlass: mix(0.14),
      accent: accent,
      accentDeep: deep,
      accentGlow: glow,
      textPrimary: const Color(0xFFF5F6FA),
      textSecondary: const Color(0xFF9EA2B0),
      border: Colors.white.withValues(alpha: 0.09),
      navBg: const Color(0xED101116),
      bgGradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.36, 1.0],
        colors: [black ? const Color(0xFF09090C) : mix(0.16), bg, bg],
      ),
      brandGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [accent, deep],
      ),
    );
  }

  factory RustifyPalette.fromStyle(AppThemeStyle style) {
    switch (style) {
      case AppThemeStyle.ocean:
        return _tinted(style, const Color(0xFF3B82F6), const Color(0xFF1D4ED8),
            const Color(0xFF93C5FD));
      case AppThemeStyle.emerald:
        return _tinted(style, const Color(0xFF1DB954), const Color(0xFF0F7A38),
            const Color(0xFF6EE7B7));
      case AppThemeStyle.rose:
        return _tinted(style, const Color(0xFFEC4899), const Color(0xFFBE185D),
            const Color(0xFFF9A8D4));
      case AppThemeStyle.sunset:
        return _tinted(style, const Color(0xFFF97316), const Color(0xFFC2410C),
            const Color(0xFFFDBA74));
      case AppThemeStyle.amoled:
        return _tinted(style, const Color(0xFFA855F7), const Color(0xFF7E22CE),
            const Color(0xFFD8B4FE),
            black: true);
      case AppThemeStyle.liquidGlass:
        return const RustifyPalette(
          style: AppThemeStyle.liquidGlass,
          isLight: false,
          isLiquidGlass: true,
          isIos: false,
          bg: Color(0xFF090A0F),
          surface: Color(0xFF14151D),
          surfaceElevated: Color(0xFF1B1D27),
          surfaceGlass: Color(0xFF232634),
          accent: Color(0xFF8B5CF6),
          accentDeep: Color(0xFF4F46E5),
          accentGlow: Color(0xFFC4B5FD),
          textPrimary: Color(0xFFF8FAFC),
          textSecondary: Color(0xFFA3AABF),
          border: Color(0x1FFFFFFF),
          navBg: Color(0xEB11121A),
          bgGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: [0.0, 0.35, 0.7, 1.0],
            colors: [
              Color(0xFF18142C),
              Color(0xFF0D1120),
              Color(0xFF090A0F),
              Color(0xFF0B0A14),
            ],
          ),
          brandGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF9F7AEA), Color(0xFF6366F1), Color(0xFF38BDF8)],
          ),
        );

      case AppThemeStyle.iosDark:
        return const RustifyPalette(
          style: AppThemeStyle.iosDark,
          isLight: false,
          isLiquidGlass: false,
          isIos: true,
          bg: Color(0xFF000000),
          surface: Color(0xFF161618),
          surfaceElevated: Color(0xFF1F1F23),
          surfaceGlass: Color(0xFF28282D),
          accent: Color(0xFFFA2D48),
          accentDeep: Color(0xFFD61E39),
          accentGlow: Color(0xFFFF647F),
          textPrimary: Color(0xFFFFFFFF),
          textSecondary: Color(0xFF98989F),
          border: Color(0x18FFFFFF),
          navBg: Color(0xEC121214),
          bgGradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF180A0E), Color(0xFF000000), Color(0xFF000000)],
          ),
          brandGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFA2D48), Color(0xFFFF5E7E)],
          ),
        );

      case AppThemeStyle.iosLight:
        return const RustifyPalette(
          style: AppThemeStyle.iosLight,
          isLight: true,
          isLiquidGlass: false,
          isIos: true,
          bg: Color(0xFFF4F5F8),
          surface: Color(0xFFFFFFFF),
          surfaceElevated: Color(0xFFEBECEF),
          surfaceGlass: Color(0xFFF8F9FC),
          accent: Color(0xFFFA2D48),
          accentDeep: Color(0xFFD61E39),
          accentGlow: Color(0xFFFA2D48),
          textPrimary: Color(0xFF111216),
          textSecondary: Color(0xFF5F626E),
          border: Color(0x16000000),
          navBg: Color(0xEEFFFFFF),
          bgGradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFF8EEF2), Color(0xFFF4F5F8), Color(0xFFF4F5F8)],
          ),
          brandGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFA2D48), Color(0xFFFF6B81)],
          ),
        );

      case AppThemeStyle.obsidianViolet:
        return const RustifyPalette(
          style: AppThemeStyle.obsidianViolet,
          isLight: false,
          isLiquidGlass: false,
          isIos: false,
          bg: Color(0xFF0A0B0E),
          surface: Color(0xFF14151B),
          surfaceElevated: Color(0xFF1B1C24),
          surfaceGlass: Color(0xFF232530),
          accent: Color(0xFF8B5CF6),
          accentDeep: Color(0xFF6D28D9),
          accentGlow: Color(0xFFC4A7FF),
          textPrimary: Color(0xFFF5F6FA),
          textSecondary: Color(0xFF9EA2B0),
          border: Color(0x17FFFFFF),
          navBg: Color(0xEC101116),
          bgGradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0.0, 0.30, 0.72, 1.0],
            colors: [
              Color(0xFF151226),
              Color(0xFF0E0E15),
              Color(0xFF0A0B0E),
              Color(0xFF0A0B0E),
            ],
          ),
          brandGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF8B5CF6), Color(0xFF6D28D9)],
          ),
        );
    }
  }
}

class AppTheme {
  static const Color bgDark = Color(0xFF0A0B0E);
  static const Color surfaceDark = Color(0xFF14151B);
  static const Color surfaceElevated = Color(0xFF1B1C24);
  static const Color surfaceGlass = Color(0xFF232530);
  static const Color accent = Color(0xFF8B5CF6);
  static const Color accentDeep = Color(0xFF6D28D9);
  static const Color accentGlow = Color(0xFFC4A7FF);
  static const Color spotifyGreen = Color(0xFF1DB954);
  static const Color textPrimary = Color(0xFFF5F6FA);
  static const Color textSecondary = Color(0xFF9EA2B0);

  static String? fontFamilyName(AppFontStyle font) {
    switch (font) {
      case AppFontStyle.googleSans:
        return 'GoogleSans';
      case AppFontStyle.plusJakarta:
        return 'PlusJakartaSans';
      case AppFontStyle.system:
        return null;
    }
  }

  static String themeDisplayName(AppThemeStyle style) {
    switch (style) {
      case AppThemeStyle.liquidGlass:
        return 'Liquid Glass';
      case AppThemeStyle.iosDark:
        return 'iOS Dark';
      case AppThemeStyle.iosLight:
        return 'iOS Light';
      case AppThemeStyle.obsidianViolet:
        return 'Obsidian';
      case AppThemeStyle.ocean:
        return 'Biru Laut';
      case AppThemeStyle.emerald:
        return 'Hijau Zamrud';
      case AppThemeStyle.rose:
        return 'Merah Muda';
      case AppThemeStyle.sunset:
        return 'Jingga Senja';
      case AppThemeStyle.amoled:
        return 'Obsidian AMOLED';
    }
  }

  static String fontDisplayName(AppFontStyle font) {
    switch (font) {
      case AppFontStyle.googleSans:
        return 'Google Sans';
      case AppFontStyle.plusJakarta:
        return 'Plus Jakarta Sans';
      case AppFontStyle.system:
        return 'Sistem Android';
    }
  }

  static ThemeData buildTheme(AppThemeStyle style, AppFontStyle fontStyle) {
    final p = RustifyPalette.fromStyle(style);
    final family = fontFamilyName(fontStyle);
    final base = p.isLight
        ? ThemeData.light(useMaterial3: true)
        : ThemeData.dark(useMaterial3: true);

    final baseText = base.textTheme.apply(
      fontFamily: family,
      bodyColor: p.textPrimary,
      displayColor: p.textPrimary,
    );
    final textTheme = baseText.copyWith(
      headlineLarge: baseText.headlineLarge?.copyWith(
        fontFamily: family,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
      ),
      headlineMedium: baseText.headlineMedium?.copyWith(
        fontFamily: family,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      titleLarge: baseText.titleLarge?.copyWith(
        fontFamily: family,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
      ),
      titleMedium: baseText.titleMedium?.copyWith(
        fontFamily: family,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.15,
      ),
      bodyLarge: baseText.bodyLarge?.copyWith(
        fontFamily: family,
        fontWeight: FontWeight.w500,
      ),
      bodyMedium: baseText.bodyMedium?.copyWith(
        fontFamily: family,
        fontWeight: FontWeight.w400,
      ),
      labelLarge: baseText.labelLarge?.copyWith(
        fontFamily: family,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
      ),
    );

    return base.copyWith(
      brightness: p.isLight ? Brightness.light : Brightness.dark,
      scaffoldBackgroundColor: p.bg,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: p.isLight ? Brightness.light : Brightness.dark,
        primaryColor: p.accent,
        scaffoldBackgroundColor: p.bg,
      ),
      colorScheme: p.isLight
          ? ColorScheme.light(
              primary: p.accent,
              secondary: p.accentGlow,
              surface: p.surface,
              onPrimary: Colors.white,
              onSurface: p.textPrimary,
            )
          : ColorScheme.dark(
              primary: p.accent,
              secondary: p.accentGlow,
              surface: p.surface,
              onPrimary: Colors.white,
              onSurface: p.textPrimary,
            ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: p.isIos,
        foregroundColor: p.textPrimary,
        titleTextStyle: TextStyle(
          fontFamily: family,
          color: p.textPrimary,
          fontSize: p.isIos ? 18 : 21,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.isLight ? const Color(0xFF1C1C1E) : p.surfaceGlass,
        contentTextStyle: TextStyle(
          fontFamily: family,
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: p.accentGlow,
        inactiveTrackColor: p.isLight ? Colors.black12 : Colors.white24,
        thumbColor: p.isLight ? p.accent : Colors.white,
        overlayColor: p.accent.withValues(alpha: 0.26),
        trackHeight: p.isIos ? 4.0 : 3.5,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surfaceElevated,
        selectedColor: p.accent.withValues(alpha: p.isLight ? 0.20 : 0.30),
        labelStyle: TextStyle(
          fontFamily: family,
          color: p.textPrimary,
          fontWeight: FontWeight.w500,
        ),
        side: BorderSide(color: p.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      focusColor: p.accentGlow.withValues(alpha: 0.34),
      hoverColor: p.accentGlow.withValues(alpha: 0.16),
      navigationBarTheme: NavigationBarThemeData(
        indicatorColor: p.accent.withValues(alpha: 0.20),
        labelTextStyle: WidgetStatePropertyAll(TextStyle(
            fontFamily: family,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
            color: p.textPrimary)),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return Colors.white.withValues(alpha: 0.24);
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: Colors.white, width: 2.5);
            }
            return null;
          }),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return p.accentGlow.withValues(alpha: 0.28);
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: Colors.white, width: 2.5);
            }
            return null;
          }),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return p.accentGlow.withValues(alpha: 0.28);
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: Colors.white, width: 2.0);
            }
            return null;
          }),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return p.accentGlow.withValues(alpha: 0.36);
            }
            return null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: Colors.white, width: 2.2);
            }
            return null;
          }),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: p.isLight
            ? Colors.black.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.08),
        thickness: p.isIos ? 0.6 : 1.0,
      ),
    );
  }
}
