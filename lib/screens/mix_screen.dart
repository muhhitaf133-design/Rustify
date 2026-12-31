import 'dart:math';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../src/rust/api/youtube.dart' as rust_yt;
import '../widgets/mini_player.dart';
import '../widgets/song_tile.dart';
import 'artist_screen.dart';

String _mixDay = '';
List<Song> _mix = [];

/// Campuran harian: radio dari lagu favorit/terakhir + lagu artis yang diikuti.
Future<List<Song>> _buildMix(LibraryProvider library) async {
  final now = DateTime.now();
  final day = '${now.year}-${now.month}-${now.day}';
  if (day == _mixDay && _mix.isNotEmpty) return _mix;
  final random = Random(now.year * 10000 + now.month * 100 + now.day);
  final seeds = [...library.favorites, ...library.recentlyPlayed]
      .where((s) => !s.id.startsWith('local_'))
      .toList()
    ..shuffle(random);
  final artists = followedArtists(library)..shuffle(random);

  Future<List<rust_yt.SongItem>> safe(
          Future<List<rust_yt.SongItem>> Function() load) =>
      load()
          .timeout(const Duration(seconds: 25))
          .catchError((_) => <rust_yt.SongItem>[]);

  final groups = await Future.wait([
    for (final s in seeds.take(3))
      safe(() => rust_yt.getRelatedTracks(videoId: s.id)),
    for (final a in artists.take(3))
      safe(() async =>
          (await rust_yt.getArtistPage(artistId: a.id)).tracks),
  ]);
  final seen = <String>{};
  final songs = <Song>[
    for (final g in groups)
      for (final item in (List.of(g)..shuffle(random)).take(10))
        if (seen.add(item.id))
          Song.fromRust(item, localPath: library.storage.getLocalPath(item.id)),
  ]..shuffle(random);
  if (songs.isNotEmpty) {
    _mixDay = day;
    _mix = songs;
  }
  return songs;
}

class MixScreen extends StatefulWidget {
  const MixScreen({super.key});

  @override
  State<MixScreen> createState() => _MixScreenState();
}

class _MixScreenState extends State<MixScreen> {
  late final Future<List<Song>> _songs =
      _buildMix(context.read<LibraryProvider>())
        ..then(warmTopOnlineSongs, onError: (_) {});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final player = context.read<PlayerProvider>();
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('Mix Harian')),
      bottomNavigationBar: const MiniPlayer(),
      body: FutureBuilder<List<Song>>(
        future: _songs,
        builder: (_, snap) {
          final songs = snap.data;
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (songs == null || songs.isEmpty) {
            return const Center(
                child: Text(
                    'Belum bisa membuat mix.\nPutar beberapa lagu dulu, lalu coba lagi.',
                    textAlign: TextAlign.center));
          }
          return ListView.builder(
            itemCount: songs.length + 1,
            itemBuilder: (_, i) => i == 0
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton.icon(
                      autofocus: true,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Putar mix'),
                      onPressed: () =>
                          player.playSongs(songs, initialIndex: 0),
                    ),
                  )
                : SongTile(
                    song: songs[i - 1],
                    onTap: () =>
                        player.playSongs(songs, initialIndex: i - 1),
                  ),
          );
        },
      ),
    );
  }
}

/// Album & single tahun ini dan tahun lalu dari artis yang diikuti.
class NewReleasesScreen extends StatefulWidget {
  const NewReleasesScreen({super.key});

  @override
  State<NewReleasesScreen> createState() => _NewReleasesScreenState();
}

class _NewReleasesScreenState extends State<NewReleasesScreen> {
  final _releases = <(String, rust_yt.AlbumInfo)>[];
  bool _loading = true;
  int _failed = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final since = DateTime.now().year - 1;
    for (final artist
        in followedArtists(context.read<LibraryProvider>()).take(12)) {
      if (!mounted) return;
      try {
        final page = await rust_yt
            .getArtistPage(artistId: artist.id)
            .timeout(const Duration(seconds: 25));
        _releases.addAll([
          for (final a in page.albums)
            if (a.year >= since) (artist.name, a)
        ]);
        _releases.sort((a, b) => b.$2.year.compareTo(a.$2.year));
      } catch (_) {
        _failed++;
      }
      if (mounted) setState(() {});
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('Rilis baru')),
      bottomNavigationBar: const MiniPlayer(),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (!_loading && _releases.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  _failed > 0
                      ? 'Sebagian artis gagal dimuat. Coba lagi nanti.'
                      : 'Belum ada rilis. Ikuti artis lewat halaman artisnya.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                itemCount: _releases.length,
                itemBuilder: (_, i) {
                  final (artist, album) = _releases[i];
                  return ListTile(
                    autofocus: i == 0,
                    leading: album.coverUrl.isEmpty
                        ? const Icon(Icons.album_rounded)
                        : Image.network(album.coverUrl,
                            width: 48, height: 48, cacheWidth: 96),
                    title: Text(album.name,
                        style: TextStyle(color: p.textPrimary)),
                    subtitle: Text('$artist · ${album.year}',
                        style: TextStyle(color: p.textSecondary)),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => AlbumScreen(album: album)),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
