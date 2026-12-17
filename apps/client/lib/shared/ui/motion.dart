import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Motion tokens (P20 polish). Short and calm: content should never wait for an animation.
abstract final class Motion {
  static const fast = Duration(milliseconds: 160);
  static const medium = Duration(milliseconds: 320);
  static const curve = Curves.easeOutCubic;
  /// Endless decorative loops (sign-in scene). Widget tests switch them off in flutter_test_config.dart.
  static bool ambient = true;
  /// True when the platform asks for reduced motion (accessibility setting) — every effect below is skipped then.
  static bool off(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// Fade + slide-up when first shown; [index] staggers siblings (capped so long lists never lag).
/// No timers: the delay is an Interval inside one controller, so widget tests and hot paths stay clean.
/// Semantics are always kept (alwaysIncludeSemantics) so Flutter Web/Playwright see the content immediately.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.index = 0, this.offset = 16});
  final Widget child; final int index; final double offset;
  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  static const _step = 45, _maxSteps = 8;
  late final int _delay = (widget.index.clamp(0, _maxSteps)) * _step;
  late final AnimationController _c = AnimationController(vsync: this, duration: Duration(milliseconds: Motion.medium.inMilliseconds + _delay));
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Interval(_delay / (Motion.medium.inMilliseconds + _delay), 1, curve: Motion.curve));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return; _started = true;
    if (Motion.off(context)) { _c.value = 1; } else { _c.forward(); }
  }

  @override
  void dispose() { _c.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _t,
    child: widget.child,
    builder: (context, child) => FadeTransition(opacity: _t, alwaysIncludeSemantics: true,
      child: Transform.translate(offset: Offset(0, (1 - _t.value) * widget.offset), child: child)),
  );
}

/// Card wrapper that lifts on hover/focus and presses down slightly on tap (desktop/web feel; harmless on touch).
class Lift extends StatefulWidget {
  const Lift({super.key, required this.child, this.enabled = true});
  final Widget child; final bool enabled;
  @override
  State<Lift> createState() => _LiftState();
}

class _LiftState extends State<Lift> {
  bool _hover = false, _down = false;
  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || Motion.off(context)) return widget.child;
    final c = Theme.of(context).colorScheme;
    final y = _down ? 0.0 : _hover ? -3.0 : 0.0;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true), onExit: (_) => setState(() { _hover = false; _down = false; }),
      child: Listener(
        onPointerDown: (_) => setState(() => _down = true), onPointerUp: (_) => setState(() => _down = false), onPointerCancel: (_) => setState(() => _down = false),
        child: AnimatedContainer(
          duration: Motion.fast, curve: Motion.curve,
          transform: Matrix4.translationValues(0, y, 0),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.card), boxShadow: [
            if (_hover && !_down) BoxShadow(color: c.shadow.withValues(alpha: .12), blurRadius: 18, offset: const Offset(0, 8)),
          ]),
          child: AnimatedScale(scale: _down ? .985 : 1, duration: Motion.fast, curve: Motion.curve, child: widget.child),
        ),
      ),
    );
  }
}
