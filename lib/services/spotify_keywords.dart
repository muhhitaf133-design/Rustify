import 'storage_service.dart';

/// Kata kunci pendek -> tautan Spotify, supaya tidak perlu mengetik URL
/// (penting di TV yang hanya pakai remote).
class SpotifyKeywords {
  static const Map<String, String> _bawaan = {
    'fatihkeren': 'https://open.spotify.com/playlist/1SYZ6nkqGgjngfOmZa8SQx',
  };

  static const _urlKey = 'spotify_keywords';
  static const _playlistKey = 'spotify_keyword_playlists';

  final StorageService storage;
  SpotifyKeywords(this.storage);

  static String normalize(String input) =>
      input.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');

  Map _read(String key) {
    final raw = storage.settingsBox.get(key);
    return raw is Map ? raw : const {};
  }

  String? urlFor(String keyword) {
    final k = normalize(keyword);
    return _read(_urlKey)[k]?.toString() ?? _bawaan[k];
  }

  /// Playlist hasil impor terakhir untuk kata kunci ini, kalau masih ada.
  String? playlistIdFor(String keyword) {
    final id = _read(_playlistKey)[normalize(keyword)]?.toString();
    if (id == null) return null;
    return storage.getPlaylists().any((p) => p.id == id) ? id : null;
  }

  static const _syncKey = 'spotify_sync_maps';

  Iterable<String> get savedKeywords =>
      _read(_playlistKey).keys.map((k) => k.toString());

  Map<String, String> syncMap(String keyword) {
    final raw = _read(_syncKey)[normalize(keyword)];
    if (raw is! Map) return {};
    return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
  }

  Future<void> saveSyncMap(String keyword, Map<String, String> map) =>
      storage.saveSetting(
          _syncKey, {..._read(_syncKey), normalize(keyword): map});

  Future<void> save(String keyword, String url, String playlistId) async {
    final k = normalize(keyword);
    if (k.isEmpty) return;
    await storage.saveSetting(_urlKey, {..._read(_urlKey), k: url});
    await storage.saveSetting(
        _playlistKey, {..._read(_playlistKey), k: playlistId});
  }
}
