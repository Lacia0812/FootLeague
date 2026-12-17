import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../../core/theme/app_theme.dart';
import 'motion.dart';

// P22.36: decorative effects shared by the public pages. All of them are drawn in code, stop when scrolled out of view, and show
// their final state at once when the device asks for reduced motion (and in widget tests).

bool _still(BuildContext context) => !Motion.ambient || Motion.off(context);

/// Whether any part of this widget is inside the window.
bool _onScreen(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return false;
  final top = box.localToGlobal(Offset.zero).dy;
  return top < MediaQuery.sizeOf(context).height && top + box.size.height > 0;
}

/// Scroll listeners run before the new layout, so positions are read after the frame; otherwise whatever the last scroll step uncovers is missed.
void _afterFrame(VoidCallback check) => WidgetsBinding.instance.addPostFrameCallback((_) => check());

/// Clock in seconds for endless decoration, at most [fps] repaints a second.
class AmbientClock extends StatefulWidget {
  const AmbientClock({super.key, required this.builder, this.fps = 30, this.start = 0});
  final Widget Function(BuildContext context, ValueListenable<double> time) builder; final int fps; final double start;
  @override
  State<AmbientClock> createState() => _AmbientClockState();
}

class _AmbientClockState extends State<AmbientClock> with SingleTickerProviderStateMixin {
  late final _time = ValueNotifier<double>(widget.start);
  late final Ticker _ticker; Duration _last = Duration.zero; double _due = 0; ScrollPosition? _scroll; bool _run = false;
  @override
  void initState() { super.initState(); _ticker = createTicker(_tick); }
  void _tick(Duration now) {
    _due += (now - _last).inMicroseconds / 1e6; _last = now;
    if (_due < 1 / widget.fps - .004) return;
    _time.value += math.min(_due, .1); _due = 0;
  }
  void _moved() => _afterFrame(_check);
  void _check() {
    if (!mounted) return;
    final run = _run && (_scroll == null || _onScreen(context));
    if (run && !_ticker.isActive) { _last = Duration.zero; _ticker.start(); } else if (!run && _ticker.isActive) { _ticker.stop(); }
  }
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) { _scroll?.removeListener(_moved); _scroll = scroll?..addListener(_moved); }
    _run = !_still(context); _moved();
  }
  @override
  void dispose() { _scroll?.removeListener(_moved); _ticker.dispose(); _time.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => widget.builder(context, _time);
}

/// Runs 0 → 1 once, the first time it is seen. [delay] is a fraction of [duration] spent waiting.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.builder, this.duration = const Duration(milliseconds: 900), this.delay = 0, this.curve = Curves.easeOutCubic});
  final Widget Function(BuildContext context, double v) builder; final Duration duration; final double delay; final Curve curve;
  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c; late final Animation<double> _v; ScrollPosition? _scroll; bool _started = false;
  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: widget.duration); _v = CurvedAnimation(parent: _c, curve: Interval(widget.delay, 1, curve: widget.curve));
  }
  void _moved() => _afterFrame(_check);
  void _check() {
    if (!mounted || _started || (_scroll != null && !_onScreen(context))) return;
    _started = true; _scroll?.removeListener(_moved); _c.forward();
  }
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    if (_still(context)) { _started = true; _c.value = 1; return; }
    _scroll?.removeListener(_moved); _scroll = Scrollable.maybeOf(context)?.position?..addListener(_moved); _moved();
  }
  @override
  void dispose() { _scroll?.removeListener(_moved); _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: _v, builder: (context, _) => widget.builder(context, _v.value));
}

