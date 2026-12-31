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
  astral,
  iosClean,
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

  /// Palet gelap yang diturunkan dari satu warna aksen.
  static RustifyPalette _tinted(
      AppThemeStyle style, Color accent, Color deep, Color glow,
      {bool black = false}) {
    Color mix(double t) => Color.lerp(Colors.black, accent, black ? t / 2 : t)!;
    final bg = black ? Colors.black : mix(0.07);
    return RustifyPalette(
      style: style,
      isLight: false,
      isLiquidGlass: false,
      isIos: false,
      bg: bg,
      surface: mix(0.12),
      surfaceElevated: mix(0.18),
      surfaceGlass: mix(0.23),
      accent: accent,
      accentDeep: deep,
      accentGlow: glow,
      textPrimary: const Color(0xFFF8F8FA),
      textSecondary: const Color(0xFFA8A8B4),
      border: glow.withValues(alpha: 0.15),
      navBg: mix(0.10),
      bgGradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.4, 1.0],
        colors: [black ? Colors.black : mix(0.22), bg, bg],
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
        return _tinted(style, const Color(0xFF10B981), const Color(0xFF047857),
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
          bg: Color(0xFF070612),
          surface: Color(0xFF131126),
          surfaceElevated: Color(0xFF1C1936),
          surfaceGlass: Color(0xFF262247),
          accent: Color(0xFF8B5CF6),
          accentDeep: Color(0xFF4F46E5),
          accentGlow: Color(0xFFC4B5FD),
          textPrimary: Color(0xFFF8FAFC),
          textSecondary: Color(0xFFA7AEC7),
          border: Color(0x40FFFFFF),
          navBg: Color(0xCC16142B),
          bgGradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: [0.0, 0.35, 0.7, 1.0],
            colors: [
              Color(0xFF1C1042),
              Color(0xFF0D142E),
              Color(0xFF080714),
              Color(0xFF0F0924),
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
          surface: Color(0xFF1C1C1E),
          surfaceElevated: Color(0xFF2C2C2E),
          surfaceGlass: Color(0xFF242426),
          accent: Color(0xFFFA2D48),
          accentDeep: Color(0xFFD61E39),
          accentGlow: Color(0xFFFF647F),
          textPrimary: Color(0xFFFFFFFF),
          textSecondary: Color(0xFF98989F),
          border: Color(0x24FFFFFF),
          navBg: Color(0xE6141416),
          bgGradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF17090D), Color(0xFF000000), Color(0xFF000000)],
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
          bg: Color(0xFFF2F2F7),
          surface: Color(0xFFFFFFFF),
          surfaceElevated: Color(0xFFE9E9EF),
          surfaceGlass: Color(0xFFF8F8FC),
          accent: Color(0xFFFA2D48),
          accentDeep: Color(0xFFD61E39),
          accentGlow: Color(0xFFFA2D48),
          textPrimary: Color(0xFF111116),
          textSecondary: Color(0xFF63636A),
          border: Color(0x1F000000),
          navBg: Color(0xE6FFFFFF),
          bgGradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFF7EEF2), Color(0xFFF2F2F7), Color(0xFFF2F2F7)],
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
          bg: Color(0xFF0B0812),
          surface: Color(0xFF141022),
          surfaceElevated: Color(0xFF1C1630),
          surfaceGlass: Color(0xFF231C3D),
          accent: Color(0xFF8B5CF6),
          accentDeep: Color(0xFF6D28D9),
          accentGlow: Color(0xFFC4A7FF),
          textPrimary: Color(0xFFF8F7FC),
          textSecondary: Color(0xFFA39DB8),
          border: Color(0x26C4A7FF),
          navBg: Color(0xFF120E1E),
          bgGradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0.0, 0.28, 0.72, 1.0],
            colors: [
              Color(0xFF1F133D),
              Color(0xFF120C21),
              Color(0xFF0B0812),
              Color(0xFF0B0812),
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
  static const Color bgDark = Color(0xFF0B0812);
  static const Color surfaceDark = Color(0xFF141022);
  static const Color surfaceElevated = Color(0xFF1C1630);
  static const Color surfaceGlass = Color(0xFF231C3D);
  static const Color accent = Color(0xFF8B5CF6);
  static const Color accentDeep = Color(0xFF6D28D9);
  static const Color accentGlow = Color(0xFFC4A7FF);
  static const Color spotifyGreen = Color(0xFF1DB954);
  static const Color textPrimary = Color(0xFFF8F7FC);
  static const Color textSecondary = Color(0xFFA39DB8);

  static String? fontFamilyName(AppFontStyle font) {
    switch (font) {
      case AppFontStyle.astral:
        return 'Astral';
      case AppFontStyle.iosClean:
        return 'iOSClean';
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
        return 'Ungu';
      case AppThemeStyle.ocean:
        return 'Biru Laut';
      case AppThemeStyle.emerald:
        return 'Hijau Zamrud';
      case AppThemeStyle.rose:
        return 'Merah Muda';
      case AppThemeStyle.sunset:
        return 'Jingga Senja';
      case AppThemeStyle.amoled:
        return 'Ungu AMOLED';
    }
  }

  static String fontDisplayName(AppFontStyle font) {
    switch (font) {
      case AppFontStyle.astral:
        return 'Font Astral';
      case AppFontStyle.iosClean:
        return 'iOS Clean';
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

    final textTheme = base.textTheme.apply(
      fontFamily: family,
      bodyColor: p.textPrimary,
      displayColor: p.textPrimary,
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
          letterSpacing: p.isIos ? -0.3 : -0.2,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.isLight ? const Color(0xFF1C1C1E) : p.surfaceGlass,
        contentTextStyle: TextStyle(
          fontFamily: family,
          color: Colors.white,
          fontSize: 13,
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
        selectedColor: p.accent.withValues(alpha: p.isLight ? 0.22 : 0.36),
        labelStyle: TextStyle(fontFamily: family, color: p.textPrimary),
        side: BorderSide(color: p.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      focusColor: p.accentGlow.withValues(alpha: 0.34),
      hoverColor: p.accentGlow.withValues(alpha: 0.16),
      navigationBarTheme: NavigationBarThemeData(
        indicatorColor: p.accent.withValues(alpha: 0.24),
        labelTextStyle: WidgetStatePropertyAll(TextStyle(
            fontFamily: family,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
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
