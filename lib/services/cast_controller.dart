import 'dart:async';
import 'package:flutter/foundation.dart';
import 'audio_handler.dart';
import 'cast.dart';

/// Cermin pemutar ke TV. Pemutar di ponsel tetap berjalan tanpa suara, jadi
/// antrean, notifikasi, dan lagu berikutnya bekerja seperti biasa.
class CastController extends ChangeNotifier {
  CastController._();
  static final instance = CastController._();

  AppAudioHandler? _handler;
  CastSession? _session;
  CastDevice? device;
  String? problem;
  final _server = CastMediaServer();
  StreamSubscription<bool>? _playing;
  bool _synced = false;
  int _load = 0;

  bool get isCasting => _session != null;

  Future<void> connect(CastDevice target, AppAudioHandler handler) async {
    await disconnect();
    final session = await CastSession.connect(target);
    _session = session;
    _handler = handler;
    device = target;
    problem = null;
    handler.setCastMute(true);
    handler.sourceVersion.addListener(_loadCurrent);
    handler.onUserSeek = session.seek;
    handler.onUserVolume = session.setVolume;
    _playing = handler.player.playingStream
        .listen((playing) => playing ? session.play() : session.pause());
    session.onStatus = (state, seconds, idleReason, remote) {
      if (idleReason == 'ERROR') {
        problem = 'TV tidak bisa memutar lagu ini';
        notifyListeners();
      }
      // Jeda/putar dari remote TV ikut berlaku di ponsel.
      if (_synced && remote) {
        if (state == 'PAUSED' && handler.player.playing) handler.pause();
        if (state == 'PLAYING' && !handler.player.playing) handler.play();
      }
      if (!_synced && (state == 'PLAYING' || state == 'PAUSED')) {
        _synced = true;
        if (!handler.player.playing) session.pause();
        // Samakan posisi ponsel dengan TV agar akhir lagu tidak terpotong.
        handler.player.seek(Duration(milliseconds: (seconds * 1000).round()));
      }
    };
    session.onClosed = () {
      if (_session == session) _cleanup(pause: true);
    };
    await _loadCurrent();
    notifyListeners();
  }

  Future<void> _loadCurrent() async {
    final handler = _handler, session = _session;
    final song = handler?.currentSong, source = handler?.castSource;
    if (handler == null || session == null || song == null) return;
    if (handler.sourceVersion.value == 0) return; // belum ada yang dimuat
    final load = ++_load;
    if (source == null) {
      problem = 'File lokal perangkat ini tidak bisa dikirim ke TV';
      notifyListeners();
      return;
    }
    problem = null;
    _synced = false;
    final url = await _server.publish(
        session.localAddress, source, handler.castHeaders);
    if (load != _load) return;
    session.load(url, CastMediaServer.typeOf(source),
        title: song.title,
        artist: song.artist,
        art: song.thumbnailUrl,
        start: handler.player.position.inMilliseconds / 1000);
    notifyListeners();
  }

  Future<void> disconnect() async {
    final session = _session;
    if (session == null) return;
    _cleanup(pause: false);
    session.stop();
  }

  void _cleanup({required bool pause}) {
    final handler = _handler;
    _session = null;
    device = null;
    _load++;
    _playing?.cancel();
    handler?.sourceVersion.removeListener(_loadCurrent);
    handler?.onUserSeek = null;
    handler?.onUserVolume = null;
    // Koneksi putus sendiri: jeda dulu, jangan mendadak bunyi di ponsel.
    if (pause) handler?.pause();
    handler?.setCastMute(false);
    _server.close();
    notifyListeners();
  }
}
