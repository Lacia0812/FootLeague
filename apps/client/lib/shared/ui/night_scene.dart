import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'effects.dart';

/// Night match behind the sign-in form (P22.33) and the Explore banner (P22.36), drawn in code: floodlights, stand and a pitch in perspective on which the ball
/// is passed through the steps of running a season, then shot into the goal. Decoration only: no semantics, no input.
class MatchNightScene extends StatefulWidget {
  const MatchNightScene({super.key, this.labels = true, this.centre = .5, this.horizon = .42, this.pointer, this.fps = 60});
  /// Repaints a second; lower where the scene is only a page header.
  final int fps;
  /// Step names next to the players (wide layout only).
  final bool labels;
  /// Horizontal middle of the pitch and height of the far touchline, as fractions of the box.
  final double centre, horizon;
  /// Mouse position in -1..1: shifts the view slightly.
  final ValueNotifier<Offset>? pointer;
  @override
  State<MatchNightScene> createState() => _MatchNightSceneState();
}

class _MatchNightSceneState extends State<MatchNightScene> {
  var _labels = const <TextPainter>[];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final l in _labels) { l.dispose(); }
    final style = Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16);
    _labels = [for (final s in _ScenePainter.steps) TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr)..layout()];
  }

  @override
  void dispose() { for (final l in _labels) { l.dispose(); } super.dispose(); }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: IgnorePointer(child: RepaintBoundary(child: AmbientClock(start: .9, fps: widget.fps, builder: (_, time) => CustomPaint(
    size: Size.infinite, painter: _ScenePainter(time, widget.pointer, widget.labels ? _labels : const [], widget.centre, widget.horizon))))));
}

class _ScenePainter extends CustomPainter {
  _ScenePainter(this.time, this.pointer, this.labels, this.centre, this.horizon) : super(repaint: Listenable.merge([time, pointer]));
  final ValueListenable<double> time; final ValueNotifier<Offset>? pointer; final List<TextPainter> labels; final double centre, horizon;

  static const steps = ['Tạo giải', 'Bốc thăm', 'Xếp lịch', 'Ghi tỉ số'];
  /// Passing move on the pitch: x across (0..1), depth (0 = near touchline, 1 = goal line).
  static const _players = [Offset(.24, .10), Offset(.66, .26), Offset(.30, .50), Offset(.64, .76)];
  static const _rivals = [Offset(.46, .20), Offset(.50, .42), Offset(.44, .68), Offset(.58, .60), Offset(.36, .84)];
  static const _leg = 1.55, _hold = .55, _party = 2.4;
  static const _far = 2.1; // how strongly the far end shrinks

  late double _w, _h, _cx, _hz;
  /// Screen position and scale of a pitch point lifted [z] (in pitch widths) off the grass.
  (Offset, double) _at(double x, double v, [double z = 0]) {
    final s = 1 / (1 + _far * v); final wide = math.max(_w * 1.02, _h * 1.15);
    return (Offset(_cx + (x - .5) * wide * s, _hz + (_h * 1.02 - _hz) * ((s - 1 / (1 + _far)) / (1 - 1 / (1 + _far))) - z * wide * s), s);
  }
  static double _ease(double t) => t < .5 ? 2 * t * t : 1 - math.pow(-2 * t + 2, 2) / 2;

