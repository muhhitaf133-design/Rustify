import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import '../services/iptv.dart';
import '../services/native_bridge.dart';

/// Layar penuh.
/// Atas/bawah: ganti siaran. Kiri: daftar samping. OK: jeda. Angka: lompat.
class TvPlayerScreen extends StatefulWidget {
  final List<TvChannel> channels;
  final int startIndex;
  final ValueChanged<TvChannel> onTuned;
  final String? Function(TvChannel) nowOn;
  const TvPlayerScreen(
      {super.key,
      required this.channels,
      required this.startIndex,
      required this.onTuned,
      required this.nowOn});

  @override
  State<TvPlayerScreen> createState() => _TvPlayerScreenState();
}

class _TvPlayerScreenState extends State<TvPlayerScreen> {
  static const _rowHeight = 48.0;
  late int _index = widget.startIndex;
  VideoPlayerController? _video;
  bool _failed = false;
  bool _showName = true;
  bool _panel = false;
  int _cursor = 0; // 0 = timer tidur, 1.. = siaran
  String _digits = '';
  Timer? _hide, _zap, _digitTimer, _sleep;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    NativeBridge.keepScreenOn(true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _armSleep();
    _tune();
  }

  void _armSleep() {
    _sleep?.cancel();
    final left = TvSleep.left;
    if (left == null) return;
    _sleep = Timer(left, () {
      TvSleep.done();
      if (mounted) Navigator.of(context).pop();
    });
  }

