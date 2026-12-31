import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../services/epg.dart';
import '../services/iptv.dart';
import 'tv_player_screen.dart';
import 'tv_web_screen.dart';

class TvChannelsScreen extends StatefulWidget {
  const TvChannelsScreen({super.key});

  @override
  State<TvChannelsScreen> createState() => _TvChannelsScreenState();
}

class _TvChannelsScreenState extends State<TvChannelsScreen> {
  static const _customKey = 'tv_custom_m3u';
  static const _favKey = 'tv_favorites';
  static const _lastKey = 'tv_last';
  static const _guideKey = 'tv_guide';
  Map<String, List<Show>> _guide = {};
  int _guideRequest = 0;
  Set<String> _favorites = {};
  int _focused = -1;
  bool _okDown = false, _okLong = false;
  String _source = officialSource;
  List<TvChannel>? _channels;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _channels = officialChannels;
    final box = context.read<LibraryProvider>().storage.settingsBox;
    _favorites = {...?(box.get(_favKey) as List?)?.cast<String>()};
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadGuide();
      _resume();
    });
  }

  /// Lanjutkan siaran yang terakhir ditonton.
  Future<void> _resume() async {
    final last = context
        .read<LibraryProvider>()
        .storage
        .settingsBox
        .get(_lastKey) as List?;
    if (!mounted || last == null || last.length != 2) return;
    final source = last[0] as String;
    if (source != _source) await _load(source);
    if (!mounted || _source != source) return;
    final i = _sorted.indexWhere((c) => c.url == last[1]);
    if (i >= 0) _open(i);
  }

  String? _nowOn(TvChannel c) {
    final now = DateTime.now();
    return describeShows(_guide[epgKey(c.id)], now) ??
        describeShows(_guide[epgKey(c.name)], now);
  }

  /// Muat jadwal XMLTV untuk siaran yang sedang ditampilkan.
  Future<void> _loadGuide({bool report = false}) async {
    final url = context
        .read<LibraryProvider>()
        .storage
        .settingsBox
        .get(_guideKey) as String?;
    final channels = _channels;
    if (url == null || channels == null) return;
    final request = ++_guideRequest;
    String? message;
    try {
      final guide = await loadGuide(url, {
        for (final c in channels) ...[epgKey(c.id), epgKey(c.name)]
      }..remove(''));
      if (!mounted || request != _guideRequest) return;
      setState(() => _guide = guide);
      if (guide.isEmpty) {
        message = 'Tidak ada jadwal yang cocok dengan daftar siaran ini';
      }
    } catch (e) {
      message = 'Jadwal gagal dimuat: $e';
    }
    if (report && message != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _editGuide() async {
    final storage = context.read<LibraryProvider>().storage;
    final ctrl = TextEditingController(
        text: storage.settingsBox.get(_guideKey) as String?);
    final url = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tautan jadwal (XMLTV)'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration:
              const InputDecoration(hintText: 'https://...xml atau .xml.gz'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, ctrl.text),
              child: const Text('Simpan')),
        ],
      ),
    );
    if (url == null || !url.trim().startsWith('http')) return;
    await storage.saveSetting(_guideKey, url.trim());
    if (mounted) _loadGuide(report: true);
  }

  List<TvChannel> get _sorted =>
      sortChannels(_channels ?? const [], _favorites, deadChannels);

  void _remember(TvChannel channel) {
    context
        .read<LibraryProvider>()
        .storage
        .saveSetting(_lastKey, [_source, channel.url]);
  }

  void _toggleFavorite(TvChannel channel) {
    final added = !_favorites.remove(channel.url);
    if (added) _favorites.add(channel.url);
    context
        .read<LibraryProvider>()
        .storage
        .saveSetting(_favKey, _favorites.toList());
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(
              '${channel.name} ${added ? 'masuk' : 'keluar dari'} favorit')));
  }

  /// OK sebentar = putar, OK ditahan = favorit.
  KeyEventResult _onListKey(FocusNode _, KeyEvent e) {
    final k = e.logicalKey;
    final list = _sorted;
    final valid = _focused >= 0 && _focused < list.length;
    if (k == LogicalKeyboardKey.contextMenu) {
      if (e is KeyDownEvent && valid) _toggleFavorite(list[_focused]);
      return KeyEventResult.handled;
    }
    if (k != LogicalKeyboardKey.select && k != LogicalKeyboardKey.enter) {
      return KeyEventResult.ignored;
    }
    if (e is KeyDownEvent) {
      _okDown = true;
      _okLong = false;
    } else if (e is KeyRepeatEvent) {
      if (_okDown && !_okLong && valid) {
        _okLong = true;
        _toggleFavorite(list[_focused]);
      }
    } else if (e is KeyUpEvent) {
      if (_okDown && !_okLong && valid) _open(_focused);
      _okDown = false;
    }
    return KeyEventResult.handled;
  }

  String? get _customUrl => context
      .read<LibraryProvider>()
      .storage
      .settingsBox
      .get(_customKey) as String?;

  Future<void> _load(String source) async {
    final request = ++_request;
    if (source == officialSource) {
      setState(() {
        _source = source;
        _channels = officialChannels;
        _error = null;
      });
      _loadGuide();
      return;
    }
    final url = tvSources[source] ?? _customUrl;
    if (url == null) return;
    setState(() {
      _source = source;
      _channels = null;
      _error = null;
    });
    try {
      final list = await loadChannels(url);
      if (!mounted || request != _request) return;
      setState(() => _channels = list);
      _loadGuide();
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() => _error = 'Daftar siaran gagal dimuat: $e');
    }
  }

  Future<void> _editCustom() async {
    final storage = context.read<LibraryProvider>().storage;
    final ctrl = TextEditingController(text: _customUrl);
    final url = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Tautan M3U sendiri'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'https://...m3u'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, ctrl.text),
              child: const Text('Buka')),
        ],
      ),
    );
    if (url == null || !url.trim().startsWith('http')) return;
    await storage.saveSetting(_customKey, url.trim());
    if (mounted) _load('Punyaku');
  }

  Future<void> _open(int index) async {
    context.read<PlayerProvider>().audioHandler.pause();
    // Kosongkan gambar sampul agar RAM lega untuk video.
    PaintingBinding.instance.imageCache.clear();
    final list = _sorted;
    final official = _source == officialSource;
    if (official) _remember(list[index]);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => official
            ? TvWebScreen(channel: list[index])
            : TvPlayerScreen(
                channels: list,
                startIndex: index,
                onTuned: _remember,
                nowOn: _nowOn),
      ),
    );
    if (mounted) setState(() {}); // urutan bisa berubah
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final channels = _channels == null ? null : _sorted;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('Siaran TV'), actions: [
        TextButton.icon(
          icon: const Icon(Icons.calendar_month_outlined),
          label: const Text('Jadwal'),
          onPressed: _editGuide,
        ),
        TextButton.icon(
          icon: const Icon(Icons.bedtime_outlined),
          label: Text(TvSleep.label),
          onPressed: () => setState(TvSleep.cycle),
        ),
      ]),
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final name in [
                  officialSource,
                  ...tvSources.keys,
                  if (_customUrl != null) 'Punyaku'
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(name),
                      selected: _source == name,
                      onSelected: (_) => _load(name),
                    ),
                  ),
                ActionChip(
                    label: const Text('+ Tautan M3U'), onPressed: _editCustom),
              ],
            ),
          ),
          Expanded(
            child: _error != null
                ? Center(
                    child: TextButton(
                        onPressed: () => _load(_source),
                        child: Text('$_error\nTekan untuk coba lagi',
                            textAlign: TextAlign.center)))
                : channels == null
                    ? const Center(child: CircularProgressIndicator())
                    : Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: _onListKey,
                        child: ListView.builder(
                        itemExtent: 60,
                        itemCount: channels.length,
                        itemBuilder: (_, i) {
                          final c = channels[i];
                          final dead = deadChannels.contains(c.url);
                          return ListTile(
                            autofocus: i == 0,
                            onFocusChange: (has) {
                              if (has) _focused = i;
                            },
                            leading: Text('${i + 1}',
                                style: TextStyle(color: p.textSecondary)),
                            trailing: _favorites.contains(c.url)
                                ? Icon(Icons.star_rounded, color: p.accent)
                                : null,
                            title: Text(c.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: dead
                                        ? p.textSecondary
                                        : p.textPrimary)),
                            subtitle: Text(
                                dead
                                    ? 'Tadi gagal diputar'
                                    : _nowOn(c) ?? c.group,
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: TextStyle(
                                    color: p.textSecondary, fontSize: 11)),
                            onTap: () => _open(i),
                            onLongPress: () => _toggleFavorite(c),
                          );
                        },
                      )),
          ),
        ],
      ),
    );
  }
}
