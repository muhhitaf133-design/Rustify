import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/equalizer_provider.dart';
import '../providers/theme_provider.dart';
import '../widgets/glass_surface.dart';

class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key});

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<EqualizerProvider>().refreshHardwareBands();
    });
  }

  @override
  Widget build(BuildContext context) {
    final eq = context.watch<EqualizerProvider>();
    final p = context.watch<ThemeProvider>().palette;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: p.bgGradient),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.arrow_back_rounded, color: p.textPrimary),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        'Equalizer & Audio FX',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: eq.reset,
                      child: Text('Reset', style: TextStyle(color: p.accent)),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    GlassSurface(
                      borderRadius: 18,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: p.accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(Icons.equalizer_rounded,
                                color: p.accent, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Android Hardware Equalizer',
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  eq.isHardwareReady
                                      ? '${eq.bands.length} band DSP aktif di perangkat ini'
                                      : 'Putar lagu dulu untuk mengaktifkan band hardware',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch.adaptive(
                            value: eq.eqEnabled,
                            activeColor: p.accent,
                            onChanged: eq.setEqEnabled,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    GlassSurface(
                      borderRadius: 22,
                      borderColor: p.accent.withValues(alpha: 0.3),
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          SizedBox(
                            height: 145,
                            width: double.infinity,
                            child: CustomPaint(
                              painter: _EqCurvePainter(
                                gains: eq.bandGains,
                                minDb: eq.minDb,
                                maxDb: eq.maxDb,
                                enabled: eq.eqEnabled,
                                accentColor: p.accentGlow,
                                gridColor: p.isLight
                                    ? Colors.black.withValues(alpha: 0.08)
                                    : Colors.white.withValues(alpha: 0.08),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (context.watch<ThemeProvider>().isTvMode)
                            Column(
                              children:
                                  List.generate(eq.bandGains.length, (i) {
                                final val = eq.bandGains[i];
                                return Row(
                                  children: [
                                    SizedBox(
                                      width: 72,
                                      child: Text(
                                        eq.bandLabel(i),
                                        style:
                                            TextStyle(color: p.textSecondary),
                                      ),
                                    ),
                                    Expanded(
                                      child: Slider(
                                        value: val.clamp(eq.minDb, eq.maxDb),
                                        min: eq.minDb,
                                        max: eq.maxDb,
                                        divisions: 20,
                                        onChanged: (v) => eq.setBandGain(i, v),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 56,
                                      child: Text(
                                        '${val >= 0 ? '+' : ''}${val.toStringAsFixed(0)}dB',
                                        textAlign: TextAlign.right,
                                        style: TextStyle(color: p.accent),
                                      ),
                                    ),
                                  ],
                                );
                              }),
                            )
                          else
                          SizedBox(
                            height: 180,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: List.generate(eq.bandGains.length, (i) {
                                final val = eq.bandGains[i];
                                return Expanded(
                                  child: Column(
                                    children: [
                                      Text(
                                        '${val >= 0 ? '+' : ''}${val.toStringAsFixed(0)}dB',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: eq.eqEnabled
                                              ? p.accent
                                              : p.textSecondary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Expanded(
                                        child: RotatedBox(
                                          quarterTurns: 3,
                                          child: Slider(
                                            value:
                                                val.clamp(eq.minDb, eq.maxDb),
                                            min: eq.minDb,
                                            max: eq.maxDb,
                                            onChanged: (v) =>
                                                eq.setBandGain(i, v),
                                          ),
                                        ),
                                      ),
                                      Text(
                                        eq.bandLabel(i),
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Efek Suara Khusus',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      EqualizerProvider.effectDescriptions[eq.selectedEffect] ??
                          '',
                      style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: EqualizerProvider.effects.keys.map((effect) {
                        final selected = eq.selectedEffect == effect;
                        return ChoiceChip(
                          label: Text(effect),
                          selected: selected,
                          selectedColor: p.accent,
                          labelStyle: TextStyle(
                            color: selected ? Colors.white : p.textPrimary,
                          ),
                          onSelected: (_) => eq.applyEffect(effect),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Preset Equalizer',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: EqualizerProvider.presets.keys.map((preset) {
                        final selected = eq.selectedPreset == preset &&
                            eq.selectedEffect == 'None';
                        return ChoiceChip(
                          label: Text(preset),
                          selected: selected,
                          selectedColor: p.accent.withValues(alpha: 0.78),
                          labelStyle: TextStyle(
                            color: selected ? Colors.white : p.textPrimary,
                          ),
                          onSelected: (_) => eq.applyPreset(preset),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 22),
                    GlassSurface(
                      borderRadius: 18,
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.volume_up_rounded, color: p.accent),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Loudness / Preamp Boost',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                              Switch.adaptive(
                                value: eq.loudnessEnabled,
                                activeColor: p.accent,
                                onChanged: eq.setLoudnessEnabled,
                              ),
                            ],
                          ),
                          Slider(
                            value: eq.loudnessGain,
                            min: 0.0,
                            max: 0.8,
                            onChanged:
                                eq.loudnessEnabled ? eq.setLoudnessGain : null,
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('0 dB',
                                  style: TextStyle(
                                      fontSize: 11.5, color: p.textSecondary)),
                              Text(
                                '+${(eq.loudnessGain * 10).toStringAsFixed(1)} dB',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.accent,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text('+8 dB',
                                  style: TextStyle(
                                      fontSize: 11.5, color: p.textSecondary)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EqCurvePainter extends CustomPainter {
  final List<double> gains;
  final double minDb;
  final double maxDb;
  final bool enabled;
  final Color accentColor;
  final Color gridColor;

  _EqCurvePainter({
    required this.gains,
    required this.minDb,
    required this.maxDb,
    required this.enabled,
    required this.accentColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), gridPaint);
    canvas.drawLine(Offset(0, size.height * 0.25),
        Offset(size.width, size.height * 0.25), gridPaint);
    canvas.drawLine(Offset(0, size.height * 0.75),
        Offset(size.width, size.height * 0.75), gridPaint);

    if (gains.isEmpty) return;

    final span = (maxDb - minDb).abs();
    final safeSpan = span > 0 ? span : 30.0;

    final points = <Offset>[];
    for (int i = 0; i < gains.length; i++) {
      final x = gains.length == 1
          ? size.width / 2
          : (i / (gains.length - 1)) * (size.width - 24) + 12;
      final norm = ((gains[i] - minDb) / safeSpan).clamp(0.0, 1.0);
      final y = (1.0 - norm) * (size.height - 24) + 12;
      points.add(Offset(x, y));
      canvas.drawLine(Offset(x, 8), Offset(x, size.height - 8), gridPaint);
    }

    final curvePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final ctrlX = (p0.dx + p1.dx) / 2;
      curvePath.cubicTo(ctrlX, p0.dy, ctrlX, p1.dy, p1.dx, p1.dy);
    }

    final activeColor = enabled ? accentColor : Colors.grey;
    final fillPath = Path.from(curvePath)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          activeColor.withValues(alpha: enabled ? 0.34 : 0.1),
          activeColor.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = activeColor
      ..strokeWidth = 3.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(curvePath, strokePaint);

    final dotFill = Paint()..color = Colors.white;
    final dotRing = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;

    for (final pt in points) {
      canvas.drawCircle(pt, 5, dotFill);
      canvas.drawCircle(pt, 5, dotRing);
    }
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter oldDelegate) => true;
}
