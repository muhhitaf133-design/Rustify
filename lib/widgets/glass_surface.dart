import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';

/// Permukaan kartu halus dengan kedalaman gradasi ringan & tepi hairline
/// tanpa shader blur berat agar tetap ringan di HP maupun Android TV.
class GlassSurface extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Gradient? customGradient;
  final Color? borderColor;
  final bool blur;
  final double sigma;

  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.margin,
    this.customGradient,
    this.borderColor,
    this.blur = true,
    this.sigma = 18,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ThemeProvider>().palette;
    final custom = customGradient;
    final radius = BorderRadius.circular(borderRadius);
    final card = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: custom == null ? p.surfaceElevated : null,
        gradient: custom ??
            (p.isLight
                ? null
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      p.surfaceGlass.withValues(alpha: 0.72),
                      p.surface.withValues(alpha: 0.96),
                    ],
                  )),
        borderRadius: radius,
        border: Border.all(
          color: borderColor ??
              (p.isLight
                  ? Colors.black.withValues(alpha: 0.08)
                  : Colors.white.withValues(alpha: 0.08)),
          width: 0.85,
        ),
      ),
      child: child,
    );
    return margin == null ? card : Padding(padding: margin!, child: card);
  }
}
