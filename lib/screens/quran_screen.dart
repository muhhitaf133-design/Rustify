import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../services/audio_handler.dart';
import '../services/quran.dart';
import '../widgets/cast_button.dart';

const _qariKey = 'quran_qari';
const _lastKey = 'quran_last';

String _qariOf(BuildContext context) {
  final saved = context
      .read<LibraryProvider>()
      .storage
      .settingsBox
      .get(_qariKey) as String?;
  return qaris.containsKey(saved) ? saved! : qaris.keys.first;
}

Future<String?> _pickQari(BuildContext context, String current) async {
  final storage = context.read<LibraryProvider>().storage;
  final name = await showDialog<String>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('Pilih qari'),
      children: [
        for (final name in qaris.keys)
          ListTile(
            autofocus: name == current,
            title: Text(name),
            trailing: name == current ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(c, name),
          ),
      ],
    ),
  );
  if (name != null) await storage.saveSetting(_qariKey, name);
  return name;
}

class QuranScreen extends StatefulWidget {
  const QuranScreen({super.key});

  @override
  State<QuranScreen> createState() => _QuranScreenState();
}

class _QuranScreenState extends State<QuranScreen> {
  Future<void> _open(int surah, [int ayah = 1]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => _SurahScreen(surah: surah, startAyah: ayah)),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final qari = _qariOf(context);
    final last = context
        .read<LibraryProvider>()
        .storage
        .settingsBox
        .get(_lastKey) as List?;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('Murottal Al-Quran'), actions: [
        TextButton.icon(
          icon: const Icon(Icons.record_voice_over_rounded),
          label: Text(qari),
          onPressed: () async {
            await _pickQari(context, qari);
            if (mounted) setState(() {});
          },
        ),
      ]),
      body: ListView.builder(
        itemCount: surahNames.length + (last == null ? 0 : 1),
        itemBuilder: (_, i) {
          if (last != null && i == 0) {
            final s = last[0] as int, a = last[1] as int;
            return ListTile(
              autofocus: true,
              leading: Icon(Icons.history_rounded, color: p.accent),
              title: Text('Lanjutkan ${surahNames[s - 1]} ayat $a',
                  style: TextStyle(color: p.textPrimary)),
              onTap: () => _open(s, a),
            );
          }
          final s = i - (last == null ? 0 : 1) + 1;
          return ListTile(
            autofocus: last == null && i == 0,
            leading: Text('$s', style: TextStyle(color: p.textSecondary)),
            title: Text(surahNames[s - 1],
                style: TextStyle(color: p.textPrimary)),
            onTap: () => _open(s),
          );
        },
      ),
    );
  }
}

class _SurahScreen extends StatefulWidget {
  final int surah, startAyah;
  const _SurahScreen({required this.surah, required this.startAyah});

  @override
  State<_SurahScreen> createState() => _SurahScreenState();
}

class _SurahScreenState extends State<_SurahScreen> {
  List<Ayah>? _ayat;
  String? _error;
  late String _qari = _qariOf(context);
  late final AppAudioHandler _handler =
      context.read<PlayerProvider>().audioHandler;
  StreamSubscription<MediaItem?>? _item;
  StreamSubscription<bool>? _playing;
  int? _current; // ayat surah ini yang sedang diputar
  String? _download;

  @override
  void initState() {
    super.initState();
    _load();
    _item = _handler.mediaItem.listen((_) => _sync());
    _playing = _handler.player.playingStream.listen((_) => _sync());
  }

  void _sync() {
    if (!mounted) return;
    final song = _handler.currentSong;
    int? ayah;
    if (song != null && isQuran(song)) {
      final (s, a) = ayahOf(song);
      if (s == widget.surah) ayah = a;
    }
    if (ayah != null && ayah != _current) {
      context
          .read<LibraryProvider>()
          .storage
          .saveSetting(_lastKey, [widget.surah, ayah]);
    }
    setState(() => _current = ayah);
  }

