import 'package:flutter/foundation.dart';
import 'package:ytm_rust_player/src/rust/api/youtube.dart' as rust_yt;
import '../models/song.dart';
import '../services/audio_handler.dart';
import '../services/remote_server.dart';
import '../services/spotify_keywords.dart';
import '../services/storage_service.dart';

/// Menghubungkan server remote dengan pemutar.
class RemoteController extends ChangeNotifier {
  RemoteController({required this.handler, required this.storage}) {
    _server = RemoteServer(
      state: () => {
        'title': handler.currentSong?.title,
        'artist': handler.currentSong?.artist,
      },
      search: _search,
      play: (i) async {
        if (i >= 0 && i < _results.length) {
          // Tidak ditunggu: play() baru selesai saat lagu berhenti.
          handler.playSongs(List.of(_results), initialIndex: i);
        }
      },
      command: _command,
    );
  }

  final AppAudioHandler handler;
  final StorageService storage;
  late final RemoteServer _server;
  List<Song> _results = [];
  String? address;
  String? error;

  bool get enabled => _server.isRunning;
  String get pin => _server.pin;

  Future<void> setEnabled(bool on) async {
    error = null;
    try {
      if (on) {
        await _server.start();
        final ip = await RemoteServer.localAddress();
        address = ip == null ? null : 'http://$ip:${_server.port}';
      } else {
        await _server.stop();
        address = null;
      }
      await storage.saveSetting('remote_enabled', on);
    } catch (e) {
      error = 'Remote gagal dinyalakan: $e';
    }
    notifyListeners();
  }

  Future<List<Map<String, Object?>>> _search(String query) async {
    final keywords = SpotifyKeywords(storage);
    final playlistId = keywords.playlistIdFor(query);
    if (playlistId != null) {
      _results = storage.getPlaylistSongs(playlistId);
    } else if (query.trim().isEmpty) {
      _results = [];
    } else {
      final items = await rust_yt.searchMusic(query: query.trim());
      _results = items
          .map((i) =>
              Song.fromRust(i, localPath: storage.getLocalPath(i.id)))
          .toList();
    }
    return _results
        .take(100)
        .map((s) => <String, Object?>{'title': s.title, 'artist': s.artist})
        .toList();
  }

  Future<void> _command(String name) async {
    switch (name) {
      case 'toggle':
        handler.player.playing ? handler.pause() : handler.play();
      case 'next':
        handler.skipToNext();
      case 'prev':
        handler.skipToPrevious();
      case 'volup':
        await handler.changeVolume(0.1);
      case 'voldown':
        await handler.changeVolume(-0.1);
    }
  }
}
