import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../../core/theme/app_theme.dart';
import 'motion.dart';

/// What the goalkeeper is doing. [resting] and [sad] are for empty pages and errors.
enum KeeperMood { watching, covering, peeking, resting, sad }

/// Goalkeeper leaning on the top edge of the form: follows the mouse or the text being typed, covers the eyes while a password is
/// typed, peeks when it is shown and shakes the head when [misses] goes up (sign-in refused). Decoration only.
class KeeperMascot extends StatefulWidget {
  const KeeperMascot({super.key, required this.mood, required this.gaze, this.misses = 0});
  final KeeperMood mood;
  /// Where to look, -1..1 on both axes.
  final ValueNotifier<Offset> gaze;
  final int misses;
  static const size = Size(160, 118);
  /// Distance from the top of the drawing to the edge the keeper leans on.
  static const edge = 98.0;
  @override
  State<KeeperMascot> createState() => _KeeperMascotState();
}

class _KeeperPose extends ChangeNotifier {
  double time = 0, left = 0, right = 0, shake = 0; Offset gaze = Offset.zero;
  void changed() => notifyListeners();
}

class _KeeperMascotState extends State<KeeperMascot> with SingleTickerProviderStateMixin {
  final _pose = _KeeperPose(); Duration _last = Duration.zero; bool _loop = false, _still = false;
  late final Ticker _ticker;

  double get _left => switch (widget.mood) { KeeperMood.covering || KeeperMood.peeking => 1, _ => 0 };
  double get _right => switch (widget.mood) { KeeperMood.covering => 1, KeeperMood.peeking => .62, _ => 0 };

  void _tick(Duration now) {
    final dt = math.min((now - _last).inMicroseconds / 1e6, .05); _last = now; final f = 1 - math.exp(-dt * 13);
    _pose
      ..time += dt
      ..left += (_left - _pose.left) * f
      ..right += (_right - _pose.right) * f
      ..gaze += (widget.gaze.value - _pose.gaze) * f
      ..shake = math.max(0, _pose.shake - dt);
    if (!_loop && _pose.shake == 0 && (_left - _pose.left).abs() < .004 && (_right - _pose.right).abs() < .004 && (widget.gaze.value - _pose.gaze).distance < .01) _ticker.stop();
    _pose.changed();
  }
  void _wake() {
    if (_still) {
      _pose..left = _left..right = _right..gaze = widget.gaze.value..shake = 0;
      _pose.changed(); return;
    }
    if (!_ticker.isActive) { _last = Duration.zero; _ticker.start(); }
  }

  @override
  void initState() { super.initState(); _ticker = createTicker(_tick); widget.gaze.addListener(_wake); }
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = Motion.off(context); _loop = Motion.ambient && !_still;
    if (_still && _ticker.isActive) _ticker.stop();
    if (_loop) _wake();
  }
  @override
  void didUpdateWidget(KeeperMascot old) {
    super.didUpdateWidget(old);
    if (widget.misses > old.misses) _pose.shake = .7;
    if (old.mood != widget.mood || widget.misses != old.misses) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _wake(); });
  }
  @override
  void dispose() { widget.gaze.removeListener(_wake); _ticker.dispose(); _pose.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(size: KeeperMascot.size, painter: _KeeperPainter(_pose, widget.mood)))));
}

class _KeeperPainter extends CustomPainter {
  _KeeperPainter(this.pose, this.mood) : super(repaint: pose);
  final _KeeperPose pose; final KeeperMood mood;
  static const _skin = Color(0xfff0bd94), _skinDeep = Color(0xffdb9f74), _hair = Color(0xff2b2120), _ink = Color(0xff1b2230);
  static Paint _fill(Color c) => Paint()..color = c;
  static Paint _stroke(Color c, double w) => Paint()..color = c..style = PaintingStyle.stroke..strokeWidth = w..strokeCap = StrokeCap.round;

