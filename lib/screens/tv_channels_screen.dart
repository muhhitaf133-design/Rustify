import 'package:flutter/material.dart';
import 'tv_player_screen.dart';

/// Pintu masuk Siaran TV: langsung membuka pemutar siaran otomatis
/// tanpa konfigurasi path video, tautan M3U, maupun jadwal manual.
class TvChannelsScreen extends StatelessWidget {
  const TvChannelsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const TvPlayerScreen();
  }
}
