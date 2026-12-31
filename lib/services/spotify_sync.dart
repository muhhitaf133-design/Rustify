import 'package:ytm_rust_player/src/rust/api/spotify.dart' as rust_sp;
import '../models/song.dart';
import 'playlist_merge.dart';
import 'spotify_keywords.dart';
import 'storage_service.dart';

/// Ambil ulang daftar Spotify dan hanya cocokkan lagu yang belum dikenal.
class SpotifySync {
  static final Set<String> _busy = {};

  /// Mengembalikan jumlah lagu baru.
  static Future<int> run(StorageService storage, String keyword) async {
    final k = SpotifyKeywords.normalize(keyword);
    final keywords = SpotifyKeywords(storage);
    final url = keywords.urlFor(k);
    final playlistId = keywords.playlistIdFor(k);
    if (url == null || playlistId == null || !_busy.add(k)) return 0;
    try {
      final oldMap = keywords.syncMap(k);
      rust_sp.SpotifyImportProgress? done;
      await for (final e in rust_sp.importSpotifyUrl(
        url: url,
        optionalBearerToken: null,
        skipKeys: oldMap.keys.toList(),
      )) {
        if (e.error != null) return 0; // daftar lama dibiarkan utuh
        if (e.isDone) done = e;
      }
      if (done == null || done.allKeys.isEmpty) return 0;

      final newMap = <String, String>{};
      for (var i = 0; i < done.songs.length; i++) {
        final song = Song.fromRust(done.songs[i],
            localPath: storage.getLocalPath(done.songs[i].id));
        await storage.saveSong(song);
        newMap[done.songKeys[i]] = song.id;
      }
      final playlist =
          storage.getPlaylists().where((p) => p.id == playlistId).firstOrNull;
      if (playlist == null) return 0;
      final merged = mergeSynced(
        allKeys: done.allKeys,
        oldMap: oldMap,
        newMap: newMap,
        oldIds: playlist.songIds,
      );
      await storage.replacePlaylistSongs(playlistId, merged.ids);
      await keywords.saveSyncMap(k, merged.map);
      return merged.ids.where((id) => !playlist.songIds.contains(id)).length;
    } catch (_) {
      return 0;
    } finally {
      _busy.remove(k);
    }
  }
}
