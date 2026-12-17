import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../shared/ui/ui.dart';

/// Plays over the scoreboard when a goal arrives while the page is open: the net shakes, confetti flies from the scoring side and
/// "VÀO!" names the team. A finished match with a winner gets one quiet burst of confetti when opened. Decoration only.
class GoalCelebration extends StatefulWidget {
  const GoalCelebration({super.key, required this.home, required this.away, required this.homeName, required this.awayName, required this.winner, required this.child});
  final int home, away; final String homeName, awayName;
  /// HOME or AWAY once the match is over, else null.
  final String? winner;
  final Widget child;
  @override
  State<GoalCelebration> createState() => _GoalCelebrationState();
}

class _GoalCelebrationState extends State<GoalCelebration> with SingleTickerProviderStateMixin {
  static const _seconds = 3.4;
  late final AnimationController _c; bool _goal = false, _left = true, _opened = false;
  @override
  void initState() { super.initState(); _c = AnimationController(vsync: this, duration: Duration(milliseconds: (_seconds * 1000).round()), value: 1); }
  bool get _still => !Motion.ambient || Motion.off(context);
  void _play({required bool goal, required bool left}) { _goal = goal; _left = left; _c.forward(from: 0); }
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_opened) return; _opened = true;
    if (widget.winner != null && !_still) _play(goal: false, left: widget.winner == 'HOME');
  }
  @override
  void didUpdateWidget(GoalCelebration old) {
    super.didUpdateWidget(old);
    final home = widget.home > old.home, away = widget.away > old.away;
    // Corrections that take a goal back, or change both sides at once, are not goals.
    if (home != away && widget.home >= old.home && widget.away >= old.away && (Motion.ambient && !Motion.off(context))) _play(goal: true, left: home);
  }
  @override
  void dispose() { _c.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Stack(children: [
    widget.child,
    Positioned.fill(child: IgnorePointer(child: ExcludeSemantics(child: AnimatedBuilder(animation: _c, builder: (context, _) {
      if (_c.value >= 1) return const SizedBox.shrink();
      final s = _c.value * _seconds; final pop = Curves.elasticOut.transform((s / .9).clamp(0, 1)); final out = (1 - (s - 2.5) / .6).clamp(0.0, 1.0);
      return Stack(fit: StackFit.expand, children: [
        CustomPaint(painter: _GoalPainter(s, _goal, _left)),
        if (_goal) Center(child: Opacity(opacity: out, child: Transform.rotate(angle: -.06, child: Transform.scale(scale: pop, child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('VÀO!', textScaler: TextScaler.noScaling, style: Theme.of(context).textTheme.displayLarge?.copyWith(fontSize: 76, height: 1, fontWeight: FontWeight.w900, color: const Color(0xffffd45e), shadows: const [Shadow(color: Color(0xcc000000), blurRadius: 18, offset: Offset(0, 4))])),
          Container(margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5), decoration: BoxDecoration(color: AppColors.brand, borderRadius: BorderRadius.circular(8)),
            child: Text(_left ? widget.homeName : widget.awayName, maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: TextScaler.noScaling, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800))),
        ]))))),
      ]);
    })))),
  ]);
}

class _GoalPainter extends CustomPainter {
  _GoalPainter(this.s, this.goal, this.left);
  final double s; final bool goal, left;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height; canvas.clipRect(Offset.zero & size);
    if (goal) {
      canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black.withValues(alpha: .5 * (1 - (s - 2.4) / .8).clamp(0, 1)));
      // Net seen from behind: every knot is pushed away from where the ball hit.
      final hit = Offset(w * (left ? .25 : .75), h * .45); final push = math.exp(-s * 1.5) * math.cos(s * 13) * 34; final fade = (1 - s / 2.6).clamp(0.0, 1.0);
      Offset knot(double x, double y) { final o = Offset(x, y); final d = o - hit; return o + (d.distance < 1 ? Offset.zero : d / d.distance * push * math.exp(-d.distance / (w * .22))); }
      final net = Paint()..color = Colors.white.withValues(alpha: .34 * fade)..strokeWidth = 1.2; const gap = 26.0;
      for (var y = 0.0; y < h + gap; y += gap) {
        for (var x = 0.0; x < w + gap; x += gap) { final o = knot(x, y); canvas..drawLine(o, knot(x + gap, y), net)..drawLine(o, knot(x, y + gap), net); }
      }
      if (s < .5) paintFootball(canvas, Offset.lerp(Offset(w * .5, h * 1.1), hit, Curves.easeOut.transform(s / .5))!, 26 - 16 * s / .5, s * 16);
    }
    paintConfetti(canvas, Offset(w * (left ? .2 : .8), h * .55), goal ? s - .45 : s, life: 2.9, pieces: goal ? 120 : 50, power: goal ? 1.5 : 1.1, seed: left ? 3 : 8);
  }
  @override
  bool shouldRepaint(_GoalPainter old) => old.s != s;
}
