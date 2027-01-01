import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../theme/app_theme.dart';
import '../screens/artist_screen.dart';
import '../services/mp3_export.dart';
import '../src/rust/api/youtube.dart' as rust_yt;
import 'alive_effects.dart';

final Map<String, DateTime> _listWarmedAt = {};
final Map<String, DateTime> _touchWarmedAt = {};
final Map<String, DateTime> _viewportWarmedAt = {};
final List<String> _viewportBatch = [];
Timer? _viewportFlushTimer;

bool _isOnlineWarmCandidate(Song song) =>
    !song.id.startsWith('local_') &&
    !song.id.startsWith('quran_') &&
    (song.localPath == null || song.localPath!.isEmpty);

void warmSongOnTouch(Song song) {
  if (!_isOnlineWarmCandidate(song)) return;
  final now = DateTime.now();
  final prev = _touchWarmedAt[song.id];
  if (prev != null && now.difference(prev).inSeconds < 12) return;
  if (_touchWarmedAt.length > 250) _touchWarmedAt.clear();
  _touchWarmedAt[song.id] = now;
  unawaited(rust_yt.warmAudioStream(videoId: song.id).catchError((_) {}));
}

void warmSongInViewport(Song song) {
  if (!_isOnlineWarmCandidate(song)) return;
  final now = DateTime.now();
  final prev = _viewportWarmedAt[song.id];
  if (prev != null && now.difference(prev).inMinutes < 8) return;
  if (_viewportWarmedAt.length > 400) _viewportWarmedAt.clear();
  _viewportWarmedAt[song.id] = now;
  if (!_viewportBatch.contains(song.id)) {
    _viewportBatch.add(song.id);
  }
  _viewportFlushTimer?.cancel();
  _viewportFlushTimer = Timer(const Duration(milliseconds: 35), () {
    if (_viewportBatch.isEmpty) return;
    final batch = _viewportBatch.take(12).toList();
    _viewportBatch.removeRange(0, batch.length);
    unawaited(rust_yt.warmAudioStreams(videoIds: batch).catchError((_) {}));
  });
}

void warmTopOnlineSongs(Iterable<Song> songs) {
  final now = DateTime.now();
  if (_listWarmedAt.length > 300) _listWarmedAt.clear();
  final ids = <String>[];
  for (final s in songs) {
    if (!_isOnlineWarmCandidate(s)) continue;
    final prev = _listWarmedAt[s.id];
    if (prev != null && now.difference(prev).inMinutes < 8) continue;
    _listWarmedAt[s.id] = now;
    _viewportWarmedAt[s.id] = now;
    ids.add(s.id);
    if (ids.length >= 12) break;
  }
  if (ids.isEmpty) return;
  unawaited(rust_yt.warmAudioStreams(videoIds: ids).catchError((_) {}));
}

class _ViewportWarmWrapper extends StatefulWidget {
  final Song song;
  final bool enabled;
  final Widget child;
  const _ViewportWarmWrapper({
    required this.song,
    required this.enabled,
    required this.child,
  });

  @override
  State<_ViewportWarmWrapper> createState() => _ViewportWarmWrapperState();
}

