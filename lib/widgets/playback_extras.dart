import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/remote_controller.dart';
import '../providers/theme_provider.dart';
import 'glass_surface.dart';

/// Pengaturan putar otomatis dan remote dari HP.
class PlaybackExtras extends StatefulWidget {
  const PlaybackExtras({super.key});

  @override
  State<PlaybackExtras> createState() => _PlaybackExtrasState();
}

class _PlaybackExtrasState extends State<PlaybackExtras> {
  @override
  Widget build(BuildContext context) {
    final storage = context.read<LibraryProvider>().storage;
    final remote = context.watch<RemoteController>();
    final p = context.watch<ThemeProvider>().palette;
    final autoplay =
        storage.settingsBox.get('autoplay', defaultValue: true) == true;
    final sub = TextStyle(fontSize: 12, color: p.textSecondary);

    return GlassSurface(
      borderRadius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Putar otomatis lagu serupa'),
            subtitle: Text('Lanjut terus saat antrean habis', style: sub),
            value: autoplay,
            onChanged: (v) async {
              await storage.saveSetting('autoplay', v);
              if (mounted) setState(() {});
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Kecepatan putar'),
            subtitle: Wrap(spacing: 8, children: [
              for (final v in const [0.75, 1.0, 1.25, 1.5])
                ChoiceChip(
                  label: Text('${v}x'),
                  selected: context
                          .read<PlayerProvider>()
                          .audioHandler
                          .player
                          .speed ==
                      v,
                  onSelected: (_) async {
                    await context
                        .read<PlayerProvider>()
                        .audioHandler
                        .player
                        .setSpeed(v);
                    if (mounted) setState(() {});
                  },
                ),
            ]),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Volume rata'),
            subtitle: Text('Lagu yang terlalu keras dikecilkan', style: sub),
            value: storage.settingsBox.get('normalize', defaultValue: true) == true,
            onChanged: (v) async {
              await storage.saveSetting('normalize', v);
              if (!context.mounted) return;
              context.read<PlayerProvider>().audioHandler.applyVolume();
              setState(() {});
            },
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Transisi halus'),
            subtitle: Text('Suara memudar di awal dan akhir lagu', style: sub),
            value: storage.settingsBox.get('fade', defaultValue: true) == true,
            onChanged: (v) async {
              await storage.saveSetting('fade', v);
              if (!context.mounted) return;
              context.read<PlayerProvider>().audioHandler.applyVolume();
              setState(() {});
            },
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Layar ambient (TV)'),
            subtitle: Text('Muncul setelah 60 detik saat musik diputar', style: sub),
            value: storage.settingsBox.get('ambient', defaultValue: true) == true,
            onChanged: (v) async {
              await storage.saveSetting('ambient', v);
              if (!context.mounted) return;
              context.read<PlayerProvider>().audioHandler.applyVolume();
              setState(() {});
            },
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('HP sebagai remote'),
            subtitle: Text(
              remote.error ??
                  (!remote.enabled
                      ? 'Kendalikan perangkat ini dari browser HP'
                      : remote.address == null
                          ? 'Sambungkan ke Wi-Fi, lalu nyalakan ulang'
                          : 'Di browser HP buka ${remote.address}\n'
                              'PIN: ${remote.pin}'),
              style: sub,
            ),
            value: remote.enabled,
            onChanged: remote.setEnabled,
          ),
        ],
      ),
    );
  }
}
