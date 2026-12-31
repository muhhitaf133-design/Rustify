import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:ytm_rust_player/src/rust/api/downloader.dart' as rust_dl;
import 'package:ytm_rust_player/src/rust/api/spotify.dart' as rust_sp;
import 'package:ytm_rust_player/src/rust/api/youtube.dart' as rust_yt;
import '../models/playlist.dart';
import '../models/song.dart';
import '../services/native_bridge.dart';
import '../services/spotify_keywords.dart';
import '../services/spotify_sync.dart';
import '../services/alternatives.dart';
import '../services/storage_service.dart';

class _QueuedDownloadTask {
  final Song song;
  final void Function(String message)? onDone;
  final void Function(String error)? onError;

  _QueuedDownloadTask({
    required this.song,
    this.onDone,
    this.onError,
  });
}

class LibraryProvider extends ChangeNotifier {
  final StorageService storage;

  static const int _maxConcurrentDownloads = 2;

  final Map<String, double> _activeDownloads = {};
  final Map<String, Song> _activeDownloadSongs = {};
  final Set<String> _running = {};
  final Map<String, (Song, String)> _failed = {};
  DateTime _lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
  final Queue<_QueuedDownloadTask> _pendingQueue = Queue<_QueuedDownloadTask>();
  DateTime _lastNotifUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  List<Song> _localDeviceSongs = [];
  bool _scanningLocal = false;
  String? _localScanError;

  LibraryProvider({required this.storage});

  List<Song> get favorites => storage.getFavoriteSongs();
  List<Song> get downloads => storage.getDownloadedSongs();
  List<Song> get localDeviceSongs => List.unmodifiable(_localDeviceSongs);
  bool get scanningLocal => _scanningLocal;
  String? get localScanError => _localScanError;

  List<Song> get allOfflineSongs {
    final merged = <Song>[...downloads];
    final existingIds = merged.map((s) => s.id).toSet();
    for (final s in _localDeviceSongs) {
      if (!existingIds.contains(s.id)) {
        merged.add(s);
      }
    }
    return merged;
  }

  List<LocalPlaylist> get playlists => storage.getPlaylists();
  List<Song> get recentlyPlayed => storage.getRecentlyPlayed();
  List<String> get searchHistory => storage.getSearchHistory();
  List<Map<String, dynamic>> get detectedHistory => storage.getDetectedHistory();
  Map<String, double> get activeDownloads => Map.unmodifiable(_activeDownloads);
  Map<String, Song> get activeDownloadSongs =>
      Map.unmodifiable(_activeDownloadSongs);
  int get queuedDownloadCount => _pendingQueue.length;
  WrappedSummary get wrappedSummary => storage.buildWrappedSummary();

  /// Unduhan yang gagal beserta alasannya, untuk ditampilkan & diulang.
  List<(Song, String)> get failedDownloads => _failed.values.toList();

  bool isFavorite(String videoId) => storage.isFavorite(videoId);
  bool isDownloaded(String videoId) => storage.isDownloaded(videoId);
  bool isDownloading(String videoId) => _activeDownloads.containsKey(videoId);
  double? downloadProgress(String videoId) => _activeDownloads[videoId];