  @override
  void paint(Canvas canvas, Size size) {
    final t = pose.time; final breath = math.sin(t * 1.9) * 1.2; final sad = pose.shake > 0 || mood == KeeperMood.sad; final asleep = mood == KeeperMood.resting; final turn = pose.shake > 0 ? math.sin(pose.shake * 30) * 7 : 0.0;
    canvas.save(); canvas.clipRect(const Rect.fromLTRB(-20, -20, 180, KeeperMascot.edge));
    // Shirt and neck.
    canvas.drawPath(Path()..moveTo(18, 120)..cubicTo(20, 92, 44, 86, 64, 84)..lineTo(96, 84)..cubicTo(116, 86, 140, 92, 142, 120)..close(), _fill(AppColors.amber));
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(69, 70, 22, 22), const Radius.circular(8)), _fill(_skinDeep));
    canvas.drawPath(Path()..moveTo(64, 84)..quadraticBezierTo(80, 100, 96, 84), _stroke(AppColors.orangeDeep, 4));
    // Head: moves a little with the gaze.
    canvas.translate(turn + pose.gaze.dx * 2.5, breath + pose.gaze.dy * 1.5);
    canvas..drawCircle(const Offset(49, 52), 7, _fill(_skinDeep))..drawCircle(const Offset(111, 52), 7, _fill(_skinDeep));
    final head = RRect.fromRectAndRadius(const Rect.fromLTWH(50, 14, 60, 66), const Radius.circular(27));
    canvas.drawRRect(head, _fill(_skin));
    canvas.save(); canvas.clipRRect(head); canvas..drawRect(const Rect.fromLTWH(48, 10, 64, 20), _fill(_hair))..drawRect(const Rect.fromLTWH(48, 28, 64, 7), _fill(AppColors.brand)); canvas.restore();
    canvas.drawPath(Path()..moveTo(54, 24)..cubicTo(52, 4, 76, 2, 84, 8)..cubicTo(100, 2, 110, 12, 106, 24)..close(), _fill(_hair));
    // Eyes (blink every few seconds) and brows.
    final blink = (t % 4.1) > 3.95 ? .12 : 1.0; final look = Offset(pose.gaze.dx * 4, pose.gaze.dy * 3.4);
    for (final x in const [67.0, 93.0]) {
      if (asleep) {
        canvas.drawPath(Path()..moveTo(x - 7, 50)..quadraticBezierTo(x, 56, x + 7, 50), _stroke(_ink, 2.6));
        canvas.drawLine(Offset(x - 7, 40), Offset(x + 7, 40), _stroke(_hair, 2.8));
        continue;
      }
      canvas.save(); canvas.translate(x + pose.gaze.dx * 1.5, 50); canvas.scale(1, blink);
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 16, height: 18), _fill(Colors.white));
      canvas..drawCircle(look, 4.6, _fill(_ink))..drawCircle(look + const Offset(1.5, -1.7), 1.4, _fill(Colors.white));
      canvas.restore();
      final tilt = sad ? (x < 80 ? 2.5 : -2.5) : 0.0;
      canvas.drawLine(Offset(x - 7, 38.5 + tilt), Offset(x + 7, 38.5 - tilt), _stroke(_hair, 2.8));
    }
    final mx = 80 + pose.gaze.dx * 2;
    canvas.drawPath(Path()..moveTo(mx - 8, sad ? 70 : 66)..quadraticBezierTo(mx, sad ? 63 : 73, mx + 8, sad ? 70 : 66), _stroke(const Color(0xff8c3b34), 2.8));
    if (sad && pose.shake == 0) {
      // One tear, running down now and then.
      final drop = (t % 3.2) / 1.4; if (drop < 1) canvas.drawOval(Rect.fromCenter(center: Offset(97, 60 + 16 * drop), width: 4.5, height: 6.5), _fill(AppColors.sky.withValues(alpha: 1 - drop * .8)));
    }
    canvas.restore();
    if (asleep) {
      for (var i = 0; i < 3; i++) {
        final p = (t * .35 + i / 3) % 1; final s = 5 + 6 * p; final o = Offset(118 + 22 * p + math.sin(p * 7) * 3, 34 - 34 * p);
        canvas.drawPath(Path()..moveTo(o.dx, o.dy)..lineTo(o.dx + s, o.dy)..lineTo(o.dx, o.dy + s)..lineTo(o.dx + s, o.dy + s), _stroke(AppColors.skyDeep.withValues(alpha: math.sin(p * math.pi) * .9), 2.2));
      }
    }
    // Gloves: rest on the edge, or come up over the eyes.
    final l = Curves.easeInOut.transform(pose.left.clamp(0, 1)), r = Curves.easeInOut.transform(pose.right.clamp(0, 1));
    _glove(canvas, Offset.lerp(const Offset(27, 94), Offset(66 + turn, 50 + breath), l)!, l, false);
    _glove(canvas, Offset.lerp(const Offset(133, 94), Offset(94 + turn, 50 + breath), r)!, r, true);
  }

  void _glove(Canvas canvas, Offset at, double up, bool mirror) {
    canvas.save(); canvas.translate(at.dx, at.dy); if (mirror) canvas.scale(-1, 1);
    // The sleeve follows a raised glove (drawn only above the edge).
    if (up > .05) {
      canvas.save(); canvas.clipRect(Rect.fromLTRB(-200, -200, 200, KeeperMascot.edge - at.dy));
      canvas.drawLine(const Offset(0, 14), Offset(-34 * up, KeeperMascot.edge - at.dy + 12), _stroke(AppColors.amber, 17)); canvas.restore();
    }
    canvas.rotate(up * .16);
    // Resting hands hang over the edge (fingers down); raised hands point up.
    if (up < .5) canvas.scale(1, -1);
    for (var i = 0; i < 4; i++) {
      final finger = RRect.fromRectAndRadius(Rect.fromLTWH(-14.0 + i * 7, i == 0 || i == 3 ? -15 : -18, 6.6, 18), const Radius.circular(3.3));
      canvas..drawRRect(finger.inflate(.8), _fill(const Color(0xffbcc6d4)))..drawRRect(finger, _fill(Colors.white));
    }
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-14, -5, 28, 18), const Radius.circular(8)), _fill(Colors.white));
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-9, -1, 18, 9), const Radius.circular(4.5)), _fill(AppColors.brand));
    if (up >= .5) canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-12, 11, 24, 6), const Radius.circular(3)), _fill(AppColors.brand));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KeeperPainter old) => old.pose != pose || old.mood != mood;
}

/// The keeper leaning on a small bar: friendly face for empty pages ([KeeperMood.resting]) and errors ([KeeperMood.sad]).
class KeeperBadge extends StatefulWidget {
  const KeeperBadge({super.key, this.mood = KeeperMood.resting});
  final KeeperMood mood;
  @override
  State<KeeperBadge> createState() => _KeeperBadgeState();
}

class _KeeperBadgeState extends State<KeeperBadge> {
  final _gaze = ValueNotifier(const Offset(0, .3));
  @override
  void dispose() { _gaze.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => SizedBox(width: 190, height: KeeperMascot.size.height, child: Stack(alignment: Alignment.topCenter, children: [
    Positioned(top: KeeperMascot.edge - 3, child: Container(width: 190, height: 9, decoration: BoxDecoration(color: Theme.of(context).colorScheme.outlineVariant, borderRadius: BorderRadius.circular(5)))),
    KeeperMascot(mood: widget.mood, gaze: _gaze),
  ]));
}
