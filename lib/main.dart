import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:ytm_rust_player/src/rust/api/youtube.dart';
import 'package:ytm_rust_player/src/rust/frb_generated.dart';

import 'providers/equalizer_provider.dart';
import 'providers/library_provider.dart';
import 'providers/player_provider.dart';
import 'providers/remote_controller.dart';
import 'providers/theme_provider.dart';
import 'screens/splash_screen.dart';
import 'services/audio_handler.dart';
import 'services/native_bridge.dart';
import 'services/storage_service.dart';
import 'widgets/tv_focus_overlay.dart';
import 'widgets/ambient.dart';
import 'services/quran.dart';

final _navigatorKey = GlobalKey<NavigatorState>();

StreamSubscription<String>? _networkChangeSub;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  quranCacheDir = '${(await getApplicationSupportDirectory()).path}/quran';

  // 1. Detect Android TV (ZTE ZXV10 B866F / STB v7a / Leanback) before locking screen orientation
  final isTvDevice = await NativeBridge.isAndroidTv();

  PaintingBinding.instance.imageCache.maximumSizeBytes =
      isTvDevice ? (20 << 20) : (36 << 20);
  PaintingBinding.instance.imageCache.maximumSize = isTvDevice ? 100 : 160;

  // 2. Initialize Rust bridge (loads librust_lib_ytm_player.so from Android jniLibs)
  await RustLib.init();

  // 3. Give RustyPipe & Rust Stream Cache Android's writable support directory
  final supportDir = await getApplicationSupportDirectory();
  await initYoutubeClient(cacheDir: supportDir.path);

  // 4. Initialize Anti-Loss Local Storage Vault (Hive + Atomic JSON backup)
  final storageService = StorageService();
  await storageService.init();

  // 5. Apply saved In-App DNS-over-HTTPS (Cloudflare/Google) + Force IPv4 immediately
  final savedDoh = storageService.settingsBox
      .get('doh_provider', defaultValue: 'auto')
      .toString();
  final savedIpv4 =
      storageService.settingsBox.get('force_ipv4', defaultValue: true) == true;
  final savedTvManual =
      storageService.settingsBox.get('tv_mode_manual', defaultValue: false) ==
          true;

  try {
    await setNetworkConfig(dohProvider: savedDoh, forceIpv4: savedIpv4);
  } catch (_) {}

  // Set optimal orientation: Landscape on Android TV (ZTE B866F), Portrait on Phone
  if (isTvDevice || savedTvManual) {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  } else {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
  }

  // 6. Auto-reset Rust HTTP pool & DNS cache whenever switching Wi-Fi <-> Cellular
  _networkChangeSub?.cancel();
  _networkChangeSub = NativeBridge.networkChangeStream.listen((_) async {
    try {
      await resetNetworkSession();
    } catch (_) {}
  });

  // 7. Request Android 13+ notification permission (skip blocking prompt on TV)
  if (Platform.isAndroid && !isTvDevice) {
    final status = await Permission.notification.status;
    if (status.isDenied) {
      await Permission.notification.request();
    }
  }

  // 8. Register Android ForegroundService & MediaSession for background playback + EQ
  final audioHandler = await AudioService.init(
    builder: () => AppAudioHandler(storage: storageService),
    config: AudioServiceConfig(
      androidNotificationChannelId: 'com.fatzreal.ytm_rust_player.channel.audio',
      androidNotificationChannelName: 'Pemutaran Musik Rustify',
      // Di TV box, biarkan service tetap hidup saat jeda supaya tidak dimatikan.
      androidNotificationOngoing: !isTvDevice,
      androidStopForegroundOnPause: !isTvDevice,
      androidShowNotificationBadge: true,
    ),
  );

  final remote = RemoteController(
    handler: audioHandler,
    storage: storageService,
  );
  if (storageService.settingsBox.get('remote_enabled') == true) {
    await remote.setEnabled(true);
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: remote),
        ChangeNotifierProvider(
          create: (_) => ThemeProvider(
            storage: storageService,
            isTvDevice: isTvDevice,
          ),
        ),
        ChangeNotifierProvider(
          lazy: false,
          create: (_) {
            final library = LibraryProvider(storage: storageService);
            Future.delayed(
                const Duration(seconds: 8), library.syncAllSpotifyKeywords);
            return library;
          },
        ),
        ChangeNotifierProvider(
          create: (_) => PlayerProvider(audioHandler: audioHandler),
        ),
        ChangeNotifierProvider(
          create: (_) => EqualizerProvider(
            audioHandler: audioHandler,
            storage: storageService,
          ),
        ),
      ],
      child: const RustifyApp(),
    ),
  );
}

KeyEventResult _leaveTextField(FocusNode _, KeyEvent event) {
  if (event is! KeyDownEvent) return KeyEventResult.ignored;
  final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
  if (!up && event.logicalKey != LogicalKeyboardKey.arrowDown) {
    return KeyEventResult.ignored;
  }
  final node = FocusManager.instance.primaryFocus;
  if (node?.context?.findAncestorStateOfType<EditableTextState>() == null) {
    return KeyEventResult.ignored;
  }
  final moved = node!.focusInDirection(
      up ? TraversalDirection.up : TraversalDirection.down);
  if (!moved) up ? node.previousFocus() : node.nextFocus();
  return KeyEventResult.handled;
}

class RustifyApp extends StatelessWidget {
  const RustifyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProv = context.watch<ThemeProvider>();
    final palette = themeProv.palette;

    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness:
            palette.isLight ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: palette.navBg,
        systemNavigationBarIconBrightness:
            palette.isLight ? Brightness.dark : Brightness.light,
      ),
    );

    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select):
            const ActivateIntent(),
      },
      child: MaterialApp(
        title: 'Rustify',
        navigatorKey: _navigatorKey,
        debugShowCheckedModeBanner: false,
        // Di TV, pindah layar cukup pudar: lebih ringan daripada geser/zoom.
        theme: themeProv.isTvMode
            ? themeProv.themeData.copyWith(
                pageTransitionsTheme: const PageTransitionsTheme(builders: {
                TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
              }))
            : themeProv.themeData,
        builder: (context, child) {
          final isTv = context.watch<ThemeProvider>().isTvMode;
          final overlay = TvFocusOverlay(
            child: child ?? const SizedBox.shrink(),
          );
          if (!isTv) return overlay;
          // Remote TV: atas/bawah selalu pindah fokus, tidak tertahan di Slider.
          return MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(navigationMode: NavigationMode.directional),
            // Di kolom teks, atas/bawah keluar dari kolom (tidak terjebak).
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _leaveTextField,
              child: AmbientWatcher(
                  navigatorKey: _navigatorKey, child: overlay),
            ),
          );
        },
        home: const SplashScreen(),
      ),
    );
  }
}
