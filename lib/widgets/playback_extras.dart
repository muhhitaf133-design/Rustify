import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/remote_controller.dart';
import '../providers/theme_provider.dart';
import '../theme/app_theme.dart';
import 'tv_focusable.dart';

/// Kontrol pemutaran, normalisasi audio, dan remote browser HP.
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
    final p = context.select<ThemeProvider, RustifyPalette>((t) => t.palette);
    final playerHandler = context.read<PlayerProvider>().audioHandler;

    final autoplay =
        storage.settingsBox.get('autoplay', defaultValue: true) == true;
    final normalize =
        storage.settingsBox.get('normalize', defaultValue: true) == true;
    final fade = storage.settingsBox.get('fade', defaultValue: true) == true;
    final ambient =
        storage.settingsBox.get('ambient', defaultValue: true) == true;
    final speed = playerHandler.player.speed;

    Widget divider() => Divider(
          height: 1,
          thickness: 0.7,
          color: p.border,
          indent: 16,
          endIndent: 16,
        );

    Widget switchRow({
      required String title,
      required String subtitle,
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      return TvFocusable(
        borderRadius: 12,
        onTap: () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: p.textSecondary,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch.adaptive(
                value: value,
                activeTrackColor: p.accent,
                activeColor: Colors.white,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: p.border, width: 0.75),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          switchRow(
            title: 'Putar otomatis serupa',
            subtitle: 'Teruskan dengan lagu relevan saat antrean selesai',
            value: autoplay,
            onChanged: (v) async {
              await storage.saveSetting('autoplay', v);
              if (mounted) setState(() {});
            },
          ),
          divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Kecepatan putar',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: p.bg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border, width: 0.7),
                  ),
                  child: Row(
                    children: [
                      for (final v in const [0.75, 1.0, 1.25, 1.5]) ...[
                        if (v != 0.75) const SizedBox(width: 3),
                        Expanded(
                          child: TvFocusable(
                            borderRadius: 9,
                            onTap: () async {
                              await playerHandler.player.setSpeed(v);
                              if (mounted) setState(() {});
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: (speed - v).abs() < 0.01
                                    ? (p.isLight ? p.textPrimary : Colors.white)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                '$v×',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: (speed - v).abs() < 0.01
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                  color: (speed - v).abs() < 0.01
                                      ? (p.isLight
                                          ? Colors.white
                                          : const Color(0xFF0E1014))
                                      : p.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          divider(),
          switchRow(
            title: 'Volume rata',
            subtitle: 'Menyeimbangkan perbedaan tingkat kekerasan antar lagu',
            value: normalize,
            onChanged: (v) async {
              await storage.saveSetting('normalize', v);
              if (!context.mounted) return;
              playerHandler.applyVolume();
              setState(() {});
            },
          ),
          divider(),
          switchRow(
            title: 'Transisi halus',
            subtitle: 'Efek fade in dan fade out saat pergantian lagu',
            value: fade,
            onChanged: (v) async {
              await storage.saveSetting('fade', v);
              if (!context.mounted) return;
              playerHandler.applyVolume();
              setState(() {});
            },
          ),
          divider(),
          switchRow(
            title: 'Layar ambient TV',
            subtitle: 'Tampilkan sampul & waktu setelah 60 detik diam',
            value: ambient,
            onChanged: (v) async {
              await storage.saveSetting('ambient', v);
              if (!context.mounted) return;
              playerHandler.applyVolume();
              setState(() {});
            },
          ),
          divider(),
          switchRow(
            title: 'Remote kontrol browser HP',
            subtitle: remote.error ??
                (!remote.enabled
                    ? 'Kendalikan pemutar dari perangkat lain di Wi-Fi sama'
                    : remote.address == null
                        ? 'Sambungkan ke Wi-Fi, lalu nyalakan ulang'
                        : '${remote.address} • PIN ${remote.pin}'),
            value: remote.enabled,
            onChanged: remote.setEnabled,
          ),
        ],
      ),
    );
  }
}
