import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ytm_rust_player/src/rust/api/youtube.dart' as rust_yt;
import '../models/song.dart';
import '../providers/equalizer_provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../services/artwork_palette.dart';
import '../services/iptv.dart';
import '../theme/app_theme.dart';
import '../widgets/alive_effects.dart';
import '../widgets/glass_surface.dart';
import '../widgets/tv_focusable.dart';
import '../widgets/mini_player.dart';
import '../widgets/song_tile.dart';
import '../widgets/spotify_import_sheet.dart';
import 'detect_music_screen.dart';
import 'artist_screen.dart';
import 'quran_screen.dart';
import 'spotify_account_screen.dart';
import 'tools_extra.dart';
import '../widgets/cast_button.dart';
import 'mix_screen.dart';
import 'tv_channels_screen.dart';
import 'equalizer_screen.dart';
import 'playlist_detail_screen.dart';
import 'settings_screen.dart';
import 'wrapped_screen.dart';

class _MoodTile {
  final String title;
  final String subtitle;
  final String query;
  final IconData icon;
  final List<Color> colors;

  const _MoodTile({
    required this.title,
    required this.subtitle,
    required this.query,
    required this.icon,
    required this.colors,
  });
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  final Set<int> _visited = {0};
  int _offlineFilter = 0; // 0 = Semua, 1 = Unduhan Rustify, 2 = Musik Perangkat

  String _selectedGenre = 'Top Hits Indonesia';
  bool _loadingDiscover = true;
  String? _discoverError;
  List<Song> _discoverSongs = [];

  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _suggestDebounce;
  List<String> _suggestions = [];
  List<Song> _searchResults = [];
  bool _searching = false;
  String? _searchError;

  static const List<String> _genres = [
    'Top Hits Indonesia',
    'Pop Global Hits',
    'Indie Indonesia',
    'Lo-Fi Chill Beats',
    'Rock Alternatif',
    'R&B & Soul',
    'K-Pop Hits',
    'Akustik Santai',
  ];

  static const List<String> _popularArtists = [
    'Rizky Febian',
    'Tulus',
    'Bernadya',
    'Hindia',
    'The 1975',
    'Nadin Amizah',
    'Billie Eilish',
    'Arctic Monkeys',
  ];

  static const List<String> _trendingSearches = [
    'Alamak Rizky Febian',
    'About You The 1975',
    'Bernadya Satu Bulan',
    'Hindia Evaluasi',
    'Tulus Hati Hati di Jalan',
    'Lofi Study Beats',
  ];

  static const List<_MoodTile> _exploreCategories = [
    _MoodTile(
      title: 'Pop Indonesia',
      subtitle: 'Hits tanah air',
      query: 'Pop Indonesia Terbaru',
      icon: Icons.music_note_rounded,
      colors: [Color(0xFF7C3AED), Color(0xFF3B0764)],
    ),
    _MoodTile(
      title: 'Galau & Akustik',
      subtitle: 'Lagu tenang malam',
      query: 'Lagu Galau Akustik Indonesia',
      icon: Icons.nightlight_round,
      colors: [Color(0xFF2563EB), Color(0xFF1E3A8A)],
    ),
    _MoodTile(
      title: 'Indie & Folk',
      subtitle: 'Hindia, Nadin, Fourtwnty',
      query: 'Indie Indonesia Chill',
      icon: Icons.park_rounded,
      colors: [Color(0xFF059669), Color(0xFF064E3B)],
    ),
    _MoodTile(
      title: 'Lo-Fi Beats',
      subtitle: 'Fokus tanpa vokal',
      query: 'Lofi Hip Hop Beats',
      icon: Icons.coffee_rounded,
      colors: [Color(0xFFD97706), Color(0xFF78350F)],
    ),
    _MoodTile(
      title: 'Rock & Alt',
      subtitle: 'The 1975, Arctic Monkeys',
      query: 'Alternative Rock Hits',
      icon: Icons.electric_bolt_rounded,
      colors: [Color(0xFFDC2626), Color(0xFF7F1D1D)],
    ),
    _MoodTile(
      title: 'R&B Malam',
      subtitle: 'Smooth & soulful',
      query: 'R&B Chill Hits',
      icon: Icons.auto_awesome_rounded,
      colors: [Color(0xFF9333EA), Color(0xFF4C1D95)],
    ),
    _MoodTile(
      title: 'K-Pop Hits',
      subtitle: 'Chart Korea terbaru',
      query: 'K-Pop Top Hits',
      icon: Icons.star_rounded,
      colors: [Color(0xFFEC4899), Color(0xFF831843)],
    ),
    _MoodTile(
      title: 'Workout & EDM',
      subtitle: 'Energi penuh',
      query: 'EDM Workout Hits',
      icon: Icons.fitness_center_rounded,
      colors: [Color(0xFF0891B2), Color(0xFF164E63)],
    ),
  ];

