import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../shared/ui/ui.dart';

/// Collectible card of a player in the colours of the team. It leans towards the mouse, sways by itself on touch screens, and a band
/// of light runs over it. Only real figures (matches, goals, assists); no invented rating.
class PlayerCard extends StatefulWidget {
  const PlayerCard({super.key, required this.name, required this.team, required this.position, required this.shirtNo, required this.stats, this.width = 236});
  final String name, team, position; final int? shirtNo; final List<(String, int)> stats; final double width;
  @override
  State<PlayerCard> createState() => _PlayerCardState();
}

class _PlayerCardState extends State<PlayerCard> {
  final _pointer = ValueNotifier<Offset?>(null); Offset _lean = Offset.zero;
  @override
  void dispose() { _pointer.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final w = widget.width, h = w * 1.42; final tint = TeamCrest.colorOf(widget.team); final still = !Motion.ambient || Motion.off(context);
    return MouseRegion(onHover: (e) => _pointer.value = Offset((e.localPosition.dx / w - .5) * 2, (e.localPosition.dy / h - .5) * 2), onExit: (_) => _pointer.value = null,
      child: SizedBox(width: w, height: h, child: AmbientClock(fps: 60, builder: (_, time) => AnimatedBuilder(animation: time, builder: (context, _) {
        final t = time.value; final aim = still ? Offset.zero : _pointer.value ?? Offset(math.sin(t * .9) * .42, math.cos(t * .7) * .3);
        _lean = Offset.lerp(_lean, aim, .12)!;
        return Transform(alignment: Alignment.center, transform: Matrix4.identity()..setEntry(3, 2, .0011)..rotateY(_lean.dx * .24)..rotateX(-_lean.dy * .18),
          child: _face(context, w, h, tint, _lean));
      }))));
  }

  Widget _face(BuildContext context, double w, double h, Color tint, Offset lean) {
    final t = Theme.of(context).textTheme; final k = w / 236; const gold = Color(0xffffd98a);
    TextStyle? s(TextStyle? base, double size, {FontWeight weight = FontWeight.w800, Color color = Colors.white}) => base?.copyWith(fontSize: size * k, height: 1.1, fontWeight: weight, color: color);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(22 * k), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .45), blurRadius: 26, offset: Offset(-lean.dx * 14, 14 - lean.dy * 6))],
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xfffff1c9), Color(0xffd9a441), Color(0xfffff1c9), Color(0xffb37a22)])),
      child: Padding(padding: EdgeInsets.all(4 * k), child: ClipRRect(borderRadius: BorderRadius.circular(18 * k), child: Stack(fit: StackFit.expand, children: [
        DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(tint, Colors.white, .12)!, tint, Color.lerp(tint, AppColors.navyDeep, .75)!]))),
        CustomPaint(painter: _RaysPainter()),
        Positioned(right: -18 * k, top: -14 * k, child: Text('${widget.shirtNo ?? ''}', textScaler: TextScaler.noScaling, style: s(t.displayLarge, 168, weight: FontWeight.w900, color: Colors.white.withValues(alpha: .13)))),
        Padding(padding: EdgeInsets.all(16 * k), child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Column(children: [
            Text('${widget.shirtNo ?? '–'}', textScaler: TextScaler.noScaling, style: s(t.displaySmall, 46, weight: FontWeight.w900, color: gold)),
            SizedBox(height: 4 * k), Text(widget.position, textScaler: TextScaler.noScaling, style: s(t.labelMedium, 13)),
          ])]),
          Expanded(child: Center(child: Transform.translate(offset: Offset(lean.dx * 9, lean.dy * 7), child: Container(padding: EdgeInsets.all(5 * k), decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white, boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .35), blurRadius: 16, offset: const Offset(0, 6))]), child: TeamCrest(name: widget.team, size: 92 * k))))),
          SizedBox(height: 8 * k),
          SizedBox(height: 48 * k, child: Center(child: Text(widget.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, textScaler: TextScaler.noScaling, style: s(t.titleLarge, 20)))),
          Container(height: 1.5, margin: EdgeInsets.symmetric(vertical: 8 * k), color: gold.withValues(alpha: .6)),
          Row(children: [for (final (label, n) in widget.stats) Expanded(child: Column(children: [
            CountUp('$n', style: s(t.titleLarge, 23, weight: FontWeight.w900, color: gold)), Text(label, maxLines: 1, textScaler: TextScaler.noScaling, style: s(t.labelSmall, 11.5, weight: FontWeight.w600)),
          ]))]),
        ])),
        // Light running over the foil as the card turns.
        DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment(-1.6 + lean.dx * 2.6, -1), end: Alignment(.4 + lean.dx * 2.6, 1),
          colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: .20), const Color(0xff9fe8ff).withValues(alpha: .12), Colors.white.withValues(alpha: 0)], stops: const [.3, .47, .55, .7]))),
      ]))));
  }
}

class _RaysPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * .46); final p = Paint()..color = Colors.white.withValues(alpha: .055);
    for (var i = 0; i < 12; i++) { final a = i * math.pi / 6; canvas.drawPath(Path()..moveTo(c.dx, c.dy)..lineTo(c.dx + math.cos(a) * 500, c.dy + math.sin(a) * 500)..lineTo(c.dx + math.cos(a + .22) * 500, c.dy + math.sin(a + .22) * 500)..close(), p); }
  }
  @override
  bool shouldRepaint(_RaysPainter old) => false;
}
