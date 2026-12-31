import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../services/iptv.dart';
import '../services/native_bridge.dart';

/// Memutar halaman siaran resmi di dalam aplikasi.
/// Remot: panah menggerakkan kursor, OK klik, Kembali keluar.
class TvWebScreen extends StatefulWidget {
  final TvChannel channel;
  const TvWebScreen({super.key, required this.channel});

  @override
  State<TvWebScreen> createState() => _TvWebScreenState();
}

class _TvWebScreenState extends State<TvWebScreen>
    with WidgetsBindingObserver {
  Widget? _fullscreen; // tampilan layar penuh dari situs
  VoidCallback? _leaveFullscreen;
  bool _suspended = false;
  late final WebViewController _web;
  Timer? _sleep;
  // Notifier: gerak kursor tidak menggambar ulang halaman web.
  final _cursor = ValueNotifier<Offset>(const Offset(0.5, 0.5));
  final _showCursor = ValueNotifier<bool>(false);
  final _progress = ValueNotifier<int>(0);

  // Putar video di halaman; situs memuat pemutar belakangan, jadi diulang.
  static const _autoPlay = '''
(function(){var n=0,t=setInterval(function(){
var v=document.querySelector('video');
if(v){v.play().catch(function(){});if(!v.paused)clearInterval(t);}
if(++n>20)clearInterval(t);},1000);})();
''';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NativeBridge.keepScreenOn(true);
    final left = TvSleep.left;
    if (left != null) {
      _sleep = Timer(left, () {
        TvSleep.done();
        if (mounted) Navigator.of(context).pop();
      });
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _web = WebViewController(onPermissionRequest: (request) {
      // Hanya izinkan pemutaran konten terlindungi, bukan kamera/mikrofon.
      final ok = request.platform.types.every(
          (t) => t == AndroidWebViewPermissionResourceType.protectedMediaId);
      ok ? request.grant() : request.deny();
    })
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (v) {
          if (mounted) _progress.value = v;
        },
        onPageFinished: (_) => _web.runJavaScript(_autoPlay),
        // Tautan "buka di aplikasi" (intent://, market://) diabaikan.
        onNavigationRequest: (r) => r.url.startsWith('http')
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
      ));
    final platform = _web.platform;
    if (platform is AndroidWebViewController) {
      platform.setMediaPlaybackRequiresUserGesture(false);
      platform.setCustomWidgetCallbacks(
        onShowCustomWidget: (widget, onHidden) {
          if (!mounted) return;
          setState(() {
            _fullscreen = widget;
            _leaveFullscreen = onHidden;
          });
        },
        onHideCustomWidget: () {
          if (mounted) setState(() => _fullscreen = null);
        },
      );
    }
    _web.loadRequest(Uri.parse(widget.channel.url));
  }

  // Hentikan suara saat aplikasi ditinggalkan, muat lagi saat kembali.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _suspended = true;
      _web.loadRequest(Uri.parse('about:blank'));
    } else if (state == AppLifecycleState.resumed && _suspended) {
      _suspended = false;
      _web.loadRequest(Uri.parse(widget.channel.url));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sleep?.cancel();
    _web.loadRequest(Uri.parse('about:blank')); // hentikan suara
    NativeBridge.keepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _cursor.dispose();
    _showCursor.dispose();
    _progress.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    Offset? move;
    if (k == LogicalKeyboardKey.arrowUp) move = const Offset(0, -0.06);
    if (k == LogicalKeyboardKey.arrowDown) move = const Offset(0, 0.06);
    if (k == LogicalKeyboardKey.arrowLeft) move = const Offset(-0.04, 0);
    if (k == LogicalKeyboardKey.arrowRight) move = const Offset(0.04, 0);
    if (move != null) {
      final next = _cursor.value + move;
      // Di tepi atas/bawah, gulir halaman.
      if (next.dy < 0 || next.dy > 1) {
        _web.runJavaScript(
            'window.scrollBy(0,${next.dy < 0 ? -1 : 1}*window.innerHeight/2)');
      }
      _showCursor.value = true;
      _cursor.value = Offset(next.dx.clamp(0.0, 1.0), next.dy.clamp(0.0, 1.0));
    } else if (e is KeyDownEvent &&
        (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter)) {
      // Ketukan asli, supaya tombol di dalam iframe ikut tertekan.
      NativeBridge.tap(_cursor.value.dx, _cursor.value.dy);
    } else if (e is KeyDownEvent && k == LogicalKeyboardKey.mediaPlayPause) {
      _web.runJavaScript(
          "var v=document.querySelector('video');if(v){v.paused?v.play():v.pause()}");
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return PopScope(
      canPop: _fullscreen == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _leaveFullscreen?.call();
        setState(() => _fullscreen = null);
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: Stack(
          children: [
            Positioned.fill(
                child: ExcludeFocus(child: WebViewWidget(controller: _web))),
            if (_fullscreen != null)
              Positioned.fill(child: ExcludeFocus(child: _fullscreen!)),
            ValueListenableBuilder<int>(
              valueListenable: _progress,
              builder: (_, v, __) => v < 100
                  ? LinearProgressIndicator(value: v / 100)
                  : const SizedBox.shrink(),
            ),
            ListenableBuilder(
              listenable: Listenable.merge([_cursor, _showCursor]),
              builder: (_, __) => !_showCursor.value
                  ? const SizedBox.shrink()
                  : Stack(children: [
                      Positioned(
                        left: _cursor.value.dx * size.width - 9,
                        top: _cursor.value.dy * size.height - 9,
                        child: const IgnorePointer(
                          child: Icon(Icons.circle,
                              size: 18,
                              color: Colors.white,
                              shadows: [
                                Shadow(color: Colors.black, blurRadius: 6)
                              ]),
                        ),
                      ),
                    ]),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
