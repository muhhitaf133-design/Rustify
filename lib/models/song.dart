import 'package:audio_service/audio_service.dart';
import 'package:ytm_rust_player/src/rust/api/youtube.dart' as rust_yt;

class Song {
  final String id;
  final String title;
  final String artist;
  final String? album;
  final String thumbnailUrl;
  final int durationSecs;
  final String? localPath;

  const Song({
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    required this.thumbnailUrl,
    required this.durationSecs,
    this.localPath,
  });

  factory Song.fromRust(rust_yt.SongItem item, {String? localPath}) {
    return Song(
      id: item.id,
      title: item.title,
      artist: item.artist,
      album: item.album,
      thumbnailUrl: item.thumbnailUrl,
      durationSecs: item.durationSecs,
      localPath: localPath,
    );
  }

  Song copyWith({
    String? title,
    String? artist,
    String? album,
    String? thumbnailUrl,
    int? durationSecs,
    String? localPath,
    bool clearLocalPath = false,
  }) {
    return Song(
      id: id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      durationSecs: durationSecs ?? this.durationSecs,
      localPath: clearLocalPath ? null : (localPath ?? this.localPath),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'thumbnailUrl': thumbnailUrl,
      'durationSecs': durationSecs,
      'localPath': localPath,
    };
  }

  factory Song.fromMap(Map<dynamic, dynamic> map) {
    return Song(
      id: (map['id'] ?? '').toString(),
      title: (map['title'] ?? 'Tanpa Judul').toString(),
      artist: (map['artist'] ?? 'Unknown Artist').toString(),
      album: map['album']?.toString(),
      thumbnailUrl: (map['thumbnailUrl'] ?? '').toString(),
      durationSecs: (map['durationSecs'] as num?)?.toInt() ?? 0,
      localPath: map['localPath']?.toString(),
    );
  }

  MediaItem toMediaItem() {
    return MediaItem(
      id: id,
      title: title,
      artist: artist,
      album: album ?? 'Rustify YTM',
      artUri: thumbnailUrl.isNotEmpty ? Uri.tryParse(thumbnailUrl) : null,
      duration: durationSecs > 0 ? Duration(seconds: durationSecs) : null,
      extras: {
        'thumbnailUrl': thumbnailUrl,
        'localPath': localPath,
      },
    );
  }

  String get formattedDuration {
    if (durationSecs <= 0) return '--:--';
    final hours = durationSecs ~/ 3600;
    final mins = (durationSecs % 3600) ~/ 60;
    final secs = durationSecs % 60;
    final secStr = secs.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${mins.toString().padLeft(2, '0')}:$secStr';
    }
    return '$mins:$secStr';
  }
}
