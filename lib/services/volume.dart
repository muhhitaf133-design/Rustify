import 'dart:math';

/// Pengali volume untuk lagu yang lebih keras dari acuan. Tidak pernah > 1.
double loudnessGain(double db) =>
    db <= 0 ? 1.0 : pow(10, -db / 20).toDouble().clamp(0.25, 1.0);

/// Masuk 2 detik, keluar 4 detik.
double fadeGain(Duration position, Duration? total) {
  var g = position.inMilliseconds / 2000;
  if (total != null && total > const Duration(seconds: 20)) {
    g = min(g, (total - position).inMilliseconds / 4000);
  }
  return g.clamp(0.08, 1.0);
}
