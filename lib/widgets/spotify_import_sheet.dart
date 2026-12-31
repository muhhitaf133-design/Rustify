import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ytm_rust_player/src/rust/api/spotify.dart' as rust_sp;
import '../providers/library_provider.dart';
import '../providers/theme_provider.dart';
import '../screens/playlist_detail_screen.dart';
import '../services/spotify_keywords.dart';
import '../theme/app_theme.dart';

/// Kalau [input] sebuah kata kunci, buka playlist-nya (atau impor kalau belum
/// ada) lalu kembalikan true. "fatihkeren update" memaksa impor ulang.
bool openSpotifyKeyword(BuildContext context, String input) {
  final library = context.read<LibraryProvider>();
  final keywords = SpotifyKeywords(library.storage);
  var word = SpotifyKeywords.normalize(input);
  final refresh = word.endsWith('update') && word.length > 6;
  if (refresh) word = word.substring(0, word.length - 6);
  if (keywords.urlFor(word) == null) return false;

  final id = refresh ? null : keywords.playlistIdFor(word);
  if (id == null) {
    showSpotifyImportSheet(context, initialUrl: word, autoStart: true);
    return true;
  }
  final playlist = library.playlists.firstWhere((p) => p.id == id);
  final messenger = ScaffoldMessenger.of(context);
  library.syncSpotifyKeyword(word).then((added) {
    if (added > 0) {
      messenger.showSnackBar(
          SnackBar(content: Text('$added lagu baru dari Spotify')));
    }
  });
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) =>
          PlaylistDetailScreen(title: playlist.name, playlistId: id),
    ),
  );
  return true;
}

Future<void> showSpotifyImportSheet(
  BuildContext context, {
  String? initialUrl,
  bool autoStart = false,
}) {
  final p = context.read<ThemeProvider>().palette;
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: p.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) =>
        _SpotifyImportSheet(initialUrl: initialUrl, autoStart: autoStart),
  );
}

class _SpotifyImportSheet extends StatefulWidget {
  final String? initialUrl;
  final bool autoStart;
  const _SpotifyImportSheet({this.initialUrl, this.autoStart = false});

  @override
  State<_SpotifyImportSheet> createState() => _SpotifyImportSheetState();
}

class _SpotifyImportSheetState extends State<_SpotifyImportSheet> {
  late final TextEditingController _urlCtrl;
  final TextEditingController _tokenCtrl = TextEditingController();
  final TextEditingController _keywordCtrl = TextEditingController();

