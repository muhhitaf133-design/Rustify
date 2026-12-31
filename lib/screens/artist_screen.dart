import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../src/rust/api/youtube.dart' as rust_yt;
import '../widgets/mini_player.dart';
import '../widgets/song_tile.dart';
import '../widgets/tv_focusable.dart';

const _followKey = 'followed_artists';

/// Versi 544 piksel untuk gambar Google (termasuk yang sudah tersimpan).
String hdImage(String url) => url.contains('googleusercontent.com')
    ? url.replaceFirst(RegExp(r'=w\d+-h\d+[^=]*$'), '=w544-h544-l90-rj')
    : url;

List<rust_yt.ArtistInfo> followedArtists(LibraryProvider library) => [
      for (final a
          in (library.storage.settingsBox.get(_followKey) as List?) ?? const [])
        rust_yt.ArtistInfo(
            id: a[0] as String,
            name: a[1] as String,
            imageUrl: a[2] as String),
    ];

/// Deretan artis bulat yang bisa digeser.
class ArtistRow extends StatelessWidget {
  final String title;
  final List<rust_yt.ArtistInfo> artists;
  const ArtistRow({super.key, required this.title, required this.artists});

  @override
  Widget build(BuildContext context) {
    if (artists.isEmpty) return const SizedBox.shrink();
    final p = context.watch<ThemeProvider>().palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Text(title,
              style: TextStyle(
                  color: p.textPrimary, fontWeight: FontWeight.bold)),
        ),
        SizedBox(
          height: 112,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemExtent: 96,
            itemCount: artists.length,
            itemBuilder: (_, i) {
              final a = artists[i];
              return TvFocusable(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => ArtistScreen(artist: a)),
                ),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 38,
                      backgroundColor: p.surfaceElevated,
                      foregroundImage: a.imageUrl.isEmpty
                          ? null
                          : ResizeImage(NetworkImage(hdImage(a.imageUrl)), width: 256),
                      child: Icon(Icons.person, color: p.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    Text(a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(color: p.textPrimary, fontSize: 12)),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class ArtistScreen extends StatefulWidget {
  final rust_yt.ArtistInfo artist;
  const ArtistScreen({super.key, required this.artist});

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  rust_yt.ArtistPage? _page;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final page = await rust_yt.getArtistPage(artistId: widget.artist.id);
      if (!mounted) return;
      final library = context.read<LibraryProvider>();
      warmTopOnlineSongs(_songs(page.tracks, library));
      setState(() => _page = page);
    } catch (e) {
      if (mounted) setState(() => _error = 'Gagal memuat artis: $e');
    }
  }

  Future<void> _toggleFollow(LibraryProvider library) async {
    final list = followedArtists(library);
    final had = list.any((a) => a.id == widget.artist.id);
    list.removeWhere((a) => a.id == widget.artist.id);
    if (!had) list.insert(0, widget.artist);
    await library.storage.saveSetting(_followKey, [
      for (final a in list) [a.id, a.name, a.imageUrl]
    ]);
    if (mounted) setState(() {});
  }

  List<Song> _songs(List<rust_yt.SongItem> items, LibraryProvider library) => [
        for (final item in items)
          Song.fromRust(item,
              localPath: library.storage.getLocalPath(item.id)),
      ];

  Future<void> _openAlbum(rust_yt.AlbumInfo album) async {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AlbumScreen(album: album)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final page = _page;
    final followed =
        followedArtists(library).any((a) => a.id == widget.artist.id);
    final songs = page == null ? <Song>[] : _songs(page.tracks, library);

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(text,
              style: TextStyle(
                  color: p.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
        );

    // Urutan: tombol, lagu, album, artis serupa. Dibangun sesuai kebutuhan.
    final rows = <Widget Function()>[
      if (page != null) ...[
        () => Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: CircleAvatar(
                  radius: 84,
                  backgroundColor: p.surfaceElevated,
                  foregroundImage: widget.artist.imageUrl.isEmpty
                      ? null
                      : ResizeImage(
                          NetworkImage(hdImage(widget.artist.imageUrl)),
                          width: 512),
                  child: Icon(Icons.person, size: 64, color: p.textSecondary),
                ),
              ),
            ),
        () => Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  autofocus: true,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Putar semua'),
                  onPressed: songs.isEmpty
                      ? null
                      : () => player.playSongs(songs, initialIndex: 0),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.shuffle_rounded),
                  label: const Text('Acak'),
                  onPressed: songs.isEmpty
                      ? null
                      : () => player.playSongs([...songs]..shuffle(),
                          initialIndex: 0),
                ),
                OutlinedButton.icon(
                  icon: Icon(followed ? Icons.check : Icons.add),
                  label: Text(followed ? 'Diikuti' : 'Ikuti'),
                  onPressed: () => _toggleFollow(library),
                ),
              ]),
            ),
        () => heading('Lagu (${songs.length})'),
        for (var i = 0; i < songs.length; i++)
          () => SongTile(
                song: songs[i],
                onTap: () => player.playSongs(songs, initialIndex: i),
              ),
        if (page.albums.isNotEmpty) () => heading('Album & single'),
        for (final album in page.albums)
          () => ListTile(
                leading: album.coverUrl.isEmpty
                    ? const Icon(Icons.album_rounded)
                    : Image.network(album.coverUrl,
                        width: 48, height: 48, cacheWidth: 96),
                title: Text(album.name,
                    style: TextStyle(color: p.textPrimary)),
                subtitle: Text(album.year == 0 ? '' : '${album.year}',
                    style: TextStyle(color: p.textSecondary)),
                onTap: () => _openAlbum(album),
              ),
        () => ArtistRow(title: 'Artis serupa', artists: page.similar),
      ],
    ];

    return Scaffold(
      backgroundColor: p.bg,
      bottomNavigationBar: const MiniPlayer(),
      appBar: AppBar(title: Text(widget.artist.name)),
      body: _error != null
          ? Center(
              child: TextButton(
                  onPressed: _load,
                  child: Text('$_error\nTekan untuk coba lagi',
                      textAlign: TextAlign.center)))
          : page == null
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) => rows[i](),
                ),
    );
  }
}

class AlbumScreen extends StatefulWidget {
  final rust_yt.AlbumInfo album;
  const AlbumScreen({super.key, required this.album});

  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends State<AlbumScreen> {
  late final _tracks = rust_yt.getAlbumTracks(albumId: widget.album.id)
    ..then((items) {
      if (!mounted) return;
      final lib = context.read<LibraryProvider>();
      warmTopOnlineSongs([
        for (final item in items)
          Song.fromRust(item, localPath: lib.storage.getLocalPath(item.id)),
      ]);
    }, onError: (_) {});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    return Scaffold(
      backgroundColor: p.bg,
      bottomNavigationBar: const MiniPlayer(),
      appBar: AppBar(title: Text(widget.album.name)),
      body: FutureBuilder(
        future: _tracks,
        builder: (_, snap) {
          if (snap.hasError) {
            return Center(child: Text('Gagal memuat album: ${snap.error}'));
          }
          final items = snap.data;
          if (items == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final songs = [
            for (final item in items)
              Song.fromRust(item,
                  localPath: library.storage.getLocalPath(item.id)),
          ];
          return ListView.builder(
            itemCount: songs.length,
            itemBuilder: (_, i) => SongTile(
              song: songs[i],
              onTap: () => player.playSongs(songs, initialIndex: i),
            ),
          );
        },
      ),
    );
  }
}
