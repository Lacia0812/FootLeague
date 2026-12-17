import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../shared/ui/ui.dart';
import 'fixtures_tab.dart' show FixtureRound, fixtureRounds, officialGoals;

const _silver = Color(0xff8b96a8), _bronze = Color(0xffb0693a);
const suspensionReasons = {'YELLOW_ACCUMULATION': 'Đủ số thẻ vàng', 'SECOND_YELLOW': 'Hai thẻ vàng trong một trận', 'RED_CARD': 'Thẻ đỏ trực tiếp'};

/// Season statistics from confirmed matches: totals, result split, scorer/assist podiums, cards and suspensions.
class StatsTab extends StatelessWidget {
  const StatsTab({super.key, required this.stats, required this.matches, required this.onPlayer, this.onMatch});
  final Map stats; final List<Map> matches; final void Function(Map player) onPlayer; final void Function(Map match)? onMatch;

  List<Map> _list(String key) => ((stats[key] as List?) ?? const []).cast<Map>();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final played = matches.where((m) => m['official'] != null).toList();
    if (played.isEmpty) return const EmptyState(keeper: true, icon: Icons.query_stats, message: 'Chưa có trận nào được duyệt nên chưa có thống kê.');
    final goals = played.fold<int>(0, (n, m) => n + officialGoals(m, 'home')! + officialGoals(m, 'away')!);
    final players = _list('players'); int sum(String k) => players.fold(0, (n, p) => n + ((p[k] as int?) ?? 0));
    int wins(String side) => played.where((m) => m['official']['winnerSide'] == side).length;
    return PageBody(maxWidth: 1100, children: [
      LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth >= 860 ? 4 : 2; final w = (box.maxWidth - Space.md * (cols - 1)) / cols;
        return Wrap(spacing: Space.md, runSpacing: Space.md, children: [
          for (final (icon, color, value, label) in [
            (Icons.sports, AppColors.skyDeep, '${played.length}/${matches.length}', 'Trận đã đá'),
            (Icons.sports_soccer, AppColors.green, '$goals', 'Bàn thắng'),
            (Icons.speed, AppColors.orangeDeep, (goals / played.length).toStringAsFixed(2).replaceAll('.', ','), 'Bàn mỗi trận'),
            (Icons.style, AppColors.trophy, '${sum('yellowCards')} / ${sum('redCards')}', 'Thẻ vàng / đỏ'),
          ]) SizedBox(width: w, child: _Figure(icon: icon, color: color, value: value, label: label)),
        ]);
      }),
      const SizedBox(height: Space.md),
      LayoutBuilder(builder: (context, box) {
        // Teams share the same pitches, so "home" and "away" mean nothing here: results are only won or drawn.
        final won = wins('HOME') + wins('AWAY'); final split = _ResultSplit(won: won, draw: played.length - won); final best = memorableMatches(played);
        final cards = [for (final (title, icon, m) in best) _MatchFact(title: title, icon: icon, m: m, onTap: onMatch == null ? null : () => onMatch!(m))];
        if (box.maxWidth < 860) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [split, for (final w in cards) ...[const SizedBox(height: Space.md), w]]);
        return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: split), for (final w in cards) ...[const SizedBox(width: Space.md), Expanded(child: w)]]));
      }),
      if (fixtureRounds(matches).where((r) => r.played > 0).length > 1) ...[const SizedBox(height: Space.md), _GoalsByRound(rounds: [for (final r in fixtureRounds(matches)) if (r.played > 0) r])],
      const SizedBox(height: Space.md),
      CardGrid(minTileWidth: 440, children: [
        _Leaderboard(title: 'Vua phá lưới', icon: Icons.sports_soccer, players: _list('topScorers'), field: 'goals', unit: 'bàn', onPlayer: onPlayer),
        _Leaderboard(title: 'Vua kiến tạo', icon: Icons.assistant_outlined, players: _list('topAssists'), field: 'assists', unit: 'kiến tạo', onPlayer: onPlayer),
        _Panel(title: 'Thẻ phạt', icon: Icons.style_outlined, empty: 'Chưa có thẻ phạt nào.', rows: [
          for (final p in _list('cards').take(10)) _PlayerRow(p: p, onTap: () => onPlayer(p), trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final (key, color, label) in const [('yellowCards', AppColors.amber, 'thẻ vàng'), ('redCards', AppColors.live, 'thẻ đỏ')])
              if ((p[key] as int) > 0) Padding(padding: const EdgeInsets.only(left: 12), child: Semantics(label: '${p[key]} $label', excludeSemantics: true, child: Row(mainAxisSize: MainAxisSize.min, children: [
                Transform.rotate(angle: .12, child: Container(width: 13, height: 18, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)))), const SizedBox(width: 6),
                Text('${p[key]}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800))]))),
          ])),
        ]),
        _Panel(title: 'Đang bị treo giò', icon: Icons.block_outlined, empty: 'Không có cầu thủ nào đang bị treo giò.', rows: [
          for (final p in _list('suspended')) _PlayerRow(p: p, subtitle: suspensionReasons[p['reason']] ?? '${p['reason']}',
            badge: StatusBadge(p['remaining'] != null ? 'Nghỉ ${p['remaining']} trận' : 'Đến ${p['until'] == null ? '?' : shortDate(p['until'] as String)}', tone: BadgeTone.danger)),
        ]),
      ]),
      Padding(padding: const EdgeInsets.only(top: Space.md), child: Text('Chỉ tính trận đã được BTC xác nhận; không tính lượt sút luân lưu và tỷ số xử theo quyết định hành chính.', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
    ]);
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.icon, required this.color, required this.value, required this.label});
  final IconData icon; final Color color; final String value, label;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: LayoutBuilder(builder: (context, box) {
      final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        FittedBox(fit: BoxFit.scaleDown, child: CountUp(value, style: t.headlineSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
        Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
      ]);
      return box.maxWidth < 170 ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [IconTile(icon: icon, color: color, size: 40), const SizedBox(height: Space.sm), text])
        : Row(children: [IconTile(icon: icon, color: color, size: 46), const SizedBox(width: Space.md), Expanded(child: text)]);
    })));
  }
}

