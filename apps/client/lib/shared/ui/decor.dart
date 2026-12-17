import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'effects.dart';

/// Faint football-pitch line art (centre circle, halfway line, boxes) drawn over banners. Pure decoration, generated in code.
class PitchLinesPainter extends CustomPainter {
  const PitchLinesPainter({this.color = Colors.white, this.opacity = .08});
  final Color color; final double opacity;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color.withValues(alpha: opacity)..style = PaintingStyle.stroke..strokeWidth = 1.6;
    final w = size.width, h = size.height;
    final cx = w * .72, r = math.min(h * .32, 120.0);
    canvas.drawLine(Offset(cx, 0), Offset(cx, h), p);
    canvas.drawCircle(Offset(cx, h / 2), r, p);
    canvas.drawCircle(Offset(cx, h / 2), 3, p..style = PaintingStyle.fill);
    p.style = PaintingStyle.stroke;
    final boxH = h * .62, boxW = math.min(w * .12, 150.0);
    canvas.drawRect(Rect.fromLTWH(w - boxW, (h - boxH) / 2, boxW + 2, boxH), p);
    canvas.drawRect(Rect.fromLTWH(w - boxW * .45, (h - boxH * .5) / 2, boxW, boxH * .5), p);
  }
  @override
  bool shouldRepaint(covariant PitchLinesPainter old) => old.color != color || old.opacity != opacity;
}

/// Soft radial glow blob used behind hero banners.
class Glow extends StatelessWidget {
  const Glow({super.key, required this.color, this.size = 360, this.opacity = .45});
  final Color color; final double size, opacity;
  @override
  Widget build(BuildContext context) => IgnorePointer(child: Container(width: size, height: size,
    decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [color.withValues(alpha: opacity), color.withValues(alpha: 0)]))));
}

/// Dark navy hero background with red/orange glows, pitch lines and moving floodlights; [child] is laid on top.
/// [tint] colours it for one team, [crowd] adds a stand along the bottom, [scene] replaces the whole drawing.
class HeroBackdrop extends StatelessWidget {
  const HeroBackdrop({super.key, required this.child, this.tint, this.crowd = false, this.scene});
  final Widget child; final Color? tint; final bool crowd; final Widget? scene;
  @override
  Widget build(BuildContext context) => ClipRect(child: DecoratedBox(
    decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: tint == null ? const [AppColors.navyDeep, AppColors.navy, Color(0xff3a1622)] : [Color.lerp(tint, AppColors.navyDeep, .62)!, Color.lerp(tint, AppColors.navyDeep, .12)!, AppColors.navyDeep])),
    child: Stack(children: [
      if (scene != null) Positioned.fill(child: scene!) else ...[
        const Positioned.fill(child: CustomPaint(painter: PitchLinesPainter())),
        if (tint == null) ...const [
          Positioned(right: -120, top: -160, child: Glow(color: AppColors.brand, size: 420)),
          Positioned(left: -140, bottom: -200, child: Glow(color: AppColors.orange, size: 420, opacity: .3)),
        ],
        Positioned.fill(child: StadiumLights(crowd: crowd)),
      ],
      child,
    ]),
  ));
}
