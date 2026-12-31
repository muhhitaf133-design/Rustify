import 'package:flutter/foundation.dart' show ValueNotifier;
import 'volume.dart';
import 'quran.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:ytm_rust_player/src/rust/api/youtube.dart' as rust_yt;
import '../models/song.dart';
import 'alternatives.dart';
import 'storage_service.dart';

enum RepeatMode { off, all, one }

class AppAudioHandler extends BaseAudioHandler with SeekHandler {
  final StorageService storage;
  final AndroidEqualizer equalizer = AndroidEqualizer();
  final AndroidLoudnessEnhancer loudnessEnhancer = AndroidLoudnessEnhancer();
  late final AudioPlayer _player;

  final List<Song> _songQueue = [];
  int _currentIndex = -1;
  bool _shuffleEnabled = false;
  RepeatMode _repeatMode = RepeatMode.off;
  bool _isLoadingTrack = false;
  bool _hasRealSourceLoaded = false;
  bool _isWarmingEngine = false;
  String? _lastError;
  int _loadRequestId = 0;

  // Mid-song recovery & stuck-buffering watchdog state
  Duration _lastKnownPosition = Duration.zero;
  int _midSongRecoveryAttempts = 0;
  bool _isRecovering = false;
  DateTime? _bufferingSince;
  int _steadyPlaybackSecs = 0;
  Timer? _bufferingWatchdog;

  int _failStreak = 0; // percobaan gagal untuk lagu saat ini
  int _skipStreak = 0; // lagu yang dilewati berturut-turut
  int _pauseSeq = 0; // bertambah tiap jeda diminta

  // Google Cast: sumber yang sedang dimuat dan pengait kontrol.
  final sourceVersion = ValueNotifier<int>(0);
  Uri? castSource;
  Map<String, String> castHeaders = const {};
  void Function(Duration)? onUserSeek;
  void Function(double)? onUserVolume;
  double _castGain = 1.0;

  void setCastMute(bool mute) {
    _castGain = mute ? 0.0 : 1.0;
    applyVolume();
  }

  void _announceSource(Uri? uri, [Map<String, String>? headers]) {
    castSource = uri;
    castHeaders = headers ?? const {};
    sourceVersion.value++;
  }
  Duration _restoredPosition = Duration.zero;
  String _savedQueueIds = '';

  // Volume akhir = volume pengguna x peredam x volume rata x transisi.
  double _userVolume = 1.0, _duck = 1.0, _norm = 1.0, _appliedVolume = 1.0;

  bool _flag(String key) =>
      storage.settingsBox.get(key, defaultValue: true) == true;

  void applyVolume() {
    final fade = _flag('fade') && !(currentSong != null && isQuran(currentSong!))
        ? fadeGain(_player.position, _player.duration)
        : 1.0;
    final v = (_userVolume * _duck * _norm * fade * _castGain).clamp(0.0, 1.0);
    if ((v - _appliedVolume).abs() < 0.02 && !(v == 1.0 && _appliedVolume != 1.0)) {
      return;
    }
    _appliedVolume = v;
    _player.setVolume(v);
  }

  /// Ambil kekerasan lagu di latar belakang; hasilnya diingat.
  Future<void> _loadGain(Song song) async {
    _norm = 1.0;
    if (!_flag('normalize') || song.id.startsWith('local_') || isQuran(song)) {
      applyVolume();
      return;
    }
    var db = (storage.settingsBox.get('loud_${song.id}') as num?)?.toDouble();
    if (db == null) {
      applyVolume();
      try {
        db = await rust_yt
            .getLoudness(videoId: _altIds[song.id] ?? song.id)
            .timeout(const Duration(seconds: 20));
        await storage.saveSetting('loud_${song.id}', db);
      } catch (_) {
        return;
      }
    }
    if (currentSong?.id != song.id) return;
    _norm = loudnessGain(db);
    applyVolume();
  }

