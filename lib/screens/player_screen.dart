import '../widgets/cast_button.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/equalizer_provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../services/artwork_palette.dart';
import '../services/audio_handler.dart' as ah;
import '../theme/app_theme.dart';
import '../widgets/alive_effects.dart';
import '../widgets/song_tile.dart';
import '../widgets/tv_focusable.dart';
import 'equalizer_screen.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  bool _lyricsMode = false;
  double _lyricsFontScale = 1.0;
  final ScrollController _lyricsScroll = ScrollController();
  int _lastScrolledLyric = -1;

  @override
  void dispose() {
    _lyricsScroll.dispose();
    super.dispose();
  }

  void _syncLyricsScroll(int activeIndex) {
    if (activeIndex < 0 || activeIndex == _lastScrolledLyric) return;
    _lastScrolledLyric = activeIndex;
    if (_lyricsScroll.hasClients) {
      final targetOffset = (activeIndex * 50.0 - 110.0)
          .clamp(0.0, _lyricsScroll.position.maxScrollExtent);
      _lyricsScroll.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  String _fmt(Duration d) {
    final totalSecs = d.inSeconds.clamp(0, 359999);
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  void _showErrorDetailDialog(BuildContext context, String detail) {
    final p = context.read<ThemeProvider>().palette;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: const Text('Detail Error Pemutaran'),
        content: SingleChildScrollView(
          child: SelectableText(
            detail,
            style: TextStyle(fontSize: 12.5, color: p.textSecondary),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: detail));
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Log error disalin ke clipboard')),
                );
              }
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Salin Log'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Future<void> _showManualLyricsSearch(PlayerProvider player) async {
    final p = context.read<ThemeProvider>().palette;
    final song = player.currentSong;
    final ctrl = TextEditingController(
      text: song != null ? '${song.title} ${song.artist}' : '',
    );
    final q = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: const Text('Cari Lirik Manual'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Judul lagu & artis...',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Cari'),
          ),
        ],
      ),
    );
    if (q != null && q.trim().isNotEmpty) {
      await player.searchLyricsManually(q);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final library = context.watch<LibraryProvider>();
    final eq = context.watch<EqualizerProvider>();
    final p = context.watch<ThemeProvider>().palette;
    final song = player.currentSong;

    if (song == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Tidak ada lagu yang diputar')),
      );
    }

    final wideTvLyrics = context.read<ThemeProvider>().isTvMode || MediaQuery.of(context).size.width >= 820;
    if ((_lyricsMode || wideTvLyrics) && player.syncedLyrics.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncLyricsScroll(player.activeLyricIndex);
      });
    }

    final isLocalDevice =
        song.id.startsWith('local_') || song.id.startsWith('quran_');
    final isFav = library.isFavorite(song.id);
    final isDownloaded = !isLocalDevice && library.isDownloaded(song.id);
    final isDownloading = library.isDownloading(song.id);
    final dlProgress = library.downloadProgress(song.id) ?? 0.0;

    final maxMs =
        player.duration.inMilliseconds.toDouble().clamp(1.0, double.infinity);

    final badgeLabel = isLocalDevice
        ? (song.id.startsWith('quran_') ? 'MUROTTAL' : 'AUDIO LOKAL')
        : (isDownloaded
            ? 'OFFLINE AUDIO'
            : (eq.eqEnabled && eq.selectedEffect != 'None'
                ? 'FX: ${eq.selectedEffect.toUpperCase()}'
                : 'SEDANG DIPUTAR'));

    final themeProv = context.watch<ThemeProvider>();
    final isWideTv =
        themeProv.isTvMode || MediaQuery.of(context).size.width >= 820;

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.mediaPlayPause ||
            key == LogicalKeyboardKey.space) {
          player.togglePlayPause();
          return KeyEventResult.handled;
        } else if (key == LogicalKeyboardKey.mediaTrackNext) {
          player.skipToNext();
          return KeyEventResult.handled;
        } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
          player.skipToPrevious();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ValueListenableBuilder<Color?>(
        valueListenable: ArtworkPaletteService.activeColor,
        builder: (_, artColor, __) {
          final moodColor = artColor ?? p.accentDeep;
          return Scaffold(
            backgroundColor: const Color(0xFF07080C),
            body: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 650),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.45, 1.0],
                      colors: [
                        moodColor.withValues(alpha: 0.48),
                        Color.lerp(const Color(0xFF090A0F), moodColor, 0.14)!,
                        const Color(0xFF07080C),
                      ],
                    ),
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 32,
                                  color: Colors.white),
                              onPressed: () => Navigator.pop(context),
                            ),
                            Expanded(
                              child: Column(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4.5),
                                    decoration: BoxDecoration(
                                      color: (isDownloaded
                                              ? RustifyPalette.spotifyGreen
                                              : moodColor)
                                          .withValues(alpha: 0.24),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color:
                                            Colors.white.withValues(alpha: 0.18),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (player.isPlaying)
                                          LiveEqualizerBars(
                                            isPlaying: true,
                                            color: isDownloaded
                                                ? RustifyPalette.spotifyGreen
                                                : Colors.white,
                                            size: 12,
                                          )
                                        else
                                          ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            child: Image.asset(
                                              'assets/images/logo_rustify.png',
                                              width: 14,
                                              height: 14,
                                            ),
                                          ),
                                        const SizedBox(width: 6),
                                        Text(
                                          badgeLabel,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            letterSpacing: 0.9,
                                            fontWeight: FontWeight.w700,
                                            color: isDownloaded
                                                ? RustifyPalette.spotifyGreen
                                                : Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (player.sleepRemaining != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: Text(
                                        'Sleep timer: ${_fmt(player.sleepRemaining!)}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Colors.white70,
                                          fontFeatures: [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const CastButton(),
                            IconButton(
                              icon: Icon(
                                Icons.equalizer_rounded,
                                color: eq.eqEnabled
                                    ? p.accentGlow
                                    : Colors.white70,
                              ),
                              tooltip: 'Equalizer & Efek Suara',
                              onPressed: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const EqualizerScreen(),
                                  ),
                                );
                              },
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.timer_outlined,
                                color: player.sleepRemaining != null
                                    ? p.accentGlow
                                    : Colors.white70,
                              ),
                              tooltip: 'Sleep Timer',
                              onPressed: () =>
                                  _showSleepTimerSheet(context, player),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: isWideTv
                              ? Row(
                                  children: [
                                    Expanded(
                                      flex: 4,
                                      child: Center(
                                        child: AnimatedScale(
                                          scale: player.isPlaying ? 1.0 : 0.93,
                                          duration:
                                              const Duration(milliseconds: 360),
                                          curve: Curves.easeOutCubic,
                                          child: AspectRatio(
                                            aspectRatio: 1,
                                            child: AnimatedContainer(
                                              duration: const Duration(
                                                  milliseconds: 550),
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(24),
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: moodColor.withValues(
                                                        alpha: player.isPlaying
                                                            ? 0.42
                                                            : 0.16),
                                                    blurRadius: 34,
                                                    spreadRadius: 2,
                                                    offset: const Offset(0, 12),
                                                  ),
                                                ],
                                                border: Border.all(
                                                  color: Colors.white
                                                      .withValues(alpha: 0.16),
                                                  width: 1.0,
                                                ),
                                              ),
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(24),
                                                child: song
                                                        .thumbnailUrl.isNotEmpty
                                                    ? CachedNetworkImage(
                                                        imageUrl:
                                                            song.thumbnailUrl,
                                                        memCacheWidth: 720,
                                                        fit: BoxFit.cover,
                                                        errorWidget: (_, __,
                                                                ___) =>
                                                            _fallbackHeroArt(p),
                                                      )
                                                    : _fallbackHeroArt(p),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 24),
                                    Expanded(
                                      flex: 6,
                                      child: _buildLyricsPanel(player, p),
                                    ),
                                  ],
                                )
                              : AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 280),
                                  child: _lyricsMode
                                      ? _buildLyricsPanel(player, p)
                                      : Center(
                                          key: const ValueKey('artwork'),
                                          child: GestureDetector(
                                            onTap: () => setState(
                                                () => _lyricsMode = true),
                                            child: AnimatedScale(
                                              scale:
                                                  player.isPlaying ? 1.0 : 0.93,
                                              duration: const Duration(
                                                  milliseconds: 360),
                                              curve: Curves.easeOutCubic,
                                              child: AspectRatio(
                                                aspectRatio: 1,
                                                child: AnimatedContainer(
                                                  duration: const Duration(
                                                      milliseconds: 550),
                                                  decoration: BoxDecoration(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            p.isIos ? 20 : 26),
                                                    boxShadow: [
                                                      BoxShadow(
                                                        color: moodColor
                                                            .withValues(
                                                                alpha: player
                                                                        .isPlaying
                                                                    ? 0.44
                                                                    : 0.16),
                                                        blurRadius: 36,
                                                        spreadRadius: 2,
                                                        offset:
                                                            const Offset(0, 14),
                                                      ),
                                                    ],
                                                    border: Border.all(
                                                      color: Colors.white
                                                          .withValues(
                                                              alpha: 0.16),
                                                      width: 1.0,
                                                    ),
                                                  ),
                                                  child: ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            p.isIos ? 20 : 26),
                                                    child: song.thumbnailUrl
                                                            .isNotEmpty
                                                        ? CachedNetworkImage(
                                                            imageUrl: song
                                                                .thumbnailUrl,
                                                            memCacheWidth: 720,
                                                            fit: BoxFit.cover,
                                                            errorWidget: (_, __,
                                                                    ___) =>
                                                                _fallbackHeroArt(
                                                                    p),
                                                          )
                                                        : _fallbackHeroArt(p),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                ),
                        ),
                  const SizedBox(height: 14),
                  if (player.lastError != null)
                    TvFocusable(
                      borderRadius: 14,
                      onTap: () => _showErrorDetailDialog(context, player.lastError!),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.orangeAccent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.orangeAccent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber_rounded,
                                color: Colors.orangeAccent, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    player.lastError!,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.orangeAccent,
                                        fontSize: 12),
                                  ),
                                  const Text(
                                    'Ketuk untuk lihat detail penuh',
                                    style: TextStyle(
                                        color: Colors.white54, fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                                backgroundColor: p.accent,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: player.retryCurrent,
                              child: const Text('Coba Lagi',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14.5,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (isDownloading)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: SizedBox(
                            width: 30,
                            height: 30,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                CircularProgressIndicator(
                                  value: dlProgress > 0.03 ? dlProgress : null,
                                  strokeWidth: 2.8,
                                  color: p.accentGlow,
                                ),
                                Text(
                                  '${(dlProgress * 100).round()}',
                                  style: const TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (!isLocalDevice)
                        IconButton(
                          icon: Icon(
                            isDownloaded
                                ? Icons.offline_pin_rounded
                                : Icons.download_for_offline_outlined,
                            color: isDownloaded
                                ? RustifyPalette.spotifyGreen
                                : Colors.white70,
                            size: 27,
                          ),
                          tooltip: isDownloaded
                              ? 'Tersimpan offline'
                              : 'Download offline (latar belakang)',
                          onPressed: isDownloaded
                              ? () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Lagu ini sudah tersimpan untuk diputar offline.'),
                                    ),
                                  );
                                }
                              : () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                          'Mengunduh "${song.title}" di latar belakang...'),
                                    ),
                                  );
                                  library.startDownload(
                                    song,
                                    onDone: (msg) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                                SnackBar(content: Text(msg)));
                                      }
                                    },
                                    onError: (err) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                              content:
                                                  Text('Gagal download: $err')),
                                        );
                                      }
                                    },
                                  );
                                },
                        ),
                      IconButton(
                        icon: Icon(
                          isFav
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: isFav ? p.accentGlow : Colors.white70,
                          size: 27,
                        ),
                        onPressed: () => library.toggleFavorite(song),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ValueListenableBuilder<Duration>(
                    valueListenable: player.positionListenable,
                    builder: (_, pos, __) {
                      final curMs =
                          pos.inMilliseconds.toDouble().clamp(0.0, maxMs);
                      return Column(
                        children: [
                          SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: Colors.white,
                              inactiveTrackColor: Colors.white24,
                              thumbColor: Colors.white,
                              overlayColor: Colors.white.withValues(alpha: 0.14),
                            ),
                            child: Slider(
                              value: curMs,
                              min: 0.0,
                              max: maxMs,
                              onChanged: (v) =>
                                  player.seek(Duration(milliseconds: v.round())),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  _fmt(pos),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.white60,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                Text(
                                  _fmt(player.duration),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.white60,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TvFocusable(
                        borderRadius: 999,
                        onTap: player.toggleShuffle,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Icon(
                            Icons.shuffle_rounded,
                            color: player.shuffleEnabled
                                ? p.accentGlow
                                : Colors.white54,
                          ),
                        ),
                      ),
                      TvFocusable(
                        borderRadius: 999,
                        onTap: player.skipToPrevious,
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.skip_previous_rounded,
                              size: 36, color: Colors.white),
                        ),
                      ),
                      TactileScale(
                        scaleDown: 0.90,
                        child: TvFocusable(
                          autofocus: isWideTv,
                          borderRadius: 999,
                          onTap: player.togglePlayPause,
                          child: Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: p.brandGradient,
                              boxShadow: [
                                BoxShadow(
                                  color: p.accent.withValues(alpha: 0.35),
                                  blurRadius: 18,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.25)),
                            ),
                            child: Center(
                              child: player.isLoading
                                  ? const SizedBox(
                                      width: 28,
                                      height: 28,
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                        strokeWidth: 3,
                                      ),
                                    )
                                  : Icon(
                                      player.isPlaying
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      size: 38,
                                      color: Colors.white,
                                    ),
                            ),
                          ),
                        ),
                      ),
                      TvFocusable(
                        borderRadius: 999,
                        onTap: player.skipToNext,
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.skip_next_rounded,
                              size: 36, color: Colors.white),
                        ),
                      ),
                      TvFocusable(
                        borderRadius: 999,
                        onTap: player.cycleRepeatMode,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Icon(
                            player.repeatMode == ah.RepeatMode.one
                                ? Icons.repeat_one_rounded
                                : Icons.repeat_rounded,
                            color: player.repeatMode != ah.RepeatMode.off
                                ? p.accentGlow
                                : Colors.white54,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor:
                              _lyricsMode ? p.accentGlow : Colors.white70,
                        ),
                        onPressed: () =>
                            setState(() => _lyricsMode = !_lyricsMode),
                        icon: const Icon(Icons.lyrics_outlined, size: 20),
                        label: Text(_lyricsMode ? 'Sampul' : 'Lirik'),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                            foregroundColor: Colors.white70),
                        onPressed: () => _showQueueSheet(context),
                        icon: const Icon(Icons.queue_music_rounded, size: 20),
                        label: Text('Antrean (${player.queue.length})'),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                            foregroundColor: Colors.white70),
                        onPressed: () => showAddToPlaylistDialog(context, song),
                        icon: const Icon(Icons.playlist_add_rounded, size: 20),
                        label: const Text('Playlist'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      );
        },
      ),
    );
  }

  Widget _fallbackHeroArt(RustifyPalette p) {
    return Container(
      decoration: BoxDecoration(gradient: p.brandGradient),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Image.asset(
            'assets/images/logo_rustify.png',
            width: 120,
            height: 120,
          ),
        ),
      ),
    );
  }

  Widget _buildLyricsPanel(PlayerProvider player, RustifyPalette p) {
    return Container(
      key: const ValueKey('lyrics_panel'),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  player.lyricsSource.isEmpty
                      ? 'Memuat lirik...'
                      : 'Lirik • ${player.lyricsSource}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white70,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.text_decrease_rounded,
                    size: 18, color: Colors.white70),
                onPressed: () => setState(() => _lyricsFontScale =
                    (_lyricsFontScale - 0.12).clamp(0.8, 1.45)),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.text_increase_rounded,
                    size: 18, color: Colors.white70),
                onPressed: () => setState(() => _lyricsFontScale =
                    (_lyricsFontScale + 0.12).clamp(0.8, 1.45)),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.search_rounded,
                    size: 19, color: Colors.white70),
                tooltip: 'Cari lirik manual',
                onPressed: () => _showManualLyricsSearch(player),
              ),
              if (player.fullLyricsText.isNotEmpty)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_rounded,
                      size: 18, color: Colors.white70),
                  tooltip: 'Salin lirik',
                  onPressed: () async {
                    await Clipboard.setData(
                        ClipboardData(text: player.fullLyricsText));
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Lirik disalin!')),
                      );
                    }
                  },
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.refresh_rounded,
                    size: 19, color: Colors.white70),
                tooltip: 'Muat ulang lirik',
                onPressed: player.refreshLyrics,
              ),
            ],
          ),
          const Divider(color: Colors.white12, height: 8),
          Expanded(
            child: player.loadingLyrics
                ? Center(
                    child: CircularProgressIndicator(color: p.accentGlow),
                  )
                : player.syncedLyrics.isNotEmpty
                    ? ListView.builder(
                        controller: _lyricsScroll,
                        itemCount: player.syncedLyrics.length,
                        itemBuilder: (_, idx) {
                          final line = player.syncedLyrics[idx];
                          final isActive = idx == player.activeLyricIndex;
                          return InkWell(
                            onTap: () => player.seek(line.timestamp),
                            borderRadius: BorderRadius.circular(10),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  vertical: 9, horizontal: 6),
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 220),
                                style: TextStyle(
                                  fontSize:
                                      (isActive ? 21 : 16) * _lyricsFontScale,
                                  fontWeight: isActive
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                  height: 1.35,
                                  color: isActive
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.34),
                                  shadows: isActive
                                      ? [
                                          Shadow(
                                            color:
                                                p.accent.withValues(alpha: 0.7),
                                            blurRadius: 16,
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Text(line.text),
                              ),
                            ),
                          );
                        },
                      )
                    : (player.plainLyrics != null &&
                            player.plainLyrics!.isNotEmpty)
                        ? SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 8),
                            child: Text(
                              player.plainLyrics!,
                              style: TextStyle(
                                fontSize: 16.5 * _lyricsFontScale,
                                height: 1.7,
                                color: Colors.white.withValues(alpha: 0.9),
                              ),
                            ),
                          )
                        : Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.lyrics_outlined,
                                    size: 40, color: p.accentGlow),
                                const SizedBox(height: 10),
                                const Text(
                                  'Lirik belum ditemukan otomatis.',
                                  style: TextStyle(color: Colors.white70),
                                ),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                      backgroundColor: p.accent),
                                  onPressed: () =>
                                      _showManualLyricsSearch(player),
                                  icon: const Icon(Icons.search_rounded,
                                      size: 18),
                                  label: const Text('Cari Lirik Manual'),
                                ),
                              ],
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  void _showSleepTimerSheet(BuildContext context, PlayerProvider player) {
    final p = context.read<ThemeProvider>().palette;
    final options = <String, Duration?>{
      'Matikan Timer': null,
      '15 Menit': const Duration(minutes: 15),
      '30 Menit': const Duration(minutes: 30),
      '45 Menit': const Duration(minutes: 45),
      '60 Menit': const Duration(minutes: 60),
    };

    showModalBottomSheet(
      context: context,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Sleep Timer',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            ...options.entries.map(
              (e) => ListTile(
                leading: Icon(
                  e.value == null
                      ? Icons.timer_off_outlined
                      : Icons.bedtime_outlined,
                  color: p.accent,
                ),
                title: Text(e.key),
                onTap: () {
                  player.setSleepTimer(e.value);
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        e.value == null
                            ? 'Sleep timer dimatikan'
                            : 'Musik berhenti otomatis dalam ${e.key}',
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _showQueueSheet(BuildContext context) {
    final p = context.read<ThemeProvider>().palette;
    final currentPlayer = context.read<PlayerProvider>();
    if (currentPlayer.queue.isNotEmpty) {
      final start = (currentPlayer.currentIndex).clamp(0, currentPlayer.queue.length - 1);
      warmTopOnlineSongs(currentPlayer.queue.skip(start));
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Consumer<PlayerProvider>(
          builder: (_, player, __) {
            return SizedBox(
              height: MediaQuery.of(context).size.height * 0.62,
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: p.textSecondary.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Antrean Putar (${player.queue.length} lagu)',
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      itemCount: player.queue.length,
                      itemBuilder: (_, idx) {
                        final item = player.queue[idx];
                        final isCurrent = idx == player.currentIndex;
                        return Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (_) => warmSongOnTouch(item),
                          child: ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: item.thumbnailUrl.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: item.thumbnailUrl,
                                    width: 44,
                                    memCacheWidth: 132,
                                    height: 44,
                                    fit: BoxFit.cover,
                                  )
                                : Container(
                                    width: 44,
                                    height: 44,
                                    color: p.surfaceElevated,
                                    child: Icon(Icons.music_note_rounded,
                                        color: p.accent),
                                  ),
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isCurrent ? p.accent : p.textPrimary,
                              fontWeight: isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          subtitle: Text(
                            item.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isCurrent)
                                Icon(Icons.graphic_eq_rounded, color: p.accent),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Naikkan',
                                icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
                                onPressed: idx > 0 ? () => player.moveInQueue(idx, idx - 1) : null,
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Turunkan',
                                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                                onPressed: idx < player.queue.length - 1
                                    ? () => player.moveInQueue(idx, idx + 1)
                                    : null,
                              ),
                              if (!isCurrent) ...[
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Putar berikutnya',
                                icon: const Icon(Icons.playlist_play_rounded, size: 20),
                                onPressed: () => player.playNextInQueue(idx),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: 'Hapus',
                                icon: const Icon(Icons.close_rounded, size: 20),
                                onPressed: () => player.removeFromQueue(idx),
                              ),
                              ],
                            ],
                          ),
                          onTap: () {
                            player.skipToIndex(idx);
                            Navigator.pop(ctx);
                          },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
