import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../screens/player_screen.dart';
import '../theme/app_theme.dart';
import 'glass_surface.dart';
import 'tv_focusable.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final p = context.watch<ThemeProvider>().palette;
    final song = player.currentSong;
    if (song == null) return const SizedBox.shrink();

    final totalMs = player.duration.inMilliseconds;
    final posMs = player.position.inMilliseconds;
    final progress = totalMs > 0 ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;

    return GlassSurface(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      borderRadius: p.isLiquidGlass ? 22 : (p.isIos ? 16 : 18),
      borderColor: p.accent.withValues(alpha: p.isLiquidGlass ? 0.45 : 0.25),
      sigma: 22,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: TvFocusable(
                    borderRadius: 14,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PlayerScreen()),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 4),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(11),
                            child: song.thumbnailUrl.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: song.thumbnailUrl,
                                    width: 46,
                                    memCacheWidth: 138,
                                    height: 46,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, __, ___) =>
                                        _fallbackArt(p),
                                  )
                                : _fallbackArt(p),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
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
                const SizedBox(width: 6),
                if (player.isLoading)
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: p.accentGlow,
                      ),
                    ),
                  )
                else
                  Container(
                    decoration: BoxDecoration(
                      gradient: p.brandGradient,
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        player.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 24,
                        color: Colors.white,
                      ),
                      onPressed: player.togglePlayPause,
                    ),
                  ),
                IconButton(
                  icon: Icon(Icons.skip_next_rounded,
                      size: 26, color: p.textPrimary),
                  onPressed: player.skipToNext,
                ),
              ],
            ),
          ),
          LinearProgressIndicator(
            value: progress,
            minHeight: 2.8,
            backgroundColor: p.isLight ? Colors.black12 : Colors.white10,
            valueColor: AlwaysStoppedAnimation<Color>(p.accentGlow),
          ),
        ],
      ),
    );
  }

  Widget _fallbackArt(RustifyPalette p) {
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        gradient: p.brandGradient,
        borderRadius: BorderRadius.circular(11),
      ),
      child: const Icon(Icons.music_note_rounded, color: Colors.white),
    );
  }
}
