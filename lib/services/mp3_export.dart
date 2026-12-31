import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../src/rust/api/downloader.dart' as rust_dl;
import 'native_bridge.dart';

/// Ekspor MP3 ke folder Music/Rustify, satu per satu.
class Mp3Export {
  Mp3Export._();
  static final instance = Mp3Export._();

  bool _running = false;
  bool _cancelled = false;

  static String safeName(String s) {
    final clean = s
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
    final runes = clean.runes.take(80);
    return runes.isEmpty ? 'lagu' : String.fromCharCodes(runes);
  }

  Future<void> start(List<Song> songs, LibraryProvider library,
      ScaffoldMessengerState messenger,
      {String folder = ''}) async {
    void say(String text, {bool sticky = false}) {
      if (!messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(text),
          duration: Duration(seconds: sticky ? 600 : 6),
          action: sticky
              ? SnackBarAction(
                  label: 'Batal', onPressed: () => _cancelled = true)
              : null,
        ));
    }

    if (_running) {
      say('Masih menyimpan MP3 lain, tunggu selesai dulu.');
      return;
    }
    final list = songs.where(
        (s) => !s.id.startsWith('local_') && !s.id.startsWith('quran_')).toList();
    if (list.isEmpty) {
      say('Tidak ada lagu online untuk disimpan.');
      return;
    }
    _running = true;
    _cancelled = false;
    var saved = 0;
    String? error;
    try {
      // Perlu di Android lama; di Android baru diabaikan.
      await Permission.storage.request();
      NativeBridge.keepScreenOn(true);
      for (var i = 0; i < list.length && !_cancelled; i++) {
        say('MP3 ${i + 1}/${list.length}: ${list[i].title}', sticky: true);
        try {
          await _one(list[i], library,
              folder.isEmpty ? '' : safeName(folder));
          saved++;
        } catch (e) {
          error = '$e';
        }
      }
    } finally {
      _running = false;
      NativeBridge.keepScreenOn(false);
    }
    final failed = _cancelled ? '' : ' dari ${list.length}';
    say(saved == 0 && error != null
        ? 'Gagal menyimpan MP3: $error'
        : '$saved$failed lagu tersimpan di folder Music/Rustify');
  }

  Future<void> _one(Song song, LibraryProvider library, String folder) async {
    final temp = await (await getTemporaryDirectory()).createTemp('mp3');
    try {
      var source = library.storage.getLocalPath(song.id);
      if (source == null) {
        String? error;
        await for (final e in rust_dl.downloadAudio(
            videoId: song.id, saveDir: temp.path)) {
          error = e.error ?? error;
          if (e.isDone) source = e.filePath;
        }
        if (source == null) throw error ?? 'Unduhan gagal';
      }
      final pcm = '${temp.path}/audio.pcm';
      final mp3 = '${temp.path}/audio.mp3';
      final info = await NativeBridge.decodeToPcm(source, pcm);
      await rust_dl.encodeMp3(
          pcmPath: pcm,
          outPath: mp3,
          sampleRate: info['rate']!,
          channels: info['channels']!,
          title: song.title,
          artist: song.artist);
      await NativeBridge.saveToMusic(
          mp3, '${safeName('${song.artist} - ${song.title}')}.mp3', folder);
    } finally {
      try {
        await temp.delete(recursive: true);
      } on FileSystemException catch (_) {}
    }
  }
}
