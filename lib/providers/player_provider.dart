import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:ytm_rust_player/src/rust/api/lyrics.dart' as rust_lyrics;
import '../models/lyric_line.dart';
import '../models/song.dart';
import '../services/artwork_palette.dart';
import '../services/audio_handler.dart';

class PlayerProvider extends ChangeNotifier {
  final AppAudioHandler audioHandler;

  final ValueNotifier<Duration> positionListenable =
      ValueNotifier<Duration>(Duration.zero);
  Duration _bufferedPosition = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;
  ProcessingState _processingState = ProcessingState.idle;

  String? _lyricsSongId;
  bool _loadingLyrics = false;
  List<LyricLine> _syncedLyrics = [];
  String? _plainLyrics;
  String _lyricsSource = '';
  int _lastActiveLyricIndex = -1;

  Timer? _sleepTimer;
  DateTime? _sleepEndsAt;

  final List<StreamSubscription> _subs = [];

  PlayerProvider({required this.audioHandler}) {
    final player = audioHandler.player;

    final positions = player.createPositionStream(
      minPeriod: const Duration(milliseconds: 300),
      maxPeriod: const Duration(milliseconds: 500),
    );
    _subs.add(positions.listen((pos) {
      positionListenable.value = pos;
      if (_syncedLyrics.isNotEmpty) {
        final nextLyric = activeLyricIndex;
        if (nextLyric != _lastActiveLyricIndex) {
          _lastActiveLyricIndex = nextLyric;
          notifyListeners();
        }
      }
    }));

    _subs.add(player.bufferedPositionStream.listen((buf) {
      _bufferedPosition = buf;
    }));

    _subs.add(player.durationStream.listen((dur) {
      _duration = dur ?? Duration.zero;
      notifyListeners();
    }));

    _subs.add(player.playerStateStream.listen((state) {
      _isPlaying = state.playing;
      _processingState = state.processingState;
      notifyListeners();
    }));

    _subs.add(audioHandler.onQueueChanged.listen((_) {
      _lastActiveLyricIndex = -1;
      _maybeLoadLyricsForCurrent();
      unawaited(ArtworkPaletteService.syncForSong(currentSong));
      notifyListeners();
    }));
    unawaited(ArtworkPaletteService.syncForSong(currentSong));
  }

  Song? get currentSong => audioHandler.currentSong;
  List<Song> get queue => audioHandler.songQueue;
  int get currentIndex => audioHandler.currentIndex;
  Duration get position => positionListenable.value;
  Duration get bufferedPosition => _bufferedPosition;
  Duration get duration => _duration > Duration.zero
      ? _duration
      : Duration(seconds: currentSong?.durationSecs ?? 0);
  bool get isPlaying => _isPlaying;
  bool get isLoading =>
      audioHandler.isLoadingTrack ||
      _processingState == ProcessingState.loading ||
      _processingState == ProcessingState.buffering;
  bool get shuffleEnabled => audioHandler.shuffleEnabled;
  RepeatMode get repeatMode => audioHandler.repeatMode;
  String? get lastError => audioHandler.lastError;

  bool get loadingLyrics => _loadingLyrics;
  List<LyricLine> get syncedLyrics => _syncedLyrics;
  String? get plainLyrics => _plainLyrics;
  String get lyricsSource => _lyricsSource;

  String get fullLyricsText {
    if (_syncedLyrics.isNotEmpty) {
      return _syncedLyrics.map((l) => l.text).join('\n');
    }
    return _plainLyrics ?? '';
  }

  Duration? get sleepRemaining {
    if (_sleepEndsAt == null) return null;
    final diff = _sleepEndsAt!.difference(DateTime.now());
    return diff.isNegative ? null : diff;
  }