  String get formattedStorageUsed {
    final bytes = storage.getTotalDownloadedBytes();
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  void _syncBackgroundDownloadService({bool force = false}) {
    if (_activeDownloads.isEmpty && _pendingQueue.isEmpty) {
      NativeBridge.stopDownloadNotification();
      return;
    }

    final now = DateTime.now();
    if (!force && now.difference(_lastNotifUpdate).inMilliseconds < 450) {
      return;
    }
    _lastNotifUpdate = now;

    final running = _running.toList();
    double progressSum = 0.0;
    for (final id in running) {
      progressSum += _activeDownloads[id] ?? 0.0;
    }
    final avgProgress = running.isNotEmpty ? (progressSum / running.length) : 0.02;
    final pct = (avgProgress * 100).round().clamp(1, 99);
    final leadId = running.isNotEmpty ? running.first : _activeDownloads.keys.first;
    final title = _activeDownloadSongs[leadId]?.title ?? 'Lagu offline';

    NativeBridge.updateDownloadNotification(
      title: title,
      progress: pct,
      count: _activeDownloads.length,
    );
  }

  Future<void> scanLocalDeviceAudio({bool requestPermission = true}) async {
    if (!Platform.isAndroid || _scanningLocal) return;
    _scanningLocal = true;
    _localScanError = null;
    notifyListeners();

    try {
      if (requestPermission) {
        var audioStatus = await Permission.audio.status;
        var storageStatus = await Permission.storage.status;
        if (!audioStatus.isGranted && !storageStatus.isGranted) {
          audioStatus = await Permission.audio.request();
          if (!audioStatus.isGranted) {
            storageStatus = await Permission.storage.request();
          }
        }
        if (!audioStatus.isGranted && !storageStatus.isGranted) {
          _localScanError =
              'Izin akses audio perangkat belum diaktifkan. Ketuk Scan Ulang untuk mengizinkan.';
          _scanningLocal = false;
          notifyListeners();
          return;
        }
      }

      final scanned = await NativeBridge.scanLocalAudioFiles();
      _localDeviceSongs = scanned;
    } catch (e) {
      _localScanError = e.toString();
    } finally {
      _scanningLocal = false;
      notifyListeners();
    }
  }

  Future<void> saveDetectedTrack({
    required String title,
    required String artist,
    String? coverUrl,
    required String source,
    Song? matchedSong,
  }) async {
    if (matchedSong != null) {
      await storage.saveSong(matchedSong);
    }
    await storage.addDetectedHistory({
      'title': title,
      'artist': artist,
      'coverUrl': coverUrl ?? matchedSong?.thumbnailUrl ?? '',
      'source': source,
      'songId': matchedSong?.id,
      'detectedAt': DateTime.now().millisecondsSinceEpoch,
    });
    notifyListeners();
  }

  Future<String> exportBackupToDownloads() async {
    await storage.writeAtomicLocalBackup();
    final json = storage.exportFullBackupJson();
    final savedPath = await NativeBridge.exportBackupToDownloads(
      filename: 'Rustify_Backup_Data.json',
      content: json,
    );
    notifyListeners();
    return savedPath;
  }

  Future<Map<String, int>> restoreBackupFromDownloads() async {
    final raw = await NativeBridge.importBackupFromDownloads(
      filename: 'Rustify_Backup_Data.json',
    );
    final counts = await storage.importFullBackupJson(raw);
    notifyListeners();
    return counts;
  }

  Future<Map<String, int>> restoreBackupFromRawJson(String rawJson) async {
    final counts = await storage.importFullBackupJson(rawJson);
    notifyListeners();
    return counts;
  }

  Future<bool> toggleFavorite(Song song) async {
    final result = await storage.toggleFavorite(song);
    notifyListeners();
    return result;
  }

  Future<void> createPlaylist(String name) async {
    if (name.trim().isEmpty) return;
    await storage.createPlaylist(name, source: 'local');
    notifyListeners();
  }

  Future<LocalPlaylist> saveImportedSpotifyPlaylist({
    required String name,
    required List<rust_yt.SongItem> rustSongs,
    String? coverUrl,
  }) async {
    final songs = rustSongs
        .map((t) => Song.fromRust(t, localPath: storage.getLocalPath(t.id)))
        .toList();
    final pl = await storage.createPlaylist(
      name.isEmpty ? 'Spotify Import' : name,
      initialSongs: songs,
      coverUrl: coverUrl,
      source: 'spotify',
    );
    notifyListeners();
    return pl;
  }

  Stream<rust_sp.SpotifyImportProgress> startSpotifyImport(
    String url, {
    String? optionalBearerToken,
  }) {
    return rust_sp.importSpotifyUrl(
      url: url,
      skipKeys: const [],
      optionalBearerToken:
          (optionalBearerToken != null && optionalBearerToken.trim().isNotEmpty)
              ? optionalBearerToken.trim()
              : null,
    );
  }

  Future<int> syncSpotifyKeyword(String keyword) async {
    final added = await SpotifySync.run(storage, keyword);
    notifyListeners();
    return added;
  }

  /// Dijalankan sekali setelah aplikasi terbuka.
  Future<void> syncAllSpotifyKeywords() async {
    for (final k in SpotifyKeywords(storage).savedKeywords.toList()) {
      await syncSpotifyKeyword(k);
    }
  }

  Future<LocalPlaylist> importYoutubePlaylist(String input) async {
    final res = await rust_yt.getPlaylistTracks(playlistInput: input);
    final songs = res.tracks
        .map((t) => Song.fromRust(t, localPath: storage.getLocalPath(t.id)))
        .toList();
    final pl = await storage.createPlaylist(
      res.name.isEmpty ? 'Playlist YouTube' : res.name,
      initialSongs: songs,
      source: 'youtube',
    );
    notifyListeners();
    return pl;
  }

  Future<void> deletePlaylist(String playlistId) async {
    await storage.deletePlaylist(playlistId);
    notifyListeners();
  }

  Future<void> addSongToPlaylist(String playlistId, Song song) async {
    await storage.addSongToPlaylist(playlistId, song);
    notifyListeners();
  }

  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    await storage.removeSongFromPlaylist(playlistId, songId);
    notifyListeners();
  }

