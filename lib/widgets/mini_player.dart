import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../screens/player_screen.dart';
import '../services/artwork_palette.dart';
import '../theme/app_theme.dart';
import 'alive_effects.dart';
import 'tv_focusable.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final library = context.watch<LibraryProvider>();
    final p = context.watch<ThemeProvider>().palette;
    final song = player.currentSong;
    if (song == null) return const SizedBox.shrink();

    final isFav = library.isFavorite(song.id);
    final totalMs = player.duration.inMilliseconds;
    final posMs = player.position.inMilliseconds;
    final progress = totalMs > 0 ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;

    return ValueListenableBuilder<Color?>(
      valueListenable: ArtworkPaletteService.activeColor,
      builder: (_, artColor, __) {
        final tint = artColor ?? p.accent;
        final capsuleBg = p.isLight
            ? Color.lerp(Colors.white, tint, 0.07)!
            : Color.lerp(const Color(0xFF17181E), tint, 0.24)!;

        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 520),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: capsuleBg,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: tint.withValues(alpha: p.isLight ? 0.20 : 0.28),
                  width: 0.9,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: p.isLight ? 0.10 : 0.42),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: TactileScale(
                            scaleDown: 0.985,
                            child: TvFocusable(
                              borderRadius: 18,
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) => const PlayerScreen()),
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 2),
                                child: Row(
                                  children: [
                                    Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          child: song.thumbnailUrl.isNotEmpty
                                              ? CachedNetworkImage(
                                                  imageUrl: song.thumbnailUrl,
                                                  width: 44,
                                                  memCacheWidth: 132,
                                                  height: 44,
                                                  fit: BoxFit.cover,
                                                  errorWidget: (_, __, ___) =>
                                                      _fallbackArt(p, tint),
                                                )
                                              : _fallbackArt(p, tint),
                                        ),
                                        if (player.isPlaying)
                                          Container(
                                            width: 44,
                                            height: 44,
                                            decoration: BoxDecoration(
                                              color: Colors.black
                                                  .withValues(alpha: 0.34),
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            ),
                                            child: const Center(
                                              child: LiveEqualizerBars(
                                                isPlaying: true,
                                                color: Colors.white,
                                                size: 16,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(width: 11),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            song.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13.8,
                                              letterSpacing: -0.2,
                                              color: p.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 1.5),
                                          Text(
                                            player.lastError != null
                                                ? 'Ketuk untuk coba putar ulang'
                                                : song.artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: player.lastError != null
                                                  ? Colors.orangeAccent
                                                  : p.textSecondary,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            isFav
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 21,
                            color: isFav ? p.accentGlow : p.textSecondary,
                          ),
                          onPressed: () => library.toggleFavorite(song),
                        ),
                        const SizedBox(width: 2),
                        if (player.isLoading)
                          Padding(
                            padding: const EdgeInsets.all(9),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.3,
                                color: p.isLight ? tint : Colors.white,
                              ),
                            ),
                          )
                        else
                          TactileScale(
                            scaleDown: 0.90,
                            child: Material(
                              color: p.isLight ? p.textPrimary : Colors.white,
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: player.togglePlayPause,
                                child: SizedBox(
                                  width: 38,
                                  height: 38,
                                  child: Icon(
                                    player.isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    size: 24,
                                    color: p.isLight ? Colors.white : Colors.black,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            Icons.skip_next_rounded,
                            size: 25,
                            color: p.textPrimary,
                          ),
                          onPressed: player.skipToNext,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 2.2,
                    child: LinearProgressIndicator(
                      value: progress,
                      backgroundColor: p.isLight
                          ? Colors.black.withValues(alpha: 0.08)
                          : Colors.white.withValues(alpha: 0.10),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        p.isLight ? tint : Colors.white.withValues(alpha: 0.88),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _fallbackArt(RustifyPalette p, Color tint) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint, p.accentDeep],
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Icon(Icons.music_note_rounded, color: Colors.white, size: 22),
    );
  }
}
