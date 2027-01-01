import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/theme_provider.dart';
import '../services/epg.dart';
import '../services/iptv.dart';
import '../services/native_bridge.dart';
import '../widgets/alive_effects.dart';
import '../widgets/tv_focusable.dart';

/// Pemutar Siaran TV terpadu & otomatis tanpa konfigurasi manual.
/// Memutar langsung stream HLS (.m3u8) lewat pemutar video bawaan aplikasi,
/// dengan cadangan otomatis multi-sumber & embed bersih in-app (tanpa keluar aplikasi).
class TvPlayerScreen extends StatefulWidget {
  final List<TvChannel>? initialChannels;
  final int initialIndex;

  const TvPlayerScreen({
    super.key,
    this.initialChannels,
    this.initialIndex = 0,
  });

  @override
  State<TvPlayerScreen> createState() => _TvPlayerScreenState();
}

class _TvPlayerScreenState extends State<TvPlayerScreen>
    with WidgetsBindingObserver {
  static const _favKey = 'tv_favorites';
  static const _lastKey = 'tv_last';
  static const _rowHeight = 62.0;

  static const _cleanChromeUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36';

  static const _embedAutoPlayJs = r'''
(function(){
  try {
    window.open = function(u){
      if(u && (u.startsWith('http://') || u.startsWith('https://'))){
        location.href = u;
      }
      return null;
    };
  } catch(_){}
  if (!document.getElementById('rustify-tv-css')) {
    var st = document.createElement('style');
    st.id = 'rustify-tv-css';
    st.textContent = 'html,body{background:#000!important;overflow:hidden!important;} [class*="app-banner"],[class*="open-app"],[class*="smartbanner"],[id*="smartbanner"]{display:none!important;}';
    (document.head || document.documentElement).appendChild(st);
  }
  if (window.__rTvInt) clearInterval(window.__rTvInt);
  var n = 0;
  window.__rTvInt = setInterval(function(){
    var v = document.querySelector('video');
    if (v) {
      try { v.muted = false; v.volume = 1.0; } catch(_){}
      try { v.play().catch(function(){ v.muted = true; v.play().catch(function(){}); }); } catch(_){}
      try {
        v.style.objectFit = 'contain';
        if (v.clientHeight < 120) { v.style.width = '100vw'; v.style.height = '100vh'; }
      } catch(_){}
      if (!v.paused) { clearInterval(window.__rTvInt); window.__rTvInt = null; }
    }
    if (++n > 24) { clearInterval(window.__rTvInt); window.__rTvInt = null; }
  }, 500);
})();
''';

  String _source = officialSource;
  String _officialCategory = 'Semua';
  late List<TvChannel> _rawChannels = widget.initialChannels ?? officialChannels;
  List<TvChannel> _enrichedOfficial = officialChannels;
  Set<String> _favorites = {};
  Map<String, List<Show>> _guide = {};
  int _index = 0;
  TvChannel? _playingChannel;

  VideoPlayerController? _video;
  WebViewController? _webCtrl;
  Widget? _webFullscreen;
  VoidCallback? _leaveWebFullscreen;
  bool _webMode = false;
  int _webProgress = 0;
  bool _webSuspended = false;

  bool _loading = true;
  String _statusText = 'Menyiapkan siaran...';
  bool _failed = false;
  bool _fillScreen = false;
  bool _showOverlay = true;
  bool _drawer = false;
  bool _loadingSource = false;
  String? _sourceError;

  int _cursor = 0;
  int _tuneGen = 0;
  int _sourceReq = 0;
  int _midRecoveryCount = 0;
  String _digits = '';
  String _search = '';
  bool _isTvMode = false;

  Timer? _hideTimer;
  Timer? _zapTimer;
  Timer? _digitTimer;
  Timer? _sleepTimer;
  final ScrollController _drawerScroll = ScrollController();
  final FocusNode _playerFocusNode = FocusNode(debugLabel: 'tv_player_root');
  final FocusScopeNode _drawerFocusScope =
      FocusScopeNode(debugLabel: 'tv_drawer_scope');

  final ValueNotifier<Offset> _webCursor = ValueNotifier(const Offset(0.5, 0.5));
  final ValueNotifier<bool> _showWebCursor = ValueNotifier(false);

  List<TvChannel> get _channels {
    if (_source == 'Favorit') {
      final favList = _enrichedOfficial
          .where((c) => _favorites.contains(c.url))
          .toList();
      return favList.isNotEmpty ? favList : _enrichedOfficial;
    }
    var base = _source == officialSource ? _enrichedOfficial : _rawChannels;
    if (_source == officialSource && _officialCategory != 'Semua') {
      base = base.where((c) => c.category == _officialCategory).toList();
    }
    final sorted = sortChannels(base, _favorites, deadChannels);
    if (_search.trim().isEmpty) return sorted;
    final q = _search.trim().toLowerCase();
    return sorted
        .where((c) =>
            c.name.toLowerCase().contains(q) ||
            c.group.toLowerCase().contains(q) ||
            c.category.toLowerCase().contains(q))
        .toList();
  }

  TvChannel? get _currentChannel {
    final list = _channels;
    if (list.isEmpty) return null;
    if (_index < 0 || _index >= list.length) _index = 0;
    return list[_index];
  }

  TvChannel? get _activeChannel => _playingChannel ?? _currentChannel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.keepScreenOn(true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    PaintingBinding.instance.imageCache.clear();

    _index = widget.initialIndex;
    _isTvMode = context.read<ThemeProvider>().isTvMode;
    final box = context.read<LibraryProvider>().storage.settingsBox;
    _favorites = {...?(box.get(_favKey) as List?)?.cast<String>()};
    _armSleep();

    if (!_isTvMode) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PlayerProvider>().audioHandler.pause();
      _bootAndAutoWatch();
    });
  }

  Future<void> _bootAndAutoWatch() async {
    final box = context.read<LibraryProvider>().storage.settingsBox;
    final last = box.get(_lastKey) as List?;
    if (widget.initialChannels == null && last != null && last.length == 2) {
      final lastSource = last[0]?.toString() ?? officialSource;
      final lastUrl = last[1]?.toString() ?? '';
      if (lastSource == officialSource) {
        final idx = _channels.indexWhere((c) => c.url == lastUrl);
        if (idx >= 0) _index = idx;
      } else if (tvSources.containsKey(lastSource)) {
        // Mulai dulu langsung siaran nasional sambil muat kategori terakhir, atau langsung muat
        unawaited(_switchSource(lastSource, autoSelectUrl: lastUrl));
      }
    }
    // Langsung putar siaran secara otomatis tanpa menunggu config/klik manual!
    unawaited(_tune());
    // Secara diam-diam perkaya siaran nasional & jadwal EPG otomatis di latar belakang.
    unawaited(_preloadIndonesiaAndGuide());
  }

  Future<void> _preloadIndonesiaAndGuide() async {
    try {
      final idUrl = tvSources['Indonesia Lengkap'];
      if (idUrl != null) {
        final list = await loadChannels(idUrl);
        if (mounted && list.isNotEmpty) {
          final currentUrl = _activeChannel?.url;
          setState(() {
            _enrichedOfficial = enrichOfficialChannels(officialChannels, list);
            if (_source == officialSource && currentUrl != null) {
              final nextIdx = _channels.indexWhere((c) => c.url == currentUrl);
              if (nextIdx >= 0) _index = nextIdx;
            }
          });
        }
      }
    } catch (_) {}

    try {
      final wanted = <String>{
        for (final c in _enrichedOfficial) ...[epgKey(c.id), epgKey(c.name)],
      }..remove('');
      if (wanted.isNotEmpty) {
        final guide = await loadGuide(defaultEpgUrl, wanted);
        if (mounted && guide.isNotEmpty) {
          setState(() => _guide = guide);
        }
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      if (_webMode && _webCtrl != null) {
        _webSuspended = true;
        _webCtrl!.loadRequest(Uri.parse('about:blank'));
      } else if (_video != null && _video!.value.isInitialized) {
        _video!.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_webMode && _webSuspended) {
        _webSuspended = false;
        _tune();
      } else if (!_webMode &&
          _video != null &&
          _video!.value.isInitialized &&
          !_video!.value.isPlaying) {
        _video!.play();
      }
    }
  }

  @override
  void dispose() {
    _tuneGen++;
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    _zapTimer?.cancel();
    _digitTimer?.cancel();
    _sleepTimer?.cancel();
    _drawerScroll.dispose();
    _playerFocusNode.dispose();
    _drawerFocusScope.dispose();
    _video?.dispose();
    _webCtrl?.loadRequest(Uri.parse('about:blank'));
    _webCursor.dispose();
    _showWebCursor.dispose();
    NativeBridge.keepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (!_isTvMode) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
    super.dispose();
  }

  void _armSleep() {
    _sleepTimer?.cancel();
    final left = TvSleep.left;
    if (left == null) return;
    _sleepTimer = Timer(left, () {
      TvSleep.done();
      if (mounted) Navigator.of(context).pop();
    });
  }

  void _pulseOverlay({bool autoHide = true}) {
    _hideTimer?.cancel();
    if (!_showOverlay && mounted) {
      setState(() => _showOverlay = true);
    }
    if (autoHide && !_drawer && !_loading && !_failed) {
      _hideTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && !_drawer && !_loading && !_failed) {
          setState(() => _showOverlay = false);
        }
      });
    }
  }

  String? _nowOn(TvChannel c) {
    final now = DateTime.now();
    return describeShows(_guide[epgKey(c.id)], now) ??
        describeShows(_guide[epgKey(c.name)], now);
  }

  void _remember(TvChannel c) {
    context
        .read<LibraryProvider>()
        .storage
        .saveSetting(_lastKey, [_source, c.url]);
  }

  VideoFormat? _formatHintFor(String url, {bool forceHls = false}) {
    if (forceHls) return VideoFormat.hls;
    final lower = url.toLowerCase();
    if (lower.contains('.m3u8') || lower.contains('m3u8')) {
      return VideoFormat.hls;
    }
    if (lower.contains('.mpd') || lower.contains('manifest.mpd')) {
      return VideoFormat.dash;
    }
    if (lower.contains('.ism') || lower.contains('/manifest')) {
      return VideoFormat.ss;
    }
    return null;
  }

  Future<void> _disposeVideoController() async {
    final old = _video;
    _video = null;
    if (old != null) {
      try {
        await old.dispose();
      } catch (_) {}
    }
  }

  Future<WebViewController> _ensureWebController() async {
    if (_webCtrl != null) return _webCtrl!;
    late final WebViewController ctrl;
    ctrl = WebViewController(onPermissionRequest: (request) {
      final ok = request.platform.types.every(
          (t) => t == AndroidWebViewPermissionResourceType.protectedMediaId);
      ok ? request.grant() : request.deny();
    })
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_cleanChromeUa)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (v) {
          if (mounted && _webMode) setState(() => _webProgress = v);
        },
        onPageFinished: (_) {
          if (_webMode) ctrl.runJavaScript(_embedAutoPlayJs);
        },
        onNavigationRequest: (req) {
          final lower = req.url.toLowerCase();
          if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
            return NavigationDecision.prevent;
          }
          if (lower.contains('play.google.com') ||
              lower.contains('market.android.com') ||
              lower.contains('app.link/')) {
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ));

    final platform = ctrl.platform;
    if (platform is AndroidWebViewController) {
      await platform.setUseWideViewPort(true);
      await platform.setMediaPlaybackRequiresUserGesture(false);
      await platform.setCustomWidgetCallbacks(
        onShowCustomWidget: (widget, onHidden) {
          if (!mounted) return;
          setState(() {
            _webFullscreen = widget;
            _leaveWebFullscreen = onHidden;
          });
        },
        onHideCustomWidget: () {
          if (mounted) {
            setState(() {
              _webFullscreen = null;
              _leaveWebFullscreen = null;
            });
          }
        },
      );
    }
    _webCtrl = ctrl;
    return ctrl;
  }

  Future<bool> _tryPlayNativeCandidate(
    TvStreamCandidate cand,
    int gen, {
    bool forceHls = false,
    bool hasFallback = false,
  }) async {
    if (!mounted || gen != _tuneGen) return false;
    await _disposeVideoController();
    if (!mounted || gen != _tuneGen) return false;

    final hint = _formatHintFor(cand.url, forceHls: forceHls);
    final ctrl = VideoPlayerController.networkUrl(
      Uri.parse(cand.url),
      httpHeaders: cand.headers,
      formatHint: hint,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: false),
    );

    try {
      await ctrl.initialize().timeout(
            hasFallback ? const Duration(seconds: 4) : const Duration(seconds: 9),
          );
      if (!mounted || gen != _tuneGen) {
        await ctrl.dispose();
        return false;
      }
      _video = ctrl;
      _webMode = false;
      _loading = false;
      _failed = false;

      ctrl.addListener(() {
        if (!mounted || gen != _tuneGen || _video != ctrl) return;
        if (ctrl.value.hasError && _midRecoveryCount < 2) {
          _midRecoveryCount++;
          _tune(skipPrimary: true);
        }
      });

      await ctrl.play();
      if (!mounted || gen != _tuneGen) return false;
      setState(() {});
      _pulseOverlay(autoHide: true);
      return true;
    } catch (_) {
      try {
        await ctrl.dispose();
      } catch (_) {}
      // Jika tanpa formatHint gagal dan belum ada fallback lain, coba sekali dengan HLS eksplisit
      if (!forceHls &&
          !hasFallback &&
          hint == null &&
          mounted &&
          gen == _tuneGen) {
        return _tryPlayNativeCandidate(
          cand,
          gen,
          forceHls: true,
          hasFallback: hasFallback,
        );
      }
      return false;
    }
  }

  Future<void> _tune({bool skipPrimary = false}) async {
    final channel = _currentChannel;
    if (channel == null) return;

    final gen = ++_tuneGen;
    if (!skipPrimary) _midRecoveryCount = 0;

    setState(() {
      _playingChannel = channel;
      _loading = true;
      _failed = false;
      _webMode = false;
      _webFullscreen = null;
      _statusText = 'Menghubungkan ${channel.name}...';
      _showOverlay = true;
    });
    _hideTimer?.cancel();
    _remember(channel);

    // Pastikan dekoder video sebelumnya & WebView sebelumnya benar-benar berhenti dulu
    await _disposeVideoController();
    if (_webCtrl != null) {
      unawaited(_webCtrl!.loadRequest(Uri.parse('about:blank')));
    }
    if (!mounted || gen != _tuneGen) return;

    final rawCandidates = channel.allCandidates;
    final startAt =
        skipPrimary && rawCandidates.length > 1 ? 1 : 0;

    for (var i = startAt; i < rawCandidates.length; i++) {
      if (!mounted || gen != _tuneGen) return;
      final raw = rawCandidates[i];
      if (raw.kind == TvSourceKind.transmediaHtml ||
          raw.kind == TvSourceKind.youtubeLive) {
        setState(() {
          _statusText = 'Mencari stream langsung ${channel.name}...';
        });
      }

      final resolvedList = await resolveCandidateStep(raw);
      if (!mounted || gen != _tuneGen) return;

      for (var j = 0; j < resolvedList.length; j++) {
        final cand = resolvedList[j];
        if (!mounted || gen != _tuneGen) return;
        final hasMore =
            (j + 1 < resolvedList.length) || (i + 1 < rawCandidates.length);

        if (cand.kind == TvSourceKind.directMedia) {
          setState(() => _statusText = 'Memutar ${channel.name}...');
          final ok = await _tryPlayNativeCandidate(
            cand,
            gen,
            hasFallback: hasMore,
          );
          if (ok) {
            deadChannels.remove(channel.url);
            return;
          }
        } else if (cand.kind == TvSourceKind.webEmbed) {
          final web = await _ensureWebController();
          if (!mounted || gen != _tuneGen) return;
          setState(() {
            _webMode = true;
            _loading = false;
            _failed = false;
            _webProgress = 10;
            _statusText = 'Menayangkan ${channel.name} (In-App)';
          });
          await web.loadRequest(
            Uri.parse(cand.url),
            headers: cand.headers,
          );
          if (!mounted || gen != _tuneGen) return;
          deadChannels.remove(channel.url);
          _pulseOverlay(autoHide: true);
          return;
        }
      }
    }

    if (!mounted || gen != _tuneGen) return;
    deadChannels.add(channel.url);
    setState(() {
      _loading = false;
      _failed = true;
      _showOverlay = true;
      _statusText = 'Siaran ${channel.name} sedang offline / tidak terjangkau.';
    });
  }

  void _goTo(int nextIndex) {
    final list = _channels;
    if (list.isEmpty) return;
    setState(() {
      _index = ((nextIndex % list.length) + list.length) % list.length;
      _cursor = _index;
      _showOverlay = true;
      _failed = false;
    });
    _zapTimer?.cancel();
    _zapTimer = Timer(const Duration(milliseconds: 280), () {
      if (mounted) _tune();
    });
  }

  Future<void> _switchSource(String nextSource, {String? autoSelectUrl}) async {
    final req = ++_sourceReq;
    if (nextSource == officialSource || nextSource == 'Favorit') {
      setState(() {
        _source = nextSource;
        _sourceError = null;
        _loadingSource = false;
        _search = '';
        if (autoSelectUrl != null) {
          final found = _channels.indexWhere((c) => c.url == autoSelectUrl);
          if (found >= 0) _index = found;
        }
        _cursor = _index.clamp(0, (_channels.length - 1).clamp(0, 9999));
      });
      return;
    }

    final url = tvSources[nextSource];
    if (url == null) return;
    setState(() {
      _source = nextSource;
      _loadingSource = true;
      _sourceError = null;
      _search = '';
    });
    try {
      final list = await loadChannels(url);
      if (!mounted || req != _sourceReq) return;
      setState(() {
        _rawChannels = list;
        _loadingSource = false;
        if (autoSelectUrl != null) {
          final found = _channels.indexWhere((c) => c.url == autoSelectUrl);
          if (found >= 0) _index = found;
        }
        _cursor = 0;
      });
      // Muat jadwal tambahan jika ada id baru
      final wanted = <String>{
        for (final c in list.take(80)) ...[epgKey(c.id), epgKey(c.name)],
      }..remove('');
      if (wanted.isNotEmpty) {
        unawaited(loadGuide(defaultEpgUrl, wanted).then((g) {
          if (mounted && g.isNotEmpty) setState(() => _guide = {..._guide, ...g});
        }).catchError((_) {}));
      }
    } catch (e) {
      if (!mounted || req != _sourceReq) return;
      setState(() {
        _loadingSource = false;
        _sourceError = 'Daftar kategori gagal dimuat';
      });
    }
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
          '${channel.name} ${added ? 'ditambahkan ke' : 'dihapus dari'} favorit',
        ),
      ));
  }

  void _togglePlayPause() {
    if (_webMode) {
      _webCtrl?.runJavaScript(
          "var v=document.querySelector('video');if(v){v.paused?v.play():v.pause()}");
      _pulseOverlay(autoHide: true);
      return;
    }
    final v = _video;
    if (v == null || !v.value.isInitialized) return;
    setState(() {
      v.value.isPlaying ? v.pause() : v.play();
    });
    _pulseOverlay(autoHide: true);
  }

  void _typeDigit(int d) {
    _digitTimer?.cancel();
    setState(() => _digits = '$_digits$d');
    final maxLen = '${_channels.length}'.length.clamp(1, 3);
    if (_digits.length >= maxLen) {
      _commitDigits();
    } else {
      _digitTimer = Timer(const Duration(milliseconds: 1400), _commitDigits);
    }
  }

  void _commitDigits() {
    _digitTimer?.cancel();
    if (!mounted) return;
    final n = int.tryParse(_digits);
    setState(() => _digits = '');
    if (n != null && n >= 1 && n <= _channels.length) {
      _goTo(n - 1);
    }
  }

  void _openDrawer() {
    setState(() {
      _drawer = true;
      _showOverlay = true;
      _cursor = _index;
    });
    _hideTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _drawerFocusScope.requestFocus();
      _scrollToCursor();
    });
  }

  void _closeDrawer() {
    setState(() => _drawer = false);
    _pulseOverlay(autoHide: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _playerFocusNode.requestFocus();
    });
  }

  void _scrollToCursor() {
    if (!_drawerScroll.hasClients) return;
    final view = _drawerScroll.position.viewportDimension;
    _drawerScroll.animateTo(
      (_cursor * _rowHeight - view * 0.42)
          .clamp(0.0, _drawerScroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final down = e is KeyDownEvent;
    final up = k == LogicalKeyboardKey.arrowUp;
    final dn = k == LogicalKeyboardKey.arrowDown;
    final left = k == LogicalKeyboardKey.arrowLeft;
    final right = k == LogicalKeyboardKey.arrowRight;
    final ok = k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.gameButtonA;
    final menu = k == LogicalKeyboardKey.contextMenu ||
        k == LogicalKeyboardKey.info ||
        k == LogicalKeyboardKey.guide;

    final digit = k.keyLabel.length == 1
        ? int.tryParse(k.keyLabel)
        : k.keyLabel.startsWith('Numpad ')
            ? int.tryParse(k.keyLabel.substring(7))
            : null;

    if (_drawer) {
      if (k == LogicalKeyboardKey.channelUp) {
        _goTo(_index + 1);
        return KeyEventResult.handled;
      } else if (k == LogicalKeyboardKey.channelDown) {
        _goTo(_index - 1);
        return KeyEventResult.handled;
      } else if (down &&
          (menu ||
              k == LogicalKeyboardKey.escape ||
              k == LogicalKeyboardKey.goBack)) {
        _closeDrawer();
        return KeyEventResult.handled;
      } else if (down && digit != null &&
          FocusManager.instance.primaryFocus?.context
                  ?.findAncestorStateOfType<EditableTextState>() ==
              null) {
        _closeDrawer();
        _typeDigit(digit);
        return KeyEventResult.handled;
      }
      // Biarkan FocusScope drawer mengatur navigasi halus antar kategori, cari, daftar siaran, & favorit.
      return KeyEventResult.ignored;
    }

    if (up || k == LogicalKeyboardKey.channelUp) {
      _goTo(_index + 1);
    } else if (dn || k == LogicalKeyboardKey.channelDown) {
      _goTo(_index - 1);
    } else if (down && (left || menu)) {
      _openDrawer();
    } else if (right && down) {
      if (_webMode) {
        _showWebCursor.value = !_showWebCursor.value;
      } else {
        setState(() {
          _showOverlay = !_showOverlay;
          if (_showOverlay) _pulseOverlay(autoHide: true);
        });
      }
    } else if (_webMode && _showWebCursor.value && down && ok) {
      NativeBridge.tap(_webCursor.value.dx, _webCursor.value.dy);
    } else if (down && digit != null) {
      _typeDigit(digit);
    } else if (ok && down) {
      _digits.isEmpty ? _togglePlayPause() : _commitDigits();
    } else if (down &&
        (k == LogicalKeyboardKey.mediaPlayPause ||
            k == LogicalKeyboardKey.space)) {
      _togglePlayPause();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final channel = _activeChannel;
    final list = _channels;
    final v = _video;
    final videoReady = !_webMode && v != null && v.value.isInitialized;
    final rawRatio = videoReady ? v.value.aspectRatio : (16 / 9);
    final safeRatio =
        (rawRatio.isFinite && rawRatio > 0.35 && rawRatio < 3.5)
            ? rawRatio
            : (16 / 9);

    return PopScope(
      canPop: !_drawer && _webFullscreen == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_drawer) {
          _closeDrawer();
          return;
        }
        if (_webFullscreen != null) {
          _leaveWebFullscreen?.call();
          setState(() {
            _webFullscreen = null;
            _leaveWebFullscreen = null;
          });
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _playerFocusNode,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Lapisan video langsung atau embed bersih in-app
              if (_webMode && _webCtrl != null)
                Positioned.fill(
                  child: ExcludeFocus(
                    child: WebViewWidget(controller: _webCtrl!),
                  ),
                )
              else if (videoReady)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _drawer
                        ? _closeDrawer()
                        : setState(() {
                            _showOverlay = !_showOverlay;
                            if (_showOverlay) _pulseOverlay(autoHide: true);
                          }),
                    onDoubleTap: _togglePlayPause,
                    onVerticalDragEnd: (d) {
                      final vel = d.primaryVelocity ?? 0;
                      if (vel.abs() > 160) {
                        _goTo(_index + (vel < 0 ? 1 : -1));
                      }
                    },
                    onHorizontalDragEnd: (d) {
                      if ((d.primaryVelocity ?? 0) > 160) _openDrawer();
                    },
                    child: Container(
                      color: Colors.black,
                      child: FittedBox(
                        fit: _fillScreen ? BoxFit.cover : BoxFit.contain,
                        clipBehavior: Clip.hardEdge,
                        child: SizedBox(
                          width: 1000,
                          height: 1000 / safeRatio,
                          child: VideoPlayer(v),
                        ),
                      ),
                    ),
                  ),
                )
              else
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _pulseOverlay(autoHide: false),
                    child: const ColoredBox(color: Colors.black),
                  ),
                ),

              if (_webFullscreen != null)
                Positioned.fill(child: ExcludeFocus(child: _webFullscreen!)),

              // Sentuh area tengah saat WebView aktif untuk memunculkan/sembunyikan HUD
              if (_webMode && !_drawer)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 76,
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => _pulseOverlay(autoHide: true),
                  ),
                ),

              // 2. Indikator memuat / gagal
              if (_loading || _failed)
                Center(
                  child: IgnorePointer(
                    ignoring: !_failed,
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 28),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 22, vertical: 18),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.14)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_loading) ...[
                            SizedBox(
                              width: 34,
                              height: 34,
                              child: CircularProgressIndicator(
                                strokeWidth: 3,
                                color: p.accentGlow,
                              ),
                            ),
                            const SizedBox(height: 14),
                          ] else ...[
                            const Icon(Icons.tv_off_rounded,
                                size: 36, color: Colors.orangeAccent),
                            const SizedBox(height: 10),
                          ],
                          Text(
                            _statusText,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (_failed) ...[
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 10,
                              alignment: WrapAlignment.center,
                              children: [
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                      backgroundColor: p.accent),
                                  onPressed: () => _tune(),
                                  icon: const Icon(Icons.refresh_rounded,
                                      size: 18),
                                  label: const Text('Coba Lagi'),
                                ),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(
                                        color: Colors.white38),
                                  ),
                                  onPressed: () => _goTo(_index + 1),
                                  icon: const Icon(Icons.skip_next_rounded,
                                      size: 18),
                                  label: const Text('Siaran Berikutnya'),
                                ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                      foregroundColor: Colors.white70),
                                  onPressed: _openDrawer,
                                  icon: const Icon(Icons.list_rounded,
                                      size: 18),
                                  label: const Text('Daftar Siaran'),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),

              if (_webMode && _webProgress < 100)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: LinearProgressIndicator(
                      value: _webProgress / 100,
                      minHeight: 2.5,
                      color: p.accentGlow,
                      backgroundColor: Colors.transparent,
                    ),
                  ),
                ),

              if (_digits.isNotEmpty)
                Positioned(
                  right: 24,
                  top: 80,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(
                      _digits,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),

              // 3. OSD Top & Bottom Overlay (rapi, responsif, auto-hide)
              if (_showOverlay && !_drawer) ...[
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.84),
                          Colors.black.withValues(alpha: 0.36),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 12, 18),
                        child: Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_back_rounded,
                                  color: Colors.white),
                              tooltip: 'Kembali',
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                            if (channel != null)
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2.5),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFE11D48),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              PulsingLiveDot(
                                                  color: Colors.white, size: 6),
                                              SizedBox(width: 5),
                                              Text(
                                                'LIVE',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w800,
                                                  letterSpacing: 0.6,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '${_index + 1}. ${channel.name}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 16.5,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: -0.3,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _nowOn(channel) ?? channel.group,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11.5,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              const Spacer(),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.16),
                                foregroundColor: Colors.white,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 8),
                              ),
                              onPressed: _openDrawer,
                              icon: const Icon(Icons.tv_rounded, size: 17),
                              label: const Text(
                                'Siaran',
                                style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.88),
                          Colors.black.withValues(alpha: 0.40),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 22, 12, 10),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Siaran Sebelumnya',
                              icon: const Icon(
                                  Icons.skip_previous_rounded,
                                  color: Colors.white),
                              onPressed: () => _goTo(_index - 1),
                            ),
                            IconButton(
                              tooltip: 'Jeda / Putar',
                              icon: Icon(
                                (!_webMode &&
                                        v != null &&
                                        v.value.isInitialized &&
                                        !v.value.isPlaying)
                                    ? Icons.play_arrow_rounded
                                    : Icons.pause_rounded,
                                color: Colors.white,
                              ),
                              onPressed: _togglePlayPause,
                            ),
                            IconButton(
                              tooltip: 'Siaran Berikutnya',
                              icon: const Icon(Icons.skip_next_rounded,
                                  color: Colors.white),
                              onPressed: () => _goTo(_index + 1),
                            ),
                            const Spacer(),
                            if (channel != null)
                              IconButton(
                                tooltip: 'Favorit',
                                icon: Icon(
                                  _favorites.contains(channel.url)
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  color: _favorites.contains(channel.url)
                                      ? p.accentGlow
                                      : Colors.white70,
                                ),
                                onPressed: () => _toggleFavorite(channel),
                              ),
                            if (!_webMode)
                              IconButton(
                                tooltip: _fillScreen
                                    ? 'Ukuran Asli'
                                    : 'Penuhi Layar',
                                icon: Icon(
                                  _fillScreen
                                      ? Icons.fullscreen_exit_rounded
                                      : Icons.fullscreen_rounded,
                                  color: Colors.white70,
                                ),
                                onPressed: () {
                                  setState(() => _fillScreen = !_fillScreen);
                                  _pulseOverlay(autoHide: true);
                                },
                              ),
                            IconButton(
                              tooltip: TvSleep.label,
                              icon: Icon(
                                Icons.bedtime_outlined,
                                color: TvSleep.left != null
                                    ? p.accentGlow
                                    : Colors.white70,
                              ),
                              onPressed: () {
                                setState(TvSleep.cycle);
                                _armSleep();
                                _pulseOverlay(autoHide: true);
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(SnackBar(
                                    duration: const Duration(seconds: 2),
                                    content: Text(TvSleep.label),
                                  ));
                              },
                            ),
                            IconButton(
                              tooltip: 'Muat Ulang Siaran',
                              icon: const Icon(Icons.refresh_rounded,
                                  color: Colors.white70),
                              onPressed: () => _tune(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],

              // 4. Panel Drawer Daftar Siaran & Kategori Otomatis (mengapung di atas video!)
              if (_drawer)
                Positioned.fill(
                  child: Row(
                    children: [
                      FocusScope(
                        node: _drawerFocusScope,
                        autofocus: true,
                        child: Container(
                          width: (MediaQuery.sizeOf(context).width * 0.84)
                              .clamp(290.0, 410.0),
                          decoration: BoxDecoration(
                            color: const Color(0xF2101218),
                            border: Border(
                              right: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.10)),
                            ),
                          ),
                          child: SafeArea(
                            right: false,
                            child: Column(
                              children: [
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 12, 8, 8),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.live_tv_rounded,
                                          color: Color(0xFFE11D48), size: 22),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const Text(
                                              'Siaran TV',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 18,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: -0.3,
                                              ),
                                            ),
                                            Text(
                                              '${list.length} saluran tersedia',
                                              style: const TextStyle(
                                                color: Colors.white54,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      TvFocusable(
                                        borderRadius: 999,
                                        onTap: _closeDrawer,
                                        child: const Padding(
                                          padding: EdgeInsets.all(8),
                                          child: Icon(Icons.close_rounded,
                                              color: Colors.white70, size: 20),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                // Sumber siaran otomatis
                                SizedBox(
                                  height: 36,
                                  child: ListView(
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12),
                                    children: [
                                      for (final name in [
                                        officialSource,
                                        if (_favorites.isNotEmpty) 'Favorit',
                                        ...tvSources.keys,
                                      ])
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(right: 6),
                                          child: TvFocusable(
                                            borderRadius: 999,
                                            onTap: () => _switchSource(name),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 12),
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                color: _source == name
                                                    ? p.accent
                                                    : const Color(0xFF1B1D26),
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                                border: Border.all(
                                                  color: _source == name
                                                      ? p.accentGlow
                                                          .withValues(alpha: 0.6)
                                                      : Colors.white12,
                                                  width: 0.75,
                                                ),
                                              ),
                                              child: Text(
                                                name,
                                                style: TextStyle(
                                                  color: _source == name
                                                      ? Colors.white
                                                      : Colors.white70,
                                                  fontSize: 12,
                                                  fontWeight: _source == name
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                // Sub-kategori cepat khusus Siaran Nasional
                                if (_source == officialSource)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: SizedBox(
                                      height: 32,
                                      child: ListView(
                                        scrollDirection: Axis.horizontal,
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12),
                                        children: [
                                          for (final cat in officialCategories)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                  right: 6),
                                              child: TvFocusable(
                                                borderRadius: 999,
                                                onTap: () => setState(() {
                                                  _officialCategory = cat;
                                                  _index = 0;
                                                  _cursor = 0;
                                                }),
                                                child: Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 11),
                                                  alignment: Alignment.center,
                                                  decoration: BoxDecoration(
                                                    color: _officialCategory ==
                                                            cat
                                                        ? Colors.white
                                                        : const Color(
                                                            0xFF161820),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            999),
                                                    border: Border.all(
                                                      color: _officialCategory ==
                                                              cat
                                                          ? Colors.white
                                                          : Colors.white10,
                                                      width: 0.7,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    cat,
                                                    style: TextStyle(
                                                      color:
                                                          _officialCategory ==
                                                                  cat
                                                              ? const Color(
                                                                  0xFF0E1014)
                                                              : Colors.white60,
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          _officialCategory ==
                                                                  cat
                                                              ? FontWeight.w700
                                                              : FontWeight.w500,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(12, 8, 12, 6),
                                  child: TextField(
                                    style: const TextStyle(
                                        color: Colors.white, fontSize: 13.5),
                                    onChanged: (v) =>
                                        setState(() => _search = v),
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: 'Cari nama siaran...',
                                      hintStyle: const TextStyle(
                                          color: Colors.white38, fontSize: 13),
                                      prefixIcon: const Icon(
                                          Icons.search_rounded,
                                          color: Colors.white54,
                                          size: 18),
                                      filled: true,
                                      fillColor: const Color(0xFF1B1D26),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              vertical: 9),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: _loadingSource
                                      ? Center(
                                          child: CircularProgressIndicator(
                                              color: p.accentGlow),
                                        )
                                      : _sourceError != null
                                          ? Center(
                                              child: TextButton(
                                                onPressed: () =>
                                                    _switchSource(_source),
                                                child: Text(
                                                  '$_sourceError\nKetuk untuk coba lagi',
                                                  textAlign: TextAlign.center,
                                                  style: const TextStyle(
                                                      color: Colors.white70),
                                                ),
                                              ),
                                            )
                                          : ListView.builder(
                                              controller: _drawerScroll,
                                              itemExtent: _rowHeight,
                                              itemCount: list.length,
                                              itemBuilder: (_, i) {
                                                final c = list[i];
                                                final active =
                                                    _activeChannel?.url == c.url;
                                                final show = _nowOn(c);
                                                final fav = _favorites
                                                    .contains(c.url);
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                          vertical: 2),
                                                  child: TvFocusable(
                                                    autofocus: active,
                                                    borderRadius: 12,
                                                    onTap: () {
                                                      _closeDrawer();
                                                      _goTo(i);
                                                    },
                                                    onLongPress: () =>
                                                        _toggleFavorite(c),
                                                    child: Container(
                                                      decoration: BoxDecoration(
                                                        color: active
                                                            ? p.accent
                                                                .withValues(
                                                                    alpha: 0.24)
                                                            : Colors.transparent,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(12),
                                                        border: active
                                                            ? Border.all(
                                                                color: p.accent
                                                                    .withValues(
                                                                        alpha:
                                                                            0.45),
                                                                width: 0.85,
                                                              )
                                                            : null,
                                                      ),
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 10,
                                                          vertical: 5),
                                                      child: Row(
                                                        children: [
                                                          SizedBox(
                                                            width: 28,
                                                            child: active
                                                                ? LiveEqualizerBars(
                                                                    isPlaying:
                                                                        true,
                                                                    color: p
                                                                        .accentGlow,
                                                                    size: 14,
                                                                  )
                                                                : Text(
                                                                    '${i + 1}',
                                                                    style:
                                                                        const TextStyle(
                                                                      color: Colors
                                                                          .white54,
                                                                      fontSize:
                                                                          12.5,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .w700,
                                                                      fontFeatures: [
                                                                        FontFeature
                                                                            .tabularFigures()
                                                                      ],
                                                                    ),
                                                                  ),
                                                          ),
                                                          Expanded(
                                                            child: Column(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment
                                                                      .start,
                                                              mainAxisAlignment:
                                                                  MainAxisAlignment
                                                                      .center,
                                                              children: [
                                                                Text(
                                                                  c.name,
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style:
                                                                      TextStyle(
                                                                    color: active
                                                                        ? Colors
                                                                            .white
                                                                        : const Color(
                                                                            0xFFEAEAF2),
                                                                    fontSize:
                                                                        13.8,
                                                                    fontWeight: active
                                                                        ? FontWeight
                                                                            .w700
                                                                        : FontWeight
                                                                            .w600,
                                                                  ),
                                                                ),
                                                                const SizedBox(
                                                                    height: 1.5),
                                                                Text(
                                                                  show ??
                                                                      c.group,
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style:
                                                                      const TextStyle(
                                                                    color: Colors
                                                                        .white54,
                                                                    fontSize:
                                                                        11,
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                          TvFocusable(
                                                            borderRadius: 999,
                                                            onTap: () =>
                                                                _toggleFavorite(
                                                                    c),
                                                            child: Padding(
                                                              padding:
                                                                  const EdgeInsets
                                                                      .all(6),
                                                              child: Icon(
                                                                fav
                                                                    ? Icons
                                                                        .star_rounded
                                                                    : Icons
                                                                        .star_border_rounded,
                                                                size: 18,
                                                                color: fav
                                                                    ? Colors
                                                                        .amber
                                                                    : Colors
                                                                        .white24,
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
                                ),
                                if (_isTvMode)
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 7),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.35),
                                      border: Border(
                                        top: BorderSide(
                                            color: Colors.white
                                                .withValues(alpha: 0.08)),
                                      ),
                                    ),
                                    child: const Text(
                                      'OK Putar • Tahan OK Favorit • CH+/CH- Ganti • Back Tutup',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: Colors.white54,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _closeDrawer,
                        ),
                      ),
                    ],
                  ),
                ),

              // Kursor opsional khusus WebEmbed pada remote Android TV
              if (_webMode)
                ListenableBuilder(
                  listenable: Listenable.merge([_webCursor, _showWebCursor]),
                  builder: (_, __) {
                    if (!_showWebCursor.value) return const SizedBox.shrink();
                    final sz = MediaQuery.sizeOf(context);
                    return Positioned(
                      left: _webCursor.value.dx * sz.width - 9,
                      top: _webCursor.value.dy * sz.height - 9,
                      child: const IgnorePointer(
                        child: Icon(
                          Icons.circle,
                          size: 18,
                          color: Colors.white,
                          shadows: [
                            Shadow(color: Colors.black, blurRadius: 6)
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
