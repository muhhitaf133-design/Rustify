import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/theme_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/alive_effects.dart';
import '../widgets/playback_extras.dart';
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
          content: Text('Cache DNS & sesi jaringan berhasil disegarkan.'),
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
        SnackBar(content: Text('Gagal menyimpan cadangan: $e')),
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
            'Dipulihkan: ${res['playlists']} playlist, ${res['favorites']} favorit, ${res['songs']} lagu.',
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
      const SnackBar(content: Text('Data JSON cadangan disalin ke clipboard.')),
    );
  }

  Future<void> _pasteJsonBackup() async {
    final p = context.read<ThemeProvider>().palette;
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surfaceElevated,
        title: const Text('Tempel JSON Cadangan'),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: 'Tempel isi Rustify_Backup_Data.json...',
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
            'Dipulihkan ${res['playlists']} playlist & ${res['favorites']} favorit.',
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

  Widget _sectionLabel(String text, RustifyPalette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
          color: p.textSecondary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final p = theme.palette;
    final library = context.watch<LibraryProvider>();
    final wrapped = library.wrappedSummary;
    final width = MediaQuery.of(context).size.width;
    final isWide = width >= 820 || theme.isTvMode;

    const dohOptions = [
      ('auto', 'Auto'),
      ('cloudflare', '1.1.1.1'),
      ('google', '8.8.8.8'),
      ('system', 'Sistem'),
    ];

    final themes = <(AppThemeStyle, String, Color, Color)>[
      (AppThemeStyle.obsidianViolet, 'Obsidian', const Color(0xFF0A0B0E), const Color(0xFF8B5CF6)),
      (AppThemeStyle.amoled, 'AMOLED', const Color(0xFF000000), const Color(0xFFA855F7)),
      (AppThemeStyle.ocean, 'Biru Laut', const Color(0xFF060B14), const Color(0xFF3B82F6)),
      (AppThemeStyle.emerald, 'Zamrud', const Color(0xFF06110D), const Color(0xFF10B981)),
      (AppThemeStyle.rose, 'Mawar', const Color(0xFF12070D), const Color(0xFFEC4899)),
      (AppThemeStyle.sunset, 'Senja', const Color(0xFF130B06), const Color(0xFFF97316)),
      (AppThemeStyle.liquidGlass, 'Liquid Glass', const Color(0xFF0F172A), const Color(0xFF38BDF8)),
      (AppThemeStyle.iosDark, 'Gelap Klasik', const Color(0xFF111215), const Color(0xFFFA2D48)),
      (AppThemeStyle.iosLight, 'Terang', const Color(0xFFF5F5F7), const Color(0xFFFA2D48)),
    ];

    Widget rowDivider() => Divider(
          height: 1,
          thickness: 0.7,
          color: p.border,
          indent: 16,
          endIndent: 16,
        );

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: Column(
          children: [
            // Clean Editorial Header
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 16, 6),
              child: Row(
                children: [
                  TactileScale(
                    scaleDown: 0.92,
                    child: TvFocusable(
                      borderRadius: 999,
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: p.surfaceElevated,
                          shape: BoxShape.circle,
                          border: Border.all(color: p.border, width: 0.75),
                        ),
                        child: Icon(
                          Icons.arrow_back_rounded,
                          size: 20,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Pengaturan',
                      style: TextStyle(
                        fontSize: 25,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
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
                  constraints:
                      BoxConstraints(maxWidth: isWide ? 780 : double.infinity),
                  child: ListView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
                    children: [
                      // 1. Pemutaran & Audio
                      _sectionLabel('Pemutaran & Audio', p),
                      const PlaybackExtras(),
                      const SizedBox(height: 22),

                      // 2. Tema & Tampilan
                      _sectionLabel('Tema & Tampilan', p),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.surfaceElevated,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: p.border, width: 0.75),
                        ),
                        child: Column(
                          children: [
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: themes.length,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: isWide ? 3 : 3,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                                mainAxisExtent: 64,
                              ),
                              itemBuilder: (_, idx) {
                                final (style, label, bgCol, accentCol) =
                                    themes[idx];
                                final selected = theme.themeStyle == style;
                                return TactileScale(
                                  scaleDown: 0.95,
                                  child: TvFocusable(
                                    borderRadius: 12,
                                    onTap: () => theme.setThemeStyle(style),
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 180),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: selected
                                            ? accentCol.withValues(alpha: 0.14)
                                            : p.bg.withValues(alpha: 0.55),
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: selected ? accentCol : p.border,
                                          width: selected ? 1.3 : 0.7,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 24,
                                            height: 24,
                                            decoration: BoxDecoration(
                                              color: bgCol,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: Colors.white
                                                    .withValues(alpha: 0.22),
                                                width: 1,
                                              ),
                                            ),
                                            alignment: Alignment.center,
                                            child: Container(
                                              width: 9,
                                              height: 9,
                                              decoration: BoxDecoration(
                                                color: accentCol,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: selected
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                                color: p.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                            rowDivider(),
                            // Android TV / Layar Lebar row
                            TvFocusable(
                              borderRadius: 12,
                              onTap: theme.isTvDevice
                                  ? null
                                  : () => theme
                                      .setTvModeManual(!theme.isTvMode),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                    4, 12, 4, 2),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.tv_rounded,
                                      size: 20,
                                      color: p.textSecondary,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Mode Android TV & Remote',
                                            style: TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w600,
                                              color: p.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            theme.isTvDevice
                                                ? 'Aktif otomatis di perangkat TV'
                                                : 'Layout landscape + navigasi kursor D-Pad',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: p.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Switch.adaptive(
                                      value: theme.isTvMode,
                                      activeTrackColor: p.accent,
                                      activeColor: Colors.white,
                                      onChanged: theme.isTvDevice
                                          ? null
                                          : theme.setTvModeManual,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      // 3. Tipografi
                      _sectionLabel('Tipografi', p),
                      Container(
                        decoration: BoxDecoration(
                          color: p.surfaceElevated,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: p.border, width: 0.75),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (var i = 0;
                                i < AppFontStyle.values.length;
                                i++) ...[
                              if (i > 0) rowDivider(),
                              Builder(builder: (_) {
                                final font = AppFontStyle.values[i];
                                final selected = theme.fontStyle == font;
                                final sampleFamily =
                                    AppTheme.fontFamilyName(font);
                                final tag = font == AppFontStyle.googleSans
                                    ? 'Bawaan • Presisi & bersih'
                                    : (font == AppFontStyle.plusJakarta
                                        ? 'Editorial modern'
                                        : 'Default perangkat');
                                return TvFocusable(
                                  borderRadius: 12,
                                  onTap: () => theme.setFontStyle(font),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 13),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                AppTheme.fontDisplayName(font),
                                                style: TextStyle(
                                                  fontFamily: sampleFamily,
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w600,
                                                  color: p.textPrimary,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                tag,
                                                style: TextStyle(
                                                  fontFamily: sampleFamily,
                                                  fontSize: 12,
                                                  color: p.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          selected
                                              ? Icons.check_circle_rounded
                                              : Icons.circle_outlined,
                                          size: 20,
                                          color: selected
                                              ? p.accent
                                              : p.textSecondary
                                                  .withValues(alpha: 0.4),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      // 4. Jaringan & DNS
                      _sectionLabel('Jaringan & DNS', p),
                      Container(
                        decoration: BoxDecoration(
                          color: p.surfaceElevated,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: p.border, width: 0.75),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 14, 16, 14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'DNS-over-HTTPS (DoH)',
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w600,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        'Aktif tanpa VPN',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: BoxDecoration(
                                      color: p.bg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                          color: p.border, width: 0.7),
                                    ),
                                    child: Row(
                                      children: [
                                        for (var i = 0;
                                            i < dohOptions.length;
                                            i++) ...[
                                          if (i > 0) const SizedBox(width: 3),
                                          Expanded(
                                            child: Builder(builder: (_) {
                                              final opt = dohOptions[i];
                                              final selected =
                                                  theme.dohProvider == opt.$1;
                                              return TvFocusable(
                                                borderRadius: 9,
                                                onTap: () => theme
                                                    .setDohProvider(opt.$1),
                                                child: AnimatedContainer(
                                                  duration: const Duration(
                                                      milliseconds: 180),
                                                  padding:
                                                      const EdgeInsets
                                                          .symmetric(
                                                          vertical: 8),
                                                  alignment: Alignment.center,
                                                  decoration: BoxDecoration(
                                                    color: selected
                                                        ? (p.isLight
                                                            ? p.textPrimary
                                                            : Colors.white)
                                                        : Colors.transparent,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            9),
                                                  ),
                                                  child: Text(
                                                    opt.$2,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 12.2,
                                                      fontWeight: selected
                                                          ? FontWeight.w700
                                                          : FontWeight.w500,
                                                      color: selected
                                                          ? (p.isLight
                                                              ? Colors.white
                                                              : const Color(
                                                                  0xFF0E1014))
                                                          : p.textSecondary,
                                                    ),
                                                  ),
                                                ),
                                              );
                                            }),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            rowDivider(),
                            TvFocusable(
                              borderRadius: 12,
                              onTap: () =>
                                  theme.setForceIpv4(!theme.forceIpv4),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 12),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Paksa Jalur IPv4',
                                            style: TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w600,
                                              color: p.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'Mencegah error 403 di router Wi-Fi IPv6',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: p.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Switch.adaptive(
                                      value: theme.forceIpv4,
                                      activeTrackColor: p.accent,
                                      activeColor: Colors.white,
                                      onChanged: theme.setForceIpv4,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            rowDivider(),
                            TvFocusable(
                              borderRadius: 12,
                              onTap: _busy ? null : _resetNetworkSession,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 14),
                                child: Row(
                                  children: [
                                    Icon(Icons.refresh_rounded,
                                        size: 19, color: p.accent),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        'Segarkan sesi DNS & koneksi',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ),
                                    if (_busy)
                                      const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    else
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: p.textSecondary
                                            .withValues(alpha: 0.6),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      // 5. Penyimpanan & Cadangan
                      _sectionLabel('Penyimpanan & Cadangan', p),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: p.surfaceElevated,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: p.border, width: 0.75),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.shield_outlined,
                                  size: 20,
                                  color: RustifyPalette.spotifyGreen,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Penyimpanan Lokal Terlindungi',
                                        style: TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w600,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${library.favorites.length} favorit • ${library.playlists.length} playlist • ${library.storage.cachedLyricsCount} lirik • ${wrapped.totalMinutes} mnt',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          color: p.textSecondary,
                                        ),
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
                                  child: TactileScale(
                                    scaleDown: 0.97,
                                    child: TvFocusable(
                                      borderRadius: 12,
                                      onTap: _busy ? null : _exportToDownloads,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 11),
                                        decoration: BoxDecoration(
                                          color: p.isLight
                                              ? p.textPrimary
                                              : Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.save_alt_rounded,
                                              size: 17,
                                              color: p.isLight
                                                  ? Colors.white
                                                  : const Color(0xFF0E1014),
                                            ),
                                            const SizedBox(width: 7),
                                            Text(
                                              'Ekspor Cadangan',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: p.isLight
                                                    ? Colors.white
                                                    : const Color(0xFF0E1014),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TactileScale(
                                    scaleDown: 0.97,
                                    child: TvFocusable(
                                      borderRadius: 12,
                                      onTap:
                                          _busy ? null : _restoreFromDownloads,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 11),
                                        decoration: BoxDecoration(
                                          color: p.bg,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                              color: p.border, width: 0.8),
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.restore_rounded,
                                              size: 17,
                                              color: p.textPrimary,
                                            ),
                                            const SizedBox(width: 7),
                                            Text(
                                              'Pulihkan',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: p.textPrimary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TvFocusable(
                                    borderRadius: 10,
                                    onTap: _copyJsonBackup,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 8),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.copy_rounded,
                                              size: 15, color: p.textSecondary),
                                          const SizedBox(width: 6),
                                          Text(
                                            'Salin JSON',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w500,
                                              color: p.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: TvFocusable(
                                    borderRadius: 10,
                                    onTap: _pasteJsonBackup,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 8),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.paste_rounded,
                                              size: 15, color: p.textSecondary),
                                          const SizedBox(width: 6),
                                          Text(
                                            'Tempel JSON',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w500,
                                              color: p.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Compact Wrapped Link Row (no AI gradient slab)
                      TactileScale(
                        scaleDown: 0.985,
                        child: TvFocusable(
                          borderRadius: 16,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const WrappedScreen()),
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 14),
                            decoration: BoxDecoration(
                              color: p.surfaceElevated,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: p.border, width: 0.75),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.auto_graph_rounded,
                                    color: p.accent, size: 21),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'Rustify Wrapped ${DateTime.now().year}',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${wrapped.totalMinutes} mnt',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: p.textSecondary,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: p.textSecondary.withValues(alpha: 0.6),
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
            ),
          ],
        ),
      ),
    );
  }
}
