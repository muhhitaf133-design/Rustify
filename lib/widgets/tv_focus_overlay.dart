import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';

/// Draws an unmistakable, glowing high-contrast TV remote focus cursor frame
/// around whichever widget currently holds `FocusManager.instance.primaryFocus`.
/// Works globally across every screen, card, chip, button, list tile, and dialog!
class TvFocusOverlay extends StatefulWidget {
  final Widget child;

  const TvFocusOverlay({super.key, required this.child});

  @override
  State<TvFocusOverlay> createState() => _TvFocusOverlayState();
}

class _TvFocusOverlayState extends State<TvFocusOverlay> {
  final ValueNotifier<Rect?> _rectNotifier = ValueNotifier<Rect?>(null);
  final ValueNotifier<bool> _dpadNotifier = ValueNotifier<bool>(false);
  bool _frameScheduled = false;
  Timer? _settleTimer1;
  Timer? _settleTimer2;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocusChanged);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
    _scheduleRectUpdate();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocusChanged);
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _settleTimer1?.cancel();
    _settleTimer2?.cancel();
    _rectNotifier.dispose();
    _dpadNotifier.dispose();
    super.dispose();
  }

  bool _onHardwareKey(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      final k = event.logicalKey;
      final isNavKey = k == LogicalKeyboardKey.arrowUp ||
          k == LogicalKeyboardKey.arrowDown ||
          k == LogicalKeyboardKey.arrowLeft ||
          k == LogicalKeyboardKey.arrowRight ||
          k == LogicalKeyboardKey.select ||
          k == LogicalKeyboardKey.enter ||
          k == LogicalKeyboardKey.numpadEnter ||
          k == LogicalKeyboardKey.gameButtonA ||
          k == LogicalKeyboardKey.tab;
      if (isNavKey) {
        if (!_dpadNotifier.value && mounted) {
          _dpadNotifier.value = true;
        }
        _scheduleRectUpdate(withSettle: event is KeyDownEvent);
      }
    }
    return false;
  }

  void _onFocusChanged() {
    _scheduleRectUpdate(withSettle: true);
  }

  void _scheduleRectUpdate({bool withSettle = false}) {
    if (!_frameScheduled) {
      _frameScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _frameScheduled = false;
        _updateRectNow();
      });
    }
    if (withSettle) {
      _settleTimer1?.cancel();
      _settleTimer2?.cancel();
      _settleTimer1 = Timer(const Duration(milliseconds: 65), _updateRectNow);
      _settleTimer2 = Timer(const Duration(milliseconds: 160), _updateRectNow);
    }
  }

  void _updateRectNow() {
    if (!mounted) return;
    final next = _computeFocusRect();
    if (!_rectsClose(_rectNotifier.value, next)) {
      _rectNotifier.value = next;
    }
  }

  bool _rectsClose(Rect? a, Rect? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    return (a.left - b.left).abs() < 0.75 &&
        (a.top - b.top).abs() < 0.75 &&
        (a.width - b.width).abs() < 0.75 &&
        (a.height - b.height).abs() < 0.75;
  }

  Rect? _computeFocusRect() {
    final node = FocusManager.instance.primaryFocus;
    if (node == null) return null;
    final ctx = node.context;
    if (ctx == null) return null;

    // Tidak menggambar kotak di seluruh layar TV Player atau saat EditText aktif tidak perlu dipaksa membesar
    final ro = ctx.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;

    final size = ro.size;
    if (size.width < 16 || size.height < 16) return null;

    final screen = MediaQuery.sizeOf(context);
    if (size.width >= screen.width * 0.90 &&
        size.height >= screen.height * 0.70) {
      return null;
    }

    final topLeft = ro.localToGlobal(Offset.zero);
    final raw = topLeft & size;
    if (!raw.isFinite) return null;

    if (raw.right <= 0 ||
        raw.bottom <= 0 ||
        raw.left >= screen.width ||
        raw.top >= screen.height) {
      return null;
    }

    const pad = 3.0;
    final left = (raw.left - pad).clamp(1.0, screen.width - 20.0);
    final top = (raw.top - pad).clamp(1.0, screen.height - 20.0);
    final right = (raw.right + pad).clamp(left + 18.0, screen.width - 1.0);
    final bottom = (raw.bottom + pad).clamp(top + 18.0, screen.height - 1.0);
    return Rect.fromLTRB(left, top, right, bottom);
  }

  @override
  Widget build(BuildContext context) {
    final (isTvMode, accentGlow) = context.select<ThemeProvider, (bool, Color)>(
      (t) => (t.isTvMode, t.palette.accentGlow),
    );

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        if (!isTvMode && _dpadNotifier.value && mounted) {
          _dpadNotifier.value = false;
        }
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (_) {
          if (isTvMode || _dpadNotifier.value) {
            _scheduleRectUpdate();
          }
          return false;
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: widget.child),
            ValueListenableBuilder<bool>(
              valueListenable: _dpadNotifier,
              builder: (_, dpadActive, __) {
                if (!isTvMode && !dpadActive) return const SizedBox.shrink();
                return ValueListenableBuilder<Rect?>(
                  valueListenable: _rectNotifier,
                  builder: (_, rect, __) {
                    if (rect == null) return const SizedBox.shrink();
                    return AnimatedPositioned.fromRect(
                      rect: rect,
                      duration: const Duration(milliseconds: 105),
                      curve: Curves.easeOutCubic,
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(13),
                              color: accentGlow.withValues(alpha: 0.10),
                              border: Border.all(
                                color: Colors.white,
                                width: 2.6,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: accentGlow.withValues(alpha: 0.45),
                                  blurRadius: 10,
                                  spreadRadius: 0.5,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
