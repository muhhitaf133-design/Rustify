import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/theme_provider.dart';
import '../widgets/playback_extras.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_surface.dart';
import '../widgets/tv_focusable.dart';
import 'wrapped_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;

  Future<void> _resetNetworkSession() async {
    setState(() => _busy = true);
    try {
      await context.read<ThemeProvider>().resetNetworkSession();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('DNS cache & sesi jaringan Wi-Fi/Seluler berhasil disegarkan!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menyegarkan jaringan: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportToDownloads() async {
    setState(() => _busy = true);
    try {
      final library = context.read<LibraryProvider>();
      final path = await library.exportBackupToDownloads();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cadangan tersimpan di $path')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal ekspor cadangan: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreFromDownloads() async {
    setState(() => _busy = true);
    try {
      final library = context.read<LibraryProvider>();
      final theme = context.read<ThemeProvider>();
      final res = await library.restoreBackupFromDownloads();
      theme.reloadFromStorage();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Data dipulihkan! ${res['playlists']} playlist, ${res['favorites']} favorit, ${res['songs']} metadata lagu.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memulihkan cadangan: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyJsonBackup() async {
    final library = context.read<LibraryProvider>();
    final json = library.storage.exportFullBackupJson();
    await Clipboard.setData(ClipboardData(text: json));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('Teks JSON cadangan disalin ke clipboard!')),
    );
  }

  Future<void> _pasteJsonBackup() async {
    final p = context.read<ThemeProvider>().palette;
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: const Text('Tempel JSON Cadangan'),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: 'Tempel isi file Rustify_Backup_Data.json...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Pulihkan'),
          ),
        ],
      ),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    try {
      final library = context.read<LibraryProvider>();
      final theme = context.read<ThemeProvider>();
      final res = await library.restoreBackupFromRawJson(raw);
      theme.reloadFromStorage();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Berhasil pulihkan ${res['playlists']} playlist & ${res['favorites']} favorit!',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('JSON tidak valid: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final p = theme.palette;
    final library = context.watch<LibraryProvider>();
    final wrapped = library.wrappedSummary;
    final isWide = MediaQuery.of(context).size.width >= 820 || theme.isTvMode;

    const dohOptions = [
      ('auto', 'Auto (1.1.1.1 + 8.8.8.8)'),
      ('cloudflare', 'Cloudflare 1.1.1.1'),
      ('google', 'Google 8.8.8.8'),
      ('system', 'DNS Sistem'),
    ];

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: p.bgGradient),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 14, 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.arrow_back_rounded, color: p.textPrimary),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        'Tema, DNS Wi-Fi & TV',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: isWide ? 880 : double.infinity),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                      children: [
                        // Section 1: In-App DNS-over-HTTPS + Force IPv4 (Wi-Fi Fix!)
                        Text(
                          'Jaringan & In-App DNS (Wi-Fi)',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'DNS-over-HTTPS bawaan melewati blokir DNS ISP Wi-Fi dan memaksa jalur IPv4 agar streaming serta unduhan offline tetap lancar.',
                          style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                        ),
                        const SizedBox(height: 10),
                        GlassSurface(
                          borderRadius: 20,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      gradient: p.brandGradient,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(Icons.dns_rounded,
                                        color: Colors.white, size: 22),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'DNS-over-HTTPS (DoH) Internal',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 14.5,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                        Text(
                                          'Aktif otomatis di Wi-Fi maupun data seluler tanpa VPN',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: p.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: dohOptions.map((opt) {
                                  final selected = theme.dohProvider == opt.$1;
                                  return ChoiceChip(
                                    label: Text(opt.$2),
                                    selected: selected,
                                    selectedColor: p.accent,
                                    labelStyle: TextStyle(
                                      color: selected
                                          ? Colors.white
                                          : p.textPrimary,
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                    onSelected: (_) =>
                                        theme.setDohProvider(opt.$1),
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 12),
                              const Divider(height: 1),
                              SwitchListTile.adaptive(
                                contentPadding: EdgeInsets.zero,
                                activeColor: p.accent,
                                title: Text(
                                  'Paksa Jalur IPv4 (Anti-403 Wi-Fi)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                    color: p.textPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  'Menghindari rute IPv6 router Wi-Fi yang sering ditolak YouTube',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.textSecondary,
                                  ),
                                ),
                                value: theme.forceIpv4,
                                onChanged: theme.setForceIpv4,
                              ),
                              const SizedBox(height: 6),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: p.accentGlow,
                                    side: BorderSide(
                                        color: p.accent.withValues(alpha: 0.5)),
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 11),
                                  ),
                                  onPressed:
                                      _busy ? null : _resetNetworkSession,
                                  icon: const Icon(Icons.refresh_rounded,
                                      size: 18),
                                  label: const Text(
                                      'Segarkan Sesi Jaringan (Reset DNS & Pool)'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),

                        // Section 2: Android TV Mode (ZTE ZXV10 B866F)
                        Text(
                          'Mode Android TV (ZTE ZXV10 B866F)',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        const PlaybackExtras(),
                        const SizedBox(height: 10),
                        GlassSurface(
                          borderRadius: 18,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 10),
                          child: SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            activeColor: p.accent,
                            secondary: Container(
                              padding: const EdgeInsets.all(9),
                              decoration: BoxDecoration(
                                color: p.accent.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Icon(Icons.tv_rounded, color: p.accentGlow),
                            ),
                            title: Text(
                              theme.isTvDevice
                                  ? 'Perangkat Android TV Terdeteksi'
                                  : 'Tampilan Landscape & Remote TV',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                                color: p.textPrimary,
                              ),
                            ),
                            subtitle: Text(
                              theme.isTvDevice
                                  ? 'Mode TV aktif otomatis (Navigasi D-Pad + GPU Hemat Blur)'
                                  : 'Aktifkan layout layar lebar, navigasi D-Pad, & lirik split-screen',
                              style: TextStyle(
                                fontSize: 12,
                                color: p.textSecondary,
                              ),
                            ),
                            value: theme.isTvMode,
                            onChanged: theme.isTvDevice
                                ? null
                                : theme.setTvModeManual,
                          ),
                        ),
                        const SizedBox(height: 22),

                        // Section 3: Theme Switcher
                        Text(
                          'Tema Tampilan',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        GridView.count(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          crossAxisCount: isWide ? 4 : 2,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: isWide ? 1.8 : 1.95,
                          children: [
                            _themeCard(
                              style: AppThemeStyle.obsidianViolet,
                              title: 'Ungu',
                              subtitle: 'Warna bawaan',
                              previewColors: const [
                                Color(0xFF8B5CF6),
                                Color(0xFF6D28D9),
                                Color(0xFF0B0812),
                              ],
                              icon: Icons.auto_awesome_rounded,
                            ),
                            _themeCard(
                              style: AppThemeStyle.amoled,
                              title: 'Ungu AMOLED',
                              subtitle: 'Hitam pekat',
                              previewColors: const [
                                Color(0xFFA855F7),
                                Color(0xFF7E22CE),
                                Color(0xFF000000),
                              ],
                              icon: Icons.palette_rounded,
                            ),
                            _themeCard(
                              style: AppThemeStyle.ocean,
                              title: 'Biru Laut',
                              subtitle: 'Sejuk dan tenang',
                              previewColors: const [
                                Color(0xFF3B82F6),
                                Color(0xFF1D4ED8),
                                Color(0xFF000000),
                              ],
                              icon: Icons.palette_rounded,
                            ),
                            _themeCard(
                              style: AppThemeStyle.emerald,
                              title: 'Hijau Zamrud',
                              subtitle: 'Segar',
                              previewColors: const [
                                Color(0xFF10B981),
                                Color(0xFF047857),
                                Color(0xFF000000),
                              ],
                              icon: Icons.palette_rounded,
                            ),
                            _themeCard(
                              style: AppThemeStyle.rose,
                              title: 'Merah Muda',
                              subtitle: 'Hangat',
                              previewColors: const [
                                Color(0xFFEC4899),
                                Color(0xFFBE185D),
                                Color(0xFF000000),
                              ],
                              icon: Icons.palette_rounded,
                            ),
                            _themeCard(
                              style: AppThemeStyle.sunset,
                              title: 'Jingga Senja',
                              subtitle: 'Cerah',
                              previewColors: const [
                                Color(0xFFF97316),
                                Color(0xFFC2410C),
                                Color(0xFF000000),
                              ],
                              icon: Icons.palette_rounded,
                            ),
                            _themeCard(
                              style: AppThemeStyle.liquidGlass,
                              title: 'Liquid Glass',
                              subtitle: 'Kaca transparan futuristik',
                              previewColors: const [
                                Color(0xFF38BDF8),
                                Color(0xFF8B5CF6),
                                Color(0xFF14112B),
                              ],
                              icon: Icons.water_drop_rounded,
                            ),
                            _themeCard(
                              style: AppThemeStyle.iosDark,
                              title: 'iOS Dark',
                              subtitle: 'Gaya Apple Music gelap',
                              previewColors: const [
                                Color(0xFFFA2D48),
                                Color(0xFF1C1C1E),
                                Color(0xFF000000),
                              ],
                              icon: Icons.phone_iphone_rounded,
                            ),
                            _themeCard(
                              style: AppThemeStyle.iosLight,
                              title: 'iOS Light',
                              subtitle: 'Gaya Apple Music cerah',
                              previewColors: const [
                                Color(0xFFFA2D48),
                                Color(0xFFFFFFFF),
                                Color(0xFFE5E5EA),
                              ],
                              icon: Icons.wb_sunny_rounded,
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),

                        // Section 4: Font Selector
                        Text(
                          'Gaya Font',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        GlassSurface(
                          borderRadius: 18,
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            children: AppFontStyle.values.map((font) {
                              final selected = theme.fontStyle == font;
                              final sampleFamily =
                                  AppTheme.fontFamilyName(font);
                              return ListTile(
                                dense: true,
                                contentPadding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                leading: Icon(
                                  selected
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_off_rounded,
                                  color: selected ? p.accent : p.textSecondary,
                                ),
                                title: Text(
                                  AppTheme.fontDisplayName(font),
                                  style: TextStyle(
                                    fontFamily: sampleFamily,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                    color: p.textPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  font == AppFontStyle.googleSans
                                      ? 'Geometris humanis bersih, tegas & modern — bawaan'
                                      : (font == AppFontStyle.plusJakarta
                                          ? 'Editorial modern berkarakter — nyaman dibaca lama'
                                          : 'Font bawaan sistem Android'),
                                  style: TextStyle(
                                    fontFamily: sampleFamily,
                                    fontSize: 12,
                                    color: p.textSecondary,
                                  ),
                                ),
                                onTap: () => theme.setFontStyle(font),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 22),

                        // Section 5: Anti-Loss Local Storage Vault
                        Text(
                          'Local Storage Anti-Hilang',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Semua favorit, playlist, lirik offline, dan statistik Wrapped dicatat ganda (Hive + Atomic JSON Snapshot) agar tidak hilang saat error atau update.',
                          style:
                              TextStyle(fontSize: 12.5, color: p.textSecondary),
                        ),
                        const SizedBox(height: 10),
                        GlassSurface(
                          borderRadius: 20,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: RustifyPalette.spotifyGreen
                                          .withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                        Icons.verified_user_rounded,
                                        color: RustifyPalette.spotifyGreen),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Vault Lokal Aktif & Terlindungi',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 14.5,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                        Text(
                                          '${library.favorites.length} favorit • ${library.playlists.length} playlist • ${library.storage.cachedLyricsCount} lirik offline • ${wrapped.totalMinutes} mnt Wrapped',
                                          style: TextStyle(
                                              fontSize: 11.5,
                                              color: p.textSecondary),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: p.accent,
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 12),
                                      ),
                                      onPressed:
                                          _busy ? null : _exportToDownloads,
                                      icon: const Icon(Icons.save_alt_rounded,
                                          size: 18),
                                      label: const Text('Backup ke HP'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: p.accentGlow,
                                        side: BorderSide(
                                            color: p.accent
                                                .withValues(alpha: 0.5)),
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 12),
                                      ),
                                      onPressed:
                                          _busy ? null : _restoreFromDownloads,
                                      icon: const Icon(Icons.restore_rounded,
                                          size: 18),
                                      label: const Text('Pulihkan'),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextButton.icon(
                                      onPressed: _copyJsonBackup,
                                      icon: const Icon(Icons.copy_rounded,
                                          size: 16),
                                      label: const Text('Salin JSON'),
                                    ),
                                  ),
                                  Expanded(
                                    child: TextButton.icon(
                                      onPressed: _pasteJsonBackup,
                                      icon: const Icon(Icons.paste_rounded,
                                          size: 16),
                                      label: const Text('Tempel JSON'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        TvFocusable(
                          borderRadius: 18,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const WrappedScreen()),
                            );
                          },
                          child: GlassSurface(
                            borderRadius: 18,
                            customGradient: p.brandGradient,
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                const Icon(Icons.auto_graph_rounded,
                                    color: Colors.white, size: 28),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Buka Rustify Wrapped ${DateTime.now().year}',
                                        style: const TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                        ),
                                      ),
                                      Text(
                                        'Lihat statistik & kepribadian musikmu',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.white
                                              .withValues(alpha: 0.85),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right_rounded,
                                    color: Colors.white),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _themeCard({
    required AppThemeStyle style,
    required String title,
    required String subtitle,
    required List<Color> previewColors,
    required IconData icon,
  }) {
    final theme = context.watch<ThemeProvider>();
    final p = theme.palette;
    final selected = theme.themeStyle == style;

    return TvFocusable(
      borderRadius: 18,
      onTap: () => theme.setThemeStyle(style),
      child: GlassSurface(
        borderRadius: 18,
        borderColor: selected ? p.accent : null,
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: previewColors,
                ),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: Colors.white24),
              ),
              child: Icon(icon, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                      if (selected)
                        Icon(Icons.check_circle_rounded,
                            size: 16, color: p.accent),
                    ],
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: p.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