/// Text whose numbers run up from zero ("100/190", "3,08", "+14"). Screen readers only get the final text.
class CountUp extends StatelessWidget {
  const CountUp(this.text, {super.key, this.style, this.maxLines, this.textAlign});
  final String text; final TextStyle? style; final int? maxLines; final TextAlign? textAlign;
  static final _number = RegExp(r'\d+(,\d+)?');
  static String at(String text, double v) => v >= 1 ? text : text.replaceAllMapped(_number, (m) {
    final s = m[0]!; final digits = s.contains(',') ? s.length - s.indexOf(',') - 1 : 0;
    return (double.parse(s.replaceAll(',', '.')) * v).toStringAsFixed(digits).replaceAll('.', ',');
  });
  @override
  Widget build(BuildContext context) => Reveal(builder: (context, v) => Text(at(text, v), semanticsLabel: text, maxLines: maxLines, textAlign: textAlign, overflow: maxLines == null ? null : TextOverflow.ellipsis, style: style));
}

/// A football at [o], turned by [turn] radians.
void paintFootball(Canvas canvas, Offset o, double r, double turn) {
  final round = Rect.fromCircle(center: o, radius: r);
  canvas.drawCircle(o, r, Paint()..shader = const RadialGradient(center: Alignment(-.4, -.5), colors: [Colors.white, Color(0xffc9d2df)]).createShader(round));
  canvas.save(); canvas.clipPath(Path()..addOval(round)); canvas.translate(o.dx, o.dy); canvas.rotate(turn);
  final ink = Paint()..color = const Color(0xff1b2230); canvas.drawCircle(Offset.zero, r * .34, ink);
  for (var i = 0; i < 5; i++) { final a = i * 2 * math.pi / 5; canvas.drawCircle(Offset(math.cos(a), math.sin(a)) * r * .95, r * .28, ink); }
  canvas.restore();
}

/// Paper confetti [seconds] after a burst at [from], fading out over [life] seconds.
void paintConfetti(Canvas canvas, Offset from, double seconds, {double life = 2.4, int pieces = 46, double power = 1, int seed = 3}) {
  if (seconds < 0 || seconds > life) return;
  const tones = [AppColors.brand, AppColors.trophy, Colors.white, AppColors.orange, AppColors.sky]; final rnd = math.Random(seed); final fade = 1 - seconds / life;
  for (var i = 0; i < pieces; i++) {
    final a = -math.pi * rnd.nextDouble(); final v = (70 + rnd.nextDouble() * 190) * power;
    final at = from + Offset(math.cos(a) * v * seconds * (1 - seconds * .16), math.sin(a) * v * seconds + 95 * seconds * seconds);
    canvas.save(); canvas.translate(at.dx, at.dy); canvas.rotate(seconds * 6 + i);
    canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: 8, height: 4.5), Paint()..color = tones[i % tones.length].withValues(alpha: fade));
    canvas.restore();
  }
}

/// Floodlight beams and drifting dust over a dark banner; with [crowd], a stand full of people along the bottom edge.
class StadiumLights extends StatelessWidget {
  const StadiumLights({super.key, this.crowd = false});
  final bool crowd;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: IgnorePointer(child: RepaintBoundary(child: AmbientClock(start: 1,
    builder: (_, time) => CustomPaint(size: Size.infinite, painter: _LightsPainter(time, crowd))))));
}

