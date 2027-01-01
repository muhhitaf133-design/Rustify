import 'dart:async';
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../models/song.dart';

/// Mengekstrak warna dominan yang harmonis dari sampul lagu agar latar belakang
/// Beranda, MiniPlayer, dan Pemutar terasa hidup mengikuti musik yang diputar.
class ArtworkPaletteService {
  static final ValueNotifier<Color?> activeColor = ValueNotifier<Color?>(null);
  static final Map<String, Color> _cache = {};
  static String _lastSongId = '';

  static Future<void> syncForSong(Song? song) async {
    if (song == null || song.thumbnailUrl.isEmpty) {
      _lastSongId = '';
      activeColor.value = null;
      return;
    }
    if (song.id == _lastSongId) return;
    _lastSongId = song.id;

    final hit = _cache[song.id];
    if (hit != null) {
      activeColor.value = hit;
      return;
    }

    try {
      final provider = ResizeImage(
        CachedNetworkImageProvider(song.thumbnailUrl),
        width: 16,
        height: 16,
      );
      final completer = Completer<ImageInfo>();
      final stream = provider.resolve(const ImageConfiguration());
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          stream.removeListener(listener);
          if (!completer.isCompleted) completer.complete(info);
        },
        onError: (_, __) {
          stream.removeListener(listener);
          if (!completer.isCompleted) completer.completeError('img');
        },
      );
      stream.addListener(listener);
      final info =
          await completer.future.timeout(const Duration(seconds: 3));
      final bytes =
          await info.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      info.dispose();
      if (bytes == null || _lastSongId != song.id) return;

      final data = bytes.buffer.asUint8List();
      double bestScore = -1;
      Color? bestColor;
      double rSum = 0, gSum = 0, bSum = 0, wSum = 0;

      for (var i = 0; i + 3 < data.length; i += 4) {
        final a = data[i + 3];
        if (a < 180) continue;
        final c = Color.fromARGB(255, data[i], data[i + 1], data[i + 2]);
        final hsl = HSLColor.fromColor(c);
        final lum = hsl.lightness;
        if (lum < 0.08 || lum > 0.90) continue;
        final sat = hsl.saturation;
        final w = 0.25 + sat * 1.4;
        rSum += data[i] * w;
        gSum += data[i + 1] * w;
        bSum += data[i + 2] * w;
        wSum += w;

        final score = sat * (1.0 - (lum - 0.5).abs());
        if (score > bestScore) {
          bestScore = score;
          bestColor = c;
        }
      }

      Color? chosen = bestColor;
      if (wSum > 0 && chosen != null) {
        final avg = Color.fromARGB(
          255,
          (rSum / wSum).round().clamp(0, 255),
          (gSum / wSum).round().clamp(0, 255),
          (bSum / wSum).round().clamp(0, 255),
        );
        chosen = Color.lerp(avg, chosen, 0.68)!;
      }
      if (chosen == null) return;

      // Pastikan saturasi & kecerahan nyaman dibaca dengan teks putih
      final hsl = HSLColor.fromColor(chosen);
      final normalized = hsl
          .withSaturation(hsl.saturation.clamp(0.32, 0.72))
          .withLightness(hsl.lightness.clamp(0.28, 0.46))
          .toColor();

      if (_cache.length > 64) _cache.clear();
      _cache[song.id] = normalized;
      if (_lastSongId == song.id) {
        activeColor.value = normalized;
      }
    } catch (_) {}
  }
}