  void _flashName() {
    _hide?.cancel();
    setState(() => _showName = true);
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showName = false);
    });
  }

  Future<void> _tune({bool asHls = false}) async {
    final old = _video;
    final channel = widget.channels[_index];
    final next = VideoPlayerController.networkUrl(Uri.parse(channel.url),
        httpHeaders: channel.headers,
        formatHint: asHls ? VideoFormat.hls : null);
    _video = next;
    _failed = false;
    _flashName();
    widget.onTuned(channel);
    // Lepas dekoder lama dulu: TV box hanya punya sedikit dekoder.
    await old?.dispose();
    if (!mounted || _video != next) return;
    void fail() {
      if (!mounted || _video != next || _failed) return;
      deadChannels.add(channel.url);
      setState(() => _failed = true);
    }

    try {
      await next.initialize().timeout(const Duration(seconds: 20));
      if (!mounted || _video != next) return;
      deadChannels.remove(channel.url);
      next.addListener(() {
        if (next.value.hasError) fail();
      });
      await next.play();
      if (mounted) setState(() {});
    } catch (_) {
      // Tautan tanpa akhiran berkas sering kali sebenarnya HLS.
      final path = Uri.parse(channel.url).pathSegments;
      if (!asHls &&
          mounted &&
          _video == next &&
          (path.isEmpty || !path.last.contains('.'))) {
        return _tune(asHls: true);
      }
      fail();
    }
  }

  /// Ganti nomor siaran; pemutar baru dibuka setelah tombol berhenti ditekan.
  void _goTo(int index) {
    _index = index % widget.channels.length;
    _flashName();
    _zap?.cancel();
    _zap = Timer(const Duration(milliseconds: 350), () {
      if (mounted) _tune();
    });
  }

  void _typeDigit(int d) {
    _digitTimer?.cancel();
    setState(() => _digits = '$_digits$d');
    if (_digits.length >= '${widget.channels.length}'.length) {
      _commitDigits();
    } else {
      _digitTimer = Timer(const Duration(milliseconds: 1500), _commitDigits);
    }
  }

  void _commitDigits() {
    _digitTimer?.cancel();
    if (!mounted) return;
    final n = int.tryParse(_digits);
    setState(() => _digits = '');
    if (n != null && n >= 1 && n <= widget.channels.length) _goTo(n - 1);
  }

  void _openPanel() {
    setState(() {
      _panel = true;
      _cursor = _index + 1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  void _follow() {
    if (!_scroll.hasClients) return;
    final view = _scroll.position.viewportDimension;
    _scroll.jumpTo((_cursor * _rowHeight - view / 2)
        .clamp(0.0, _scroll.position.maxScrollExtent));
  }

  void _pick(int row) {
    if (row == 0) {
      setState(TvSleep.cycle);
      _armSleep();
      return;
    }
    setState(() => _panel = false);
    if (row - 1 != _index || _failed) _goTo(row - 1);
  }

  void _toggle() {
    final v = _video;
    if (v == null || !v.value.isInitialized) return;
    v.value.isPlaying ? v.pause() : v.play();
    _flashName();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final down = e is KeyDownEvent;
    final up = k == LogicalKeyboardKey.arrowUp;
    final dn = k == LogicalKeyboardKey.arrowDown;
    final ok = k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter;
    final menu = k == LogicalKeyboardKey.contextMenu;
    final digit = k.keyLabel.length == 1
        ? int.tryParse(k.keyLabel)
        : k.keyLabel.startsWith('Numpad ')
            ? int.tryParse(k.keyLabel.substring(7))
            : null;

    if (_panel) {
      if (up || dn) {
        setState(() => _cursor =
            (_cursor + (dn ? 1 : -1)) % (widget.channels.length + 1));
        _follow();
      } else if (ok && down) {
        _pick(_cursor);
      } else if (down &&
          (k == LogicalKeyboardKey.arrowLeft ||
              k == LogicalKeyboardKey.arrowRight ||
              menu)) {
        setState(() => _panel = false);
      } else if (!ok) {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }

    if (up || k == LogicalKeyboardKey.channelUp) {
      _goTo(_index + 1);
    } else if (dn || k == LogicalKeyboardKey.channelDown) {
      _goTo(_index - 1);
    } else if (down && (k == LogicalKeyboardKey.arrowLeft || menu)) {
      _openPanel();
    } else if (down && digit != null) {
      _typeDigit(digit);
    } else if (ok && down) {
      _digits.isEmpty ? _toggle() : _commitDigits();
    } else if (down && k == LogicalKeyboardKey.mediaPlayPause) {
      _toggle();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _hide?.cancel();
    _zap?.cancel();
    _digitTimer?.cancel();
    _sleep?.cancel();
    _scroll.dispose();
    _video?.dispose();
    NativeBridge.keepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Widget _label(String text) => Container(
        color: Colors.black87,
        padding: const EdgeInsets.all(12),
        child: Text(text,
            style: const TextStyle(color: Colors.white, fontSize: 18)),
      );

  @override
  Widget build(BuildContext context) {
    final v = _video;
    final ready = v != null && v.value.isInitialized;
    return PopScope(
      canPop: !_panel,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _panel = false);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          autofocus: true,
          onKeyEvent: _onKey,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      _panel ? setState(() => _panel = false) : _toggle(),
                  onVerticalDragEnd: (d) => _goTo(
                      _index + ((d.primaryVelocity ?? 0) < 0 ? 1 : -1)),
                  onHorizontalDragEnd: (_) => _openPanel(),
                  child: Center(
                    child: _failed
                        ? const Text(
                            'Siaran ini sedang tidak tersedia.\nTekan atas/bawah untuk ganti.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white70))
                        : ready
                            ? AspectRatio(
                                aspectRatio: v.value.aspectRatio,
                                child: VideoPlayer(v))
                            : const CircularProgressIndicator(),
                  ),
                ),
              ),
              if (_digits.isNotEmpty)
                Positioned(right: 24, top: 24, child: _label(_digits)),
              if (_showName && !_panel)
                Positioned(
                  left: 24,
                  bottom: 24,
                  right: 24,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _label(
                        '${_index + 1}  ${widget.channels[_index].name}'
                        '${widget.nowOn(widget.channels[_index]) == null ? '' : '\n${widget.nowOn(widget.channels[_index])}'}'),
                  ),
                ),
              if (_panel)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 300,
                  child: Material(
                    color: Colors.black87,
                    child: ListView.builder(
                      controller: _scroll,
                      itemExtent: _rowHeight,
                      itemCount: widget.channels.length + 1,
                      itemBuilder: (_, i) => InkWell(
                        canRequestFocus: false,
                        onTap: () => _pick(i),
                        child: Container(
                          color: i == _cursor ? Colors.white24 : null,
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                              i == 0
                                  ? TvSleep.label
                                  : '$i  ${widget.channels[i - 1].name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: i == _index + 1
                                      ? Colors.amber
                                      : Colors.white)),
                        ),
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
}