  // Lagu berikutnya yang disiapkan lebih awal
  final Map<String, String> _altIds = {}; // lagu -> unggahan pengganti
  final Map<String, List<String>> _altQueue = {}; // kandidat belum dicoba
  String? _preloadId;
  Future<rust_yt.AudioStreamInfo>? _preload;
  DateTime _preloadAt = DateTime.fromMillisecondsSinceEpoch(0);
  int? _plannedShuffle;
  Future<void>? _extending;

  bool get autoplayEnabled =>
      storage.settingsBox.get('autoplay', defaultValue: true) == true;

  // Wrapped real-time listening tracker
  Timer? _wrappedTimer;
  String? _trackedSongId;
  int _trackedSecondsOnCurrent = 0;
  bool _countedPlayForCurrent = false;

  final _queueStateController = StreamController<void>.broadcast();
  Stream<void> get onQueueChanged => _queueStateController.stream;

  AudioPlayer get player => _player;
  List<Song> get songQueue => List.unmodifiable(_songQueue);
  int get currentIndex => _currentIndex;
  Song? get currentSong =>
      (_currentIndex >= 0 && _currentIndex < _songQueue.length)
          ? _songQueue[_currentIndex]
          : null;
  bool get shuffleEnabled => _shuffleEnabled;
  RepeatMode get repeatMode => _repeatMode;
  bool get isLoadingTrack => _isLoadingTrack;
  String? get lastError => _lastError;