  @override
  void dispose() {
    _item?.cancel();
    _playing?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final ayat = await loadSurah(widget.surah);
      if (mounted) setState(() => _ayat = ayat);
    } catch (e) {
      if (mounted) setState(() => _error = 'Teks gagal dimuat: $e');
    }
  }

  Future<void> _play(int ayah) => _handler.playSongs([
        for (final a in _ayat!) ayahSong(widget.surah, a.number, _qari)
      ], initialIndex: ayah - 1);

  Future<void> _downloadAll() async {
    if (_download != null) return;
    final ayat = _ayat!, qari = _qari;
    var failed = 0;
    for (var i = 0; i < ayat.length && mounted; i++) {
      setState(() => _download = '${i + 1}/${ayat.length}');
      try {
        await fetchAyah(
            ayahSong(widget.surah, ayat[i].number, qari).localPath!);
      } catch (_) {
        if (++failed >= 3) break;
      }
    }
    if (!mounted) return;
    setState(() => _download = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(failed == 0
            ? 'Surah tersimpan, bisa diputar tanpa internet'
            : 'Sebagian ayat gagal diunduh, coba lagi')));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final ayat = _ayat;
    final repeat = context.watch<PlayerProvider>().repeatMode;
    final playing = _current != null && _handler.player.playing;
    final shown = ayat == null
        ? null
        : ayat[((_current ?? widget.startAyah) - 1).clamp(0, ayat.length - 1)];
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        title: Text(surahNames[widget.surah - 1]),
        actions: const [CastButton()],
      ),
      body: _error != null
          ? Center(
              child: TextButton(
                  autofocus: true,
                  onPressed: _load,
                  child: Text('$_error\nTekan untuk coba lagi',
                      textAlign: TextAlign.center)))
          : ayat == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Container(
                      constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.34),
                      width: double.infinity,
                      margin: const EdgeInsets.symmetric(horizontal: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                          color: p.surfaceElevated,
                          borderRadius: BorderRadius.circular(16)),
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            Text(shown!.arabic,
                                textAlign: TextAlign.center,
                                textDirection: TextDirection.rtl,
                                style: TextStyle(
                                    color: p.textPrimary,
                                    fontSize: 28,
                                    height: 2)),
                            const SizedBox(height: 8),
                            Text('${shown.number}. ${shown.translation}',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: p.textSecondary)),
                          ],
                        ),
                      ),
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.skip_previous_rounded),
                          onPressed: _current == null
                              ? null
                              : () => _play(max1(_current! - 1)),
                        ),
                        IconButton.filled(
                          autofocus: true,
                          icon: Icon(playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded),
                          onPressed: () => _current == null
                              ? _play(widget.startAyah)
                              : playing
                                  ? _handler.pause()
                                  : _handler.play(),
                        ),
                        IconButton(
                          icon: const Icon(Icons.skip_next_rounded),
                          onPressed: _current == null || _current == ayat.length
                              ? null
                              : () => _play(_current! + 1),
                        ),
                        IconButton(
                          tooltip: 'Ulangi: mati, surah, ayat',
                          icon: Icon(
                              repeat == RepeatMode.one
                                  ? Icons.repeat_one_rounded
                                  : Icons.repeat_rounded,
                              color: repeat == RepeatMode.off ? null : p.accent),
                          onPressed: context.read<PlayerProvider>().cycleRepeatMode,
                        ),
                        TextButton(
                          onPressed: () async {
                            final name = await _pickQari(context, _qari);
                            if (name == null || !mounted) return;
                            setState(() => _qari = name);
                            if (_current != null) _play(_current!);
                          },
                          child: Text(_qari),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.download_rounded),
                          label: Text(_download ?? 'Unduh surah'),
                          onPressed: _downloadAll,
                        ),
                      ],
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: ayat.length,
                        itemBuilder: (_, i) => ListTile(
                          selected: _current == ayat[i].number,
                          selectedTileColor: p.accent.withValues(alpha: 0.18),
                          leading: Text('${ayat[i].number}',
                              style: TextStyle(color: p.textSecondary)),
                          title: Text(ayat[i].arabic,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textDirection: TextDirection.rtl,
                              style: TextStyle(
                                  color: p.textPrimary, fontSize: 20)),
                          onTap: () => _play(ayat[i].number),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }

  static int max1(int n) => n < 1 ? 1 : n;
}