/// The highest-scoring match and the widest win; the same match is never shown twice.
List<(String, IconData, Map)> memorableMatches(List<Map> played) {
  int total(Map m) => officialGoals(m, 'home')! + officialGoals(m, 'away')!;
  int margin(Map m) => (officialGoals(m, 'home')! - officialGoals(m, 'away')!).abs();
  Map? best(Iterable<Map> from, int Function(Map) a, int Function(Map) b) => from.fold<Map?>(null, (x, m) => x == null || a(m) > a(x) || (a(m) == a(x) && b(m) > b(x)) ? m : x);
  final open = best(played, total, margin); if (open == null || total(open) == 0) return const [];
  final wide = best(played.where((m) => !identical(m, open)), margin, total);
  return [('Nhiều bàn nhất', Icons.local_fire_department_outlined, open), if (wide != null && margin(wide) > 1) ('Thắng đậm', Icons.bolt_outlined, wide)];
}

class _MatchFact extends StatelessWidget {
  const _MatchFact({required this.title, required this.icon, required this.m, this.onTap});
  final String title; final IconData icon; final Map m; final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    Widget line(String name, int goals, bool won) => Padding(padding: const EdgeInsets.only(top: Space.sm), child: Row(children: [
      TeamCrest(name: name, size: 26), const SizedBox(width: Space.sm),
      Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: won ? FontWeight.w800 : FontWeight.w500))),
      CountUp('$goals', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: won ? c.onSurface : c.onSurfaceVariant)),
    ]));
    final h = officialGoals(m, 'home')!, a = officialGoals(m, 'away')!; final home = '${m['home']}', away = '${m['away']}';
    return Semantics(button: onTap != null, label: '$title: $home $h–$a $away', onTap: onTap, excludeSemantics: true, child: Card(child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [Icon(icon, size: 20, color: AppColors.orange), const SizedBox(width: 6), Expanded(child: Text(title, style: t.titleMedium)), if (onTap != null) Icon(Icons.chevron_right, size: 20, color: c.onSurfaceVariant)]),
      line(home, h, h > a), line(away, a, a > h),
    ])))));
  }
}