  /// Ball in pitch space at second [t] of the move.
  (double, double, double) _ball(double t) {
    final leg = (t / _leg).floor();
    if (leg >= _players.length) { final p = math.min((t - _leg * _players.length) / .5, 1.0); return (.47, 1.0, .045 * (1 - p) * (1 - p)); }
    final from = _players[leg]; final shot = leg == _players.length - 1; final to = shot ? const Offset(.47, 1) : _players[leg + 1];
    final p = ((t - leg * _leg - _hold) / (_leg - _hold)).clamp(0.0, 1.0); final e = shot ? p : _ease(p);
    // The ball sits half a step in front of the player while held.
    final start = from.dx + .022; final end = shot ? to.dx : to.dx + .022;
    return (start + (end - start) * e, from.dy + (to.dy - from.dy) * e, math.sin(math.pi * p) * (shot ? .05 : .075) + (shot ? .045 * p : 0));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final now = time.value; final look = pointer?.value ?? Offset.zero; final t = now % (_leg * _players.length + _party);
    _w = size.width; _h = size.height; _cx = _w * centre - look.dx * 14; _hz = _h * horizon - look.dy * 6;
    final all = Offset.zero & size; final goal = t > _leg * _players.length ? t - _leg * _players.length : -1.0;
    canvas.clipRect(all);

    canvas.drawRect(all, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xff070b16), Color(0xff101c2e), Color(0xff17324a)]).createShader(Rect.fromLTRB(0, 0, _w, _hz)));
    _stand(canvas, now, goal);
    _grass(canvas);
    _lights(canvas, now);
    _goal(canvas, goal);

    // Far to near, so nearer players overlap the ones behind.
    final people = [
      for (final (i, p) in _rivals.indexed) (p + Offset(math.sin(now * .7 + i * 1.7) * .035, math.cos(now * .5 + i) * .012), -1),
      for (final (i, p) in _players.indexed) (p, i),
    ]..sort((a, b) => b.$1.dy.compareTo(a.$1.dy));
    for (final (p, i) in people) {
      if (i >= 0) _ring(canvas, p, t - i * _leg);
      final jump = goal >= 0 && i >= 0 ? math.sin(goal * 9 + i).abs() * .03 * math.max(0.0, 1 - goal / 2) : 0.0;
      _player(canvas, p, i < 0 ? const Color(0xff8fa3bd) : AppColors.brand, now + i * .6, jump);
    }
    _trail(canvas, t);
    final (bx, bv, bz) = _ball(t); final (shade, ss) = _at(bx, bv); final (b, _) = _at(bx, bv, bz);
    canvas.drawOval(Rect.fromCenter(center: shade, width: 22 * ss * _k, height: 8 * ss * _k), Paint()..color = Colors.black.withValues(alpha: .35));
    paintFootball(canvas, b - Offset(0, 8 * ss * _k), 9.5 * ss * _k, now * 7);
    for (final (i, l) in labels.indexed) { _label(canvas, l, _players[i], t - i * _leg); }
    // Edges fall back into the dark so text and the form stay readable.
    canvas.drawRect(all, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0x99070b16), Color(0x00070b16), Color(0x00070b16), Color(0x88070b16)], stops: [0, .35, .75, 1]).createShader(all));
  }

  double get _k => (math.min(_w, _h * 1.5) / 620).clamp(.8, 1.9);

  void _stand(Canvas canvas, double now, double goal) {
    final top = _hz - _h * .13; final r = math.Random(7); final p = Paint();
    canvas.drawRect(Rect.fromLTRB(0, top, _w, _hz + 2), Paint()..color = const Color(0xff0b1322));
    const tones = [Color(0xff3a4a66), Color(0xff55657f), Color(0xff7d2a35), Color(0xff2d3d59), Color(0xff9a6a3a)];
    final cols = (_w / 13).ceil().clamp(20, 150); final step = _w / cols; final gap = (_hz - top - 6) / 5;
    final party = goal < 0 ? 0.0 : math.max(0.0, 1 - goal / _party);
    for (var row = 0; row < 5; row++) {
      for (var i = 0; i < cols; i++) {
        final wave = math.max(0.0, math.sin(now * 1.6 - i * .16)) * 2.2 + math.sin(now * 14 + i * 2.1).abs() * 4 * party;
        p.color = tones[r.nextInt(tones.length)];
        canvas.drawCircle(Offset((i + (row.isOdd ? .5 : 0) + r.nextDouble() * .3) * step, top + 8 + row * gap - wave), 3.4, p);
      }
    }
    // Camera flashes.
    for (var i = 0; i < 14; i++) {
      final f = math.sin(now * (1.1 + i * .13) + i * 2.4); if (f < .965 && !(party > .4 && f > .2)) continue;
      canvas.drawCircle(Offset(_w * ((i * .618) % 1), top + 6 + (i * 37 % 60) / 60 * (_hz - top - 14)), 2.6, Paint()..color = Colors.white);
    }
    canvas.drawRect(Rect.fromLTRB(0, _hz - 3, _w, _hz + 2), Paint()..color = const Color(0xffc62f3a));
  }

  Path _quad(double x0, double x1, double v0, double v1) => Path()..addPolygon([_at(x0, v0).$1, _at(x1, v0).$1, _at(x1, v1).$1, _at(x0, v1).$1], true);

  void _grass(Canvas canvas) {
    final field = Rect.fromLTRB(0, _hz, _w, _h);
    canvas.drawRect(field, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xff14633a), Color(0xff0f5a33), Color(0xff0a3d24)]).createShader(field));
    final band = Paint()..color = Colors.white.withValues(alpha: .05);
    for (var i = 0; i < 10; i += 2) { canvas.drawPath(_quad(-2, 3, i / 10, (i + 1) / 10), band); }
    final line = Paint()..color = Colors.white.withValues(alpha: .5)..style = PaintingStyle.stroke..strokeWidth = 1.8..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_quad(.02, .98, -.2, 1), line);
    canvas.drawPath(_quad(.22, .78, .80, 1), line);
    canvas.drawPath(_quad(.36, .64, .92, 1), line);
    canvas.drawLine(_at(.02, .22).$1, _at(.98, .22).$1, line);
    final ring = Path()..addPolygon([for (var i = 0; i < 40; i++) _at(.5 + math.cos(i / 20 * math.pi) * .15, .22 + math.sin(i / 20 * math.pi) * .13).$1], true);
    canvas.drawPath(ring, line);
  }

  void _lights(Canvas canvas, double now) {
    // Wide: lamps between the logo and the top-right link; phone: just above the screen.
    for (final (i, x) in [.24, .55, .82].indexed) {
      final from = Offset(_w * x, labels.isEmpty ? -8 : _h * .05); final sway = math.sin(now * .45 + i * 2) * .07; final to = Offset(_w * (.5 + (x - .5) * .25 + sway), _h * .95);
      final d = to - from; final n = Offset(-d.dy, d.dx) / d.distance * _w * .17;
      canvas.drawPath(Path()..addPolygon([from - n * .03, from + n * .03, to + n, to - n], true), Paint()..blendMode = BlendMode.plus
        ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [const Color(0xffdfeaff).withValues(alpha: .17), const Color(0x00dfeaff)]).createShader(Offset.zero & Size(_w, _h)));
      for (var c = 0; c < 8; c++) { canvas.drawCircle(from + Offset((c % 4 - 1.5) * 9, (c ~/ 4) * 8 - 4), 3, Paint()..color = const Color(0xfff6faff)); }
      canvas.drawCircle(from, 46, Paint()..blendMode = BlendMode.plus..shader = RadialGradient(colors: [const Color(0xffcfe0ff).withValues(alpha: .5), const Color(0x00cfe0ff)]).createShader(Rect.fromCircle(center: from, radius: 46)));
    }
  }

  void _goal(Canvas canvas, double goal) {
    final post = Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 3.2..strokeJoin = StrokeJoin.round;
    final net = Paint()..color = Colors.white.withValues(alpha: .3)..strokeWidth = 1;
    final bulge = goal >= 0 ? math.exp(-goal * 2.2) * math.sin(goal * 16) * 7 : 0.0;
    const l = .40, r = .60, top = .125;
    for (var i = 0; i <= 12; i++) {
      final x = l + (r - l) * i / 12; canvas.drawLine(_at(x, 1, top).$1, _at(x, 1).$1 + Offset(bulge * math.sin(i / 12 * math.pi), 0), net);
    }
    for (var i = 0; i <= 5; i++) { final z = top * i / 5; canvas.drawLine(_at(l, 1, z).$1 + Offset(0, bulge * .4), _at(r, 1, z).$1 + Offset(0, bulge * .4), net); }
    canvas.drawPath(Path()..addPolygon([_at(l, 1).$1, _at(l, 1, top).$1, _at(r, 1, top).$1, _at(r, 1).$1], false), post);
    if (goal < 0) return;
    final c = _at(.5, 1, .06).$1; final fade = math.max(0.0, 1 - goal / 1.6);
    canvas.drawCircle(c, 24 + goal * 80 * _k, Paint()..style = PaintingStyle.stroke..strokeWidth = 5 * fade..color = AppColors.trophy.withValues(alpha: fade * .8));
    paintConfetti(canvas, c, goal, life: _party);
  }

  /// Ring under a player of the move: gold once the ball has been there, with a ripple when it arrives.
  void _ring(Canvas canvas, Offset p, double since) {
    final (o, s) = _at(p.dx, p.dy); final k = s * _k; final reached = since >= 0;
    Paint stroke(Color c) => Paint()..style = PaintingStyle.stroke..strokeWidth = 2.4..color = c;
    canvas.drawOval(Rect.fromCenter(center: o, width: 58 * k, height: 21 * k), stroke((reached ? AppColors.trophy : Colors.white).withValues(alpha: reached ? .95 : .35)));
    if (!reached || since > .9) return;
    final g = since / .9; canvas.drawOval(Rect.fromCenter(center: o, width: (58 + 90 * g) * k, height: (21 + 32 * g) * k), stroke(AppColors.trophy.withValues(alpha: 1 - g)));
  }

  void _player(Canvas canvas, Offset p, Color shirt, double phase, double jump) {
    final (o, s) = _at(p.dx, p.dy, jump); final ground = _at(p.dx, p.dy).$1; final k = s * _k; final swing = math.sin(phase * 3.2);
    const skin = Color(0xffe3b08a);
    canvas.drawOval(Rect.fromCenter(center: ground, width: 34 * k, height: 11 * k), Paint()..color = Colors.black.withValues(alpha: .38));
    canvas.save(); canvas.translate(o.dx, o.dy); canvas.scale(k);
    final limb = Paint()..color = skin..strokeWidth = 6..strokeCap = StrokeCap.round; final step = swing * 3;
    canvas..drawLine(const Offset(-5, -24), Offset(-6 - step, -3), limb)..drawLine(const Offset(5, -24), Offset(6 + step, -3), limb);
    canvas.translate(0, swing * 1.3);
    canvas..drawLine(const Offset(-12, -50), Offset(-17, -34 + step), limb)..drawLine(const Offset(12, -50), Offset(17, -34 - step), limb);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-10, -33, 20, 12), const Radius.circular(4)), Paint()..color = Color.lerp(shirt, Colors.black, .35)!);
    canvas.drawRRect(RRect.fromRectAndCorners(const Rect.fromLTWH(-13, -57, 26, 27), topLeft: const Radius.circular(9), topRight: const Radius.circular(9), bottomLeft: const Radius.circular(3), bottomRight: const Radius.circular(3)), Paint()..color = shirt);
    canvas.drawCircle(const Offset(0, -67), 9, Paint()..color = skin);
    canvas.drawArc(Rect.fromCircle(center: const Offset(0, -68), radius: 9.4), math.pi, math.pi, true, Paint()..color = const Color(0xff2a211e));
    canvas.restore();
  }

  void _trail(Canvas canvas, double t) {
    for (var i = 9; i > 0; i--) {
      final at = t - i * .028; if (at < 0) continue;
      final (x, v, z) = _ball(at); if (z < .004) continue;
      final (o, s) = _at(x, v, z);
      canvas.drawCircle(o - Offset(0, 8 * s * _k), 8 * s * _k * (1 - i / 11), Paint()..color = const Color(0xffffd27a).withValues(alpha: .34 * (1 - i / 10)));
    }
  }

  void _label(Canvas canvas, TextPainter l, Offset p, double since) {
    final (o, s) = _at(p.dx, p.dy); final k = s * _k; final right = p.dx > .5; final pop = since >= 0 && since < .35 ? 1 + math.sin(since / .35 * math.pi) * .14 : 1.0;
    final w = l.width + 26, h = l.height + 12;
    canvas.save(); canvas.translate(math.max(w / 2 + 8, o.dx + (right ? 1 : -1) * (30 * k + w / 2)), o.dy - 46 * k); canvas.scale(pop);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: w, height: h), Radius.circular(h / 2)), Paint()..color = since >= 0 ? AppColors.brand : const Color(0xd90b1322));
    l.paint(canvas, Offset(-l.width / 2, -l.height / 2)); canvas.restore();
  }

  @override
  bool shouldRepaint(_ScenePainter old) => old.labels != labels || old.centre != centre || old.horizon != horizon || old.pointer != pointer;
}