  AppAudioHandler({required this.storage}) {
    _player = AudioPlayer(
      audioPipeline: AudioPipeline(
        androidAudioEffects: [
          loudnessEnhancer,
          equalizer,
        ],
      ),
      audioLoadConfiguration: const AudioLoadConfiguration(
        androidLoadControl: AndroidLoadControl(
          minBufferDuration: Duration(seconds: 25),
          maxBufferDuration: Duration(seconds: 120),
          bufferForPlaybackDuration: Duration(milliseconds: 50),
          bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 300),
          prioritizeTimeOverSizeThresholds: true,
        ),
      ),
    );
    _restoreSession();
    _initAudioSession();
    _listenToPlayerEvents();
    _startWrappedTracker();
    _startBufferingWatchdog();
    unawaited(_warmStartupAssets());
  }

  Future<void> _warmStartupAssets() async {
    if (_songQueue.isNotEmpty && _currentIndex >= 0) {
      final toWarm = <String>[];
      for (var offset = 0; offset < 4; offset++) {
        final idx = _currentIndex + offset;
        if (idx >= 0 && idx < _songQueue.length) {
          final s = _songQueue[idx];
          if (!_isLocalSong(s)) toWarm.add(_altIds[s.id] ?? s.id);
        }
      }
      if (toWarm.isNotEmpty) {
        unawaited(
            rust_yt.warmAudioStreams(videoIds: toWarm).catchError((_) {}));
      }
    }
    if (_hasRealSourceLoaded || _loadRequestId > 0) return;
    _isWarmingEngine = true;
    try {
      await _player.setAudioSource(
        SilenceAudioSource(duration: const Duration(milliseconds: 10)),
        preload: true,
      );
    } catch (_) {
    } finally {
      _isWarmingEngine = false;
    }
  }

  void _startBufferingWatchdog() {
    _bufferingWatchdog?.cancel();
    _bufferingWatchdog = Timer.periodic(const Duration(seconds: 2), (_) {
      final song = currentSong;
      if (song == null || _isLocalSong(song) || _isLoadingTrack || _isRecovering) {
        _bufferingSince = null;
        return;
      }

      if (_player.playing && _player.processingState == ProcessingState.ready) {
        _bufferingSince = null;
        _steadyPlaybackSecs += 2;
        if (_steadyPlaybackSecs >= 15 && _midSongRecoveryAttempts > 0) {
          _midSongRecoveryAttempts = 0;
        }
        return;
      }

      if (_player.playing && _player.processingState == ProcessingState.buffering) {
        _steadyPlaybackSecs = 0;
        _bufferingSince ??= DateTime.now();
        final stuckSecs = DateTime.now().difference(_bufferingSince!).inSeconds;
        if (stuckSecs >= 14 && _midSongRecoveryAttempts < 3) {
          _bufferingSince = null;
          _triggerMidSongRecovery();
        }
      } else {
        _bufferingSince = null;
      }
    });
  }

  void _triggerMidSongRecovery() {
    final song = currentSong;
    if (song == null || _isRecovering || _isLoadingTrack) return;
    _midSongRecoveryAttempts++;
    _isRecovering = true;
    _steadyPlaybackSecs = 0;
    final resumePos = _lastKnownPosition;
    _loadAndPlayCurrent(
      resumePosition: resumePos,
      forceRefresh: true,
    ).whenComplete(() {
      _isRecovering = false;
    });
  }

  void _startWrappedTracker() {
    _wrappedTimer?.cancel();
    _wrappedTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      final song = currentSong;
      if (song == null || !_player.playing) return;
      _saveSession();
      if (isQuran(song)) return;
      if (_player.processingState != ProcessingState.ready) return;

      if (_trackedSongId != song.id) {
        _trackedSongId = song.id;
        _trackedSecondsOnCurrent = 0;
        _countedPlayForCurrent = false;
      }

      _trackedSecondsOnCurrent += 5;
      if (_trackedSecondsOnCurrent >= 20) _prepareNext();
      final shouldCountPlay =
          !_countedPlayForCurrent && _trackedSecondsOnCurrent >= 15;
      if (shouldCountPlay) {
        _countedPlayForCurrent = true;
      }

      try {
        await storage.recordListeningTick(
          song,
          5,
          countPlay: shouldCountPlay,
        );
      } catch (_) {}
    });
  }

  Future<void> _initAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    session.becomingNoisyEventStream.listen((_) {
      pause();
    });

    session.interruptionEventStream.listen((event) {
      if (event.begin) {
        switch (event.type) {
          case AudioInterruptionType.duck:
            _duck = 0.35;
            applyVolume();
            break;
          case AudioInterruptionType.pause:
          case AudioInterruptionType.unknown:
            pause();
            break;
        }
      } else {
        switch (event.type) {
          case AudioInterruptionType.duck:
            _duck = 1.0;
            applyVolume();
            break;
          case AudioInterruptionType.pause:
            play();
            break;
          case AudioInterruptionType.unknown:
            break;
        }
      }
    });
  }

  /// Simpan antrean & posisi supaya bisa dilanjutkan setelah aplikasi ditutup.
  Future<void> _saveSession() async {
    if (_currentIndex < 0) return;
    final start = max(0, _currentIndex - 50);
    final end = min(_songQueue.length, start + 200);
    try {
      // Daftar lagu hanya ditulis ulang kalau berubah (hemat flash TV box).
      final ids = _songQueue.sublist(start, end).map((s) => s.id).join(',');
      if (ids != _savedQueueIds) {
        _savedQueueIds = ids;
        await storage.settingsBox.put('session_queue',
            _songQueue.sublist(start, end).map((s) => s.toMap()).toList());
      }
      await storage.settingsBox.put('session_pos',
          [_currentIndex - start, _lastKnownPosition.inMilliseconds]);
    } catch (_) {}
  }

  void _restoreSession() {
    try {
      final raw = storage.settingsBox.get('session_queue');
      final pos = storage.settingsBox.get('session_pos');
      if (raw is! List || pos is! List) return;
      final songs = raw.map((m) => Song.fromMap(m as Map)).toList();
      if (songs.isEmpty) return;
      _songQueue.addAll(songs);
      _currentIndex = (pos[0] as int).clamp(0, songs.length - 1);
      _restoredPosition = Duration(milliseconds: pos[1] as int);
      _lastKnownPosition = _restoredPosition;
      queue.add(songs.map((s) => s.toMediaItem()).toList());
      mediaItem.add(currentSong!.toMediaItem());
    } catch (_) {}
  }

  /// Ulangi sekali, lalu lewati. Berhenti setelah 3 lagu gagal beruntun
  /// (biasanya berarti internet putus).
  Future<void> _afterLoadFailure(int requestId) async {
    final pausedAt = _pauseSeq;
    await Future.delayed(const Duration(seconds: 2));
    if (pausedAt != _pauseSeq) return;
    if (requestId != _loadRequestId) return; // pengguna sudah pindah lagu
    _failStreak++;
    // Ayat tidak boleh dilompati: coba lagi ayat yang sama, lalu berhenti.
    if (currentSong != null && isQuran(currentSong!)) {
      if (_failStreak <= 3) await _loadAndPlayCurrent();
      return;
    }
    if (_failStreak == 1) {
      await _loadAndPlayCurrent(forceRefresh: true);
      return;
    }
    // Video ditolak: coba unggahan lain dari lagu yang sama.
    final song = currentSong;
    if (song != null) {
      final ids = _altQueue[song.id] ?? [...await findAlternativeIds(song)];
      if (requestId != _loadRequestId) return;
      _altQueue[song.id] = ids;
      if (ids.isNotEmpty) {
        _altIds[song.id] = ids.removeAt(0);
        await _loadAndPlayCurrent(forceRefresh: true);
        return;
      }
    }
    if (_skipStreak < 3 && _currentIndex + 1 < _songQueue.length) {
      _skipStreak++;
      _failStreak = 0;
      _currentIndex++;
      await _loadAndPlayCurrent(forceRefresh: false);
    }
  }

  int? _nextIndex() {
    final n = _songQueue.length;
    final quran = currentSong != null && isQuran(currentSong!);
    if (_shuffleEnabled && n > 1 && !quran) {
      var i = _plannedShuffle;
      if (i == null || i >= n || i == _currentIndex) {
        final rng = Random();
        do {
          i = rng.nextInt(n);
        } while (i == _currentIndex);
        _plannedShuffle = i;
      }
      return i;
    }
    if (_currentIndex + 1 < n) return _currentIndex + 1;
    if (_repeatMode == RepeatMode.all && n > 0) return 0;
    return null;
  }

  Future<void> _prepareNext() async {
    final firstIdx = _nextIndex();
    if (firstIdx != null && _repeatMode != RepeatMode.one) {
      final song = _songQueue[firstIdx];
      if (!_isLocalSong(song)) {
        final fresh = DateTime.now().difference(_preloadAt).inMinutes < 8;
        if (_preloadId != song.id || !fresh) {
          _preloadId = song.id;
          _preloadAt = DateTime.now();
          final future = rust_yt
              .getAudioStream(videoId: _altIds[song.id] ?? song.id)
              .timeout(const Duration(seconds: 45));
          _preload = future;
          future.then((_) {}, onError: (_) {
            if (_preloadId == song.id) _preload = null;
          });
        }
      }
    }

    final upcoming = <String>[];
    for (var offset = 2; offset <= 4; offset++) {
      final idx = _currentIndex + offset;
      if (idx >= 0 && idx < _songQueue.length) {
        final s = _songQueue[idx];
        if (!_isLocalSong(s)) upcoming.add(_altIds[s.id] ?? s.id);
      }
    }
    if (_currentIndex > 0 && _currentIndex - 1 < _songQueue.length) {
      final prev = _songQueue[_currentIndex - 1];
      if (!_isLocalSong(prev)) upcoming.add(_altIds[prev.id] ?? prev.id);
    }
    if (upcoming.isNotEmpty) {
      unawaited(rust_yt.warmAudioStreams(videoIds: upcoming).catchError((_) {}));
    }

    await _extendIfNeeded();
    final refreshedIdx = _nextIndex();
    if (refreshedIdx != null &&
        refreshedIdx != firstIdx &&
        _repeatMode != RepeatMode.one) {
      final song = _songQueue[refreshedIdx];
      if (!_isLocalSong(song)) {
        _preloadId = song.id;
        _preloadAt = DateTime.now();
        final future = rust_yt
            .getAudioStream(videoId: _altIds[song.id] ?? song.id)
            .timeout(const Duration(seconds: 45));
        _preload = future;
        future.then((_) {}, onError: (_) {
          if (_preloadId == song.id) _preload = null;
        });
      }
    }
  }

  /// Saat antrean hampir habis, tambahkan lagu serupa.
  Future<void> _extendIfNeeded() =>
      _extending ??= _extend().whenComplete(() => _extending = null);

  Future<void> _extend() async {
    final song = currentSong;
    if (song == null ||
        !autoplayEnabled ||
        _shuffleEnabled ||
        _repeatMode != RepeatMode.off ||
        song.id.startsWith('local_') ||
        isQuran(song) ||
        _currentIndex < _songQueue.length - 1) {
      return;
    }
    try {
      final items = await rust_yt
          .getRelatedTracks(videoId: song.id)
          .timeout(const Duration(seconds: 20));
      if (currentSong?.id != song.id) return;
      final known = _songQueue.map((s) => s.id).toSet();
      final added = items
          .where((i) => known.add(i.id))
          .take(15)
          .map((i) => Song.fromRust(i, localPath: storage.getLocalPath(i.id)))
          .toList();
      if (added.isEmpty) return;
      _songQueue.addAll(added);
      _publishQueue();
    } catch (_) {
      // Offline atau radio gagal: berhenti seperti biasa.
    }
  }

  void _publishQueue() {
    _plannedShuffle = null;
    queue.add(_songQueue.map((s) => s.toMediaItem()).toList());
    _queueStateController.add(null);
  }

  void moveInQueue(int from, int to) {
    final n = _songQueue.length;
    if (from < 0 || from >= n || to < 0 || to >= n || from == to) return;
    final current = currentSong;
    final song = _songQueue.removeAt(from);
    _songQueue.insert(to, song);
    if (current != null) {
      _currentIndex = _songQueue.indexWhere((s) => identical(s, current));
    }
    _publishQueue();
    _saveSession();
  }

  void playNextInQueue(int index) {
    if (index == _currentIndex) return;
    moveInQueue(
        index, index < _currentIndex ? _currentIndex : _currentIndex + 1);
  }

  Future<void> changeVolume(double delta) async {
    _userVolume = (_userVolume + delta).clamp(0.0, 1.0);
    onUserVolume?.call(_userVolume);
    applyVolume();
  }

  bool _isLocalSong(Song song) {
    if (isQuran(song)) return true;
    final dl = storage.getLocalPath(song.id);
    if (dl != null) return true;
    final lp = song.localPath;
    return lp != null &&
        lp.isNotEmpty &&
        (lp.startsWith('content://') || File(lp).existsSync());
  }

  void _listenToPlayerEvents() {
    _player.positionStream.listen((pos) {
      if (!_hasRealSourceLoaded || _isWarmingEngine) return;
      if (pos > Duration.zero && !_isLoadingTrack && !_isRecovering) {
        _lastKnownPosition = pos;
      }
      applyVolume();
    });

    _player.playbackEventStream.listen(
      (_) {
        if (!_hasRealSourceLoaded) return;
        _broadcastState();
      },
      onError: (Object e, StackTrace _) {
        if (!_hasRealSourceLoaded || _isWarmingEngine) return;
        final song = currentSong;
        if (song == null) return;

        if (!_isLocalSong(song) &&
            !_isRecovering &&
            !_isLoadingTrack &&
            _midSongRecoveryAttempts < 3) {
          _triggerMidSongRecovery();
          return;
        }

        _lastError = 'Gangguan stream "${song.title}": $e';
        _isLoadingTrack = false;
        _broadcastState();
        _queueStateController.add(null);
      },
    );

    _player.playerStateStream.listen((state) {
      if (!_hasRealSourceLoaded) return;
      _broadcastState();
      if (state.processingState == ProcessingState.completed) {
        final song = currentSong;
        final expectedSecs = song?.durationSecs ?? 0;
        final posSecs = _lastKnownPosition.inSeconds;

        if (song != null &&
            !_isLocalSong(song) &&
            expectedSecs > 25 &&
            posSecs > 5 &&
            posSecs < (expectedSecs - 15) &&
            !_isRecovering &&
            _midSongRecoveryAttempts < 3) {
          _triggerMidSongRecovery();
          return;
        }

        _handleTrackCompleted();
      }
    });

    _player.durationStream.listen((duration) {
      if (!_hasRealSourceLoaded) return;
      final song = currentSong;
      if (song != null && duration != null) {
        mediaItem.add(song.toMediaItem().copyWith(duration: duration));
      }
    });
  }

  void _broadcastState() {
    if (_isWarmingEngine || !_hasRealSourceLoaded) {
      playbackState.add(
        playbackState.value.copyWith(
          processingState: _isLoadingTrack
              ? AudioProcessingState.loading
              : AudioProcessingState.idle,
          playing: false,
          queueIndex: _currentIndex >= 0 ? _currentIndex : null,
        ),
      );
      return;
    }

    final playing = _player.playing;
    final processingState = _isLoadingTrack
        ? AudioProcessingState.loading
        : const {
            ProcessingState.idle: AudioProcessingState.idle,
            ProcessingState.loading: AudioProcessingState.loading,
            ProcessingState.buffering: AudioProcessingState.buffering,
            ProcessingState.ready: AudioProcessingState.ready,
            ProcessingState.completed: AudioProcessingState.completed,
          }[_player.processingState]!;

    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _currentIndex >= 0 ? _currentIndex : null,
      ),
    );
  }

  Future<void> playSongs(List<Song> songs, {int initialIndex = 0}) async {
    if (songs.isEmpty) return;
    _failStreak = 0;
    _skipStreak = 0;
    _songQueue
      ..clear()
      ..addAll(songs);
    _currentIndex = initialIndex.clamp(0, _songQueue.length - 1);
    queue.add(_songQueue.map((s) => s.toMediaItem()).toList());
    _queueStateController.add(null);
    await _loadAndPlayCurrent();
  }

  Future<void> retryCurrent() async {
    _failStreak = 0;
    _skipStreak = 0;
    if (currentSong != null) {
      _midSongRecoveryAttempts = 0;
      _bufferingSince = null;
      await _loadAndPlayCurrent(
        resumePosition: _lastKnownPosition,
        forceRefresh: true,
      );
    }
  }

  Future<void> addToQueue(Song song, {bool playNext = false}) async {
    if (_songQueue.isEmpty) {
      await playSongs([song]);
      return;
    }
    if (playNext && _currentIndex >= 0) {
      _songQueue.insert(_currentIndex + 1, song);
    } else {
      _songQueue.add(song);
    }
    queue.add(_songQueue.map((s) => s.toMediaItem()).toList());
    _queueStateController.add(null);
  }

  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= _songQueue.length) return;
    if (index == _currentIndex) return;
    _songQueue.removeAt(index);
    if (index < _currentIndex) {
      _currentIndex--;
    }
    queue.add(_songQueue.map((s) => s.toMediaItem()).toList());
    _queueStateController.add(null);
  }

  Future<void> skipToIndex(int index) async {
    if (index < 0 || index >= _songQueue.length) return;
    _failStreak = 0;
    _skipStreak = 0;
    _currentIndex = index;
    _queueStateController.add(null);
    await _loadAndPlayCurrent();
  }

  void toggleShuffle() {
    _shuffleEnabled = !_shuffleEnabled;
    _queueStateController.add(null);
  }

  void cycleRepeatMode() {
    switch (_repeatMode) {
      case RepeatMode.off:
        _repeatMode = RepeatMode.all;
        break;
      case RepeatMode.all:
        _repeatMode = RepeatMode.one;
        break;
      case RepeatMode.one:
        _repeatMode = RepeatMode.off;
        break;
    }
    _queueStateController.add(null);
  }

  Future<void> _setSourceAndPlay(
    AudioSource source, {
    Duration? resumePosition,
    required int pausedAt,
    required int requestId,
    Future<void>? pendingPause,
  }) async {
    if (pendingPause != null) await pendingPause;
    if (requestId != _loadRequestId) return;
    _isWarmingEngine = false;
    _hasRealSourceLoaded = true;
    final wasPlaying = _player.playing;
    final loadFut = _player.setAudioSource(
      source,
      initialPosition: resumePosition,
    );
    if (!wasPlaying && pausedAt == _pauseSeq) {
      unawaited(_player.play().catchError((_) {}));
    }
    await loadFut;
    if (pausedAt != _pauseSeq && _player.playing) {
      unawaited(_player.pause().catchError((_) {}));
    }
  }

  Future<bool> _setRemoteStreamSource(
    Song song, {
    required int requestId,
    required int pausedAt,
    Duration? resumePosition,
    required bool forceRefresh,
    rust_yt.AudioStreamInfo? preResolvedCached,
  }) async {
    if (forceRefresh) {
      try {
        await rust_yt.invalidateStreamCache(videoId: song.id);
      } catch (_) {}
    }

    final targetId = _altIds[song.id] ?? song.id;
    rust_yt.AudioStreamInfo? ready = preResolvedCached;
    ready ??= forceRefresh
        ? null
        : await rust_yt
            .getCachedAudioStream(videoId: targetId)
            .catchError((_) => null);
    if (requestId != _loadRequestId) return false;

    Future<void>? pendingPause;
    if (ready == null) {
      if (_player.playing) {
        pendingPause = _player.pause();
      }
      if (!forceRefresh &&
          _preloadId == song.id &&
          _preload != null &&
          DateTime.now().difference(_preloadAt).inMinutes < 8) {
        try {
          ready = await _preload;
        } catch (_) {}
      }
    }

    final streamInfo = ready ??
        await rust_yt
            .getAudioStream(videoId: targetId)
            .timeout(const Duration(seconds: 45));
    if (requestId != _loadRequestId) return false;
    final isLocalProxy = streamInfo.url.startsWith('http://127.0.0.1');
    final uri = Uri.parse(streamInfo.url);
    final headers = isLocalProxy ? null : {'User-Agent': streamInfo.userAgent};
    await _setSourceAndPlay(
      AudioSource.uri(uri, headers: headers),
      resumePosition: resumePosition,
      pausedAt: pausedAt,
      requestId: requestId,
      pendingPause: pendingPause,
    );
    if (requestId == _loadRequestId) {
      _announceSource(uri, headers);
    }
    return requestId == _loadRequestId;
  }

  Future<void> _loadAndPlayCurrent({
    Duration? resumePosition,
    bool forceRefresh = false,
  }) async {
    final song = currentSong;
    if (song == null) return;

    final requestId = ++_loadRequestId;
    final pausedAt = _pauseSeq;
    _bufferingSince = null;
    _steadyPlaybackSecs = 0;
    if (resumePosition == null) {
      _lastKnownPosition = Duration.zero;
      _midSongRecoveryAttempts = 0;
      _trackedSongId = song.id;
      _trackedSecondsOnCurrent = 0;
      _countedPlayForCurrent = false;
    }

    _restoredPosition = Duration.zero;
    _isLoadingTrack = true;
    _lastError = null;
    mediaItem.add(song.toMediaItem());
    _broadcastState();
    _queueStateController.add(null);

    try {
      unawaited(_loadGain(song));

      final downloadedPath = storage.getLocalPath(song.id);
      final localCandidate = downloadedPath ?? song.localPath;

      if (isQuran(song)) {
        final pendingPause = _player.playing ? _player.pause() : null;
        final file = await fetchAyah(song.localPath!);
        if (requestId != _loadRequestId) return;
        await _setSourceAndPlay(
          AudioSource.file(file.path),
          resumePosition: resumePosition,
          pausedAt: pausedAt,
          requestId: requestId,
          pendingPause: pendingPause,
        );
        _announceSource(Uri.file(file.path));
        // Siapkan 3 ayat berikutnya agar jedanya pendek.
        for (var i = _currentIndex + 1;
            i <= _currentIndex + 3 && i < _songQueue.length;
            i++) {
          final url = _songQueue[i].localPath;
          if (url != null && isQuran(_songQueue[i])) {
            fetchAyah(url).then((_) {}, onError: (_) {});
          }
        }
      } else if (localCandidate != null && localCandidate.isNotEmpty) {
        if (localCandidate.startsWith('content://')) {
          await _setSourceAndPlay(
            AudioSource.uri(Uri.parse(localCandidate)),
            resumePosition: resumePosition,
            pausedAt: pausedAt,
            requestId: requestId,
          );
          _announceSource(null);
        } else if (File(localCandidate).existsSync()) {
          await _setSourceAndPlay(
            AudioSource.file(localCandidate),
            resumePosition: resumePosition,
            pausedAt: pausedAt,
            requestId: requestId,
          );
          _announceSource(Uri.file(localCandidate));
        } else {
          final stillCurrent = await _setRemoteStreamSource(
            song,
            requestId: requestId,
            pausedAt: pausedAt,
            resumePosition: resumePosition,
            forceRefresh: forceRefresh,
          );
          if (!stillCurrent) return;
        }
      } else {
        final stillCurrent = await _setRemoteStreamSource(
          song,
          requestId: requestId,
          pausedAt: pausedAt,
          resumePosition: resumePosition,
          forceRefresh: forceRefresh,
        );
        if (!stillCurrent) return;
      }

      if (requestId != _loadRequestId) return;
      _isLoadingTrack = false;
      _failStreak = 0;
      _skipStreak = 0;
      if (!isQuran(song)) {
        unawaited(storage.addRecentlyPlayed(song));
        unawaited(_prepareNext());
      }
      _saveSession();
    } catch (e) {
      if (requestId != _loadRequestId) return;
      if (_player.playing) {
        unawaited(_player.pause().catchError((_) {}));
      }
      _isLoadingTrack = false;
      _lastError = 'Gagal memutar "${song.title}": $e';
      _afterLoadFailure(requestId);
    } finally {
      if (requestId == _loadRequestId) {
        _broadcastState();
        _queueStateController.add(null);
      }
    }
  }

  Future<void> _handleTrackCompleted() async {
    if (_songQueue.isEmpty) return;

    if (_repeatMode == RepeatMode.one) {
      _lastKnownPosition = Duration.zero;
      _trackedSecondsOnCurrent = 0;
      _countedPlayForCurrent = false;
      await _player.seek(Duration.zero);
      sourceVersion.value++; // TV harus memuat ulang
      await _player.play();
      return;
    }

    if (_currentIndex >= _songQueue.length - 1) {
      await _extendIfNeeded();
    }
    final next = _nextIndex();
    if (next == null) return;
    _currentIndex = next;
    _plannedShuffle = null;
    await _loadAndPlayCurrent();
  }

  @override
  Future<void> play() {
    // Antrean hasil pemulihan belum dimuat ke pemutar.
    if ((!_hasRealSourceLoaded || _player.processingState == ProcessingState.idle) &&
        !_isLoadingTrack &&
        currentSong != null) {
      return _loadAndPlayCurrent(
        resumePosition:
            _restoredPosition > Duration.zero ? _restoredPosition : null,
      );
    }
    return _player.play();
  }

  @override
  Future<void> pause() {
    _pauseSeq++;
    return _player.pause();
  }

  @override
  Future<void> seek(Duration position) {
    _lastKnownPosition = position;
    _bufferingSince = null;
    if (!_hasRealSourceLoaded || _player.processingState == ProcessingState.idle) {
      _restoredPosition = position;
    }
    onUserSeek?.call(position);
    return _player.seek(position);
  }

  @override
  Future<void> skipToNext() async {
    _failStreak = 0;
    _skipStreak = 0;
    if (_songQueue.isEmpty) return;
    if (_currentIndex >= _songQueue.length - 1) {
      await _extendIfNeeded();
    }
    final next = _nextIndex();
    if (next == null) return;
    _currentIndex = next;
    _plannedShuffle = null;
    await _loadAndPlayCurrent();
  }

  @override
  Future<void> skipToPrevious() async {
    _failStreak = 0;
    _skipStreak = 0;
    if (_songQueue.isEmpty) return;
    if (_player.position.inSeconds > 4) {
      await _player.seek(Duration.zero);
      return;
    }
    if (_currentIndex > 0) {
      _currentIndex--;
    } else if (_repeatMode == RepeatMode.all) {
      _currentIndex = _songQueue.length - 1;
    } else {
      await _player.seek(Duration.zero);
      return;
    }
    await _loadAndPlayCurrent();
  }

  @override
  Future<void> stop() async {
    _bufferingSince = null;
    await _player.stop();
    await super.stop();
  }
}
