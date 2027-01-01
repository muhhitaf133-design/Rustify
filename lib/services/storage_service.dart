import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import '../models/playlist.dart';
import '../models/song.dart';

class WrappedSummary {
  final int totalSeconds;
  final int totalPlays;
  final int uniqueSongs;
  final int uniqueArtists;
  final int activeDays;
  final int longestStreak;
  final int currentStreak;
  final int peakHour;
  final List<int> hourlySeconds;
  final List<MapEntry<Song, int>> topSongs;
  final List<MapEntry<String, int>> topArtists;
  final String personaTitle;
  final String personaSubtitle;
  final String auraLabel;

  const WrappedSummary({
    required this.totalSeconds,
    required this.totalPlays,
    required this.uniqueSongs,
    required this.uniqueArtists,
    required this.activeDays,
    required this.longestStreak,
    this.currentStreak = 0,
    required this.peakHour,
    required this.hourlySeconds,
    required this.topSongs,
    required this.topArtists,
    required this.personaTitle,
    required this.personaSubtitle,
    required this.auraLabel,
  });

  int get totalMinutes => (totalSeconds / 60).round();
  double get totalHours => totalSeconds / 3600.0;
}

class StorageService {
  static const _songsBoxName = 'songs_box';
  static const _favoritesBoxName = 'favorites_box';
  static const _playlistsBoxName = 'playlists_box';
  static const _downloadsBoxName = 'downloads_box';
  static const _historyBoxName = 'history_box';
  static const _settingsBoxName = 'settings_box';
  static const _statsBoxName = 'wrapped_stats_box';
  static const _lyricsBoxName = 'lyrics_cache_box';

  late Box _songsBox;
  late Box _favoritesBox;
  late Box _playlistsBox;
  late Box _downloadsBox;
  late Box _historyBox;
  late Box _settingsBox;
  late Box _statsBox;
  late Box _lyricsBox;

  late String _downloadDirPath;
  late File _primaryBackupFile;
  late File _secondaryBackupFile;
  Timer? _backupDebounce;
  String? _lastBackupIso;
  bool _recoveredFromBackup = false;

  String get downloadDirPath => _downloadDirPath;
  Box get settingsBox => _settingsBox;
  String? get lastBackupIso => _lastBackupIso;
  bool get recoveredFromBackup => _recoveredFromBackup;

  Future<Box> _openBoxSafely(String name) async {
    try {
      return await Hive.openBox(name);
    } catch (_) {
      try {
        await Hive.deleteBoxFromDisk(name);
      } catch (_) {}
      return await Hive.openBox(name);
    }
  }

  Future<void> init() async {
    await Hive.initFlutter();
    _songsBox = await _openBoxSafely(_songsBoxName);
    _favoritesBox = await _openBoxSafely(_favoritesBoxName);
    _playlistsBox = await _openBoxSafely(_playlistsBoxName);
    _downloadsBox = await _openBoxSafely(_downloadsBoxName);
    _historyBox = await _openBoxSafely(_historyBoxName);
    _settingsBox = await _openBoxSafely(_settingsBoxName);
    _statsBox = await _openBoxSafely(_statsBoxName);
    _lyricsBox = await _openBoxSafely(_lyricsBoxName);

    final docsDir = await getApplicationDocumentsDirectory();
    final supportDir = await getApplicationSupportDirectory();

    final dlDir = Directory('${docsDir.path}/offline_music');
    if (!await dlDir.exists()) {
      await dlDir.create(recursive: true);
    }
    _downloadDirPath = dlDir.path;

    final vaultDir = Directory('${supportDir.path}/rustify_vault');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }
    _primaryBackupFile = File('${vaultDir.path}/rustify_state_backup.json');
    _secondaryBackupFile = File('${vaultDir.path}/rustify_state_backup.bak');

