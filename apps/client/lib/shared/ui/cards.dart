import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'badges.dart';
import 'decor.dart';
import 'motion.dart';
import 'team_crest.dart';

/// Season/competition card for discovery lists.
class SeasonCard extends StatelessWidget {
  const SeasonCard({super.key, required this.name, required this.competition, required this.statusLabel, required this.statusCode,
    this.format, this.location, this.teamCount, this.dates, this.logoUrl, required this.onTap});
  final String name, competition, statusLabel; final String? statusCode, format, location, dates, logoUrl; final int? teamCount; final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final cover = AppColors.coverFor(competition);
    final titleStyle = t.titleMedium?.copyWith(fontWeight: FontWeight.w800);
    final titleLines = (MediaQuery.textScalerOf(context).scale(titleStyle?.fontSize ?? 18) * (titleStyle?.height ?? 1.35) * 2).ceilToDouble();
    Widget meta(IconData i, String s, Color color) => Row(children: [Icon(i, size: 17, color: color), const SizedBox(width: 8),
      Expanded(child: Text(s, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis))]);
    return Lift(child: Card(child: Semantics(button: true, label: '$name, $competition, $statusLabel', onTap: onTap, excludeSemantics: true, child: InkWell(onTap: onTap, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Generated cover: gradient by competition + pitch lines + big faded ball (no external images).
      SizedBox(height: 118, child: DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: cover)),
        child: Stack(children: [
          const Positioned.fill(child: CustomPaint(painter: PitchLinesPainter(opacity: .16))),
          Positioned(right: -18, bottom: -26, child: Icon(Icons.sports_soccer, size: 120, color: Colors.white.withValues(alpha: .14))),
          // Status is laid out first (capped at 55% and ellipsised), the format chip takes the rest.
          Positioned(left: Space.md, top: Space.md, right: Space.md, child: LayoutBuilder(builder: (context, box) => Row(children: [
            Expanded(child: format == null ? const SizedBox.shrink() : Align(alignment: Alignment.centerLeft, child: Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .22), borderRadius: BorderRadius.circular(999)),
              child: Text(format!, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w700))))),
            const SizedBox(width: Space.sm),
            // Light badge on every cover (readable on the saturated gradient in dark mode too).
            ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .55), child: StatusBadge(statusLabel, tone: StatusBadge.toneForSeason(statusCode), brightness: Brightness.light)),
          ]))),
          Positioned(left: Space.md, bottom: Space.md, right: Space.md, child: Row(children: [
            Container(padding: const EdgeInsets.all(3), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: TeamCrest(name: competition, logoUrl: logoUrl, size: 40)),
            const SizedBox(width: Space.sm),
            Expanded(child: Text(competition, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700))),
          ])),
        ]),
      )),
      Padding(padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Always reserve two title lines and both meta rows so cards in one grid row line up.
        ConstrainedBox(constraints: BoxConstraints(minHeight: titleLines), child: Text(name, style: titleStyle, maxLines: 2, overflow: TextOverflow.ellipsis)),
        const SizedBox(height: Space.sm),
        meta(Icons.calendar_month_outlined, dates ?? 'Chưa có thời gian', AppColors.sky),
        Padding(padding: const EdgeInsets.only(top: 4), child: meta(Icons.place_outlined, location ?? 'Chưa có địa điểm', AppColors.brand)),
      ])),
      Divider(height: 1, color: c.outlineVariant),
      Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: 12), child: Row(children: [
        Icon(Icons.groups_rounded, size: 20, color: AppColors.green), const SizedBox(width: 6),
        Expanded(child: Text(teamCount == null ? 'Chưa có đội' : '$teamCount đội', style: t.labelLarge?.copyWith(color: c.onSurface), maxLines: 1, overflow: TextOverflow.ellipsis)),
        Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: c.primary.withValues(alpha: .5)))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Xem giải', style: t.labelMedium?.copyWith(color: c.primary, fontWeight: FontWeight.w700)), const SizedBox(width: 4),
            Icon(Icons.arrow_forward_rounded, size: 16, color: c.primary),
          ])),
      ])),
    ])))));
  }
}

/// Match row card: crests + names, centred score (tabular figures), status/live badge, time and pitch.
class MatchCard extends StatelessWidget {
  const MatchCard({super.key, required this.home, required this.away, this.score, required this.statusLabel, this.statusCode,
    this.label, this.when, this.pitch, this.homeWinner = false, this.awayWinner = false, this.onTap});
  final String home, away, statusLabel; final String? score, statusCode, label, when, pitch; final bool homeWinner, awayWinner; final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final live = statusCode == 'LIVE';
    // Phone: smaller names and crests, so one long word ("Manchester") is not cut in the middle.
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact; final crest = phone ? 24.0 : 28.0; final nameStyle = phone ? t.bodyMedium : t.bodyLarge;
    Widget side(String name, bool win, bool end) => Expanded(child: Row(mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start, children: [
      if (!end) ...[TeamCrest(name: name, size: crest), SizedBox(width: phone ? 6 : Space.sm)],
      Flexible(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: end ? TextAlign.right : TextAlign.left, style: nameStyle?.copyWith(fontWeight: win ? FontWeight.w700 : FontWeight.w500))),
      if (end) ...[SizedBox(width: phone ? 6 : Space.sm), TeamCrest(name: name, size: crest)],
    ]));
    final info = [?label, ?when, ?pitch].join(' · ');
    return Lift(enabled: onTap != null, child: Card(child: Semantics(button: onTap != null, label: '${live ? 'Đang trực tiếp, ' : ''}$home ${score ?? 'gặp'} $away, $statusLabel${info.isEmpty ? '' : ', $info'}', onTap: onTap, excludeSemantics: true, child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.md), child: Column(children: [
      Row(children: [
        if (info.isNotEmpty) Expanded(child: Text(info, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))) else const Spacer(),
        live ? const LiveIndicator() : StatusBadge(statusLabel, tone: StatusBadge.toneForMatch(statusCode)),
      ]),
      const SizedBox(height: Space.sm),
      Row(children: [
        side(home, homeWinner, false),
        Container(constraints: BoxConstraints(minWidth: phone ? 56 : 72), padding: EdgeInsets.symmetric(horizontal: phone ? 4 : Space.sm),
          child: Text(score ?? 'vs', textAlign: TextAlign.center, style: (score == null ? t.titleMedium?.copyWith(color: c.onSurfaceVariant) : t.titleLarge)?.copyWith(fontFeatures: const [FontFeature.tabularFigures()], color: live ? AppColors.live : null))),
        side(away, awayWinner, true),
      ]),
    ]))))));
  }
}