  List<Song> getPlaylistSongs(String playlistId) =>
      storage.getPlaylistSongs(playlistId);

  Future<void> recordSearch(String query) async {
    await storage.addSearchHistory(query);
    notifyListeners();
  }

  Future<void> clearSearchHistory() async {
    await storage.clearSearchHistory();
    notifyListeners();
  }

  void refresh() => notifyListeners();

  void startDownload(
    Song song, {
    void Function(String message)? onDone,
    void Function(String error)? onError,
  }) {
    if (song.id.startsWith('local_') ||
        song.id.startsWith('quran_') ||
        isDownloaded(song.id) ||
        isDownloading(song.id)) {
      return;
    }

    _failed.remove(song.id);
    _activeDownloads[song.id] = 0.01;
    _activeDownloadSongs[song.id] = song;
    _pendingQueue.add(_QueuedDownloadTask(
      song: song,
      onDone: onDone,
      onError: onError,
    ));
    _pumpDownloadQueue();
    _syncBackgroundDownloadService(force: true);
    notifyListeners();
  }

  void _pumpDownloadQueue() {
    while (_running.length < _maxConcurrentDownloads &&
        _pendingQueue.isNotEmpty) {
      final task = _pendingQueue.removeFirst();
      _running.add(task.song.id);
      _runDownloadTask(task);
    }
  }

  void _finishDownloadTask(String songId) {
    _activeDownloads.remove(songId);
    _activeDownloadSongs.remove(songId);
    _running.remove(songId);
    _pumpDownloadQueue();
    _syncBackgroundDownloadService(force: true);
    notifyListeners();
  }

  Future<void> _runDownloadTask(_QueuedDownloadTask task) async {
    final song = task.song;
    try {
      String path;
      try {
        path = await _fetchFile(song.id, song.id);
      } catch (firstError) {
        // Video ini ditolak YouTube: coba unggahan lain dari lagu yang sama.
        String? alternative;
        for (final id in await findAlternativeIds(song)) {
          try {
            alternative = await _fetchFile(id, song.id);
            break;
          } catch (_) {}
        }
        if (alternative == null) throw firstError;
        path = alternative;
      }
      await storage.registerDownload(song, path);
      _finishDownloadTask(song.id);
      task.onDone?.call('Selesai mengunduh "${song.title}"');
    } catch (e) {
      final reason = e.toString();
      _failed[song.id] = (song, reason);
      _finishDownloadTask(song.id);
      task.onError?.call(reason);
    }
  }

  Future<String> _fetchFile(String videoId, String songId) async {
    final stream = rust_dl.downloadAudio(
      videoId: videoId,
      saveDir: storage.downloadDirPath,
    );
    await for (final event in stream) {
      if (event.error != null) throw Exception(event.error);
      if (event.isDone && event.filePath != null) return event.filePath!;

      _activeDownloads[songId] = event.progress;
      _syncBackgroundDownloadService();
      final now = DateTime.now();
      if (now.difference(_lastProgressNotify).inMilliseconds >= 400) {
        _lastProgressNotify = now;
        notifyListeners();
      }
    }
    throw Exception('Unduhan berhenti tanpa hasil');
  }

  Future<void> deleteDownload(String videoId) async {
    await storage.removeDownload(videoId);
    notifyListeners();
  }

  @override
  void dispose() {
    _pendingQueue.clear();
    NativeBridge.stopDownloadNotification();
    super.dispose();
  }
}