/// One bar: matches with a winner and drawn matches.
class _ResultSplit extends StatelessWidget {
  const _ResultSplit({required this.won, required this.draw});
  final int won, draw;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final total = won + draw;
    final parts = [('Có đội thắng', won, AppColors.brand), ('Hòa', draw, _silver)];
    return Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Kết quả các trận', style: t.titleMedium), const SizedBox(height: Space.md),
      ExcludeSemantics(child: Reveal(builder: (_, v) => Align(alignment: Alignment.centerLeft, child: FractionallySizedBox(widthFactor: math.max(.02, v), child: SizedBox(height: 12, child: Row(children: [
        for (final (i, (_, n, color)) in parts.where((p) => p.$2 > 0).indexed) Expanded(flex: n, child: Container(margin: EdgeInsets.only(left: i == 0 ? 0 : 3), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)))),
      ])))))),
      const SizedBox(height: Space.md),
      Wrap(spacing: Space.lg, runSpacing: Space.sm, children: [for (final (label, n, color) in parts) Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)), const SizedBox(width: 8),
        Flexible(child: Text.rich(TextSpan(children: [TextSpan(text: '$label  ', style: TextStyle(color: c.onSurfaceVariant)), TextSpan(text: '$n', style: const TextStyle(fontWeight: FontWeight.w800)),
          TextSpan(text: ' (${(n * 100 / total).round()}%)', style: TextStyle(color: c.onSurfaceVariant))]), style: t.bodyMedium)),
      ])]),
    ])));
  }
}

/// Goals in each played round. One measure, one colour; only the best round carries its number, the others show it on hover or press.
class _GoalsByRound extends StatelessWidget {
  const _GoalsByRound({required this.rounds});
  final List<FixtureRound> rounds;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final top = rounds.fold(0, (n, r) => math.max(n, r.goals)); if (top == 0) return const SizedBox.shrink();
    final best = rounds.indexWhere((r) => r.goals == top); const height = 128.0;
    return Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Bàn thắng theo vòng', style: t.titleMedium),
      Text('Nhiều nhất: ${rounds[best].title} với $top bàn', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)), const SizedBox(height: Space.md),
      Semantics(label: [for (final r in rounds) '${r.title}: ${r.goals} bàn'].join(', '), excludeSemantics: true, child: LayoutBuilder(builder: (context, box) {
        final slot = box.maxWidth / rounds.length; final bar = (slot * .62).clamp(4.0, 34.0); final long = rounds.any((r) => r.short.length > 2);
        final every = long ? 1 : (24 / slot).ceil().clamp(1, 10);
        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [for (final (i, r) in rounds.indexed) SizedBox(width: slot, child: Tooltip(
          message: '${r.title}: ${r.goals} bàn trong ${r.played} trận', triggerMode: TooltipTriggerMode.tap, child: Column(children: [
            SizedBox(height: height + 24, child: Reveal(duration: const Duration(milliseconds: 1100), delay: math.min(.5, i * .05), builder: (_, v) => Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (i == best) Opacity(opacity: v.clamp(0, 1), child: Text('$top', textScaler: TextScaler.noScaling, style: t.labelLarge?.copyWith(fontWeight: FontWeight.w800))),
              Container(width: bar, height: math.max(2, height * r.goals / top * v), decoration: const BoxDecoration(color: AppColors.brand, borderRadius: BorderRadius.vertical(top: Radius.circular(4)))),
            ]))),
            Container(height: 1, color: c.outlineVariant), const SizedBox(height: 6),
            SizedBox(height: long ? 32 : 18, child: i % every == 0 ? Text(r.short, textAlign: TextAlign.center, maxLines: long ? 2 : 1, overflow: TextOverflow.ellipsis, textScaler: TextScaler.noScaling, style: t.labelSmall?.copyWith(color: c.onSurfaceVariant)) : null),
          ])))]);
      })),
    ])));
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.icon, required this.empty, required this.rows});
  final String title, empty; final IconData icon; final List<Widget> rows;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(Space.lg, 4, Space.lg, Space.sm), child: Row(children: [Icon(icon, color: c.primary), const SizedBox(width: Space.sm), Expanded(child: Semantics(header: true, child: Text(title, style: t.titleMedium)))])),
      if (rows.isEmpty) Padding(padding: const EdgeInsets.all(Space.lg), child: Text(empty, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))) else ...rows,
    ])));
  }
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({required this.p, this.trailing, this.rank, this.subtitle, this.badge, this.onTap, this.share});
  final Map p; final Widget? trailing, badge; final int? rank; final String? subtitle; final VoidCallback? onTap;
  /// Bar under the name, relative to the leader (0–1).
  final double? share;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: 9), child: Row(children: [
      if (rank != null) SizedBox(width: 30, child: Text('$rank', style: t.titleSmall?.copyWith(color: c.onSurfaceVariant))),
      TeamCrest(name: '${p['team']}', size: 32), const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${p['player']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        Text(subtitle == null ? '${p['team']}' : '${p['team']} · $subtitle', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
        if (badge != null) Padding(padding: const EdgeInsets.only(top: 6), child: badge),
        if (share != null) Padding(padding: const EdgeInsets.only(top: 5), child: ExcludeSemantics(child: Reveal(builder: (_, v) => LinearProgressIndicator(value: share! * v, minHeight: 4, borderRadius: BorderRadius.circular(2), color: AppColors.brand, backgroundColor: c.surfaceContainerHighest)))),
      ])),
      if (trailing != null) ...[const SizedBox(width: Space.md), trailing!],
    ])));
  }
}

