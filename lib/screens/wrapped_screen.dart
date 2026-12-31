import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../services/storage_service.dart';
import '../widgets/glass_surface.dart';

class WrappedScreen extends StatefulWidget {
  const WrappedScreen({super.key});

  @override
  State<WrappedScreen> createState() => _WrappedScreenState();
}

class _WrappedScreenState extends State<WrappedScreen> {
  static const int _totalSlides = 6;
  int _index = 0;
  double _slideProgress = 0.0;
  Timer? _timer;
  bool _paused = false;

  static const List<List<Color>> _slideGradients = [
    [Color(0xFF1F0E4D), Color(0xFF4C1D95), Color(0xFF0A0716)],
    [Color(0xFF0F204B), Color(0xFF312E81), Color(0xFF090B1A)],
    [Color(0xFF3B0764), Color(0xFF9333EA), Color(0xFF0D061A)],
    [Color(0xFF4C0519), Color(0xFFBE123C), Color(0xFF11050A)],
    [Color(0xFF082F49), Color(0xFF0284C7), Color(0xFF06111F)],
    [Color(0xFF1C1038), Color(0xFF6D28D9), Color(0xFF080611)],
  ];

  @override
  void initState() {
    super.initState();
    _startProgressTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startProgressTimer() {
    _timer?.cancel();
    _slideProgress = 0.0;
    _timer = Timer.periodic(const Duration(milliseconds: 60), (_) {
      if (_paused || !mounted) return;
      setState(() {
        _slideProgress += 0.01;
        if (_slideProgress >= 1.0) {
          if (_index < _totalSlides - 1) {
            _index++;
            _slideProgress = 0.0;
          } else {
            _slideProgress = 1.0;
            _timer?.cancel();
          }
        }
      });
    });
  }

  void _nextSlide() {
    if (_index < _totalSlides - 1) {
      setState(() => _index++);
      _startProgressTimer();
    } else {
      Navigator.pop(context);
    }
  }

  void _prevSlide() {
    if (_index > 0) {
      setState(() => _index--);
      _startProgressTimer();
    } else {
      _startProgressTimer();
    }
  }

  String _shareableText(WrappedSummary w) {
    final topArtist =
        w.topArtists.isNotEmpty ? w.topArtists.first.key : 'Belum ada';
    final topSong = w.topSongs.isNotEmpty
        ? '${w.topSongs.first.key.title} - ${w.topSongs.first.key.artist}'
        : 'Belum ada';
    return 'Rustify Wrapped ${DateTime.now().year}\n'
        'Total Mendengarkan: ${w.totalMinutes} menit (${w.totalPlays} putar)\n'
        'Artis #1: $topArtist\n'
        'Lagu #1: $topSong\n'
        'Kepribadian Musik: ${w.personaTitle} (${w.auraLabel})';
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryProvider>();
    final player = context.read<PlayerProvider>();
    final wrapped = library.wrappedSummary;
    final colors = _slideGradients[_index % _slideGradients.length];

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        // Hanya saat layar (bukan tombol di dalamnya) yang fokus.
        if (event is! KeyDownEvent || !node.hasPrimaryFocus) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.arrowRight) {
          _nextSlide();
        } else if (key == LogicalKeyboardKey.arrowLeft) {
          _prevSlide();
        } else if (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter) {
          setState(() => _paused = !_paused);
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onLongPressStart: (_) => setState(() => _paused = true),
        onLongPressEnd: (_) => setState(() => _paused = false),
        onTapUp: (details) {
          final width = MediaQuery.of(context).size.width;
          if (details.globalPosition.dx < width * 0.32) {
            _prevSlide();
          } else if (details.globalPosition.dx > width * 0.68) {
            _nextSlide();
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 500),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                  child: Row(
                    children: List.generate(_totalSlides, (i) {
                      final val = i < _index
                          ? 1.0
                          : (i == _index ? _slideProgress : 0.0);
                      return Expanded(
                        child: Container(
                          height: 3.5,
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: val.clamp(0.0, 1.0),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(
                          'assets/images/logo_rustify.png',
                          width: 28,
                          height: 28,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Rustify Wrapped ${DateTime.now().year}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: Icon(
                          _paused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                          color: Colors.white70,
                        ),
                        onPressed: () => setState(() => _paused = !_paused),
                      ),
                      IconButton(
                        icon:
                            const Icon(Icons.close_rounded, color: Colors.white),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 350),
                    child: KeyedSubtree(
                      key: ValueKey(_index),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 22, vertical: 10),
                        child: _buildSlide(_index, wrapped, player),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                            foregroundColor: Colors.white70),
                        onPressed: _index > 0 ? _prevSlide : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                        label: const Text('Kembali'),
                      ),
                      Text(
                        '${_index + 1} / $_totalSlides',
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 12),
                      ),
                      TextButton.icon(
                        style:
                            TextButton.styleFrom(foregroundColor: Colors.white),
                        onPressed: _nextSlide,
                        icon: Icon(_index == _totalSlides - 1
                            ? Icons.check_rounded
                            : Icons.chevron_right_rounded),
                        label: Text(
                            _index == _totalSlides - 1 ? 'Selesai' : 'Lanjut'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildSlide(int idx, WrappedSummary w, PlayerProvider player) {
    switch (idx) {
      case 0:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: Colors.white30, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF8B5CF6).withValues(alpha: 0.55),
                    blurRadius: 36,
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: Image.asset(
                  'assets/images/logo_rustify.png',
                  width: 112,
                  height: 112,
                ),
              ),
            ),
            const SizedBox(height: 28),
            Text(
              'WRAPPED ${DateTime.now().year}',
              style: const TextStyle(
                fontSize: 13,
                letterSpacing: 3.2,
                fontWeight: FontWeight.w800,
                color: Color(0xFFC4B5FD),
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Perjalanan Musikmu\ndi Rustify',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 32,
                height: 1.15,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              w.totalSeconds > 0
                  ? 'Semua lagu, artis, dan momen mendengarkanmu terekam aman di penyimpanan lokal.'
                  : 'Putar beberapa lagu di Rustify dan statistik pribadimu akan otomatis terisi di sini!',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14.5,
                height: 1.5,
                color: Colors.white70,
              ),
            ),
          ],
        );

      case 1:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'TOTAL WAKTU MENDENGARKAN',
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 2.2,
                fontWeight: FontWeight.w800,
                color: Color(0xFF93C5FD),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '${w.totalMinutes}',
              style: const TextStyle(
                fontSize: 74,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                height: 1.0,
              ),
            ),
            const Text(
              'menit bersama musik',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: Colors.white70,
              ),
            ),
            const SizedBox(height: 28),
            GlassSurface(
              borderRadius: 22,
              padding: const EdgeInsets.all(18),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _statPill('${w.totalPlays}', 'Total Putar'),
                  _statPill('${w.uniqueSongs}', 'Lagu Unik'),
                  _statPill('${w.longestStreak} hr', 'Streak'),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Setara ${w.totalHours.toStringAsFixed(1)} jam dalam ${w.activeDays} hari aktif.',
              style: const TextStyle(fontSize: 13.5, color: Colors.white70),
            ),
          ],
        );

