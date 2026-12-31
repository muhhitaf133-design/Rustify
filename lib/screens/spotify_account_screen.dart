import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../providers/library_provider.dart';
import '../providers/theme_provider.dart';
import '../services/spotify_auth.dart';
import 'playlist_detail_screen.dart';

const _importsKey = 'spotify_login_imports';

class SpotifyAccountScreen extends StatefulWidget {
  const SpotifyAccountScreen({super.key});

  @override
  State<SpotifyAccountScreen> createState() => _SpotifyAccountScreenState();
}

class _SpotifyAccountScreenState extends State<SpotifyAccountScreen> {
  late final LibraryProvider _library = context.read<LibraryProvider>();
  late final SpotifyAuth _auth = SpotifyAuth(_library.storage);
  late final _idCtrl = TextEditingController(text: _auth.clientId);
  List<SpotifyPlaylistInfo>? _playlists;
  String? _error, _busy;

  @override
  void initState() {
    super.initState();
    if (_auth.loggedIn) _load();
  }

  @override
  void dispose() {
    _idCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await _auth.playlists();
      if (mounted) setState(() => _playlists = list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _login() async {
    await _auth.saveClientId(_idCtrl.text);
    if (!mounted) return;
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(_auth.clientId)) {
      setState(() => _error = 'Client ID harus 32 karakter');
      return;
    }
    final callback = await Navigator.push<Uri>(
        context,
        MaterialPageRoute(
            builder: (_) => _LoginPage(url: _auth.authorizeUrl())));
    if (callback == null) return;
    try {
      await _auth.finishLogin(callback);
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Map<String, String> get _imports {
    final raw = _library.storage.settingsBox.get(_importsKey);
    return raw is Map
        ? raw.map((k, v) => MapEntry('$k', '$v'))
        : <String, String>{};
  }

  String? _localId(String spotifyId) {
    final id = _imports[spotifyId];
    return _library.playlists.any((p) => p.id == id) ? id : null;
  }

  void _openLocal(String id, String name) => Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => PlaylistDetailScreen(title: name, playlistId: id)));

  /// Ambil isi playlist, cocokkan ke YouTube Music, simpan di Koleksi.
  Future<void> _import(String spotifyId, String name) async {
    if (_busy != null) return;
    final url = spotifyId == 'liked'
        ? 'https://open.spotify.com/collection/tracks'
        : 'https://open.spotify.com/playlist/$spotifyId';
    setState(() {
      _busy = 'Mengambil $name...';
      _error = null;
    });
    try {
      final stream = _library.startSpotifyImport(url,
          optionalBearerToken: await _auth.accessToken());
      await for (final e in stream) {
        if (e.error != null) throw Exception(e.error);
        if (!mounted) return;
        if (!e.isDone) {
          setState(() => _busy = e.message);
          continue;
        }
        final old = _localId(spotifyId);
        final saved = await _library.saveImportedSpotifyPlaylist(
            name: e.playlistName,
            rustSongs: e.songs,
            coverUrl: e.coverUrl);
        await _library.storage.saveSetting(
            _importsKey, {..._imports, spotifyId: saved.id});
        if (old != null) await _library.deletePlaylist(old);
        if (mounted) _openLocal(saved.id, saved.name);
        break;
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Widget _tile(String id, String name, String subtitle, Widget leading,
      {bool autofocus = false}) {
    final local = _localId(id);
    return ListTile(
      autofocus: autofocus,
      leading: leading,
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(local == null ? subtitle : 'Sudah diimpor'),
      trailing: local == null
          ? const Icon(Icons.download_rounded)
          : IconButton(
              tooltip: 'Ambil ulang dari Spotify',
              icon: const Icon(Icons.sync_rounded),
              onPressed: () => _import(id, name),
            ),
      onTap: () =>
          local == null ? _import(id, name) : _openLocal(local, name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final list = _playlists;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('Akun Spotify'), actions: [
        if (_auth.loggedIn)
          TextButton(
            onPressed: () async {
              await _auth.logout();
              if (mounted) {
                setState(() {
                  _playlists = null;
                  _error = null;
                });
              }
            },
            child: const Text('Keluar'),
          ),
      ]),
      body: Column(
        children: [
          if (_busy != null) ...[
            const LinearProgressIndicator(),
            Padding(padding: const EdgeInsets.all(8), child: Text(_busy!)),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error!, style: const TextStyle(color: Colors.orange)),
            ),
          Expanded(
            child: !_auth.loggedIn
                ? ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      const Text('Sekali saja:\n'
                          '1. Buka developer.spotify.com/dashboard (perlu Premium), buat aplikasi.\n'
                          '2. Redirect URI: ${SpotifyAuth.redirectUri}\n'
                          '3. Pilih Web API, simpan, lalu salin Client ID.\n'
                          'Akun lain harus ditambahkan di User Management (maks. 5).'),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _idCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Client ID'),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        autofocus: true,
                        icon: const Icon(Icons.login_rounded),
                        label: const Text('Login dengan Spotify'),
                        onPressed: _login,
                      ),
                    ],
                  )
                : list == null
                    ? Center(
                        child: _error == null
                            ? const CircularProgressIndicator()
                            : FilledButton(
                                autofocus: true,
                                onPressed: _load,
                                child: const Text('Coba lagi')))
                    : ListView.builder(
                        itemCount: list.length + 1,
                        itemBuilder: (_, i) {
                          if (i == 0) {
                            return _tile('liked', 'Lagu yang Disukai',
                                'Koleksi pribadi', const Icon(Icons.favorite),
                                autofocus: true);
                          }
                          final s = list[i - 1];
                          return _tile(
                            s.id,
                            s.name,
                            s.total == null ? 'Playlist' : '${s.total} lagu',
                            s.image.isEmpty
                                ? const Icon(Icons.queue_music_rounded)
                                : CachedNetworkImage(
                                    imageUrl: s.image,
                                    width: 48,
                                    height: 48,
                                    memCacheWidth: 120,
                                    fit: BoxFit.cover),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _LoginPage extends StatefulWidget {
  final Uri url;
  const _LoginPage({required this.url});

  @override
  State<_LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<_LoginPage> {
  bool _done = false;
  bool _catch(String url) {
    if (!url.startsWith(SpotifyAuth.redirectUri)) return false;
    if (!_done && mounted) {
      _done = true;
      Navigator.pop(context, Uri.parse(url));
    }
    return true;
  }

  late final WebViewController _web = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: (request) => _catch(request.url)
          ? NavigationDecision.prevent
          : NavigationDecision.navigate,
      // Cadangan bila pengalihan server tidak lewat onNavigationRequest.
      onPageStarted: _catch,
    ))
    ..loadRequest(widget.url);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Login Spotify')),
        body: WebViewWidget(controller: _web),
      );
}
