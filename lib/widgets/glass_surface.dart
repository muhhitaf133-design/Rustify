import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';

/// Kartu datar: tanpa blur, gradien, atau bayangan supaya ringan di semua GPU.
class GlassSurface extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Gradient? customGradient;
  final Color? borderColor;
  final bool blur; // dipertahankan agar pemanggil lama tetap cocok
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
    final card = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: custom is LinearGradient ? custom.colors.first : p.surfaceElevated,
        borderRadius: BorderRadius.circular(borderRadius.clamp(0, 14)),
        border: Border.all(color: borderColor ?? p.border),
      ),
      child: child,
    );
    return margin == null ? card : Padding(padding: margin!, child: card);
  }
}