/// Top three on a podium, the next seven as rows with a bar relative to the leader.
class _Leaderboard extends StatelessWidget {
  const _Leaderboard({required this.title, required this.icon, required this.players, required this.field, required this.unit, required this.onPlayer});
  final String title, field, unit; final IconData icon; final List<Map> players; final void Function(Map) onPlayer;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (players.length < 3) {
      return _Panel(title: title, icon: icon, empty: 'Chưa có dữ liệu.', rows: [for (final (i, p) in players.indexed) _PlayerRow(p: p, rank: i + 1, onTap: () => onPlayer(p), trailing: Text('${p[field]} $unit', style: t.titleSmall))]);
    }
    final max = players.first[field] as int;
    Widget step(int i) {
      final p = players[i]; final (color, size, height, delay) = [(AppColors.trophy, 64.0, 74.0, .45), (_silver, 50.0, 50.0, .22), (_bronze, 50.0, 34.0, 0.0)][i];
      return Expanded(child: Semantics(button: true, label: 'Hạng ${i + 1}: ${p['player']}, ${p['team']}, ${p[field]} $unit', onTap: () => onPlayer(p), excludeSemantics: true, child: InkWell(onTap: () => onPlayer(p), borderRadius: BorderRadius.circular(16), child: Reveal(
        // Third place rises first, the winner last.
        duration: const Duration(milliseconds: 1700), delay: delay, curve: Curves.easeOutBack, builder: (context, v) => Column(mainAxisSize: MainAxisSize.min, children: [
          Transform.translate(offset: Offset(0, height * (1 - v)), child: Opacity(opacity: (v * 2).clamp(0, 1), child: Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 8), child: Column(children: [
            if (i == 0) const Icon(Icons.workspace_premium, color: Color(0xffffd45e), size: 26),
            Container(padding: const EdgeInsets.all(3), decoration: BoxDecoration(shape: BoxShape.circle, color: color, boxShadow: [if (i == 0) BoxShadow(color: color.withValues(alpha: .55), blurRadius: 22)]), child: TeamCrest(name: '${p['team']}', size: size)),
            const SizedBox(height: 8),
            Text('${p['player']}', textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700, height: 1.25)),
            Text('${p['team']}', textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: Colors.white70)),
            const SizedBox(height: 2),
            Text.rich(TextSpan(children: [TextSpan(text: CountUp.at('${p[field]}', v.clamp(0, 1)), style: t.headlineSmall?.copyWith(color: i == 0 ? const Color(0xffffd45e) : Colors.white)), TextSpan(text: ' $unit', style: t.bodySmall?.copyWith(color: Colors.white70))]), textAlign: TextAlign.center),
          ])))),
          SizedBox(height: height, child: Align(alignment: Alignment.bottomCenter, child: Container(height: (height * v).clamp(0, height), alignment: Alignment.center, clipBehavior: Clip.hardEdge,
            decoration: BoxDecoration(borderRadius: const BorderRadius.vertical(top: Radius.circular(10)), gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color, Color.lerp(color, AppColors.navyDeep, .55)!])),
            child: Text('${i + 1}', textScaler: TextScaler.noScaling, style: t.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w900))))),
        ])))));
    }
    return Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DecoratedBox(decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.navyDeep, AppColors.navy, Color(0xff3a1622)])), child: Stack(children: [
        const Positioned.fill(child: StadiumLights()),
        Padding(padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, 0), child: Column(children: [
          Row(children: [Icon(icon, color: const Color(0xffffb27a)), const SizedBox(width: Space.sm), Expanded(child: Semantics(header: true, child: Text(title, style: t.titleMedium?.copyWith(color: Colors.white))))]),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [step(1), const SizedBox(width: 6), step(0), const SizedBox(width: 6), step(2)]),
        ])),
      ])),
      const SizedBox(height: Space.sm),
      for (final (i, p) in players.take(10).indexed.skip(3)) _PlayerRow(p: p, rank: i + 1, share: max == 0 ? 0 : (p[field] as int) / max, onTap: () => onPlayer(p),
        trailing: Text('${p[field]}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()]))),
      const SizedBox(height: Space.sm),
    ]));
  }
}