class _ViewportWarmWrapperState extends State<_ViewportWarmWrapper> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant _ViewportWarmWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id ||
        oldWidget.enabled != widget.enabled) {
      _schedule();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    if (!widget.enabled || !_isOnlineWarmCandidate(widget.song)) return;
    _timer = Timer(const Duration(milliseconds: 70), () {
      if (!mounted) return;
      warmSongInViewport(widget.song);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class SongTile extends StatelessWidget {
  final Song song;
  final VoidCallback onTap;
  final Widget? trailingExtra;
  final VoidCallback? onRemoveFromPlaylist;

  const SongTile({
    super.key,
    required this.song,
    required this.onTap,
    this.trailingExtra,
    this.onRemoveFromPlaylist,
  });

  @override
  Widget build(BuildContext context) {
    final (isCurrent, isPlaying) = context.select<PlayerProvider, (bool, bool)>(
      (pl) {
        final current = pl.currentSong?.id == song.id;
        return (current, current && pl.isPlaying);
      },
    );
    final (isDl, isDownloading, progress) =
        context.select<LibraryProvider, (bool, bool, double)>(
      (lib) => (
        lib.isDownloaded(song.id),
        lib.isDownloading(song.id),
        lib.downloadProgress(song.id) ?? 0.0,
      ),
    );
    final p = context.select<ThemeProvider, RustifyPalette>((t) => t.palette);

    final isLocalDevice =
        song.id.startsWith('local_') || song.id.startsWith('quran_');
    final isDownloaded = !isLocalDevice && isDl;

    return _ViewportWarmWrapper(
      song: song,
      enabled: !isLocalDevice && !isDownloaded,
      child: TactileScale(
        scaleDown: 0.98,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) {
            if (!isLocalDevice && !isDownloaded) {
              warmSongOnTouch(song);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            decoration: BoxDecoration(
              color: isCurrent
                  ? p.accent.withValues(alpha: p.isLight ? 0.12 : 0.16)
                  : (p.isIos && p.isLight
                      ? p.surface.withValues(alpha: 0.72)
                      : Colors.transparent),
              borderRadius: BorderRadius.circular(14),
              border: isCurrent
                  ? Border.all(
                      color: p.accent.withValues(alpha: 0.34),
                      width: 0.85,
                    )
                  : null,
            ),
            child: ListTile(
              onTap: onTap,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              focusColor: p.accent.withValues(alpha: 0.28),
              hoverColor: p.accent.withValues(alpha: 0.14),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              leading: Stack(
                alignment: Alignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: song.thumbnailUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: song.thumbnailUrl,
                            width: 52,
                            memCacheWidth: 156,
                            height: 52,
                            fit: BoxFit.cover,
                            fadeInDuration: const Duration(milliseconds: 140),
                            errorWidget: (_, __, ___) =>
                                _localThumb(p, isLocalDevice),
                          )
                        : _localThumb(p, isLocalDevice),
                  ),
                  if (isCurrent)
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.52),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Center(
                        child: isPlaying
                            ? const RepaintBoundary(
                                child: LiveEqualizerBars(
                                  isPlaying: true,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              )
                            : const Icon(
                                Icons.pause_rounded,
                                color: Colors.white,
                                size: 24,
                              ),
                      ),
                    ),
                ],
              ),
              title: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                  fontSize: 14.5,
                  letterSpacing: -0.2,
                  color: isCurrent ? p.accentGlow : p.textPrimary,
                ),
              ),
              subtitle: Row(
                children: [
                  if (isDownloaded || isLocalDevice) ...[
                    Icon(
                      isLocalDevice
                          ? Icons.sd_storage_rounded
                          : Icons.offline_pin_rounded,
                      size: 14,
                      color: isLocalDevice
                          ? p.accentGlow
                          : RustifyPalette.spotifyGreen,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      '${song.artist} • ${song.formattedDuration}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 12.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isDownloading)
              SizedBox(
                width: 30,
                height: 30,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: progress > 0.03 ? progress : null,
                      strokeWidth: 2.5,
                      color: p.accent,
                    ),
                    Text(
                      '${(progress * 100).round()}',
                      style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        color: p.accentGlow,
                      ),
                    ),
                  ],
                ),
              )
            else if (trailingExtra != null)
              trailingExtra!,
            IconButton(
              icon: Icon(Icons.more_vert_rounded, color: p.textSecondary),
              onPressed: () => _showSongMenu(context),
            ),
          ],
        ),
      ),
      ),
      ),
      ),
    );
  }

  Widget _localThumb(RustifyPalette p, bool isLocalDevice) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        gradient: isLocalDevice ? p.brandGradient : null,
        color: isLocalDevice ? null : p.surfaceElevated,
      ),
      child: Icon(
        isLocalDevice ? Icons.audio_file_rounded : Icons.music_note_rounded,
        color: isLocalDevice ? Colors.white : p.accentGlow,
      ),
    );
  }

  void _showSongMenu(BuildContext context) {
    final library = context.read<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final p = context.read<ThemeProvider>().palette;
    final isFav = library.isFavorite(song.id);
    final isLocalDevice =
        song.id.startsWith('local_') || song.id.startsWith('quran_');
    final isDl = library.isDownloaded(song.id);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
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
              const SizedBox(height: 8),
              ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: song.thumbnailUrl.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: song.thumbnailUrl,
                          width: 46,
                          memCacheWidth: 138,
                          height: 46,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) =>
                              _localThumb(p, isLocalDevice),
                        )
                      : _localThumb(p, isLocalDevice),
                ),
                title: Text(song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w700, color: p.textPrimary)),
                subtitle: Text(song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.textSecondary)),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.playlist_play_rounded, color: p.accent),
                title: const Text('Putar Berikutnya'),
                onTap: () {
                  Navigator.pop(ctx);
                  player.addToQueue(song, playNext: true);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Ditambahkan untuk diputar berikutnya')),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: const Text('Tambah ke Antrean'),
                onTap: () {
                  Navigator.pop(ctx);
                  player.addToQueue(song);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Ditambahkan ke antrean')),
                  );
                },
              ),
              ListTile(
                leading: Icon(
                  isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: isFav ? p.accent : null,
                ),
                title: Text(isFav ? 'Hapus dari Favorit' : 'Tambah ke Favorit'),
                onTap: () {
                  Navigator.pop(ctx);
                  library.toggleFavorite(song);
                },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Tambah ke Playlist'),
                onTap: () {
                  Navigator.pop(ctx);
                  showAddToPlaylistDialog(context, song);
                },
              ),
              if (!isLocalDevice && !isDl)
                ListTile(
                  leading: const Icon(Icons.download_rounded,
                      color: RustifyPalette.spotifyGreen),
                  title: const Text('Download Offline (Latar Belakang)'),
                  onTap: () {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text(
                              'Mengunduh "${song.title}" di latar belakang...')),
                    );
                    library.startDownload(
                      song,
                      onDone: (msg) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(msg)));
                        }
                      },
                      onError: (err) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Gagal download: $err')),
                          );
                        }
                      },
                    );
                  },
                )
              else if (isDl)
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded,
                      color: Colors.redAccent),
                  title: const Text('Hapus File Offline'),
                  onTap: () {
                    Navigator.pop(ctx);
                    library.deleteDownload(song.id);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('File offline dihapus')),
                    );
                  },
                ),
              if (onRemoveFromPlaylist != null)
                ListTile(
                  leading: const Icon(Icons.remove_circle_outline,
                      color: Colors.orangeAccent),
                  title: const Text('Keluarkan dari Playlist'),
                  onTap: () {
                    Navigator.pop(ctx);
                    onRemoveFromPlaylist!();
                  },
                ),
              if (!isLocalDevice) ...[
                ListTile(
                  leading: const Icon(Icons.radio_rounded),
                  title: const Text('Mulai radio lagu ini'),
                  onTap: () {
                    final messenger = ScaffoldMessenger.of(context);
                    Navigator.pop(ctx);
                    startSongRadio(song, player, library, messenger);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.person_search_rounded),
                  title: const Text('Lihat artis'),
                  onTap: () {
                    final messenger = ScaffoldMessenger.of(context);
                    final navigator = Navigator.of(context);
                    Navigator.pop(ctx);
                    openArtistByName(song.artist, navigator, messenger);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.audio_file_rounded),
                  title: const Text('Simpan sebagai MP3'),
                  onTap: () {
                    final messenger = ScaffoldMessenger.of(context);
                    Navigator.pop(ctx);
                    Mp3Export.instance.start([song], library, messenger);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.link_rounded),
                  title: const Text('Salin tautan'),
                  onTap: () {
                    Clipboard.setData(ClipboardData(
                        text: 'https://music.youtube.com/watch?v=${song.id}'));
                    Navigator.pop(ctx);
                  },
                ),
              ],
              const SizedBox(height: 8),
            ],
          )),
        );
      },
    );
  }
}