    await _autoRecoverIfNeeded();
    await _cleanupBrokenDownloads();
    _lastBackupIso = _settingsBox.get('last_backup_iso')?.toString();
  }

  Future<void> _autoRecoverIfNeeded() async {
    final hiveLooksEmpty = _songsBox.isEmpty &&
        _playlistsBox.isEmpty &&
        getFavoriteIds().isEmpty &&
        _statsBox.isEmpty;
    if (!hiveLooksEmpty) return;

    for (final candidate in [_primaryBackupFile, _secondaryBackupFile]) {
      if (await candidate.exists()) {
        try {
          final raw = await candidate.readAsString();
          if (raw.trim().isNotEmpty) {
            await importFullBackupJson(raw, scheduleMirror: false);
            _recoveredFromBackup = true;
            return;
          }
        } catch (_) {}
      }
    }
  }

  void _scheduleAtomicBackup() {
    _backupDebounce?.cancel();
    _backupDebounce = Timer(const Duration(milliseconds: 900), () {
      writeAtomicLocalBackup();
    });
  }

  Future<void> writeAtomicLocalBackup() async {
    try {
      final nowIso = DateTime.now().toIso8601String();
      _lastBackupIso = nowIso;
      await _settingsBox.put('last_backup_iso', nowIso);

      final payload = exportFullBackupJson();
      final tmpFile = File('${_primaryBackupFile.path}.tmp');
      await tmpFile.writeAsString(payload, flush: true);

      if (await _primaryBackupFile.exists()) {
        try {
          await _primaryBackupFile.copy(_secondaryBackupFile.path);
        } catch (_) {}
      }
      await tmpFile.rename(_primaryBackupFile.path);
    } catch (_) {}
  }

  String exportFullBackupJson() {
    final songsMap = <String, dynamic>{};
    for (final key in _songsBox.keys) {
      final val = _songsBox.get(key);
      if (val is Map) {
        songsMap[key.toString()] = _sanitizeJsonMap(val);
      }
    }

    final playlistsMap = <String, dynamic>{};
    for (final key in _playlistsBox.keys) {
      final val = _playlistsBox.get(key);
      if (val is Map) {
        playlistsMap[key.toString()] = _sanitizeJsonMap(val);
      }
    }

    final settingsMap = <String, dynamic>{};
    for (final key in _settingsBox.keys) {
      settingsMap[key.toString()] = _sanitizeJsonValue(_settingsBox.get(key));
    }

    final statsMap = <String, dynamic>{};
    for (final key in _statsBox.keys) {
      statsMap[key.toString()] = _sanitizeJsonValue(_statsBox.get(key));
    }

    final lyricsMap = <String, dynamic>{};
    for (final key in _lyricsBox.keys) {
      final val = _lyricsBox.get(key);
      if (val is Map) {
        lyricsMap[key.toString()] = _sanitizeJsonMap(val);
      }
    }

    final root = <String, dynamic>{
      'schema': 'rustify_backup_v5',
      'exportedAt': DateTime.now().toIso8601String(),
      'songs': songsMap,
      'favorites': getFavoriteIds(),
      'playlists': playlistsMap,
      'recentSongs': _getRawStringList(_historyBox, 'recent_songs'),
      'searchQueries': _getRawStringList(_historyBox, 'search_queries'),
      'detectedHistory': getDetectedHistory(),
      'settings': settingsMap,
      'wrappedStats': statsMap,
      'lyricsCache': lyricsMap,
    };

    return const JsonEncoder.withIndent('  ').convert(root);
  }

  Future<Map<String, int>> importFullBackupJson(
    String rawJson, {
    bool scheduleMirror = true,
  }) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw const FormatException('Format JSON cadangan tidak valid.');
    }

    int songsRestored = 0;
    int playlistsRestored = 0;
    int favoritesRestored = 0;

    final songs = decoded['songs'];
    if (songs is Map) {
      for (final entry in songs.entries) {
        if (entry.value is Map) {
          await _songsBox.put(
              entry.key.toString(), Map<String, dynamic>.from(entry.value));
          songsRestored++;
        }
      }
    }

    final favs = decoded['favorites'];
    if (favs is List) {
      final existing = getFavoriteIds();
      final merged = <String>[...favs.map((e) => e.toString())];
      for (final id in existing) {
        if (!merged.contains(id)) merged.add(id);
      }
      await _favoritesBox.put('ids', merged);
      favoritesRestored = merged.length;
    }

    final playlists = decoded['playlists'];
    if (playlists is Map) {
      for (final entry in playlists.entries) {
        if (entry.value is Map) {
          await _playlistsBox.put(
              entry.key.toString(), Map<String, dynamic>.from(entry.value));
          playlistsRestored++;
        }
      }
    }

    final recent = decoded['recentSongs'];
    if (recent is List) {
      await _historyBox.put(
          'recent_songs', recent.map((e) => e.toString()).toList());
    }

    final searches = decoded['searchQueries'];
    if (searches is List) {
      await _historyBox.put(
          'search_queries', searches.map((e) => e.toString()).toList());
    }

    final detected = decoded['detectedHistory'];
    if (detected is List) {
      final list = detected
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      await _historyBox.put('detected_history', list);
    }

    final settings = decoded['settings'];
    if (settings is Map) {
      for (final entry in settings.entries) {
        await _settingsBox.put(entry.key.toString(), entry.value);
      }
    }

    final stats = decoded['wrappedStats'];
    if (stats is Map) {
      for (final entry in stats.entries) {
        await _statsBox.put(entry.key.toString(), entry.value);
      }
    }

    final lyrics = decoded['lyricsCache'];
    if (lyrics is Map) {
      for (final entry in lyrics.entries) {
        if (entry.value is Map) {
          await _lyricsBox.put(
              entry.key.toString(), Map<String, dynamic>.from(entry.value));
        }
      }
    }

    if (scheduleMirror) {
      await writeAtomicLocalBackup();
    }

    return {
      'songs': songsRestored,
      'playlists': playlistsRestored,
      'favorites': favoritesRestored,
    };
  }

  Map<String, dynamic> _sanitizeJsonMap(Map raw) {
    final out = <String, dynamic>{};
    for (final entry in raw.entries) {
      out[entry.key.toString()] = _sanitizeJsonValue(entry.value);
    }
    return out;
  }

  dynamic _sanitizeJsonValue(dynamic val) {
    if (val is Map) return _sanitizeJsonMap(val);
    if (val is List) return val.map(_sanitizeJsonValue).toList();
    if (val is num || val is bool || val is String || val == null) return val;
    return val.toString();
  }

  List<String> _getRawStringList(Box box, String key) {
    final raw = box.get(key);
    if (raw is List) return raw.map((e) => e.toString()).toList();
    return [];
  }

  Future<void> saveSetting(String key, dynamic value) async {
    await _settingsBox.put(key, value);
    _scheduleAtomicBackup();
  }

  Future<void> _cleanupBrokenDownloads() async {
    final keysToRemove = <dynamic>[];
    for (final key in _downloadsBox.keys) {
      final path = _downloadsBox.get(key)?.toString();
      if (path == null || !File(path).existsSync()) {
        keysToRemove.add(key);
      }
    }
    for (final key in keysToRemove) {
      await _downloadsBox.delete(key);
    }
  }

  Future<void> saveSong(Song song) async {
    final existingPath = getLocalPath(song.id);
    final merged = existingPath != null && song.localPath == null
        ? song.copyWith(localPath: existingPath)
        : song;
    await _songsBox.put(merged.id, merged.toMap());
    _scheduleAtomicBackup();
  }

  Song? getSong(String id) {
    final raw = _songsBox.get(id);
    if (raw is Map) {
      final song = Song.fromMap(raw);
      final localPath = getLocalPath(id) ??
          (song.localPath != null &&
                  (song.localPath!.startsWith('content://') ||
                      File(song.localPath!).existsSync())
              ? song.localPath
              : null);
      return song.copyWith(
        localPath: localPath,
        clearLocalPath: localPath == null,
      );
    }
    return null;
  }

  String? getLocalPath(String videoId) {
    final path = _downloadsBox.get(videoId)?.toString();
    if (path != null && File(path).existsSync()) {
      return path;
    }
    return null;
  }

  bool isDownloaded(String videoId) => getLocalPath(videoId) != null;

  Future<void> registerDownload(Song song, String filePath) async {
    await _downloadsBox.put(song.id, filePath);
    await saveSong(song.copyWith(localPath: filePath));
  }

  Future<void> removeDownload(String videoId) async {
    final path = _downloadsBox.get(videoId)?.toString();
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    }
    await _downloadsBox.delete(videoId);
    final existing = getSong(videoId);
    if (existing != null) {
      await _songsBox.put(
        videoId,
        existing.copyWith(clearLocalPath: true).toMap(),
      );
    }
    _scheduleAtomicBackup();
  }

  List<Song> getDownloadedSongs() {
    final result = <Song>[];
    for (final key in _downloadsBox.keys) {
      final id = key.toString();
      final path = getLocalPath(id);
      if (path != null) {
        final song = getSong(id);
        if (song != null) {
          result.add(song.copyWith(localPath: path));
        }
      }
    }
    return result.reversed.toList();
  }

  int getTotalDownloadedBytes() {
    int total = 0;
    for (final key in _downloadsBox.keys) {
      final path = getLocalPath(key.toString());
      if (path != null) {
        try {
          total += File(path).lengthSync();
        } catch (_) {}
      }
    }
    return total;
  }

  List<String> getFavoriteIds() {
    final raw = _favoritesBox.get('ids');
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return [];
  }

  bool isFavorite(String videoId) => getFavoriteIds().contains(videoId);

  Future<bool> toggleFavorite(Song song) async {
    await saveSong(song);
    final ids = getFavoriteIds();
    bool nowFav;
    if (ids.contains(song.id)) {
      ids.remove(song.id);
      nowFav = false;
    } else {
      ids.insert(0, song.id);
      nowFav = true;
    }
    await _favoritesBox.put('ids', ids);
    _scheduleAtomicBackup();
    return nowFav;
  }

  List<Song> getFavoriteSongs() {
    return getFavoriteIds().map(getSong).whereType<Song>().toList();
  }

  List<LocalPlaylist> getPlaylists() {
    final list = <LocalPlaylist>[];
    for (final val in _playlistsBox.values) {
      if (val is Map) {
        list.add(LocalPlaylist.fromMap(val));
      }
    }
    list.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    return list;
  }

  Future<LocalPlaylist> createPlaylist(
    String name, {
    List<Song>? initialSongs,
    String? coverUrl,
    String source = 'local',
  }) async {
    final id = 'pl_${DateTime.now().millisecondsSinceEpoch}';
    final songIds = <String>[];
    String? resolvedCover = coverUrl;

    if (initialSongs != null) {
      for (final s in initialSongs) {
        await saveSong(s);
        if (!songIds.contains(s.id)) songIds.add(s.id);
        resolvedCover ??= s.thumbnailUrl.isNotEmpty ? s.thumbnailUrl : null;
      }
    }
    final playlist = LocalPlaylist(
      id: id,
      name: name.trim(),
      songIds: songIds,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      coverUrl: resolvedCover,
      source: source,
    );
    await _playlistsBox.put(id, playlist.toMap());
    _scheduleAtomicBackup();
    return playlist;
  }

  Future<void> replacePlaylistSongs(
      String playlistId, List<String> songIds) async {
    final raw = _playlistsBox.get(playlistId);
    if (raw is! Map) return;
    final updated =
        LocalPlaylist.fromMap(raw).copyWith(songIds: songIds).toMap();
    await _playlistsBox.put(playlistId, updated);
    _scheduleAtomicBackup();
  }

  Future<void> deletePlaylist(String playlistId) async {
    await _playlistsBox.delete(playlistId);
    _scheduleAtomicBackup();
  }

  Future<void> addSongToPlaylist(String playlistId, Song song) async {
    await saveSong(song);
    final raw = _playlistsBox.get(playlistId);
    if (raw is Map) {
      final pl = LocalPlaylist.fromMap(raw);
      if (!pl.songIds.contains(song.id)) {
        final updated = pl.copyWith(
          songIds: [...pl.songIds, song.id],
          coverUrl: pl.coverUrl ?? song.thumbnailUrl,
        );
        await _playlistsBox.put(playlistId, updated.toMap());
        _scheduleAtomicBackup();
      }
    }
  }

  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    final raw = _playlistsBox.get(playlistId);
    if (raw is Map) {
      final pl = LocalPlaylist.fromMap(raw);
      final updated = pl.copyWith(
        songIds: pl.songIds.where((id) => id != songId).toList(),
      );
      await _playlistsBox.put(playlistId, updated.toMap());
      _scheduleAtomicBackup();
    }
  }

  List<Song> getPlaylistSongs(String playlistId) {
    final raw = _playlistsBox.get(playlistId);
    if (raw is Map) {
      final pl = LocalPlaylist.fromMap(raw);
      return pl.songIds.map(getSong).whereType<Song>().toList();
    }
    return [];
  }

  Future<void> addRecentlyPlayed(Song song) async {
    await saveSong(song);
    final raw = _historyBox.get('recent_songs');
    final ids =
        raw is List ? raw.map((e) => e.toString()).toList() : <String>[];
    ids.remove(song.id);
    ids.insert(0, song.id);
    if (ids.length > 30) {
      ids.removeRange(30, ids.length);
    }
    await _historyBox.put('recent_songs', ids);
    _scheduleAtomicBackup();
  }

  List<Song> getRecentlyPlayed() {
    final raw = _historyBox.get('recent_songs');
    if (raw is List) {
      return raw.map((e) => getSong(e.toString())).whereType<Song>().toList();
    }
    return [];
  }

  Future<void> addSearchHistory(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final raw = _historyBox.get('search_queries');
    final list =
        raw is List ? raw.map((e) => e.toString()).toList() : <String>[];
    list.removeWhere((item) => item.toLowerCase() == q.toLowerCase());
    list.insert(0, q);
    if (list.length > 15) {
      list.removeRange(15, list.length);
    }
    await _historyBox.put('search_queries', list);
    _scheduleAtomicBackup();
  }

  List<String> getSearchHistory() {
    final raw = _historyBox.get('search_queries');
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return [];
  }

  Future<void> clearSearchHistory() async {
    await _historyBox.delete('search_queries');
    _scheduleAtomicBackup();
  }

  Future<void> addDetectedHistory(Map<String, dynamic> entry) async {
    final list = getDetectedHistory();
    list.removeWhere((e) =>
        (e['title'] ?? '').toString().toLowerCase() ==
            (entry['title'] ?? '').toString().toLowerCase() &&
        (e['artist'] ?? '').toString().toLowerCase() ==
            (entry['artist'] ?? '').toString().toLowerCase());
    list.insert(0, entry);
    if (list.length > 25) {
      list.removeRange(25, list.length);
    }
    await _historyBox.put('detected_history', list);
    _scheduleAtomicBackup();
  }

  List<Map<String, dynamic>> getDetectedHistory() {
    final raw = _historyBox.get('detected_history');
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    }
    return [];
  }

  Map<String, dynamic>? getCachedLyrics(String songId) {
    final raw = _lyricsBox.get(songId);
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return null;
  }

  Future<void> cacheLyrics({
    required String songId,
    String? syncedLyrics,
    String? plainLyrics,
    required String source,
  }) async {
    await _lyricsBox.put(songId, {
      'synced': syncedLyrics,
      'plain': plainLyrics,
      'source': source,
      'savedAt': DateTime.now().millisecondsSinceEpoch,
    });
    _scheduleAtomicBackup();
  }

  int get cachedLyricsCount => _lyricsBox.length;

  Future<void> recordListeningTick(Song song, int deltaSeconds,
      {bool countPlay = false}) async {
    await saveSong(song);
    final now = DateTime.now();
    final dayKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final totalSecs =
        ((_statsBox.get('total_seconds', defaultValue: 0) as num?)?.toInt() ??
                0) +
            deltaSeconds;
    await _statsBox.put('total_seconds', totalSecs);

    final hourMap = _readIntMap('hour_seconds');
    final hKey = now.hour.toString();
    hourMap[hKey] = (hourMap[hKey] ?? 0) + deltaSeconds;
    await _statsBox.put('hour_seconds', hourMap);

    final daysRaw = _statsBox.get('active_days');
    final days =
        daysRaw is List ? daysRaw.map((e) => e.toString()).toSet() : <String>{};
    days.add(dayKey);
    await _statsBox.put('active_days', days.toList()..sort());

    final songSecs = _readIntMap('song_seconds');
    songSecs[song.id] = (songSecs[song.id] ?? 0) + deltaSeconds;
    await _statsBox.put('song_seconds', songSecs);

    final artistName = song.artist.split(',').first.trim();
    if (artistName.isNotEmpty) {
      final artistSecs = _readIntMap('artist_seconds');
      artistSecs[artistName] = (artistSecs[artistName] ?? 0) + deltaSeconds;
      await _statsBox.put('artist_seconds', artistSecs);
    }

    if (countPlay) {
      final totalPlays =
          ((_statsBox.get('total_plays', defaultValue: 0) as num?)?.toInt() ??
                  0) +
              1;
      await _statsBox.put('total_plays', totalPlays);

      final songPlays = _readIntMap('song_plays');
      songPlays[song.id] = (songPlays[song.id] ?? 0) + 1;
      await _statsBox.put('song_plays', songPlays);

      if (artistName.isNotEmpty) {
        final artistPlays = _readIntMap('artist_plays');
        artistPlays[artistName] = (artistPlays[artistName] ?? 0) + 1;
        await _statsBox.put('artist_plays', artistPlays);
      }
    }

    _scheduleAtomicBackup();
  }

  Map<String, int> _readIntMap(String key) {
    final raw = _statsBox.get(key);
    final out = <String, int>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        out[entry.key.toString()] = (entry.value as num?)?.toInt() ?? 0;
      }
    }
    return out;
  }

  WrappedSummary buildWrappedSummary() {
    final totalSeconds =
        (_statsBox.get('total_seconds', defaultValue: 0) as num?)?.toInt() ?? 0;
    final totalPlays =
        (_statsBox.get('total_plays', defaultValue: 0) as num?)?.toInt() ?? 0;

    final songPlays = _readIntMap('song_plays');
    final songSecs = _readIntMap('song_seconds');
    final artistPlays = _readIntMap('artist_plays');
    final artistSecs = _readIntMap('artist_seconds');
    final hourMap = _readIntMap('hour_seconds');

    final hourly = List<int>.generate(24, (h) => hourMap[h.toString()] ?? 0);
    int peakHour = 21;
    int maxHourVal = -1;
    for (int h = 0; h < 24; h++) {
      if (hourly[h] > maxHourVal) {
        maxHourVal = hourly[h];
        peakHour = h;
      }
    }

    final allSongIds = <String>{...songPlays.keys, ...songSecs.keys};
    final rankedSongs = <MapEntry<Song, int>>[];
    for (final id in allSongIds) {
      final song = getSong(id);
      if (song != null) {
        final score = (songPlays[id] ?? 0) > 0
            ? songPlays[id]!
            : ((songSecs[id] ?? 0) > 0 ? 1 : 0);
        if (score > 0) {
          rankedSongs.add(MapEntry(song, score));
        }
      }
    }
    rankedSongs.sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      if (cmp != 0) return cmp;
      return (songSecs[b.key.id] ?? 0).compareTo(songSecs[a.key.id] ?? 0);
    });

    final allArtists = <String>{...artistPlays.keys, ...artistSecs.keys};
    final rankedArtists = <MapEntry<String, int>>[];
    for (final name in allArtists) {
      final score = (artistPlays[name] ?? 0) > 0
          ? artistPlays[name]!
          : ((artistSecs[name] ?? 0) > 0 ? 1 : 0);
      if (score > 0) {
        rankedArtists.add(MapEntry(name, score));
      }
    }
    rankedArtists.sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      if (cmp != 0) return cmp;
      return (artistSecs[b.key] ?? 0).compareTo(artistSecs[a.key] ?? 0);
    });

    final daysRaw = _statsBox.get('active_days');
    final dayStrings =
        daysRaw is List ? daysRaw.map((e) => e.toString()).toList() : <String>[];
    dayStrings.sort();
    int longestStreak = dayStrings.isEmpty ? 0 : 1;
    int currentStreak = dayStrings.isEmpty ? 0 : 1;
    DateTime? prevDate;
    for (final ds in dayStrings) {
      final dt = DateTime.tryParse(ds);
      if (dt != null) {
        if (prevDate != null) {
          final diff = dt.difference(prevDate).inDays;
          if (diff == 1) {
            currentStreak++;
            if (currentStreak > longestStreak) longestStreak = currentStreak;
          } else if (diff > 1) {
            currentStreak = 1;
          }
        }
        prevDate = dt;
      }
    }

    String personaTitle;
    String personaSubtitle;
    String auraLabel;
    if (peakHour >= 22 || peakHour < 5) {
      personaTitle = 'Astral Night Owl';
      personaSubtitle =
          'Musikmu paling hidup saat kota mulai sunyi — teman setia begadang & refleksi malam.';
      auraLabel = 'Cosmic Violet • Midnight Chill';
    } else if (peakHour >= 5 && peakHour < 11) {
      personaTitle = 'Morning Pulse Seeker';
      personaSubtitle =
          'Kamu memulai hari dengan ritme yang pas untuk membangun mood sejak pagi.';
      auraLabel = 'Aurora Cyan • Fresh Energy';
    } else if (peakHour >= 11 && peakHour < 17) {
      personaTitle = 'Flow State Voyager';
      personaSubtitle =
          'Musik menjadi bahan bakar fokusmu sepanjang aktivitas siang hari.';
      auraLabel = 'Solar Indigo • Deep Focus';
    } else {
      personaTitle = 'Golden Hour Dreamer';
      personaSubtitle =
          'Sore menuju malam adalah momen emasmu menikmati melodi dan lirik favorit.';
      auraLabel = 'Sunset Magenta • Warm Nostalgia';
    }

    final nowDate = DateTime.now();
    final today = DateTime(nowDate.year, nowDate.month, nowDate.day);
    final int liveCurrentStreak;
    if (prevDate == null) {
      liveCurrentStreak = 0;
    } else {
      final lastDay = DateTime(prevDate.year, prevDate.month, prevDate.day);
      final staleDays = today.difference(lastDay).inDays;
      liveCurrentStreak = staleDays <= 1 ? currentStreak : 0;
    }

    return WrappedSummary(
      totalSeconds: totalSeconds,
      totalPlays: totalPlays,
      uniqueSongs: allSongIds.length,
      uniqueArtists: allArtists.length,
      activeDays: dayStrings.length,
      longestStreak: longestStreak,
      currentStreak: liveCurrentStreak,
      peakHour: peakHour,
      hourlySeconds: hourly,
      topSongs: rankedSongs.take(5).toList(),
      topArtists: rankedArtists.take(5).toList(),
      personaTitle: personaTitle,
      personaSubtitle: personaSubtitle,
      auraLabel: auraLabel,
    );
  }
}
