import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

enum BadgeTone { neutral, info, success, warning, danger, live, accent }

/// Status pill: always text (+ optional icon), colour is only a second cue.
class StatusBadge extends StatelessWidget {
  const StatusBadge(this.label, {super.key, this.tone = BadgeTone.neutral, this.icon, this.brightness});
  final String label; final BadgeTone tone; final IconData? icon;
  /// Forces the light or dark palette (e.g. light on coloured covers); defaults to the theme.
  final Brightness? brightness;

  static BadgeTone toneForSeason(String? s) => switch (s) {
    'REGISTRATION_OPEN' => BadgeTone.info, 'ONGOING' => BadgeTone.live, 'SCHEDULED' => BadgeTone.success, 'REGISTRATION_LOCKED' => BadgeTone.accent,
    'CANCELLED' => BadgeTone.danger, _ => BadgeTone.neutral,
  };
  static BadgeTone toneForMatch(String? s) => switch (s) {
    'LIVE' => BadgeTone.live, 'CONFIRMED' => BadgeTone.success, 'FINISHED' || 'SUBMITTED' => BadgeTone.warning,
    'POSTPONED' || 'SUSPENDED' || 'ABANDONED' || 'CANCELLED' => BadgeTone.danger, 'SCHEDULED' => BadgeTone.info, _ => BadgeTone.neutral,
  };

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dark = (brightness ?? Theme.of(context).brightness) == Brightness.dark;
    // Vivid portal palette: light tint + deep text of the same hue (≥4.5:1); dark mode lifts the text instead.
    (Color, Color) tint(Color base, Color deep, double lightBg) => dark
        ? (base.withValues(alpha: .24), Color.lerp(base, Colors.white, .55)!)
        : (Color.lerp(Colors.white, base, lightBg)!, deep);
    final (bg, fg) = switch (tone) {
      BadgeTone.info => tint(AppColors.sky, const Color(0xff075985), .16),
      BadgeTone.success => tint(AppColors.green, const Color(0xff166534), .16),
      BadgeTone.warning => tint(AppColors.amber, const Color(0xff92400e), .2),
      BadgeTone.accent => tint(AppColors.violet, const Color(0xff5b21b6), .14),
      BadgeTone.danger => (c.errorContainer, c.onErrorContainer),
      BadgeTone.live => (AppColors.live, Colors.white),
      BadgeTone.neutral => tint(AppColors.muted, dark ? AppColors.muted : AppColors.ink, .14),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (tone == BadgeTone.live) ...[const _Dot(), const SizedBox(width: 6)] else if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w700))),
      ]),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();
  @override
  Widget build(BuildContext context) => Container(width: 7, height: 7, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle));
}

/// "● TRỰC TIẾP" marker for live matches (text, not colour only).
class LiveIndicator extends StatelessWidget {
  const LiveIndicator({super.key, this.minute});
  final String? minute;
  @override
  Widget build(BuildContext context) => Semantics(label: 'Đang trực tiếp', child: ExcludeSemantics(child: StatusBadge(minute == null ? 'TRỰC TIẾP' : 'TRỰC TIẾP · $minute', tone: BadgeTone.live)));
}
