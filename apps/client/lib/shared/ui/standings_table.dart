import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'team_crest.dart';

/// One result in a team's recent form: W (thắng), D (hòa), L (thua) and a tooltip line.
typedef FormResult = ({String r, String tip});

/// P21.U7: last [count] official results per team name, oldest first, from public match rows
/// (home, away, startsAt, official{regular, extra, winnerSide}). Display only; standings stay server-computed.
Map<String, List<FormResult>> recentForm(List<Map> matches, {int count = 5}) {
  final done = matches.where((m) => m['official'] != null && m['home'] != null && m['away'] != null).toList()
    ..sort((a, b) => '${a['startsAt'] ?? ''}'.compareTo('${b['startsAt'] ?? ''}'));
  final out = <String, List<FormResult>>{};
  for (final m in done) {
    final o = m['official'] as Map; final r = o['regular'] as Map; final e = (o['extra'] as Map?) ?? const {'home': 0, 'away': 0};
    final hg = (r['home'] as int) + (e['home'] as int), ag = (r['away'] as int) + (e['away'] as int);
    final w = o['winnerSide'] as String? ?? (hg > ag ? 'HOME' : hg < ag ? 'AWAY' : null);
    for (final side in const ['HOME', 'AWAY']) {
      final me = '${m[side == 'HOME' ? 'home' : 'away']}', vs = '${m[side == 'HOME' ? 'away' : 'home']}';
      final res = w == null ? 'D' : w == side ? 'W' : 'L';
      final score = side == 'HOME' ? '$hg–$ag' : '$ag–$hg';
      final word = switch (res) { 'W' => 'Thắng', 'L' => 'Thua', _ => 'Hòa' };
      (out[me] ??= []).add((r: res, tip: '$word $score trước $vs'));
    }
  }
  return out.map((k, v) => MapEntry(k, v.length > count ? v.sublist(v.length - count) : v));
}

/// Official standings table (P21.U7 refresh): medal ranks, zebra rows, coloured goal difference, points pill,
/// optional recent-form dots. Phones get a compact view (Tr · HS · Đ) with a switch to the full table.
/// Row keys used: rank, tied, team, played, won, drawn, lost, goalsFor, goalsAgainst, goalDifference, points, group.
class StandingsTable extends StatefulWidget {
  const StandingsTable({super.key, required this.rows, this.onTeam, this.form});
  final List<Map> rows;
  /// P21.U5: tap on a team row (rows carrying clubId) – e.g. open the public team page.
  final void Function(Map row)? onTeam;
  /// Recent results keyed by team name (see [recentForm]); the form column shows when given and non-empty.
  final Map<String, List<FormResult>>? form;
  @override
  State<StandingsTable> createState() => _StandingsTableState();
}

class _StandingsTableState extends State<StandingsTable> {
  bool _full = false;
  static const _all = [('Tr', 'played', 'Số trận'), ('T', 'won', 'Thắng'), ('H', 'drawn', 'Hòa'), ('B', 'lost', 'Bại'), ('BT', 'goalsFor', 'Bàn thắng'), ('BB', 'goalsAgainst', 'Bàn thua'), ('HS', 'goalDifference', 'Hiệu số'), ('Đ', 'points', 'Điểm')];
  static const _compact = [('Tr', 'played', 'Số trận'), ('HS', 'goalDifference', 'Hiệu số'), ('Đ', 'points', 'Điểm')];

