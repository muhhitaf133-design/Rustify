import 'dart:async';
import 'package:flutter/material.dart';
import 'home_screen.dart';

/// Pembuka: huruf R tersusun, lalu nama muncul huruf demi huruf.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  Timer? _timer;
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  )..forward();

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 2100), () {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(PageRouteBuilder(
        pageBuilder: (_, __, ___) => const HomeScreen(),
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
      ));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _anim.dispose();
    super.dispose();
  }

  double _part(double from, double to) =>
      Interval(from, to, curve: Curves.easeOutCubic).transform(_anim.value);

  @override
  Widget build(BuildContext context) {
    const name = 'Rustify';
    return Scaffold(
      backgroundColor: const Color(0xFF0B0813),
      body: Center(
        child: AnimatedBuilder(
          animation: _anim,
          builder: (_, __) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: const Size(112, 128),
                painter: _LogoPainter(
                    _part(0, 0.3), _part(0.18, 0.52), _part(0.4, 0.62)),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < name.length; i++)
                    Builder(builder: (_) {
                      final t = _part(0.42 + i * 0.05, 0.62 + i * 0.05);
                      return Transform.translate(
                        offset: Offset(0, 10 * (1 - t)),
                        child: Text(name[i],
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: t),
                                fontSize: 30,
                                fontWeight: FontWeight.w800)),
                      );
                    }),
                ],
              ),
              Text('MUSIC',
                  style: TextStyle(
                      color: const Color(0xFFC4A7FF)
                          .withValues(alpha: _part(0.78, 1)),
                      fontSize: 12,
                      letterSpacing: 6)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Logo R Rustify: batang naik, lengkung tergambar, lalu lipatan muncul.
class _LogoPainter extends CustomPainter {
  final double stem, bowl, fold;
  const _LogoPainter(this.stem, this.bowl, this.fold);

  @override
  void paint(Canvas canvas, Size size) {
    // Koordinat asli logo: x 115..396, y 96..415.
    canvas.scale(size.width / 281, size.height / 319);
    canvas.translate(-115, -96);
    canvas.drawRect(Rect.fromLTRB(115, 415 - 319 * stem, 197, 415),
        Paint()..color = const Color(0xFFC4A7FF));

    final body = Path()
      ..moveTo(197, 96)
      ..lineTo(272, 96)
      ..cubicTo(348, 96, 392, 144, 392, 212)
      ..cubicTo(392, 264, 366, 300, 321, 317)
      ..lineTo(396, 415)
      ..lineTo(298, 415)
      ..lineTo(235, 329)
      ..lineTo(197, 329)
      ..lineTo(197, 254)
      ..lineTo(266, 254)
      ..cubicTo(294, 254, 308, 236, 308, 212)
      ..cubicTo(308, 188, 294, 172, 266, 172)
      ..lineTo(197, 172)
      ..close();
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(197, 96, 197 + 199 * bowl, 415));
    canvas.drawPath(body, Paint()..color = const Color(0xFF8B5CF6));
    canvas.restore();

    canvas.drawPath(
        Path()
          ..moveTo(115, 110)
          ..lineTo(197, 185)
          ..lineTo(197, 254)
          ..lineTo(115, 329)
          ..close(),
        Paint()..color = const Color(0xFF6D28D9).withValues(alpha: fold));
  }

  @override
  bool shouldRepaint(_LogoPainter old) =>
      old.stem != stem || old.bowl != bowl || old.fold != fold;
}
