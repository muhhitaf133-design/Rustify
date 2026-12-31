import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import '../models/song.dart';

class NativeBridge {
  static const MethodChannel _method =
      MethodChannel('com.fatzreal.rustify/native');

  static Future<Map<String, int>> decodeToPcm(
      String input, String output) async {
    final info = await _method.invokeMapMethod<String, int>(
        'decodeToPcm', {'input': input, 'output': output});
    return info!;
  }

  static Future<String> saveToMusic(
      String path, String name, String folder) async {
    return (await _method.invokeMethod<String>(
        'saveToMusic', {'path': path, 'name': name, 'folder': folder}))!;
  }

  /// Ketuk layar di posisi pecahan (0..1).
  static Future<void> tap(double x, double y) async {
    try {
      await _method.invokeMethod('tap', {'x': x, 'y': y});
    } catch (_) {}
  }

  static Future<void> keepScreenOn(bool on) async {
    try {
      await _method.invokeMethod('keepScreenOn', on);
    } catch (_) {}
  }
  static const EventChannel _micLevel =
      EventChannel('com.fatzreal.rustify/mic_level');
  static const EventChannel _networkChange =
      EventChannel('com.fatzreal.rustify/network_change');

  static Future<bool> isAndroidTv() async {
    if (!Platform.isAndroid) return false;
    try {
      final res = await _method.invokeMethod<bool>('isAndroidTv');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Stream<String> get networkChangeStream {
    if (!Platform.isAndroid) return const Stream<String>.empty();
    return _networkChange.receiveBroadcastStream().map((event) {
      return (event ?? 'unknown').toString();
    });
  }

  static Stream<double> get micLevelStream {
    if (!Platform.isAndroid) return const Stream<double>.empty();
    return _micLevel.receiveBroadcastStream().map((event) {
      if (event is num) return event.toDouble().clamp(0.0, 1.0);
      return 0.0;
    });
  }

  static Future<Uint8List> recordAudioPcm({int durationMs = 6000}) async {
    final result = await _method.invokeMethod<Uint8List>(
      'recordAudioPcm',
      {'durationMs': durationMs},
    );
    if (result == null || result.isEmpty) {
      throw Exception('Tidak ada data audio yang terekam.');
    }
    return result;
  }

  static Future<void> cancelAudioRecording() async {
    try {
      await _method.invokeMethod('cancelAudioRecording');
    } catch (_) {}
  }

  static Future<String> startSpeechRecognition() async {
    final text = await _method.invokeMethod<String>('startSpeechRecognition');
    return (text ?? '').trim();
  }

  static Future<List<Song>> scanLocalAudioFiles() async {
    if (!Platform.isAndroid) return [];
    final raw = await _method.invokeMethod<List<dynamic>>('scanLocalAudioFiles');
    if (raw == null) return [];
    final songs = <Song>[];
    for (final entry in raw) {
      if (entry is Map) {
        final id = (entry['id'] ?? '').toString();
        final title = (entry['title'] ?? 'Audio Lokal').toString();
        final artist = (entry['artist'] ?? 'Artis Lokal').toString();
        final album = entry['album']?.toString();
        final durationSecs = (entry['durationSecs'] as num?)?.toInt() ?? 0;
        final filePath = entry['path']?.toString();
        final contentUri = entry['contentUri']?.toString();

        String? playablePath;
        if (filePath != null &&
            filePath.isNotEmpty &&
            File(filePath).existsSync()) {
          playablePath = filePath;
        } else if (contentUri != null && contentUri.isNotEmpty) {
          playablePath = contentUri;
        }

        if (id.isNotEmpty && playablePath != null) {
          songs.add(
            Song(
              id: id,
              title: title,
              artist: artist,
              album: album,
              thumbnailUrl: '',
              durationSecs: durationSecs,
              localPath: playablePath,
            ),
          );
        }
      }
    }
    return songs;
  }

  static Future<String> exportBackupToDownloads({
    String filename = 'Rustify_Backup_Data.json',
    required String content,
  }) async {
    final savedPath = await _method.invokeMethod<String>(
      'exportBackupToDownloads',
      {'filename': filename, 'content': content},
    );
    return savedPath ?? 'Download/Rustify/$filename';
  }

  static Future<String> importBackupFromDownloads({
    String filename = 'Rustify_Backup_Data.json',
  }) async {
    final data = await _method.invokeMethod<String>(
      'importBackupFromDownloads',
      {'filename': filename},
    );
    if (data == null || data.trim().isEmpty) {
      throw Exception('File cadangan kosong atau tidak ditemukan.');
    }
    return data;
  }

  static Future<void> updateDownloadNotification({
    required String title,
    required int progress,
    required int count,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      await _method.invokeMethod('updateDownloadNotification', {
        'title': title,
        'progress': progress.clamp(0, 100),
        'count': count,
      });
    } catch (_) {}
  }

  static Future<void> stopDownloadNotification() async {
    if (!Platform.isAndroid) return;
    try {
      await _method.invokeMethod('stopDownloadNotification');
    } catch (_) {}
  }
}