      case 2:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'ARTIS TERATAS KAMU',
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 2.2,
                fontWeight: FontWeight.w800,
                color: Color(0xFFE9D5FF),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              w.topArtists.isNotEmpty
                  ? w.topArtists.first.key
                  : 'Belum Ada Artis #1',
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              w.topArtists.isNotEmpty
                  ? 'Diputar ${w.topArtists.first.value} kali sebagai favorit utamamu.'
                  : 'Mulai putar artis favoritmu untuk mengisi peringkat ini.',
              style: const TextStyle(fontSize: 14, color: Colors.white70),
            ),
            const SizedBox(height: 22),
            GlassSurface(
              borderRadius: 22,
              padding: const EdgeInsets.all(16),
              child: w.topArtists.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                          'Daftar Top 5 Artis akan muncul setelah kamu memutar lagu.',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ),
                    )
                  : Column(
                      children: List.generate(w.topArtists.length, (i) {
                        final entry = w.topArtists[i];
                        final maxVal = w.topArtists.first.value.clamp(1, 99999);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 26,
                                child: Text(
                                  '#${i + 1}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFFC4B5FD),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.key,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LinearProgressIndicator(
                                        value: (entry.value / maxVal)
                                            .clamp(0.12, 1.0),
                                        minHeight: 5,
                                        backgroundColor: Colors.white12,
                                        valueColor:
                                            const AlwaysStoppedAnimation<Color>(
                                                Color(0xFFC4B5FD)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '${entry.value}x',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ),
            ),
          ],
        );

      case 3:
        final topSong = w.topSongs.isNotEmpty ? w.topSongs.first : null;
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'LAGU PALING SERING DIPUTAR',
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 2.2,
                fontWeight: FontWeight.w800,
                color: Color(0xFFFDA4AF),
              ),
            ),
            const SizedBox(height: 14),
            if (topSong != null)
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: topSong.key.thumbnailUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: topSong.key.thumbnailUrl,
                            width: 84,
                            memCacheWidth: 252,
                            height: 84,
                            fit: BoxFit.cover,
                          )
                        : Image.asset(
                            'assets/images/logo_rustify.png',
                            width: 84,
                            height: 84,
                          ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          topSong.key.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          '${topSong.key.artist} • ${topSong.value}x diputar',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13.5, color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 16),
            GlassSurface(
              borderRadius: 20,
              padding: const EdgeInsets.all(14),
              child: w.topSongs.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(10),
                      child: Text(
                        'Top 5 Lagu kamu akan otomatis terbentuk saat kamu mendengarkan musik.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    )
                  : Column(
                      children: List.generate(w.topSongs.length, (i) {
                        final entry = w.topSongs[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Text(
                            '#${i + 1}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              color: Color(0xFFFDA4AF),
                            ),
                          ),
                          title: Text(
                            entry.key.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          subtitle: Text(
                            entry.key.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 11.5, color: Colors.white70),
                          ),
                          trailing: Text(
                            '${entry.value}x',
                            style: const TextStyle(
                                color: Colors.white70,
                                fontWeight: FontWeight.w700),
                          ),
                        );
                      }),
                    ),
            ),
            if (w.topSongs.isNotEmpty) ...[
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  onPressed: () {
                    player.playSongs(w.topSongs.map((e) => e.key).toList());
                    Navigator.pop(context);
                  },
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Putar Top 5 Lagu Kamu',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ],
        );

      case 4:
        final peakHourStr = '${w.peakHour.toString().padLeft(2, '0')}:00';
        final maxSec = w.hourlySeconds.fold<int>(1, (a, b) => a > b ? a : b);
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'KEPRIBADIAN & AURA MUSIK',
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 2.2,
                fontWeight: FontWeight.w800,
                color: Color(0xFF7DD3FC),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              w.personaTitle,
              style: const TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                w.auraLabel,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFBAE6FD),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              w.personaSubtitle,
              style: const TextStyle(
                  fontSize: 14.5, height: 1.5, color: Colors.white70),
            ),
            const SizedBox(height: 24),
            GlassSurface(
              borderRadius: 20,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Jam Paling Aktif: $peakHourStr',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 76,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: List.generate(24, (h) {
                        final frac =
                            (w.hourlySeconds[h] / maxSec).clamp(0.08, 1.0);
                        final isPeak = h == w.peakHour && w.totalSeconds > 0;
                        return Expanded(
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 1.2),
                            height: 70 * frac,
                            decoration: BoxDecoration(
                              color: isPeak
                                  ? const Color(0xFF38BDF8)
                                  : Colors.white.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('00:00',
                          style: TextStyle(fontSize: 10, color: Colors.white54)),
                      Text('12:00',
                          style: TextStyle(fontSize: 10, color: Colors.white54)),
                      Text('23:00',
                          style: TextStyle(fontSize: 10, color: Colors.white54)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );

      default:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            GlassSurface(
              borderRadius: 26,
              borderColor: Colors.white.withValues(alpha: 0.32),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.asset(
                          'assets/images/logo_rustify.png',
                          width: 42,
                          height: 42,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'RUSTIFY WRAPPED ${DateTime.now().year}',
                              style: const TextStyle(
                                fontSize: 12,
                                letterSpacing: 1.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFC4B5FD),
                              ),
                            ),
                            Text(
                              w.personaTitle,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'TOP ARTIS',
                              style: TextStyle(
                                fontSize: 10.5,
                                letterSpacing: 1.2,
                                color: Colors.white60,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (w.topArtists.isEmpty)
                              const Text('-',
                                  style: TextStyle(color: Colors.white70))
                            else
                              ...List.generate(
                                w.topArtists.take(5).length,
                                (i) => Padding(
                                  padding: const EdgeInsets.only(bottom: 3),
                                  child: Text(
                                    '${i + 1}. ${w.topArtists[i].key}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'TOP LAGU',
                              style: TextStyle(
                                fontSize: 10.5,
                                letterSpacing: 1.2,
                                color: Colors.white60,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (w.topSongs.isEmpty)
                              const Text('-',
                                  style: TextStyle(color: Colors.white70))
                            else
                              ...List.generate(
                                w.topSongs.take(5).length,
                                (i) => Padding(
                                  padding: const EdgeInsets.only(bottom: 3),
                                  child: Text(
                                    '${i + 1}. ${w.topSongs[i].key.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Divider(color: Colors.white24),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('MENIT DIDENGAR',
                              style: TextStyle(
                                  fontSize: 10, color: Colors.white60)),
                          Text(
                            '${w.totalMinutes}',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('AURA MUSIK',
                              style: TextStyle(
                                  fontSize: 10, color: Colors.white60)),
                          Text(
                            w.auraLabel.split('•').first.trim(),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFC4B5FD),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () async {
                  await Clipboard.setData(
                      ClipboardData(text: _shareableText(w)));
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text(
                              'Ringkasan Rustify Wrapped disalin ke clipboard!')),
                    );
                  }
                },
                icon: const Icon(Icons.share_rounded),
                label: const Text('Salin Kartu Wrapped',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        );
    }
  }

  Widget _statPill(String value, String label) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w900,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: Colors.white70),
        ),
      ],
    );
  }
}