void showAddToPlaylistDialog(BuildContext context, Song song) {
  final library = context.read<LibraryProvider>();
  final p = context.read<ThemeProvider>().palette;
  final playlists = library.playlists;

  showModalBottomSheet(
    context: context,
    backgroundColor: p.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Simpan ke Playlist',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: CircleAvatar(
                backgroundColor: p.accent,
                child: const Icon(Icons.add, color: Colors.white),
              ),
              title: const Text('Buat Playlist Baru'),
              onTap: () async {
                Navigator.pop(ctx);
                final ctrl = TextEditingController();
                final name = await showDialog<String>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    backgroundColor: p.surface,
                    title: const Text('Playlist Baru'),
                    content: TextField(
                      controller: ctrl,
                      autofocus: true,
                      decoration:
                          const InputDecoration(hintText: 'Nama playlist...'),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx),
                        child: const Text('Batal'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(dCtx, ctrl.text),
                        child: const Text('Buat'),
                      ),
                    ],
                  ),
                );
                if (name != null && name.trim().isNotEmpty) {
                  await library.createPlaylist(name);
                  final created = library.playlists.first;
                  await library.addSongToPlaylist(created.id, song);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text('Ditambahkan ke "${created.name}"')),
                    );
                  }
                }
              },
            ),
            if (playlists.isNotEmpty) const Divider(),
            ...playlists.map(
              (pl) => ListTile(
                leading: Icon(Icons.queue_music_rounded, color: p.accent),
                title: Text(pl.name),
                subtitle: Text('${pl.songIds.length} lagu'),
                onTap: () async {
                  Navigator.pop(ctx);
                  await library.addSongToPlaylist(pl.id, song);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Ditambahkan ke "${pl.name}"')),
                    );
                  }
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

/// Putar lagu ini lalu lanjut dengan lagu-lagu serupa.
Future<void> startSongRadio(Song seed, PlayerProvider player,
    LibraryProvider library, ScaffoldMessengerState messenger) async {
  try {
    final related = await rust_yt.getRelatedTracks(videoId: seed.id);
    await player.playSongs([
      seed,
      for (final item in related)
        if (item.id != seed.id)
          Song.fromRust(item, localPath: library.storage.getLocalPath(item.id)),
    ], initialIndex: 0);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Gagal memuat radio: $e')));
  }
}

Future<void> openArtistByName(String artist, NavigatorState navigator,
    ScaffoldMessengerState messenger) async {
  try {
    final found =
        await rust_yt.searchArtists(query: artist.split(',').first.trim());
    if (found.isEmpty) throw 'tidak ditemukan';
    navigator.push(MaterialPageRoute(
        builder: (_) => ArtistScreen(artist: found.first)));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Gagal membuka artis: $e')));
  }
}
