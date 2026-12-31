import 'dart:async';
import 'dart:math';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:ytm_rust_player/src/rust/api/detect.dart' as rust_detect;
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../services/native_bridge.dart';
import '../widgets/glass_surface.dart';
import '../widgets/tv_focusable.dart';
import '../widgets/song_tile.dart';

class DetectMusicScreen extends StatefulWidget {
  const DetectMusicScreen({super.key});

  @override
  State<DetectMusicScreen> createState() => _DetectMusicScreenState();
}

class _DetectMusicScreenState extends State<DetectMusicScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  StreamSubscription<double>? _micSub;

  int _modeIndex = 0;
  bool _listening = false;
  bool _analyzing = false;
  double _micLevel = 0.0;
  String _statusText = 'Ketuk radar untuk mendeteksi lagu di sekitarmu';
  String? _errorText;

  rust_detect.DetectedTrack? _detected;
  List<Song> _lyricMatches = [];
  final TextEditingController _lyricCtrl = TextEditingController();
  final TextEditingController _auddTokenCtrl = TextEditingController();
  bool _showAdvanced = false;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
    _micSub = NativeBridge.micLevelStream.listen((lvl) {
      if (mounted) {
        setState(() => _micLevel = lvl);
      }
    });
    final savedToken = context
        .read<LibraryProvider>()
        .storage
        .settingsBox
        .get('audd_token', defaultValue: '')
        .toString();
    _auddTokenCtrl.text = savedToken;
  }

  @override
  void dispose() {
    _micSub?.cancel();
    _pulseCtrl.dispose();
    _lyricCtrl.dispose();
    _auddTokenCtrl.dispose();
    if (_listening) {
      NativeBridge.cancelAudioRecording();
    }
    super.dispose();
  }

  Future<void> _startAudioDetect() async {
    if (_listening) {
      await NativeBridge.cancelAudioRecording();
      setState(() {
        _listening = false;
        _analyzing = false;
        _statusText = 'Deteksi dibatalkan';
      });
      return;
    }

    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      setState(() {
        _errorText = 'Izin mikrofon diperlukan untuk mendengarkan musik.';
      });
      return;
    }

    final player = context.read<PlayerProvider>();
    if (player.isPlaying) {
      await player.togglePlayPause();
    }

    final library = context.read<LibraryProvider>();
    final token = _auddTokenCtrl.text.trim();
    if (token.isNotEmpty) {
      await library.storage.saveSetting('audd_token', token);
    }

    setState(() {
      _listening = true;
      _analyzing = false;
      _errorText = null;
      _detected = null;
      _statusText = 'Mendengarkan musik (6 detik)... dekatkan ke speaker';
    });

    try {
      final pcm = await NativeBridge.recordAudioPcm(durationMs: 6000);
      if (!mounted) return;
      setState(() {
        _listening = false;
        _analyzing = true;
        _statusText = 'Menganalisis sidik suara dengan Rust Engine...';
      });

      final res = await rust_detect.detectMusicFromPcm(
        pcmBytes: pcm,
        sampleRate: 16000,
        optionalAuddToken: token.isEmpty ? null : token,
      );
      if (!mounted) return;

      Song? playable;
      if (res.matchedSong != null) {
        playable = Song.fromRust(
          res.matchedSong!,
          localPath: library.storage.getLocalPath(res.matchedSong!.id),
        );
      }

      await library.saveDetectedTrack(
        title: res.title,
        artist: res.artist,
        coverUrl: res.coverUrl,
        source: res.source,
        matchedSong: playable,
      );

      setState(() {
        _analyzing = false;
        _detected = res;
        _statusText = 'Lagu berhasil dikenali!';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _listening = false;
        _analyzing = false;
        _errorText = e.toString().replaceFirst('Exception: ', '');
        _statusText = 'Belum berhasil mengenali lagu';
      });
    }
  }

  Future<void> _startVoiceLyricDetect() async {
    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      setState(() => _errorText = 'Izin mikrofon diperlukan.');
      return;
    }
    setState(() {
      _errorText = null;
      _statusText = 'Ucapkan atau nyanyikan potongan lirik...';
    });
    try {
      final spoken = await NativeBridge.startSpeechRecognition();
      if (!mounted) return;
      if (spoken.isEmpty) {
        setState(() => _statusText = 'Tidak ada suara terdeteksi.');
        return;
      }
      _lyricCtrl.text = spoken;
      await _searchByLyrics(spoken);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorText = e.toString());
    }
  }

  Future<void> _searchByLyrics(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _analyzing = true;
      _errorText = null;
      _lyricMatches = [];
      _statusText = 'Mencocokkan lirik "$q"...';
    });

    try {
      final library = context.read<LibraryProvider>();
      final items = await rust_detect.detectMusicByLyrics(snippet: q);
      if (!mounted) return;
      final songs = items
          .map((i) =>
              Song.fromRust(i, localPath: library.storage.getLocalPath(i.id)))
          .toList();
      if (songs.isNotEmpty) {
        await library.saveDetectedTrack(
          title: songs.first.title,
          artist: songs.first.artist,
          coverUrl: songs.first.thumbnailUrl,
          source: 'Deteksi Lirik',
          matchedSong: songs.first,
        );
      }
      setState(() {
        _analyzing = false;
        _lyricMatches = songs;
        _statusText = songs.isEmpty
            ? 'Tidak ada lagu yang cocok dengan potongan lirik tersebut.'
            : 'Ditemukan ${songs.length} lagu yang cocok!';
      });
      warmTopOnlineSongs(songs);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _analyzing = false;
        _errorText = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final history = library.detectedHistory;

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
                        'Detect Music',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.tune_rounded,
                        color: _showAdvanced ? p.accentGlow : p.textSecondary,
                      ),
                      tooltip: 'Opsi Engine AudD',
                      onPressed: () =>
                          setState(() => _showAdvanced = !_showAdvanced),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: GlassSurface(
                  borderRadius: 16,
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      Expanded(
                        child: _modeTab(
                          label: 'Dengar Musik',
                          icon: Icons.graphic_eq_rounded,
                          selected: _modeIndex == 0,
                          onTap: () => setState(() => _modeIndex = 0),
                        ),
                      ),
                      Expanded(
                        child: _modeTab(
                          label: 'Lirik / Suara',
                          icon: Icons.mic_rounded,
                          selected: _modeIndex == 1,
                          onTap: () => setState(() => _modeIndex = 1),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_showAdvanced)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                  child: GlassSurface(
                    borderRadius: 14,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Engine Cadangan: AudD Token (Opsional)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: p.accentGlow,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _auddTokenCtrl,
                          style: TextStyle(color: p.textPrimary, fontSize: 13),
                          decoration: InputDecoration(
                            hintText: 'Kosongkan untuk Shazam Engine gratis',
                            hintStyle: TextStyle(color: p.textSecondary),
                            isDense: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: [
                    if (_modeIndex == 0) ...[
                      const SizedBox(height: 12),
                      Center(
                        child: TvFocusable(
                          borderRadius: 120,
                          onTap: _analyzing ? null : _startAudioDetect,
                          child: AnimatedBuilder(
                            animation: _pulseCtrl,
                            builder: (_, __) {
                              final active = _listening || _analyzing;
                              final wave = active ? _pulseCtrl.value : 0.0;
                              final boost = _listening ? (_micLevel * 28.0) : 0.0;
                              return SizedBox(
                                width: 240,
                                height: 240,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    if (active)
                                      Container(
                                        width: 150 + wave * 90 + boost,
                                        height: 150 + wave * 90 + boost,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: p.accent.withValues(
                                                alpha: (1.0 - wave) * 0.55),
                                            width: 2.2,
                                          ),
                                          color: p.accent.withValues(
                                              alpha: (1.0 - wave) * 0.14),
                                        ),
                                      ),
                                    if (active)
                                      Container(
                                        width: 150 +
                                            ((wave + 0.5) % 1.0) * 85 +
                                            boost * 0.6,
                                        height: 150 +
                                            ((wave + 0.5) % 1.0) * 85 +
                                            boost * 0.6,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: p.accentGlow.withValues(
                                                alpha: (1.0 -
                                                        ((wave + 0.5) % 1.0)) *
                                                    0.5),
                                            width: 1.6,
                                          ),
                                        ),
                                      ),
                                    Container(
                                      width: 148 + boost * 0.35,
                                      height: 148 + boost * 0.35,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: p.brandGradient,
                                        border: Border.all(
                                          color: Colors.white
                                              .withValues(alpha: 0.45),
                                          width: 1.8,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color:
                                                p.accent.withValues(alpha: 0.52),
                                            blurRadius: 34,
                                            spreadRadius: active ? 6 : 1,
                                          ),
                                        ],
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          if (_analyzing)
                                            const SizedBox(
                                              width: 34,
                                              height: 34,
                                              child: CircularProgressIndicator(
                                                color: Colors.white,
                                                strokeWidth: 3,
                                              ),
                                            )
                                          else
                                            Icon(
                                              _listening
                                                  ? Icons.graphic_eq_rounded
                                                  : Icons.hearing_rounded,
                                              size: 48,
                                              color: Colors.white,
                                            ),
                                          const SizedBox(height: 6),
                                          Text(
                                            _listening
                                                ? 'MENDENGAR'
                                                : (_analyzing
                                                    ? 'ANALISIS'
                                                    : 'DETEKSI'),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 1.4,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_listening) _buildLiveBars(p.accentGlow),
                      const SizedBox(height: 8),
                      Text(
                        _statusText,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: p.textSecondary,
                        ),
                      ),
                    ] else ...[
                      GlassSurface(
                        borderRadius: 20,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Cari Lagu dari Potongan Lirik',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Ketik atau ucapkan beberapa kata lirik yang kamu dengar.',
                              style: TextStyle(
                                  fontSize: 12.5, color: p.textSecondary),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _lyricCtrl,
                              style: TextStyle(color: p.textPrimary),
                              textInputAction: TextInputAction.search,
                              onSubmitted: _searchByLyrics,
                              decoration: InputDecoration(
                                hintText:
                                    'Contoh: do you think I have forgotten...',
                                hintStyle: TextStyle(color: p.textSecondary),
                                filled: true,
                                fillColor: p.surfaceElevated,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide.none,
                                ),
                                suffixIcon: IconButton(
                                  icon: Icon(Icons.search_rounded,
                                      color: p.accentGlow),
                                  onPressed: () =>
                                      _searchByLyrics(_lyricCtrl.text),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: p.accent,
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 12),
                                    ),
                                    onPressed: _analyzing
                                        ? null
                                        : _startVoiceLyricDetect,
                                    icon: const Icon(Icons.mic_rounded),
                                    label: const Text('Ucapkan Lirik'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: p.surfaceElevated,
                                    foregroundColor: p.textPrimary,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 18, vertical: 12),
                                  ),
                                  onPressed: _analyzing
                                      ? null
                                      : () => _searchByLyrics(_lyricCtrl.text),
                                  child: const Text('Cari'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_analyzing)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: CircularProgressIndicator(color: p.accentGlow),
                          ),
                        ),
                      if (_lyricMatches.isNotEmpty)
                        ...List.generate(_lyricMatches.length, (idx) {
                          final song = _lyricMatches[idx];
                          return SongTile(
                            song: song,
                            onTap: () => player.playSongs(_lyricMatches,
                                initialIndex: idx),
                          );
                        }),
                    ],
                    if (_errorText != null) ...[
                      const SizedBox(height: 14),
                      GlassSurface(
                        borderRadius: 16,
                        borderColor: Colors.orangeAccent.withValues(alpha: 0.45),
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline_rounded,
                                color: Colors.orangeAccent),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _errorText!,
                                style: const TextStyle(
                                    fontSize: 12.5, color: Colors.orangeAccent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_detected != null) ...[
                      const SizedBox(height: 18),
                      _buildDetectedResultCard(context, _detected!),
                    ],
                    if (history.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Text(
                        'Riwayat Deteksi',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ...history.take(8).map((item) {
                        final title = (item['title'] ?? '').toString();
                        final artist = (item['artist'] ?? '').toString();
                        final cover = (item['coverUrl'] ?? '').toString();
                        final source = (item['source'] ?? '').toString();
                        final songId = item['songId']?.toString();

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: GlassSurface(
                            borderRadius: 16,
                            child: ListTile(
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: cover.isNotEmpty
                                    ? CachedNetworkImage(
                                        imageUrl: cover,
                                        width: 48,
                                        memCacheWidth: 144,
                                        height: 48,
                                        fit: BoxFit.cover,
                                      )
                                    : Container(
                                        width: 48,
                                        height: 48,
                                        color: p.surfaceElevated,
                                        child: Icon(Icons.music_note_rounded,
                                            color: p.accentGlow),
                                      ),
                              ),
                              title: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                '$artist • $source',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 12, color: p.textSecondary),
                              ),
                              trailing: Icon(Icons.play_circle_fill_rounded,
                                  color: p.accentGlow, size: 28),
                              onTap: () async {
                                if (songId != null) {
                                  final saved = library.storage.getSong(songId);
                                  if (saved != null) {
                                    await player.playSingle(saved);
                                    return;
                                  }
                                }
                                await _searchByLyrics('$title $artist');
                                if (_lyricMatches.isNotEmpty) {
                                  await player.playSingle(_lyricMatches.first);
                                }
                              },
                            ),
                          ),
                        );
                      }),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeTab({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final p = context.watch<ThemeProvider>().palette;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          gradient: selected ? p.brandGradient : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: selected ? Colors.white : p.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveBars(Color color) {
    final rng = Random((_micLevel * 1000).round());
    return SizedBox(
      height: 36,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(14, (i) {
          final h = (8 + _micLevel * 26 * (0.45 + rng.nextDouble() * 0.55))
              .clamp(6.0, 34.0);
          return AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            margin: const EdgeInsets.symmetric(horizontal: 2.5),
            width: 4,
            height: h,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(4),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildDetectedResultCard(
      BuildContext context, rust_detect.DetectedTrack track) {
    final p = context.watch<ThemeProvider>().palette;
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final playable = track.matchedSong != null
        ? Song.fromRust(
            track.matchedSong!,
            localPath: library.storage.getLocalPath(track.matchedSong!.id),
          )
        : null;
    final cover = track.coverUrl ?? playable?.thumbnailUrl ?? '';

    return GlassSurface(
      borderRadius: 22,
      borderColor: p.accent.withValues(alpha: 0.5),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: cover.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: cover,
                        width: 72,
                        memCacheWidth: 216,
                        height: 72,
                        fit: BoxFit.cover,
                      )
                    : Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(gradient: p.brandGradient),
                        child: const Icon(Icons.music_note_rounded,
                            color: Colors.white, size: 32),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.source.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        letterSpacing: 1.0,
                        fontWeight: FontWeight.w800,
                        color: p.accentGlow,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      track.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: p.textPrimary,
                      ),
                    ),
                    Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13.5, color: p.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (playable != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () => player.playSingle(playable),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Putar Sekarang'),
                  ),
                ),
                const SizedBox(width: 10),
                IconButton.filledTonal(
                  onPressed: () => library.toggleFavorite(playable),
                  icon: Icon(
                    library.isFavorite(playable.id)
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: p.accentGlow,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
