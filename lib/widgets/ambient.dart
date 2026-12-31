import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../services/native_bridge.dart';

/// Di TV: setelah 60 detik tanpa tombol saat musik diputar, tampilkan layar
/// ambient. Tombol apa saja menutupnya.
class AmbientWatcher extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  const AmbientWatcher(
      {super.key, required this.navigatorKey, required this.child});

  @override
  State<AmbientWatcher> createState() => _AmbientWatcherState();
}

class _AmbientWatcherState extends State<AmbientWatcher> {
  DateTime _last = DateTime.now();
  Timer? _timer;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _check());
  }

  bool _onKey(KeyEvent _) {
    _last = DateTime.now();
    return false;
  }

  void _check() {
    if (!mounted || _shown) return;
    if (!context.read<ThemeProvider>().isTvMode) return;
    final box = context.read<LibraryProvider>().storage.settingsBox;
    if (box.get('ambient', defaultValue: true) != true) return;
    final player = context.read<PlayerProvider>();
    final typing = FocusManager.instance.primaryFocus?.context?.widget
        is EditableText;
    if (!player.isPlaying || player.currentSong == null || typing) {
      _last = DateTime.now();
      return;
    }
    if (DateTime.now().difference(_last).inSeconds < 60) return;
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null) return;
    _shown = true;
    navigator
        .push(MaterialPageRoute(builder: (_) => const _AmbientScreen()))
        .whenComplete(() {
      _shown = false;
      _last = DateTime.now();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _last = DateTime.now(),
        child: widget.child,
      );
}

class _AmbientScreen extends StatefulWidget {
  const _AmbientScreen();

  @override
  State<_AmbientScreen> createState() => _AmbientScreenState();
}

class _AmbientScreenState extends State<_AmbientScreen> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    NativeBridge.keepScreenOn(true);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    NativeBridge.keepScreenOn(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final song = player.currentSong;
    final now = DateTime.now();
    final position = player.audioHandler.player.position;
    var line = '';
    for (final l in player.syncedLyrics) {
      if (l.timestamp > position) break;
      line = l.text;
    }
    // Geser sedikit tiap menit agar layar tidak membekas.
    final shift = Alignment((now.minute % 5 - 2) * 0.06, (now.minute % 3 - 1) * 0.08);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: (_, e) {
          // Tombol media dan volume diteruskan ke sistem.
          final label = e.logicalKey.keyLabel;
          if (label.startsWith('Media') || label.startsWith('Audio Volume')) {
            return KeyEventResult.ignored;
          }
          if (e is KeyDownEvent &&
              e.logicalKey != LogicalKeyboardKey.goBack) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).pop(),
          child: Align(
            alignment: shift,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
                  style: const TextStyle(color: Colors.white70, fontSize: 44),
                ),
                const SizedBox(height: 12),
                if (song != null && song.thumbnailUrl.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: CachedNetworkImage(
                      imageUrl: song.thumbnailUrl,
                      width: 190,
                      height: 190,
                      memCacheWidth: 400,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => const SizedBox(height: 190),
                    ),
                  ),
                const SizedBox(height: 14),
                Text(song?.title ?? '',
                    maxLines: 1,
                    style: const TextStyle(color: Colors.white, fontSize: 22)),
                Text(song?.artist ?? '',
                    maxLines: 1,
                    style: const TextStyle(color: Colors.white54)),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(line,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: TextStyle(
                          color: context.watch<ThemeProvider>().palette.accentGlow,
                          fontSize: 24)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
