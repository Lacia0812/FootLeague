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

/// Navy-to-red ticket background with faint pitch lines; grey once the booking is closed.
class TicketBackdrop extends StatelessWidget {
  const TicketBackdrop({super.key, this.closed = false, required this.child});
  final bool closed; final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: closed ? const [AppColors.navy, Color(0xff475569)] : const [AppColors.navy, Color(0xff4a1f2b), AppColors.brandDeep])),
    child: CustomPaint(painter: const _PitchLines(), child: child));
}

/// Faint centre circle and halfway line, drawn (no image asset).
class _PitchLines extends CustomPainter {
  const _PitchLines();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save(); canvas.clipRect(Offset.zero & size);
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = Colors.white.withValues(alpha: .08); final centre = Offset(size.width * .8, size.height / 2);
    canvas..drawCircle(centre, size.height * .42, p)..drawLine(Offset(centre.dx, 0), Offset(centre.dx, size.height), p)..drawRect(Rect.fromLTRB(size.width - 34, size.height * .2, size.width + 10, size.height * .8), p)..restore();
  }
  @override
  bool shouldRepaint(_PitchLines old) => false;
}

/// Header card of a work page: crest, title and chips on the ticket backdrop, optional [below] on the plain card surface.
/// [actions] sit on the dark part, so give outlined buttons [heroOutlinedStyle].
class BannerCard extends StatelessWidget {
  const BannerCard({super.key, required this.crest, required this.title, this.subtitle, this.chips = const [], this.actions = const [], this.trailing, this.below, this.closed = false});
  final Widget crest; final String title; final String? subtitle; final List<Widget> chips, actions; final Widget? trailing, below; final bool closed;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    return Card(clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TicketBackdrop(closed: closed, child: Padding(padding: EdgeInsets.all(phone ? Space.lg : Space.xl), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          crest, const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 3, overflow: TextOverflow.ellipsis, style: (phone ? t.titleLarge : t.headlineSmall)?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
            if (subtitle?.isNotEmpty == true) Text(subtitle!, style: t.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: .85))),
          ])),
          if (trailing != null) ...[const SizedBox(width: Space.sm), trailing!],
        ]),
        if (chips.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.md), child: Wrap(spacing: Space.xs, runSpacing: Space.xs, children: chips)),
        if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.md), child: Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: actions)),
      ]))),
      if (below != null) Padding(padding: const EdgeInsets.all(Space.lg), child: below),
    ]));
  }
}

/// Coloured strip on top of a list card: palette picked from [name], darkened towards navy so white text stays readable.
class CoverStrip extends StatelessWidget {
  const CoverStrip({super.key, required this.name, required this.crest, required this.title, this.subtitle, this.trailing});
  final String name, title; final Widget crest; final String? subtitle; final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final cover = AppColors.coverFor(name);
    return DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(cover[0], AppColors.navyDeep, .55)!, Color.lerp(cover[1], AppColors.navyDeep, .42)!])),
      child: CustomPaint(painter: const PitchLinesPainter(opacity: .14), child: Padding(padding: const EdgeInsets.all(Space.lg), child: Row(children: [
        crest, const SizedBox(width: Space.md),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: t.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800), maxLines: subtitle == null ? 2 : 1, overflow: TextOverflow.ellipsis),
          if (subtitle?.isNotEmpty == true) Text(subtitle!, style: t.bodySmall?.copyWith(color: Colors.white.withValues(alpha: .85)), maxLines: 1, overflow: TextOverflow.ellipsis),
        ])),
        ?trailing,
      ]))));
  }
}