  int get activeLyricIndex {
    if (_syncedLyrics.isEmpty) return -1;
    int active = -1;
    for (int i = 0; i < _syncedLyrics.length; i++) {
      if (position >= _syncedLyrics[i].timestamp) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  Future<void> playSongs(List<Song> songs, {int initialIndex = 0}) async {
    await audioHandler.playSongs(songs, initialIndex: initialIndex);
  }

  Future<void> playSingle(Song song) => playSongs([song], initialIndex: 0);

  Future<void> retryCurrent() => audioHandler.retryCurrent();

  Future<void> addToQueue(Song song, {bool playNext = false}) async {
    await audioHandler.addToQueue(song, playNext: playNext);
  }

  Future<void> removeFromQueue(int index) => audioHandler.removeFromQueue(index);

  void moveInQueue(int from, int to) => audioHandler.moveInQueue(from, to);
  void playNextInQueue(int index) => audioHandler.playNextInQueue(index);

  Future<void> skipToIndex(int index) => audioHandler.skipToIndex(index);

  Future<void> togglePlayPause() async {
    if (_isPlaying) {
      await audioHandler.pause();
    } else {
      await audioHandler.play();
    }
  }

  Future<void> seek(Duration pos) => audioHandler.seek(pos);
  Future<void> skipToNext() => audioHandler.skipToNext();
  Future<void> skipToPrevious() => audioHandler.skipToPrevious();

  void toggleShuffle() {
    audioHandler.toggleShuffle();
    notifyListeners();
  }

  void cycleRepeatMode() {
    audioHandler.cycleRepeatMode();
    notifyListeners();
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;

    if (duration != null) {
      _sleepEndsAt = DateTime.now().add(duration);
      _sleepTimer = Timer(duration, () async {
        await audioHandler.pause();
        _sleepEndsAt = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  Future<void> refreshLyrics() async {
    _lyricsSongId = null;
    await _maybeLoadLyricsForCurrent(forceRefresh: true);
  }

  Future<void> searchLyricsManually(String query) async {
    final song = currentSong;
    if (song == null || query.trim().isEmpty) return;

    _loadingLyrics = true;
    notifyListeners();

    try {
      final res = await rust_lyrics.searchLyricsManual(
        query: query.trim(),
        durationSecs: song.durationSecs,
      );
      if (_lyricsSongId != song.id) return;

      _syncedLyrics = (res.syncedLyrics != null && res.syncedLyrics!.isNotEmpty)
          ? LyricLine.parseLrc(res.syncedLyrics!)
          : [];
      _plainLyrics = res.plainLyrics;
      _lyricsSource = res.source;

      if (res.syncedLyrics != null || res.plainLyrics != null) {
        await audioHandler.storage.cacheLyrics(
          songId: song.id,
          syncedLyrics: res.syncedLyrics,
          plainLyrics: res.plainLyrics,
          source: res.source,
        );
      }
    } catch (_) {
      _lyricsSource = 'Gagal mencari lirik';
    } finally {
      _loadingLyrics = false;
      notifyListeners();
    }
  }

  Future<void> _maybeLoadLyricsForCurrent({bool forceRefresh = false}) async {
    if (currentSong?.id.startsWith('quran_') ?? false) return;
    final song = currentSong;
    if (song == null) return;
    if (!forceRefresh && song.id == _lyricsSongId) return;

    _lyricsSongId = song.id;
    _syncedLyrics = [];
    _plainLyrics = null;
    _lyricsSource = '';

    if (!forceRefresh) {
      final cached = audioHandler.storage.getCachedLyrics(song.id);
      if (cached != null) {
        final syncedRaw = cached['synced']?.toString();
        final plainRaw = cached['plain']?.toString();
        if ((syncedRaw != null && syncedRaw.isNotEmpty) ||
            (plainRaw != null && plainRaw.isNotEmpty)) {
          if (syncedRaw != null && syncedRaw.isNotEmpty) {
            _syncedLyrics = LyricLine.parseLrc(syncedRaw);
          }
          _plainLyrics = plainRaw;
          _lyricsSource = '${cached['source'] ?? 'Cache'} (Offline)';
          _loadingLyrics = false;
          notifyListeners();
          return;
        }
      }
    }

    _loadingLyrics = true;
    notifyListeners();

    try {
      final res = await rust_lyrics.fetchLyrics(
        videoId: song.id,
        title: song.title,
        artist: song.artist,
        durationSecs: song.durationSecs,
      );
      if (_lyricsSongId != song.id) return;

      if (res.syncedLyrics != null && res.syncedLyrics!.isNotEmpty) {
        _syncedLyrics = LyricLine.parseLrc(res.syncedLyrics!);
      }
      _plainLyrics = res.plainLyrics;
      _lyricsSource = res.source;

      if (res.syncedLyrics != null || res.plainLyrics != null) {
        await audioHandler.storage.cacheLyrics(
          songId: song.id,
          syncedLyrics: res.syncedLyrics,
          plainLyrics: res.plainLyrics,
          source: res.source,
        );
      }
    } catch (_) {
      _lyricsSource = 'Gagal memuat';
    } finally {
      if (_lyricsSongId == song.id) {
        _loadingLyrics = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    positionListenable.dispose();
    super.dispose();
  }
}
