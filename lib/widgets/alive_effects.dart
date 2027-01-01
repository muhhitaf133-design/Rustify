import 'package:flutter/material.dart';

/// Indikator bar equalizer hidup yang bergerak ritmis saat audio diputar.
class LiveEqualizerBars extends StatefulWidget {
  final bool isPlaying;
  final Color color;
  final double size;

  const LiveEqualizerBars({
    super.key,
    required this.isPlaying,
    required this.color,
    this.size = 16,
  });

  @override
  State<LiveEqualizerBars> createState() => _LiveEqualizerBarsState();
}

class _LiveEqualizerBarsState extends State<LiveEqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );

  @override
  void initState() {
    super.initState();
    if (widget.isPlaying) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant LiveEqualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        _ctrl.repeat();
      } else {
        _ctrl.stop();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  double _barHeight(int barIdx, double t) {
    if (!widget.isPlaying) {
      return const [0.42, 0.72, 0.50][barIdx];
    }
    const phases = [0.0, 0.37, 0.71];
    final phase = (t + phases[barIdx]) % 1.0;
    final tri = phase < 0.5 ? (phase * 2.0) : (2.0 - phase * 2.0);
    return 0.24 + tri * 0.76;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final barW = (s * 0.19).clamp(2.2, 4.0);
    final gap = (s * 0.12).clamp(1.5, 3.0);

    return SizedBox(
      width: s,
      height: s,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          final t = _ctrl.value;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) SizedBox(width: gap),
                Container(
                  width: barW,
                  height: (s * _barHeight(i, t)).clamp(3.0, s),
                  decoration: BoxDecoration(
                    color: widget.color,
                    borderRadius: BorderRadius.circular(barW),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Efek tekan pegas ringan agar tiap kartu dan baris lagu terasa responsif & hidup.
class TactileScale extends StatefulWidget {
  final Widget child;
  final double scaleDown;

  const TactileScale({
    super.key,
    required this.child,
    this.scaleDown = 0.972,
  });

  @override
  State<TactileScale> createState() => _TactileScaleState();
}

class _TactileScaleState extends State<TactileScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        if (!_down && mounted) setState(() => _down = true);
      },
      onPointerUp: (_) {
        if (_down && mounted) setState(() => _down = false);
      },
      onPointerCancel: (_) {
        if (_down && mounted) setState(() => _down = false);
      },
      child: AnimatedScale(
        scale: _down ? widget.scaleDown : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Titik status aktif berdenyut lembut untuk penanda siaran LIVE.
class PulsingLiveDot extends StatefulWidget {
  final Color color;
  final double size;

  const PulsingLiveDot({
    super.key,
    this.color = const Color(0xFFEF4444),
    this.size = 7,
  });

  @override
  State<PulsingLiveDot> createState() => _PulsingLiveDotState();
}

class _PulsingLiveDotState extends State<PulsingLiveDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        final v = _ctrl.value;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: 0.35 + v * 0.45),
                blurRadius: 4 + v * 5,
                spreadRadius: v * 1.5,
              ),
            ],
          ),
        );
      },
    );
  }
}
