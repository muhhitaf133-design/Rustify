import 'package:flutter/material.dart';
import '../services/iptv.dart';
import 'tv_player_screen.dart';

/// Dipertahankan agar pemanggil lama tetap kompatibel; diteruskan ke pemutar terpadu.
class TvWebScreen extends StatelessWidget {
  final TvChannel channel;
  const TvWebScreen({super.key, required this.channel});

  @override
  Widget build(BuildContext context) {
    return TvPlayerScreen(initialChannels: [channel], initialIndex: 0);
  }
}