class _LightsPainter extends CustomPainter {
  _LightsPainter(this.time, this.crowd) : super(repaint: time);
  final ValueListenable<double> time; final bool crowd;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final now = time.value, w = size.width, h = size.height; final all = Offset.zero & size;
    for (final (i, x) in [.16, .58, .9].indexed) {
      final from = Offset(w * x, -10); final to = Offset(w * (x + math.sin(now * .38 + i * 2.1) * .16), h * 1.08);
      final d = to - from; final n = Offset(-d.dy, d.dx) / d.distance * math.min(w * .13, 130);
      canvas.drawPath(Path()..addPolygon([from - n * .04, from + n * .04, to + n, to - n], true), Paint()..blendMode = BlendMode.plus
        ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [const Color(0xffdfeaff).withValues(alpha: .13), const Color(0x00dfeaff)]).createShader(all));
    }
    final rnd = math.Random(11); final dust = Paint();
    for (var i = 0; i < 26; i++) {
      final x = rnd.nextDouble(), y = rnd.nextDouble(), s = rnd.nextDouble();
      dust.color = Colors.white.withValues(alpha: .10 + .16 * (math.sin(now * (.6 + s) + i) + 1) / 2);
      canvas.drawCircle(Offset(w * ((x + now * .004 * (s + .3)) % 1), h * ((y - now * .010 * (s + .4)) % 1)), 1 + s * 1.4, dust);
    }
    if (!crowd) return;
    const tones = [Color(0xff3a4a66), Color(0xff55657f), Color(0xff7d2a35), Color(0xff2d3d59), Color(0xff9a6a3a)]; final people = Paint();
    final cols = (w / 13).ceil().clamp(20, 110); final step = w / cols;
    for (var row = 0; row < 3; row++) {
      for (var i = 0; i < cols; i++) {
        people.color = tones[rnd.nextInt(tones.length)].withValues(alpha: .85);
        canvas.drawCircle(Offset((i + (row.isOdd ? .5 : 0) + rnd.nextDouble() * .3) * step, h - 24 + row * 10 - math.max(0.0, math.sin(now * 1.6 - i * .16)) * 3), 4.4, people);
      }
    }
  }
  @override
  bool shouldRepaint(_LightsPainter old) => old.crowd != crowd;
}

/// Page-level wait: a football being juggled.
class BallLoader extends StatelessWidget {
  const BallLoader({super.key});
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Center(child: Semantics(label: 'Đang tải', excludeSemantics: true, child: Column(mainAxisSize: MainAxisSize.min, children: [
      RepaintBoundary(child: AmbientClock(fps: 60, start: .25, builder: (_, time) => CustomPaint(size: const Size(96, 104), painter: _BouncePainter(time, c.onSurface)))),
      const SizedBox(height: Space.sm),
      Text('Đang tải…', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
    ])));
  }
}

class _BouncePainter extends CustomPainter {
  _BouncePainter(this.time, this.ink) : super(repaint: time);
  final ValueListenable<double> time; final Color ink;
  @override
  void paint(Canvas canvas, Size size) {
    final p = (time.value * 1.5) % 1; final up = 4 * p * (1 - p); final x = size.width / 2;
    canvas.drawOval(Rect.fromCenter(center: Offset(x, size.height - 5), width: 44 - 22 * up, height: 7 - 3 * up), Paint()..color = ink.withValues(alpha: .22 - .12 * up));
    paintFootball(canvas, Offset(x, size.height - 25 - up * 56), 19, time.value * 3.4);
  }
  @override
  bool shouldRepaint(_BouncePainter old) => old.ink != ink;
}

/// Plays confetti over [child] each time [burst] goes up. [at] is the starting point as a fraction of the box.
class ConfettiBurst extends StatefulWidget {
  const ConfettiBurst({super.key, required this.burst, required this.child, this.at = const Offset(.5, .6), this.power = 1.6});
  final int burst; final Widget child; final Offset at; final double power;
  @override
  State<ConfettiBurst> createState() => _ConfettiBurstState();
}

class _ConfettiBurstState extends State<ConfettiBurst> with SingleTickerProviderStateMixin {
  static const _life = 3.0;
  late final AnimationController _c;
  @override
  void initState() { super.initState(); _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3000), value: 1); }
  @override
  void didUpdateWidget(ConfettiBurst old) { super.didUpdateWidget(old); if (widget.burst > old.burst && !_still(context)) _c.forward(from: 0); }
  @override
  void dispose() { _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => CustomPaint(foregroundPainter: _ConfettiPainter(_c, widget.at, widget.power, _life), child: widget.child);
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.c, this.at, this.power, this.life) : super(repaint: c);
  final AnimationController c; final Offset at; final double power, life;
  @override
  void paint(Canvas canvas, Size size) {
    if (c.value >= 1) return;
    canvas.clipRect(Offset.zero & size);
    paintConfetti(canvas, Offset(size.width * at.dx, size.height * at.dy), c.value * life, life: life, pieces: 90, power: power);
  }
  @override
  bool shouldRepaint(_ConfettiPainter old) => old.at != at || old.power != power;
}