  @override
  void initState() {
    super.initState();
    _loadDiscover(_selectedGenre);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final lib = context.read<LibraryProvider>();
      warmTopOnlineSongs(lib.recentlyPlayed);
      lib.scanLocalDeviceAudio(
        requestPermission: false,
      );
    });
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 11) return 'Selamat Pagi';
    if (hour < 15) return 'Selamat Siang';
    if (hour < 18) return 'Selamat Sore';
    return 'Selamat Malam';
  }

  static const List<(String, String)> _dailyQuotes = [
    ('Musik mulai di mana kata-kata berhenti.', 'Hans Christian Andersen'),
    ('Satu lagu yang tepat bisa mengubah suasana satu hari.', 'Anonim'),
    ('Pelan-pelan saja, yang penting tetap berjalan.', 'Anonim'),
    ('Tanpa musik, hidup terasa seperti sebuah kesalahan.', 'Friedrich Nietzsche'),
    ('Dengarkan baik-baik; sering kali ketenangan ada di jeda antar nada.', 'Anonim'),
    ('Hari yang berat tetap pantas ditutup dengan lagu yang lembut.', 'Anonim'),
    ('Hal kecil yang dilakukan konsisten jauh lebih kuat dari niat besar sesaat.', 'Anonim'),
    ('Setiap orang punya ritmenya sendiri, tidak perlu terburu-buru.', 'Anonim'),
    ('Nada yang sederhana paling lama tinggal di ingatan.', 'Anonim'),
    ('Istirahat juga bagian dari kemajuan.', 'Anonim'),
    ('Biar suara yang bekerja saat pikiran sedang penuh.', 'Anonim'),
    ('Mulai dari yang ada, lakukan dengan tenang.', 'Anonim'),
    ('Lagu lama selalu tahu cara membawa pulang perasaan.', 'Anonim'),
    ('Fokus pada langkah hari ini; sisanya menyusul.', 'Anonim'),
  ];

  (String, String) _todayQuote() {
    final now = DateTime.now();
    final dayOfYear = now.difference(DateTime(now.year, 1, 1)).inDays;
    return _dailyQuotes[dayOfYear % _dailyQuotes.length];
  }

  Future<void> _loadDiscover(String genre) async {
    setState(() {
      _selectedGenre = genre;
      _loadingDiscover = true;
      _discoverError = null;
    });

    try {
      final library = context.read<LibraryProvider>();
      var items = await rust_yt.searchMusic(query: genre);
      if (items.isEmpty) {
        items = await rust_yt.searchMusic(query: 'music hits 2025');
      }
      if (!mounted) return;
      final songs = items
          .map(
            (item) => Song.fromRust(
              item,
              localPath: library.storage.getLocalPath(item.id),
            ),
          )
          .toList();
      setState(() {
        _discoverSongs = songs;
        _loadingDiscover = false;
      });
      warmTopOnlineSongs(songs);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _discoverError = e.toString();
        _loadingDiscover = false;
      });
    }
  }

  Future<void> _quickPlayMix(String query, String label) async {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Memuat mix "$label"...')),
    );
    try {
      final library = context.read<LibraryProvider>();
      final player = context.read<PlayerProvider>();
      final items = await rust_yt.searchMusic(query: query);
      if (!mounted) return;
      if (items.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tidak ditemukan lagu untuk mix ini.')),
        );
        return;
      }
      final songs = items
          .map((i) =>
              Song.fromRust(i, localPath: library.storage.getLocalPath(i.id)))
          .toList();
      await player.playSongs(songs);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memuat mix: $e')),
      );
    }
  }

  void _onSearchTextChanged(String text) {
    _suggestDebounce?.cancel();
    if (text.trim().isEmpty) {
      setState(() {
        _suggestions = [];
        _searchResults = [];
        _searchError = null;
      });
      return;
    }

    _suggestDebounce = Timer(const Duration(milliseconds: 320), () async {
      try {
        final sugs = await rust_yt.getSearchSuggestions(query: text);
        if (!mounted) return;
        setState(() => _suggestions = sugs.take(6).toList());
      } catch (_) {}
    });
  }

  List<rust_yt.ArtistInfo> _artists = [];
  String _artistQuery = '';

  Future<void> _performSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    FocusScope.of(context).unfocus();
    if (openSpotifyKeyword(context, trimmed)) return;
    _searchCtrl.text = trimmed;
    setState(() {
      _tabIndex = 1;
      _searching = true;
      _searchError = null;
      _suggestions = [];
    });

    try {
      final library = context.read<LibraryProvider>();
      await library.recordSearch(trimmed);
      // Artis dimuat terpisah agar hasil lagu tidak ikut menunggu.
      _artistQuery = trimmed;
      _artists = [];
      rust_yt.searchArtists(query: trimmed).then((found) {
        if (mounted && _artistQuery == trimmed) {
          setState(() => _artists = found);
        }
      }).catchError((_) {});
      final items = await rust_yt.searchMusic(query: trimmed);
      if (!mounted) return;
      final songs = items
          .map(
            (item) => Song.fromRust(
              item,
              localPath: library.storage.getLocalPath(item.id),
            ),
          )
          .toList();
      setState(() {
        _searchResults = songs;
        _searching = false;
      });
      warmTopOnlineSongs(songs);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searchError = e.toString();
        _searching = false;
      });
    }
  }

  KeyEventResult _handleTvMediaKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final player = context.read<PlayerProvider>();
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      player.togglePlayPause();
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaPlay && !player.isPlaying) {
      player.togglePlayPause();
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaPause && player.isPlaying) {
      player.togglePlayPause();
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaTrackNext) {
      player.skipToNext();
      return KeyEventResult.handled;
    } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      player.skipToPrevious();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildTvSidebar(RustifyPalette p) {
    return Container(
      width: 210,
      decoration: BoxDecoration(
        color: p.surface.withValues(alpha: 0.94),
        border: Border(
          right: BorderSide(color: p.border, width: 0.85),
        ),
      ),
      child: SafeArea(
        right: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 14, 14),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Image.asset(
                      'assets/images/logo_rustify.png',
                      width: 36,
                      height: 36,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Rustify',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                            color: p.textPrimary,
                          ),
                        ),
                        Text(
                          'ANDROID TV',
                          style: TextStyle(
                            fontSize: 9.5,
                            letterSpacing: 1.4,
                            fontWeight: FontWeight.w700,
                            color: p.accentGlow,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.border),
            const SizedBox(height: 8),
            _tvNavItem(0, Icons.home_rounded, 'Beranda', p, autofocus: true),
            _tvNavItem(1, Icons.search_rounded, 'Cari Lagu', p),
            _tvNavItem(2, Icons.library_music_rounded, 'Koleksi', p),
            _tvNavItem(3, Icons.download_for_offline_rounded, 'Offline', p),
            _tvNavItem(4, Icons.grid_view_rounded, 'Alat & TV', p),
            const Spacer(),
            Divider(height: 1, color: p.border),
            const SizedBox(height: 4),
            _tvShortcutItem(
              Icons.live_tv_rounded,
              'Siaran TV Live',
              p,
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const TvChannelsScreen()),
              ),
              trailing: const PulsingLiveDot(size: 7),
            ),
            _tvShortcutItem(
              Icons.equalizer_rounded,
              'Equalizer',
              p,
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const EqualizerScreen()),
              ),
            ),
            _tvShortcutItem(
              Icons.auto_graph_rounded,
              'Wrapped',
              p,
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const WrappedScreen()),
              ),
            ),
            _tvShortcutItem(
              Icons.settings_rounded,
              'DNS, Font & TV',
              p,
              () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  Widget _tvNavItem(
    int idx,
    IconData icon,
    String label,
    RustifyPalette p, {
    bool autofocus = false,
  }) {
    final selected = _tabIndex == idx;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: TvFocusable(
        autofocus: autofocus,
        borderRadius: 12,
        onTap: () => setState(() => _tabIndex = idx),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? p.accent.withValues(alpha: p.isLight ? 0.14 : 0.20)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: selected
                ? Border.all(
                    color: p.accent.withValues(alpha: 0.42),
                    width: 0.85,
                  )
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 18,
                decoration: BoxDecoration(
                  color: selected ? p.accentGlow : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 9),
              Icon(
                icon,
                size: 20,
                color: selected ? p.accentGlow : p.textSecondary,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.8,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? p.textPrimary : p.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tvShortcutItem(
    IconData icon,
    String label,
    RustifyPalette p,
    VoidCallback onTap, {
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: TvFocusable(
        borderRadius: 12,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              Icon(icon, size: 18, color: p.accentGlow),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.textSecondary,
                  ),
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeProv = context.watch<ThemeProvider>();
    final p = themeProv.palette;
    final isWideTv =
        themeProv.isTvMode || MediaQuery.of(context).size.width >= 820;

    // Tab dibangun saat pertama dibuka (hemat RAM & CPU). Tab tersembunyi
    // dikeluarkan dari fokus supaya remote tidak lari ke tombol tak terlihat.
    _visited.add(_tabIndex);
    final tabs = [
      _buildDiscoverTab,
      _buildSearchTab,
      _buildLibraryTab,
      _buildOfflineTab,
      _buildToolsTab,
    ];
    final bodyStack = IndexedStack(
      index: _tabIndex,
      children: [
        for (var i = 0; i < tabs.length; i++)
          ExcludeFocus(
            excluding: i != _tabIndex,
            child: _visited.contains(i) ? tabs[i]() : const SizedBox.shrink(),
          ),
      ],
    );

    Widget ambientBackdrop(Widget content) {
      return ValueListenableBuilder<Color?>(
        valueListenable: ArtworkPaletteService.activeColor,
        child: content,
        builder: (context, artColor, child) {
          final baseColor = artColor ?? p.accent;
          final topAlpha = p.isLight
              ? (artColor != null ? 0.12 : 0.06)
              : (artColor != null ? 0.25 : 0.12);
          final midAlpha = topAlpha * 0.34;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 650),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.34, 0.72, 1.0],
                colors: [
                  Color.alphaBlend(baseColor.withValues(alpha: topAlpha), p.bg),
                  Color.alphaBlend(baseColor.withValues(alpha: midAlpha), p.bg),
                  p.bg,
                  p.bg,
                ],
              ),
            ),
            child: child,
          );
        },
      );
    }

    if (isWideTv) {
      return Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _handleTvMediaKey,
        child: Scaffold(
          body: ambientBackdrop(
            Row(
              children: [
                FocusTraversalGroup(
                  policy: WidgetOrderTraversalPolicy(),
                  child: _buildTvSidebar(p),
                ),
                Expanded(
                  child: FocusTraversalGroup(
                    policy: WidgetOrderTraversalPolicy(),
                    child: SafeArea(
                      left: false,
                      child: Column(
                        children: [
                          Expanded(child: bodyStack),
                          const MiniPlayer(),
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

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleTvMediaKey,
      child: Scaffold(
        body: ambientBackdrop(
          SafeArea(
            child: Column(
              children: [
                Expanded(child: bodyStack),
                const MiniPlayer(),
              ],
            ),
          ),
        ),
        bottomNavigationBar: _buildAdaptiveNavBar(p),
      ),
    );
  }

  Widget _buildQuickActions(RustifyPalette p) {
    final library = context.read<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final messenger = ScaffoldMessenger.of(context);
    void shuffle(List<Song> songs, String empty) {
      if (songs.isEmpty) {
        messenger.showSnackBar(SnackBar(content: Text(empty)));
        return;
      }
      player.playSongs([...songs]..shuffle(), initialIndex: 0);
    }

    Widget actionPill({
      required String label,
      required VoidCallback onTap,
      Widget? leading,
      IconData? icon,
      Color? accentBorder,
    }) {
      return TactileScale(
        scaleDown: 0.95,
        child: TvFocusable(
          borderRadius: 999,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: p.surface.withValues(alpha: p.isLight ? 0.85 : 0.72),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: accentBorder ?? p.border,
                width: 0.7,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leading != null) ...[
                  leading,
                  const SizedBox(width: 7),
                ] else if (icon != null) ...[
                  Icon(icon, size: 15, color: p.textSecondary),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.2,
                    fontWeight: FontWeight.w500,
                    color: p.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final pills = <Widget>[
      actionPill(
        label: 'Siaran TV',
        leading: const PulsingLiveDot(size: 7),
        accentBorder: const Color(0xFFEF4444).withValues(alpha: 0.35),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const TvChannelsScreen()),
        ),
      ),
      actionPill(
        icon: Icons.auto_awesome_motion_rounded,
        label: 'Mix Harian',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const MixScreen()),
        ),
      ),
      actionPill(
        icon: Icons.library_music_rounded,
        label: 'Impor Spotify',
        accentBorder: RustifyPalette.spotifyGreen.withValues(alpha: 0.32),
        onTap: () => showSpotifyImportSheet(context),
      ),
      actionPill(
        icon: Icons.menu_book_rounded,
        label: 'Murottal',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const QuranScreen()),
        ),
      ),
      actionPill(
        icon: Icons.radio_rounded,
        label: 'Radio',
        onTap: () {
          final seedPool = library.recentlyPlayed
              .where((s) => !s.id.startsWith('local_'))
              .toList();
          final fallbackPool = _discoverSongs
              .where((s) => !s.id.startsWith('local_'))
              .toList();
          final seed = seedPool.isNotEmpty
              ? seedPool.first
              : (fallbackPool.isNotEmpty ? fallbackPool.first : null);
          if (seed == null) {
            messenger.showSnackBar(
                const SnackBar(content: Text('Putar satu lagu dulu')));
            return;
          }
          startSongRadio(seed, player, library, messenger);
        },
      ),
      actionPill(
        icon: Icons.new_releases_rounded,
        label: 'Rilis baru',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const NewReleasesScreen()),
        ),
      ),
      actionPill(
        icon: Icons.favorite_rounded,
        label: 'Acak favorit',
        onTap: () => shuffle(library.favorites, 'Belum ada favorit'),
      ),
      actionPill(
        icon: Icons.offline_pin_rounded,
        label: 'Acak offline',
        onTap: () =>
            shuffle(library.allOfflineSongs, 'Belum ada lagu offline'),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SizedBox(
        height: 34,
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          scrollDirection: Axis.horizontal,
          itemCount: pills.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, idx) => pills[idx],
        ),
      ),
    );
  }

  Widget _buildToolsTab() {
    final p = context.select<ThemeProvider, RustifyPalette>((t) => t.palette);
    final width = MediaQuery.of(context).size.width;
    final cols = width >= 820 ? 3 : 2;

    Widget toolCard({
      required IconData icon,
      required String title,
      required String subtitle,
      required Color badgeColor,
      required VoidCallback onTap,
    }) {
      return TactileScale(
        scaleDown: 0.96,
        child: TvFocusable(
          borderRadius: 16,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surfaceElevated,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: p.border, width: 0.75),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: p.isLight ? 0.14 : 0.18),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, color: badgeColor, size: 21),
                ),
                const SizedBox(height: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final cards = <Widget>[
      toolCard(
        icon: Icons.menu_book_rounded,
        title: 'Murottal Al-Quran',
        subtitle: 'Putar & simpan surah',
        badgeColor: const Color(0xFF10B981),
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const QuranScreen())),
      ),
      toolCard(
        icon: Icons.cast_rounded,
        title: 'Google Cast',
        subtitle: 'Kirim ke layar TV / speaker',
        badgeColor: const Color(0xFF38BDF8),
        onTap: () => showCastPicker(context),
      ),
      toolCard(
        icon: Icons.graphic_eq_rounded,
        title: 'Deteksi Musik',
        subtitle: 'Kenali lagu di sekitar',
        badgeColor: const Color(0xFF8B5CF6),
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const DetectMusicScreen())),
      ),
      toolCard(
        icon: Icons.tune_rounded,
        title: 'Equalizer',
        subtitle: 'Bass boost & preset suara',
        badgeColor: const Color(0xFFF59E0B),
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const EqualizerScreen())),
      ),
      toolCard(
        icon: Icons.auto_awesome_rounded,
        title: 'Rustify Wrapped',
        subtitle: 'Statistik & streak dengar',
        badgeColor: const Color(0xFFEC4899),
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const WrappedScreen())),
      ),
      toolCard(
        icon: Icons.account_circle_rounded,
        title: 'Akun Spotify',
        subtitle: 'Impor playlist otomatis',
        badgeColor: RustifyPalette.spotifyGreen,
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const SpotifyAccountScreen())),
      ),
      toolCard(
        icon: Icons.palette_outlined,
        title: 'Tema, Font & TV',
        subtitle: 'Google Sans, DNS & Backup',
        badgeColor: p.accent,
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
      ),
      toolCard(
        icon: Icons.link_rounded,
        title: 'Persingkat URL',
        subtitle: 'Buat tautan pendek cepat',
        badgeColor: const Color(0xFF60A5FA),
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const ShortenerScreen())),
      ),
      toolCard(
        icon: Icons.qr_code_2_rounded,
        title: 'QR Generator',
        subtitle: 'Buat kode QR instan',
        badgeColor: const Color(0xFFA78BFA),
        onTap: () => Navigator.push(
            context, MaterialPageRoute(builder: (_) => const QrScreen())),
      ),
    ];

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Text(
          'Alat & Hiburan',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Siaran TV otomatis, audio engine, & utilitas pilihan',
          style: TextStyle(fontSize: 12.5, color: p.textSecondary),
        ),
        const SizedBox(height: 14),
        TactileScale(
          scaleDown: 0.982,
          child: TvFocusable(
            borderRadius: 18,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TvChannelsScreen()),
            ),
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.surfaceElevated,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.35),
                  width: 0.9,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.live_tv_rounded,
                      color: Color(0xFFEF4444),
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Siaran TV Langsung',
                              style: TextStyle(
                                color: p.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const RepaintBoundary(
                              child: PulsingLiveDot(size: 7),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${officialChannels.length} saluran nasional, berita, olahraga, religi & dunia • tanpa config',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: p.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'Tonton',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: cards.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 118,
          ),
          itemBuilder: (_, idx) => cards[idx],
        ),
      ],
    );
  }

  Widget _buildAdaptiveNavBar(RustifyPalette p) {
    return ValueListenableBuilder<Color?>(
      valueListenable: ArtworkPaletteService.activeColor,
      builder: (context, artColor, _) {
        final activeColor = artColor ?? p.accent;
        return Container(
          decoration: BoxDecoration(
            color: p.navBg.withValues(alpha: p.isLight ? 0.96 : 0.94),
            border: Border(
              top: BorderSide(
                color: p.border,
                width: 0.65,
              ),
            ),
          ),
          child: NavigationBarTheme(
            data: NavigationBarThemeData(
              height: 66,
              labelTextStyle: WidgetStateProperty.resolveWith((states) {
                final selected = states.contains(WidgetState.selected);
                return TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  letterSpacing: 0.1,
                  color: selected ? p.textPrimary : p.textSecondary,
                );
              }),
            ),
            child: NavigationBar(
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              indicatorColor:
                  activeColor.withValues(alpha: p.isLight ? 0.15 : 0.22),
              selectedIndex: _tabIndex,
              onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
              destinations: [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined, color: p.textSecondary),
                  selectedIcon: Icon(Icons.home_rounded, color: p.textPrimary),
                  label: 'Beranda',
                ),
                NavigationDestination(
                  icon: Icon(Icons.search_rounded, color: p.textSecondary),
                  selectedIcon: Icon(Icons.search_rounded, color: p.textPrimary),
                  label: 'Cari',
                ),
                NavigationDestination(
                  icon: Icon(Icons.library_music_outlined,
                      color: p.textSecondary),
                  selectedIcon:
                      Icon(Icons.library_music_rounded, color: p.textPrimary),
                  label: 'Koleksi',
                ),
                NavigationDestination(
                  icon: Icon(Icons.download_for_offline_outlined,
                      color: p.textSecondary),
                  selectedIcon: Icon(Icons.download_for_offline_rounded,
                      color: p.textPrimary),
                  label: 'Offline',
                ),
                NavigationDestination(
                  icon: Icon(Icons.grid_view_outlined, color: p.textSecondary),
                  selectedIcon:
                      Icon(Icons.grid_view_rounded, color: p.textPrimary),
                  label: 'Tools',
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // =========================================================
  // TAB 0: BERANDA (Editorial Anti-AI-Slop + Live Feedback)
  // =========================================================
  Widget _buildDiscoverTab() {
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final activeSong =
        context.select<PlayerProvider, Song?>((pl) => pl.currentSong);
    final isPlaying = context.select<PlayerProvider, bool>((pl) => pl.isPlaying);
    final eqEnabled =
        context.select<EqualizerProvider, bool>((eq) => eq.eqEnabled);
    final p = context.watch<ThemeProvider>().palette;
    final recent = library.recentlyPlayed;
    final wrapped = library.wrappedSummary;
    final width = MediaQuery.of(context).size.width;
    final quickSource = recent.isNotEmpty ? recent : _discoverSongs;
    final quickCount = width >= 820 ? 6 : 4;
    final quickPicks = quickSource.take(quickCount).toList();
    final headSongs = _discoverSongs.take(5).toList();
    final restSongs =
        _discoverSongs.length > 5 ? _discoverSongs.sublist(5) : const <Song>[];

    return ValueListenableBuilder<Color?>(
      valueListenable: ArtworkPaletteService.activeColor,
      builder: (context, artColor, _) {
        final liveTint = artColor ?? p.accent;
        final streakActive = wrapped.currentStreak > 0;
        final selectedPillBg = p.isLight ? p.textPrimary : Colors.white;
        final selectedPillFg =
            p.isLight ? Colors.white : const Color(0xFF0E1014);

        return RefreshIndicator(
          color: liveTint,
          backgroundColor: p.surfaceElevated,
          onRefresh: () => _loadDiscover(_selectedGenre),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              // 1. Editorial Greeting Header
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              _greeting(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: width >= 820 ? 32 : 28,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.7,
                                height: 1.12,
                                color: p.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _headerActionIcon(
                            icon: Icons.graphic_eq_rounded,
                            tooltip: 'Detect Music',
                            highlight: isPlaying,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const DetectMusicScreen()),
                            ),
                          ),
                          const SizedBox(width: 6),
                          _headerActionIcon(
                            icon: Icons.tune_rounded,
                            tooltip: 'Equalizer',
                            highlight: eqEnabled,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const EqualizerScreen()),
                            ),
                          ),
                          const SizedBox(width: 6),
                          _headerActionIcon(
                            icon: Icons.settings_outlined,
                            tooltip: 'Tema, Font & Storage',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const SettingsScreen()),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Builder(
                        builder: (_) {
                          final q = _todayQuote();
                          return Container(
                            padding: const EdgeInsets.only(left: 10),
                            decoration: BoxDecoration(
                              border: Border(
                                left: BorderSide(
                                  color: liveTint.withValues(alpha: 0.75),
                                  width: 2,
                                ),
                              ),
                            ),
                            child: Text(
                              '“${q.$1}” — ${q.$2}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.35,
                                fontWeight: FontWeight.w500,
                                fontStyle: FontStyle.italic,
                                color: p.textSecondary,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // 2. Compact 2-Column Quick-Pick Tiles (Spotify / YT style)
              if (quickPicks.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: quickPicks.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: width >= 820 ? 3 : 2,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        mainAxisExtent: 54,
                      ),
                      itemBuilder: (_, idx) {
                        final s = quickPicks[idx];
                        final isCurrent = activeSong?.id == s.id;
                        return Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (_) => warmSongOnTouch(s),
                          child: TactileScale(
                            scaleDown: 0.968,
                            child: TvFocusable(
                              borderRadius: 10,
                              onTap: () =>
                                  player.playSongs(quickSource, initialIndex: idx),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 280),
                                decoration: BoxDecoration(
                                  color: isCurrent
                                      ? Color.alphaBlend(
                                          liveTint.withValues(alpha: 0.16),
                                          p.surfaceElevated,
                                        )
                                      : p.surfaceElevated,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isCurrent
                                        ? liveTint.withValues(alpha: 0.45)
                                        : p.border,
                                    width: isCurrent ? 1.0 : 0.7,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Row(
                                  children: [
                                    s.thumbnailUrl.isNotEmpty
                                        ? CachedNetworkImage(
                                            imageUrl: s.thumbnailUrl,
                                            width: 54,
                                            height: 54,
                                            memCacheWidth: 162,
                                            fit: BoxFit.cover,
                                            errorWidget: (_, __, ___) =>
                                                Container(
                                              width: 54,
                                              height: 54,
                                              color: p.surface,
                                              child: Icon(
                                                Icons.music_note_rounded,
                                                color: liveTint,
                                                size: 20,
                                              ),
                                            ),
                                          )
                                        : Container(
                                            width: 54,
                                            height: 54,
                                            color: p.surface,
                                            child: Icon(
                                              Icons.audio_file_rounded,
                                              color: liveTint,
                                              size: 20,
                                            ),
                                          ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.only(right: 8),
                                        child: Text(
                                          s.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: isCurrent
                                                ? FontWeight.w700
                                                : FontWeight.w600,
                                            height: 1.18,
                                            color: isCurrent
                                                ? (p.isLight
                                                    ? p.accent
                                                    : Colors.white)
                                                : p.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (isCurrent)
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(right: 10),
                                        child: LiveEqualizerBars(
                                          isPlaying: isPlaying,
                                          color: liveTint,
                                          size: 13,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                )
              else if (_loadingDiscover)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: 4,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: width >= 820 ? 3 : 2,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        mainAxisExtent: 54,
                      ),
                      itemBuilder: (_, __) => Container(
                        decoration: BoxDecoration(
                          color: p.surfaceElevated,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.border, width: 0.7),
                        ),
                      ),
                    ),
                  ),
                ),

              // 3. Sleek Listening Streak / Wrapped Activity Card
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
                  child: TactileScale(
                    scaleDown: 0.982,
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
                          border: Border.all(
                            color: streakActive
                                ? const Color(0xFFFF7A2F).withValues(alpha: 0.28)
                                : p.border,
                            width: 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: streakActive
                                    ? const Color(0xFFFF7A2F)
                                        .withValues(alpha: 0.14)
                                    : p.textSecondary.withValues(alpha: 0.08),
                              ),
                              child: Icon(
                                Icons.local_fire_department_rounded,
                                size: 28,
                                color: streakActive
                                    ? const Color(0xFFFF7A2F)
                                    : p.textSecondary.withValues(alpha: 0.65),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: [
                                      Text(
                                        '${wrapped.currentStreak}',
                                        style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                          color: p.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: Text(
                                          'hari berturut-turut',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -0.2,
                                            color: p.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    streakActive
                                        ? '${wrapped.totalMinutes} menit didengarkan • Lihat Wrapped'
                                        : (wrapped.totalMinutes > 0
                                            ? '${wrapped.totalMinutes} mnt diputar • Putar lagu hari ini untuk streak'
                                            : 'Putar satu lagu untuk memulai streak'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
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
                ),
              ),

              // 4. Minimalist Mood & Genre Capsule Strip
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 36,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    itemCount: _genres.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final genre = _genres[idx];
                      final selected = genre == _selectedGenre;
                      return TactileScale(
                        scaleDown: 0.95,
                        child: TvFocusable(
                          borderRadius: 999,
                          onTap: () => _loadDiscover(genre),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selected ? selectedPillBg : p.surfaceElevated,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: selected ? selectedPillBg : p.border,
                                width: 0.75,
                              ),
                            ),
                            child: Text(
                              genre,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: selected ? selectedPillFg : p.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),

              // 5. Sleek Live TV, Mix & Discovery Action Strip
              SliverToBoxAdapter(child: _buildQuickActions(p)),

              // 6. Editorial "Pilihan untuk kamu" + Circular Play Button
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Pilihan untuk kamu',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.45,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _selectedGenre,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: p.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_discoverSongs.isNotEmpty)
                        Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (_) =>
                              warmSongOnTouch(_discoverSongs.first),
                          child: TactileScale(
                            scaleDown: 0.92,
                            child: TvFocusable(
                              borderRadius: 999,
                              onTap: () => player.playSongs(_discoverSongs),
                              child: Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: p.surfaceElevated,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: p.border,
                                    width: 0.85,
                                  ),
                                ),
                                child: Icon(
                                  Icons.play_arrow_rounded,
                                  color: p.textPrimary,
                                  size: 22,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              if (_loadingDiscover)
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (_, __) => _buildSkeletonTile(p),
                    childCount: 5,
                  ),
                )
              else if (_discoverError != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: GlassSurface(
                      borderRadius: 20,
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Icon(Icons.wifi_off_rounded, size: 36, color: liveTint),
                          const SizedBox(height: 10),
                          Text(
                            'Gagal memuat daftar lagu',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _discoverError!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style:
                                TextStyle(fontSize: 12, color: p.textSecondary),
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            style:
                                FilledButton.styleFrom(backgroundColor: p.accent),
                            onPressed: () => _loadDiscover(_selectedGenre),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Coba Muat Ulang'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (_, idx) {
                      final song = headSongs[idx];
                      return SongTile(
                        song: song,
                        onTap: () =>
                            player.playSongs(_discoverSongs, initialIndex: idx),
                      );
                    },
                    childCount: headSongs.length,
                  ),
                ),

              // 7. "Andalan kamu" (Recently Played) or Popular Artists
              if (recent.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Andalan kamu',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          'Baru diputar',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 168,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      itemCount: recent.take(10).length,
                      separatorBuilder: (_, __) => const SizedBox(width: 12),
                      itemBuilder: (_, idx) {
                        final s = recent[idx];
                        final isCurrent = activeSong?.id == s.id;
                        return Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (_) => warmSongOnTouch(s),
                          child: TactileScale(
                            scaleDown: 0.96,
                            child: TvFocusable(
                              borderRadius: 14,
                              onTap: () =>
                                  player.playSongs(recent, initialIndex: idx),
                              child: SizedBox(
                                width: 120,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Stack(
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          child: s.thumbnailUrl.isNotEmpty
                                              ? CachedNetworkImage(
                                                  imageUrl: s.thumbnailUrl,
                                                  width: 120,
                                                  memCacheWidth: 360,
                                                  height: 120,
                                                  fit: BoxFit.cover,
                                                  errorWidget: (_, __, ___) =>
                                                      Container(
                                                    width: 120,
                                                    height: 120,
                                                    color: p.surfaceElevated,
                                                    child: Icon(
                                                        Icons.music_note_rounded,
                                                        color: liveTint),
                                                  ),
                                                )
                                              : Container(
                                                  width: 120,
                                                  height: 120,
                                                  decoration: BoxDecoration(
                                                      color: p.surfaceElevated),
                                                  child: Icon(
                                                    Icons.audio_file_rounded,
                                                    color: liveTint,
                                                    size: 36,
                                                  ),
                                                ),
                                        ),
                                        if (isCurrent)
                                          Positioned(
                                            right: 7,
                                            bottom: 7,
                                            child: Container(
                                              padding: const EdgeInsets.all(5),
                                              decoration: BoxDecoration(
                                                color: Colors.black
                                                    .withValues(alpha: 0.72),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: LiveEqualizerBars(
                                                isPlaying: isPlaying,
                                                color: liveTint,
                                                size: 13,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 7),
                                    Text(
                                      s.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.8,
                                        fontWeight: FontWeight.w600,
                                        color: isCurrent
                                            ? liveTint
                                            : p.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      s.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.2,
                                        color: p.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ] else ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                    child: Text(
                      'Artis populer',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 36,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      itemCount: _popularArtists.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final artist = _popularArtists[idx];
                        return TactileScale(
                          scaleDown: 0.96,
                          child: TvFocusable(
                            borderRadius: 999,
                            onTap: () => _performSearch(artist),
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 13),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: p.surfaceElevated,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: p.border, width: 0.75),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.person_outline_rounded,
                                      size: 15, color: liveTint),
                                  const SizedBox(width: 6),
                                  Text(
                                    artist,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],

              // 8. Remaining Discover Tracks
              if (restSongs.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
                    child: Text(
                      'Jelajah lebih lanjut',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.35,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ),
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (_, idx) {
                      final song = restSongs[idx];
                      return SongTile(
                        song: song,
                        onTap: () => player.playSongs(
                          _discoverSongs,
                          initialIndex: idx + 5,
                        ),
                      );
                    },
                    childCount: restSongs.length,
                  ),
                ),
              ],

              const SliverToBoxAdapter(child: SizedBox(height: 22)),
            ],
          ),
        );
      },
    );
  }

  Widget _headerActionIcon({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    bool highlight = false,
  }) {
    final p = context.select<ThemeProvider, RustifyPalette>((t) => t.palette);
    return Tooltip(
      message: tooltip,
      child: TactileScale(
        scaleDown: 0.92,
        child: TvFocusable(
          borderRadius: 999,
          onTap: onTap,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: highlight
                  ? p.accent.withValues(alpha: p.isLight ? 0.14 : 0.22)
                  : p.surfaceElevated.withValues(alpha: 0.78),
              shape: BoxShape.circle,
              border: Border.all(
                color: highlight ? p.accent.withValues(alpha: 0.45) : p.border,
                width: 0.75,
              ),
            ),
            child: Icon(
              icon,
              size: 19,
              color: highlight ? p.accent : p.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSkeletonTile(RustifyPalette p) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: p.surfaceElevated,
              borderRadius: BorderRadius.circular(11),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 13,
                  width: 180,
                  decoration: BoxDecoration(
                    color: p.surfaceElevated,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 10,
                  width: 120,
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================
  // TAB 1: CARI (Search + Detect Music Button + Explore Grid)
  // =========================================================
  Widget _buildSearchTab() {
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final p = context.watch<ThemeProvider>().palette;
    final history = library.searchHistory;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  style: TextStyle(color: p.textPrimary),
                  textInputAction: TextInputAction.search,
                  onChanged: _onSearchTextChanged,
                  onSubmitted: _performSearch,
                  decoration: InputDecoration(
                    hintText: 'Cari lagu, artis, atau lirik...',
                    hintStyle: TextStyle(color: p.textSecondary),
                    prefixIcon: Icon(Icons.search_rounded, color: p.accent),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () {
                              _searchCtrl.clear();
                              _onSearchTextChanged('');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: p.surfaceElevated,
                    contentPadding: const EdgeInsets.symmetric(vertical: 13),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: p.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: p.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: p.accent, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                decoration: BoxDecoration(
                  gradient: p.brandGradient,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: IconButton(
                  icon: const Icon(Icons.hearing_rounded, color: Colors.white),
                  tooltip: 'Detect Music',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const DetectMusicScreen()),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _searching
              ? ListView.builder(
                  itemCount: 7,
                  itemBuilder: (_, __) => _buildSkeletonTile(p),
                )
              : _suggestions.isNotEmpty
                  ? ListView.builder(
                      itemCount: _suggestions.length,
                      itemBuilder: (_, idx) {
                        final sug = _suggestions[idx];
                        return ListTile(
                          leading: Icon(Icons.search_rounded, color: p.accent),
                          title: Text(sug),
                          trailing:
                              const Icon(Icons.north_west_rounded, size: 18),
                          onTap: () => _performSearch(sug),
                        );
                      },
                    )
                  : _searchError != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.error_outline_rounded,
                                    size: 40, color: Colors.orangeAccent),
                                const SizedBox(height: 10),
                                Text(_searchError!,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: p.textSecondary)),
                                const SizedBox(height: 12),
                                FilledButton(
                                  onPressed: () =>
                                      _performSearch(_searchCtrl.text),
                                  child: const Text('Coba Lagi'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _searchResults.isNotEmpty
                          ? ListView.builder(
                              padding: const EdgeInsets.only(bottom: 12),
                              itemCount: _searchResults.length + 1,
                              itemBuilder: (_, row) {
                                if (row == 0) {
                                  return ArtistRow(
                                      title: 'Artis', artists: _artists);
                                }
                                final idx = row - 1;
                                final song = _searchResults[idx];
                                return SongTile(
                                  song: song,
                                  onTap: () => player.playSongs(
                                    _searchResults,
                                    initialIndex: idx,
                                  ),
                                );
                              },
                            )
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                              children: [
                                ArtistRow(
                                    title: 'Artis yang diikuti',
                                    artists: followedArtists(library)),
                                if (history.isNotEmpty) ...[
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Riwayat Pencarian',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: library.clearSearchHistory,
                                        child: const Text('Hapus'),
                                      ),
                                    ],
                                  ),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: history
                                        .map(
                                          (q) => TactileScale(
                                            scaleDown: 0.96,
                                            child: TvFocusable(
                                              borderRadius: 999,
                                              onTap: () => _performSearch(q),
                                              child: Container(
                                                padding: const EdgeInsets
                                                    .symmetric(
                                                    horizontal: 12,
                                                    vertical: 8),
                                                decoration: BoxDecoration(
                                                  color: p.surfaceElevated,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          999),
                                                  border: Border.all(
                                                    color: p.border,
                                                    width: 0.75,
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      Icons.history_rounded,
                                                      size: 15,
                                                      color: p.textSecondary,
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Text(
                                                      q,
                                                      style: TextStyle(
                                                        fontSize: 12.5,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        color: p.textPrimary,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        )
                                        .toList(),
                                  ),
                                  const SizedBox(height: 18),
                                ],
                                Text(
                                  'Pencarian Populer',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.2,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: _trendingSearches
                                      .map(
                                        (q) => TactileScale(
                                          scaleDown: 0.96,
                                          child: TvFocusable(
                                            borderRadius: 999,
                                            onTap: () => _performSearch(q),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 8),
                                              decoration: BoxDecoration(
                                                color: p.surfaceElevated,
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                                border: Border.all(
                                                  color: p.border,
                                                  width: 0.75,
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.trending_up_rounded,
                                                    size: 15,
                                                    color: p.accent,
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Text(
                                                    q,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      color: p.textPrimary,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                                const SizedBox(height: 20),
                                Text(
                                  'Jelajahi Genre & Suasana',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.2,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: _exploreCategories.length,
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount:
                                        MediaQuery.of(context).size.width >= 820
                                            ? 4
                                            : 2,
                                    mainAxisSpacing: 10,
                                    crossAxisSpacing: 10,
                                    mainAxisExtent: 86,
                                  ),
                                  itemBuilder: (_, idx) {
                                    final cat = _exploreCategories[idx];
                                    final badge = cat.colors.first;
                                    return TactileScale(
                                      scaleDown: 0.96,
                                      child: TvFocusable(
                                        borderRadius: 15,
                                        onTap: () => _performSearch(cat.query),
                                        child: Container(
                                          padding: const EdgeInsets.all(12),
                                          decoration: BoxDecoration(
                                            color: p.surfaceElevated,
                                            borderRadius:
                                                BorderRadius.circular(15),
                                            border: Border.all(
                                              color:
                                                  badge.withValues(alpha: 0.28),
                                              width: 0.8,
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Container(
                                                width: 38,
                                                height: 38,
                                                decoration: BoxDecoration(
                                                  color: badge.withValues(
                                                      alpha: p.isLight
                                                          ? 0.14
                                                          : 0.20),
                                                  borderRadius:
                                                      BorderRadius.circular(11),
                                                ),
                                                child: Icon(cat.icon,
                                                    color: badge, size: 20),
                                              ),
                                              const SizedBox(width: 11),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  children: [
                                                    Text(
                                                      cat.title,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        fontSize: 13.5,
                                                        color: p.textPrimary,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      cat.subtitle,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        color: p.textSecondary,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
        ),
      ],
    );
  }

  // =========================================================
  // TAB 2: KOLEKSI (Library + Wrapped Banner + Vault Backup)
  // =========================================================
  Widget _buildLibraryTab() {
    final library = context.watch<LibraryProvider>();
    final p = context.select<ThemeProvider, RustifyPalette>((t) => t.palette);
    final playlists = library.playlists;

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Koleksi Kamu',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                  color: p.textPrimary,
                ),
              ),
            ),
            _headerActionIcon(
              icon: Icons.shield_outlined,
              tooltip: 'Backup & Pengaturan Storage',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Favorites Hero Card
        TactileScale(
          scaleDown: 0.982,
          child: TvFocusable(
            borderRadius: 18,
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const PlaylistDetailScreen(
                    title: 'Lagu Favorit',
                  ),
                ),
              );
            },
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.surfaceElevated,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: p.accent.withValues(alpha: 0.30),
                  width: 0.85,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEC4899).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.favorite_rounded,
                        color: Color(0xFFEC4899), size: 25),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Lagu Favorit',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.25,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${library.favorites.length} lagu disukai • tersimpan anti-hilang',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded,
                      color: p.textSecondary.withValues(alpha: 0.7)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),

        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: RustifyPalette.spotifyGreen,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () => showSpotifyImportSheet(context),
                icon: const Icon(Icons.library_music_rounded, size: 18),
                label: const Text('Impor Spotify',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: p.surfaceElevated,
                  foregroundColor: p.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _showImportYoutubeDialog,
                icon: Icon(Icons.link_rounded, size: 18, color: p.accent),
                label: const Text('Impor YT'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: p.accent,
            side: BorderSide(color: p.accent.withValues(alpha: 0.45)),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onPressed: _showCreatePlaylistDialog,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Buat Playlist Baru'),
        ),
        const SizedBox(height: 22),

        Text(
          'Playlist Kamu',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 10),

        if (playlists.isEmpty) ...[
          GlassSurface(
            borderRadius: 18,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Mix Cepat Siap Putar',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.accent,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Belum ada playlist buatan sendiri — ketuk mix instan di bawah untuk langsung memutar musik:',
                  style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                ),
                const SizedBox(height: 12),
                _buildQuickMixTile(
                  title: 'Indonesia Viral Mix',
                  subtitle: 'Rizky Febian, Bernadya, Tulus, Hindia',
                  icon: Icons.whatshot_rounded,
                  query: 'Indonesia Viral Pop Hits',
                ),
                _buildQuickMixTile(
                  title: 'Late Night Chill',
                  subtitle: 'The 1975, Joji, Billie Eilish, NIKI',
                  icon: Icons.nights_stay_rounded,
                  query: 'Late Night Chill Indie Pop',
                ),
                _buildQuickMixTile(
                  title: 'Fokus & Lo-Fi Instrumental',
                  subtitle: 'Beats lembut bebas gangguan',
                  icon: Icons.headphones_rounded,
                  query: 'Lofi Study Chill Instrumental',
                ),
              ],
            ),
          ),
        ] else
          ...playlists.map((pl) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: GlassSurface(
                borderRadius: 16,
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: pl.coverUrl != null && pl.coverUrl!.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: pl.coverUrl!,
                            width: 52,
                            memCacheWidth: 156,
                            height: 52,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) =>
                                _playlistPlaceholder(p),
                          )
                        : _playlistPlaceholder(p),
                  ),
                  title: Text(
                    pl.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w700, color: p.textPrimary),
                  ),
                  subtitle: Text(
                    '${pl.songIds.length} lagu • ${pl.source.toUpperCase()}',
                    style: TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                  trailing: IconButton(
                    icon: Icon(Icons.delete_outline_rounded,
                        color: p.textSecondary),
                    onPressed: () => library.deletePlaylist(pl.id),
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PlaylistDetailScreen(
                          title: pl.name,
                          playlistId: pl.id,
                        ),
                      ),
                    );
                  },
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _playlistPlaceholder(RustifyPalette p) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(gradient: p.brandGradient),
      child: const Icon(Icons.queue_music_rounded, color: Colors.white),
    );
  }

  Widget _buildQuickMixTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required String query,
  }) {
    final p = context.watch<ThemeProvider>().palette;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          gradient: p.brandGradient,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
      title: Text(title,
          style: TextStyle(
              fontWeight: FontWeight.w700, fontSize: 14, color: p.textPrimary)),
      subtitle: Text(subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: p.textSecondary)),
      trailing: Icon(Icons.play_circle_fill_rounded, color: p.accent),
      onTap: () => _quickPlayMix(query, title),
    );
  }

  // =========================================================
  // TAB 3: OFFLINE (Downloads + Local Device Audio + Background Progress)
  // =========================================================
  Widget _buildOfflineTab() {
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final p = context.watch<ThemeProvider>().palette;
    final downloaded = library.downloads;
    final localSongs = library.localDeviceSongs;
    final activeMap = library.activeDownloads;
    final activeSongs = library.activeDownloadSongs;

    final List<Song> displayed = _offlineFilter == 0
        ? library.allOfflineSongs
        : (_offlineFilter == 1 ? downloaded : localSongs);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Musik Offline',
                style: TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                  color: p.textPrimary,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: library.scanningLocal
                  ? null
                  : () => library.scanLocalDeviceAudio(requestPermission: true),
              icon: library.scanningLocal
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: p.accent,
                      ),
                    )
                  : Icon(Icons.folder_open_rounded, size: 18, color: p.accent),
              label: Text(
                'Scan HP',
                style: TextStyle(color: p.accent, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Unduhan gagal: tampilkan alasannya dan tombol ulang
        for (final (song, reason) in library.failedDownloads)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.error_outline_rounded,
                color: Colors.orangeAccent),
            title: Text(song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.textPrimary)),
            subtitle: Text(reason,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.textSecondary, fontSize: 11.5)),
            trailing: IconButton(
              icon: Icon(Icons.refresh_rounded, color: p.accent),
              tooltip: 'Coba lagi',
              onPressed: () => library.startDownload(song),
            ),
          ),

        // Storage Summary Card
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: RustifyPalette.spotifyGreen.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.offline_pin_rounded,
                    color: RustifyPalette.spotifyGreen, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${library.allOfflineSongs.length} lagu siap diputar offline',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${downloaded.length} unduhan (${library.formattedStorageUsed}) • ${localSongs.length} file lokal HP',
                      style: TextStyle(fontSize: 12, color: p.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3 Filter Chips: Semua / Unduhan Rustify / Musik Perangkat
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _offlineChip('Semua (${library.allOfflineSongs.length})', 0, p),
              const SizedBox(width: 8),
              _offlineChip('Unduhan (${downloaded.length})', 1, p),
              const SizedBox(width: 8),
              _offlineChip('Musik HP (${localSongs.length})', 2, p),
            ],
          ),
        ),

        if (library.localScanError != null) ...[
          const SizedBox(height: 10),
          GlassSurface(
            borderRadius: 14,
            borderColor: Colors.orangeAccent.withValues(alpha: 0.4),
            padding: const EdgeInsets.all(12),
            child: Text(
              library.localScanError!,
              style: const TextStyle(fontSize: 12, color: Colors.orangeAccent),
            ),
          ),
        ],

        // Active Background Downloads Progress
        if (activeMap.isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              Text(
                'Mengunduh di Latar Belakang',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.cloud_download_rounded, size: 16, color: p.accent),
            ],
          ),
          const SizedBox(height: 8),
          ...activeMap.entries.map((entry) {
            final song = activeSongs[entry.key];
            final pct = (entry.value * 100).round();
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: GlassSurface(
                borderRadius: 16,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            song?.title ?? entry.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          '$pct%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: p.accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: entry.value > 0.03 ? entry.value : null,
                        minHeight: 6,
                        backgroundColor: Colors.white12,
                        valueColor: AlwaysStoppedAnimation<Color>(p.accentGlow),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],

        if (displayed.isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (_) => warmSongOnTouch(displayed.first),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => player.playSongs(displayed),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Putar Semua'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.accent,
                  side: BorderSide(color: p.accent.withValues(alpha: 0.45)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () {
                  final shuffled = List<Song>.from(displayed)..shuffle();
                  player.playSongs(shuffled);
                },
                icon: const Icon(Icons.shuffle_rounded),
                label: const Text('Acak'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...List.generate(displayed.length, (idx) {
            final song = displayed[idx];
            return SongTile(
              song: song,
              onTap: () => player.playSongs(displayed, initialIndex: idx),
            );
          }),
        ] else ...[
          const SizedBox(height: 20),
          GlassSurface(
            borderRadius: 22,
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Image.asset(
                    'assets/images/logo_rustify.png',
                    width: 68,
                    height: 68,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  _offlineFilter == 2
                      ? 'Pindai Musik Lokal di HP'
                      : 'Dengarkan Tanpa Kuota',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _offlineFilter == 2
                      ? 'Ketuk tombol di bawah untuk memindai file MP3/M4A/FLAC yang tersimpan di penyimpanan HP kamu.'
                      : 'Unduh lagu favoritmu (tetap berjalan di latar belakang) atau pindai musik lokal dari HP.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: p.textSecondary),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: p.accent),
                      onPressed: () =>
                          library.scanLocalDeviceAudio(requestPermission: true),
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: const Text('Scan Musik HP'),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: () => setState(() => _tabIndex = 0),
                      child: const Text('Cari Lagu'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _offlineChip(String label, int value, RustifyPalette p) {
    final selected = _offlineFilter == value;
    final selBg = p.isLight ? p.textPrimary : Colors.white;
    final selFg = p.isLight ? Colors.white : const Color(0xFF0E1014);
    return TactileScale(
      scaleDown: 0.95,
      child: TvFocusable(
        borderRadius: 999,
        onTap: () => setState(() => _offlineFilter = value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? selBg : p.surfaceElevated,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? selBg : p.border,
              width: 0.75,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.8,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? selFg : p.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showCreatePlaylistDialog() async {
    final p = context.read<ThemeProvider>().palette;
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: const Text('Buat Playlist Baru'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Nama playlist...'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Buat'),
          ),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty && mounted) {
      await context.read<LibraryProvider>().createPlaylist(name);
    }
  }

  Future<void> _showImportYoutubeDialog() async {
    final p = context.read<ThemeProvider>().palette;
    final ctrl = TextEditingController();
    final input = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: const Text('Impor Playlist YouTube'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Tempel URL atau ID playlist YouTube...',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Impor'),
          ),
        ],
      ),
    );

    if (input == null || input.trim().isEmpty || !mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Mengimpor playlist YouTube...')),
    );
    try {
      final pl =
          await context.read<LibraryProvider>().importYoutubePlaylist(input);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Berhasil impor "${pl.name}" (${pl.songIds.length} lagu)'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal impor playlist: $e')),
      );
    }
  }
}