  @override
  Widget build(BuildContext context) {
    final groups = <String?, List<Map>>{};
    for (final r in widget.rows) { groups.putIfAbsent(r['group'] as String?, () => []).add(r); }
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < 640;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (narrow) Align(alignment: Alignment.centerRight, child: TextButton.icon(
          onPressed: () => setState(() => _full = !_full),
          icon: Icon(_full ? Icons.unfold_less : Icons.view_column_outlined, size: 18),
          label: Text(_full ? 'Xem gọn' : 'Xem đủ cột'))),
        for (final g in groups.entries) ...[
          if (g.key != null) Padding(padding: const EdgeInsets.only(top: Space.lg, bottom: Space.sm), child: Semantics(header: true, child: Row(children: [
            Container(width: 4, height: 20, decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: Space.sm),
            Text('Bảng ${g.key}', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ]))),
          Card(clipBehavior: Clip.antiAlias, margin: EdgeInsets.zero, child: _table(context, g.value, narrow)),
          const SizedBox(height: Space.sm),
        ],
      ]);
    });
  }

  Widget _table(BuildContext context, List<Map> rows, bool narrow) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final num = t.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final cols = narrow && !_full ? _compact : _all;
    final showForm = !narrow && (widget.form?.isNotEmpty ?? false);
    final scroll = narrow && _full;
    const cw = 42.0, formW = 5 * 24.0 + 12;

    Widget cell(String s, {double w = cw, TextStyle? style}) => SizedBox(width: w, child: Text(s, textAlign: TextAlign.center, style: style ?? num));
    Widget headCell(String s, String tip, {double w = cw}) => Tooltip(message: tip, child: SizedBox(width: w, child: Text(s, textAlign: TextAlign.center, style: t.labelMedium?.copyWith(color: c.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: .4))));

    Widget value(Map r, String key) {
      final v = r[key] ?? 0;
      if (key == 'points') {
        return SizedBox(width: cw + 6, child: Center(child: Container(
          constraints: const BoxConstraints(minWidth: 36), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(color: c.primary.withValues(alpha: dark ? .22 : .1), borderRadius: BorderRadius.circular(8)),
          child: Text('$v', textAlign: TextAlign.center, style: num?.copyWith(fontWeight: FontWeight.w800, color: dark ? c.onSurface : c.primary)))));
      }
      if (key == 'goalDifference') {
        final n = v is int ? v : int.tryParse('$v') ?? 0;
        final color = n > 0 ? (dark ? const Color(0xff4ade80) : AppColors.success) : n < 0 ? (dark ? const Color(0xfff87171) : AppColors.brandDeep) : c.onSurfaceVariant;
        return cell(n > 0 ? '+$n' : '$n', style: num?.copyWith(color: color, fontWeight: FontWeight.w600));
      }
      if (key == 'won' || key == 'drawn' || key == 'lost' || key == 'goalsFor' || key == 'goalsAgainst') return cell('$v', style: num?.copyWith(color: c.onSurfaceVariant));
      return cell('$v');
    }

    Widget teamCell(Map r) => Row(children: [
      TeamCrest(name: '${r['team']}', size: 28), const SizedBox(width: Space.sm),
      Flexible(child: Text('${r['team']}', maxLines: narrow ? 2 : 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
      // Phones: no arrow and two lines, so "Manchester City" and "Manchester United" stay readable.
      if (!narrow && widget.onTeam != null && r['clubId'] != null) ...[const SizedBox(width: 4), Icon(Icons.chevron_right, size: 16, color: c.onSurfaceVariant.withValues(alpha: .6))],
    ]);

    Widget teamSlot(Widget child) => scroll ? SizedBox(width: 170, child: child) : Expanded(child: child);

    Widget header() => Container(
      color: c.surfaceContainerHighest.withValues(alpha: dark ? .5 : .6),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: Space.sm),
      child: Row(children: [
        const SizedBox(width: 4), headCell('#', 'Hạng', w: 40),
        teamSlot(Padding(padding: const EdgeInsets.only(left: 4), child: Text('Đội', style: t.labelMedium?.copyWith(color: c.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: .4)))),
        for (final col in cols) headCell(col.$1, col.$3, w: col.$2 == 'points' ? cw + 6 : cw),
        if (showForm) SizedBox(width: formW, child: Tooltip(message: '5 trận gần nhất, mới nhất bên phải', child: Text('Phong độ', textAlign: TextAlign.center, style: t.labelMedium?.copyWith(color: c.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: .4)))),
      ]),
    );

    Widget row(Map r, int i) {
      final rank = r['rank'] is int ? r['rank'] as int : int.tryParse('${r['rank']}') ?? 0;
      final medal = _medal(rank);
      final tap = widget.onTeam != null && r['clubId'] != null ? () => widget.onTeam!(r) : null;
      final bg = rank == 1 ? AppColors.trophy.withValues(alpha: dark ? .10 : .07) : i.isOdd ? c.surfaceContainerHighest.withValues(alpha: dark ? .18 : .28) : null;
      final content = Container(
        decoration: BoxDecoration(border: Border(left: BorderSide(color: medal ?? Colors.transparent, width: 4))),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: Space.sm),
        child: Row(children: [
          SizedBox(width: 40, child: Center(child: _RankBadge(rank: rank, color: medal, text: '${r['rank']}${r['tied'] == true ? '*' : ''}'))),
          teamSlot(Padding(padding: const EdgeInsets.only(left: 4), child: teamCell(r))),
          for (final col in cols) value(r, col.$2),
          if (showForm) SizedBox(width: formW, child: _FormDots(results: widget.form!['${r['team']}'] ?? const [])),
        ]),
      );
      return Semantics(
        label: 'Hạng ${r['rank']}, ${r['team']}, ${r['points']} điểm, ${r['played']} trận', button: tap != null, onTap: tap, excludeSemantics: true,
        child: Material(color: bg ?? Colors.transparent, child: InkWell(onTap: tap, child: tap == null ? content : Tooltip(message: 'Xem trang đội ${r['team']}', waitDuration: const Duration(milliseconds: 600), child: content))),
      );
    }

    final table = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      header(),
      for (var i = 0; i < rows.length; i++) ...[Divider(height: 1, color: c.outlineVariant.withValues(alpha: .4)), row(rows[i], i)],
    ]);
    if (!scroll) return table;
    final width = 4 + 40 + 170 + 4 + _all.length * cw + 6 + Space.sm * 2;
    return Scrollbar(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: width, child: table)));
  }

  static Color? _medal(int rank) => switch (rank) { 1 => AppColors.trophy, 2 => const Color(0xff8a94a6), 3 => const Color(0xffb45309), _ => null };
}

/// Rank marker: medals (gold, silver, bronze) get a filled disc; the rest stay plain numbers.
class _RankBadge extends StatelessWidget {
  const _RankBadge({required this.rank, required this.text, this.color});
  final int rank; final String text; final Color? color;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (color == null) return Text(text, style: t.titleSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600));
    return Container(constraints: const BoxConstraints(minWidth: 28), height: 28, padding: const EdgeInsets.symmetric(horizontal: 4), alignment: Alignment.center,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(999), boxShadow: [BoxShadow(color: color!.withValues(alpha: .35), blurRadius: 8, offset: const Offset(0, 3))]),
      child: Text(text, style: t.labelLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)));
  }
}

/// Recent form: up to five dots (T/H/B), newest on the right; empty slots stay as faint rings.
class _FormDots extends StatelessWidget {
  const _FormDots({required this.results});
  final List<FormResult> results;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final pad = 5 - results.length;
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      for (var i = 0; i < pad; i++) Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: Container(width: 20, height: 20, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: c.outlineVariant)))),
      for (final f in results) Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: Tooltip(message: f.tip, child: Container(
        width: 20, height: 20, alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: switch (f.r) { 'W' => AppColors.success, 'L' => AppColors.brand, _ => const Color(0xff8a94a6) }),
        child: Text(switch (f.r) { 'W' => 'T', 'L' => 'B', _ => 'H' }, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800))))),
    ]);
  }
}
