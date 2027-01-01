import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ytm_rust_player/src/rust/api/youtube.dart' as rust_yt;
import '../services/storage_service.dart';
import '../theme/app_theme.dart';

class ThemeProvider extends ChangeNotifier {
  final StorageService storage;
  final bool isTvDevice;

  AppThemeStyle _themeStyle = AppThemeStyle.obsidianViolet;
  AppFontStyle _fontStyle = AppFontStyle.googleSans;
  String _dohProvider = 'auto'; // auto, cloudflare, google, system
  bool _forceIpv4 = true;
  bool _tvModeManual = false;

  ThemeProvider({
    required this.storage,
    required this.isTvDevice,
  }) {
    _loadFromStorage();
  }

  AppThemeStyle get themeStyle => _themeStyle;
  AppFontStyle get fontStyle => _fontStyle;
  String get dohProvider => _dohProvider;
  bool get forceIpv4 => _forceIpv4;
  bool get tvModeManual => _tvModeManual;
  bool get isTvMode => isTvDevice || _tvModeManual;

  RustifyPalette get palette => RustifyPalette.fromStyle(_themeStyle);
  ThemeData get themeData => AppTheme.buildTheme(_themeStyle, _fontStyle);

  void _loadFromStorage() {
    final savedTheme = storage.settingsBox
        .get('theme_style', defaultValue: 'obsidianViolet')
        .toString();
    final savedFont = storage.settingsBox
        .get('font_style', defaultValue: 'googleSans')
        .toString();

    _themeStyle = AppThemeStyle.values.firstWhere(
      (e) => e.name == savedTheme,
      orElse: () => AppThemeStyle.obsidianViolet,
    );
    _fontStyle = AppFontStyle.values.firstWhere(
      (e) => e.name == savedFont,
      orElse: () => AppFontStyle.googleSans,
    );
    _dohProvider = storage.settingsBox
        .get('doh_provider', defaultValue: 'auto')
        .toString();
    _forceIpv4 =
        storage.settingsBox.get('force_ipv4', defaultValue: true) == true;
    _tvModeManual =
        storage.settingsBox.get('tv_mode_manual', defaultValue: false) == true;
  }

  Future<void> applyNetworkConfigToRust() async {
    try {
      await rust_yt.setNetworkConfig(
        dohProvider: _dohProvider,
        forceIpv4: _forceIpv4,
      );
    } catch (_) {}
  }

  Future<void> resetNetworkSession() async {
    await rust_yt.resetNetworkSession();
  }

  void reloadFromStorage() {
    _loadFromStorage();
    applyNetworkConfigToRust();
    _syncOrientation();
    notifyListeners();
  }

  Future<void> setThemeStyle(AppThemeStyle style) async {
    _themeStyle = style;
    await storage.saveSetting('theme_style', style.name);
    notifyListeners();
  }

  Future<void> setFontStyle(AppFontStyle font) async {
    _fontStyle = font;
    await storage.saveSetting('font_style', font.name);
    notifyListeners();
  }

  Future<void> setDohProvider(String provider) async {
    _dohProvider = provider;
    await storage.saveSetting('doh_provider', provider);
    await applyNetworkConfigToRust();
    notifyListeners();
  }

  Future<void> setForceIpv4(bool enabled) async {
    _forceIpv4 = enabled;
    await storage.saveSetting('force_ipv4', enabled);
    await applyNetworkConfigToRust();
    notifyListeners();
  }

  Future<void> setTvModeManual(bool enabled) async {
    _tvModeManual = enabled;
    await storage.saveSetting('tv_mode_manual', enabled);
    await _syncOrientation();
    notifyListeners();
  }

  Future<void> _syncOrientation() async {
    if (isTvMode) {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }
}