  bool _showAdvancedToken = false;
  bool _isImporting = false;
  StreamSubscription<rust_sp.SpotifyImportProgress>? _sub;
  rust_sp.SpotifyImportProgress? _latest;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.initialUrl ?? '');
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startImport();
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _keywordCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.trim().isNotEmpty) {
      _urlCtrl.text = data.text!.trim();
      setState(() => _errorText = null);
    }
  }

  void _startImport() {
    var url = _urlCtrl.text.trim();
    var keyword = SpotifyKeywords.normalize(_keywordCtrl.text);
    final keywords = SpotifyKeywords(context.read<LibraryProvider>().storage);
    final known = keywords.urlFor(url);
    if (known != null) {
      keyword = SpotifyKeywords.normalize(url);
      url = known;
    }
    if (url.isEmpty) {
      setState(() => _errorText = 'Tempel tautan playlist/album Spotify dulu.');
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isImporting = true;
      _errorText = null;
      _latest = null;
    });

    final library = context.read<LibraryProvider>();
    final stream = library.startSpotifyImport(
      url,
      optionalBearerToken: _tokenCtrl.text,
    );

    _sub?.cancel();
    _sub = stream.listen(
      (event) async {
        if (!mounted) return;
        setState(() => _latest = event);

        if (event.error != null) {
          setState(() {
            _isImporting = false;
            _errorText = event.error;
          });
          return;
        }

        if (event.isDone) {
          final oldId =
              keyword.isEmpty ? null : keywords.playlistIdFor(keyword);
          final savedPl = await library.saveImportedSpotifyPlaylist(
            name: event.playlistName,
            rustSongs: event.songs,
            coverUrl: event.coverUrl,
          );
          if (keyword.isNotEmpty) {
            await keywords.save(keyword, url, savedPl.id);
            await keywords.saveSyncMap(keyword, {
              for (var i = 0; i < event.songs.length; i++)
                event.songKeys[i]: event.songs[i].id,
            });
            if (oldId != null) await library.deletePlaylist(oldId);
          }
          if (!mounted) return;
          setState(() => _isImporting = false);

          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Berhasil impor "${savedPl.name}" (${savedPl.songIds.length} lagu dari Spotify)',
              ),
            ),
          );
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => PlaylistDetailScreen(
                title: savedPl.name,
                playlistId: savedPl.id,
              ),
            ),
          );
        }
      },
      onError: (err) {
        if (!mounted) return;
        setState(() {
          _isImporting = false;
          _errorText = err.toString();
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final progressVal = (_latest != null && _latest!.total > 0)
        ? (_latest!.processed / _latest!.total).clamp(0.0, 1.0)
        : null;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, bottomInset + 24),
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: p.textSecondary.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: RustifyPalette.spotifyGreen.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.library_music_rounded,
                  color: RustifyPalette.spotifyGreen,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Impor Playlist Spotify',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    Text(
                      'Tempel tautan, atau ketik kata kunci',
                      style: TextStyle(fontSize: 12, color: p.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _urlCtrl,
            enabled: !_isImporting,
            style: TextStyle(color: p.textPrimary),
            decoration: InputDecoration(
              hintText: 'Tautan Spotify atau kata kunci',
              hintStyle: TextStyle(color: p.textSecondary),
              filled: true,
              fillColor: p.surfaceElevated,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              suffixIcon: IconButton(
                icon: const Icon(Icons.content_paste_rounded),
                tooltip: 'Tempel dari clipboard',
                onPressed: _isImporting ? null : _pasteFromClipboard,
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _keywordCtrl,
            enabled: !_isImporting,
            style: TextStyle(color: p.textPrimary),
            decoration: InputDecoration(
              hintText: 'Simpan dengan kata kunci (opsional)',
              hintStyle: TextStyle(color: p.textSecondary),
              filled: true,
              fillColor: p.surfaceElevated,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: _isImporting
                ? null
                : () => setState(() => _showAdvancedToken = !_showAdvancedToken),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    _showAdvancedToken
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: p.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Opsi lanjutan: Token Spotify API (opsional untuk >100 lagu)',
                    style: TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                ],
              ),
            ),
          ),
          if (_showAdvancedToken) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _tokenCtrl,
              enabled: !_isImporting,
              style: TextStyle(color: p.textPrimary),
              decoration: InputDecoration(
                hintText: 'Bearer token Spotify (kosongkan untuk mode otomatis)',
                hintStyle: TextStyle(color: p.textSecondary),
                filled: true,
                fillColor: p.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
          if (_errorText != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _errorText!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12.5),
              ),
            ),
          ],
          if (_isImporting) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progressVal,
                minHeight: 7,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(
                    RustifyPalette.spotifyGreen),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _latest?.message ?? 'Menghubungi Spotify...',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: p.textSecondary),
            ),
            if (_latest != null && _latest!.total > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Cocok: ${_latest!.matchedCount} • Gagal: ${_latest!.failedCount} dari ${_latest!.total} lagu',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: p.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: RustifyPalette.spotifyGreen,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _isImporting ? null : _startImport,
                  icon: Icon(
                    _isImporting
                        ? Icons.hourglass_top_rounded
                        : Icons.download_rounded,
                  ),
                  label: Text(
                    _isImporting ? 'Sedang Mengimpor...' : 'Mulai Impor Playlist',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }
}
