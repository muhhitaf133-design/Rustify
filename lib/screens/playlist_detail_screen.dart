import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../widgets/glass_surface.dart';
import '../widgets/mini_player.dart';
import '../widgets/song_tile.dart';
import '../services/mp3_export.dart';

class PlaylistDetailScreen extends StatelessWidget {
  final String title;
  final String? playlistId;

  const PlaylistDetailScreen({
    super.key,
    required this.title,
    this.playlistId,
  });

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final p = context.watch<ThemeProvider>().palette;

    final List<Song> songs = playlistId == null
        ? library.favorites
        : library.getPlaylistSongs(playlistId!);
    warmTopOnlineSongs(songs);

    final coverUrl = songs.isNotEmpty && songs.first.thumbnailUrl.isNotEmpty
        ? songs.first.thumbnailUrl
        : null;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: p.bgGradient),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 10, 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.arrow_back_rounded, color: p.textPrimary),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    if (songs.isNotEmpty)
                      IconButton(
                        icon: Icon(Icons.audio_file_rounded,
                            color: p.textPrimary),
                        tooltip: 'Simpan playlist sebagai MP3',
                        onPressed: () => Mp3Export.instance.start(songs,
                            library, ScaffoldMessenger.of(context),
                            folder: title),
                      ),
                    if (songs.isNotEmpty)
                      IconButton(
                        icon: Icon(Icons.download_for_offline_outlined,
                            color: p.textPrimary),
                        tooltip: 'Download Semua di Latar Belakang',
                        onPressed: () {
                          int queued = 0;
                          for (final s in songs) {
                            if (!s.id.startsWith('local_') &&
                                !library.isDownloaded(s.id) &&
                                !library.isDownloading(s.id)) {
                              library.startDownload(s);
                              queued++;
                            }
                          }
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                queued > 0
                                    ? 'Mengunduh $queued lagu di latar belakang...'
                                    : 'Semua lagu di playlist ini sudah tersimpan offline.',
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
              if (songs.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                  child: GlassSurface(
                    borderRadius: 20,
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: coverUrl != null
                              ? CachedNetworkImage(
                                  imageUrl: coverUrl,
                                  width: 68,
                                  memCacheWidth: 204,
                                  height: 68,
                                  fit: BoxFit.cover,
                                )
                              : Image.asset(
                                  'assets/images/logo_rustify.png',
                                  width: 68,
                                  height: 68,
                                  fit: BoxFit.cover,
                                ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${songs.length} lagu tersedia',
                                style: TextStyle(
                                    fontSize: 12.5, color: p.textSecondary),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: p.accent,
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 8),
                                      ),
                                      onPressed: () => player.playSongs(songs),
                                      icon: const Icon(Icons.play_arrow_rounded,
                                          size: 20),
                                      label: const Text('Putar'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: p.accent,
                                      side: BorderSide(
                                          color:
                                              p.accent.withValues(alpha: 0.45)),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 8),
                                    ),
                                    onPressed: () {
                                      final shuffled = List<Song>.from(songs)
                                        ..shuffle();
                                      player.playSongs(shuffled);
                                    },
                                    icon: const Icon(Icons.shuffle_rounded,
                                        size: 18),
                                    label: const Text('Acak'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: songs.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: GlassSurface(
                            borderRadius: 24,
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(18),
                                  child: Image.asset(
                                    'assets/images/logo_rustify.png',
                                    width: 68,
                                    height: 68,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  'Belum ada lagu di sini',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Ketuk ikon hati atau menu titik tiga pada lagu mana saja untuk menyimpannya ke sini.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 12),
                        itemCount: songs.length,
                        itemBuilder: (_, idx) {
                          final song = songs[idx];
                          return SongTile(
                            song: song,
                            onTap: () =>
                                player.playSongs(songs, initialIndex: idx),
                            onRemoveFromPlaylist: playlistId != null
                                ? () => library.removeSongFromPlaylist(
                                      playlistId!,
                                      song.id,
                                    )
                                : null,
                          );
                        },
                      ),
              ),
              const MiniPlayer(),
            ],
          ),
        ),
      ),
    );
  }
}
