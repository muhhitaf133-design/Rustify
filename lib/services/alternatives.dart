import 'package:ytm_rust_player/src/rust/api/youtube.dart' as rust_yt;
import '../models/song.dart';

/// Hanya menerima judul yang sama dan durasi yang hampir sama,
/// supaya tidak salah mengunduh remix atau versi live.
Future<List<String>> findAlternativeIds(Song song) async {
  if (song.durationSecs <= 0) return const [];
  String clean(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  try {
    final items =
        await rust_yt.searchMusic(query: '${song.title} ${song.artist}');
    final wanted = clean(song.title);
    final artists = song.artist
        .split(',')
        .map(clean)
        .where((a) => a.isNotEmpty)
        .toList();
    return items
        .where((i) =>
            i.id != song.id &&
            clean(i.title) == wanted &&
            artists.any((a) => clean(i.artist).contains(a)) &&
            (i.durationSecs - song.durationSecs).abs() <= 4)
        .map((i) => i.id)
        .take(3)
        .toList();
  } catch (_) {
    return const [];
  }
}
