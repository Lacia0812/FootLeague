import 'package:flutter/material.dart';
import '../../shared/ui/ui.dart';
import 'standings_page.dart' show bracketRoundName, matchStatusLabel;

/// Goals of one side in an official result (regular + extra time), null before the result is official.
int? officialGoals(Map m, String side) {
  final o = m['official'] as Map?;
  return o == null ? null : (o['regular'][side] as int) + ((o['extra']?[side] as int?) ?? 0);
}

/// "Luân lưu 5–4" / "Sau hiệp phụ", null for a normal result.
String? officialNote(Map m) {
  final o = m['official'] as Map?; final s = o?['shootout'] as Map?; final e = o?['extra'] as Map?;
  if (s != null) return 'Luân lưu ${s['home']}–${s['away']}';
  return e != null && (e['home'] as int) + (e['away'] as int) > 0 ? 'Sau hiệp phụ' : null;
}

bool _settled(Map m) => m['official'] != null || const {'CANCELLED', 'ABANDONED'}.contains(m['status']);

/// One selectable round: league round, group-stage matchday or knockout round.
class FixtureRound {
  const FixtureRound(this.title, this.short, this.matches);
  final String title, short; final List<Map> matches;
  int get played => matches.where((m) => m['official'] != null).length;
  bool get done => matches.every(_settled);
  int get goals => matches.fold(0, (n, m) => n + (officialGoals(m, 'home') ?? 0) + (officialGoals(m, 'away') ?? 0));
}

List<FixtureRound> fixtureRounds(List<Map> matches) {
  final by = <int, List<Map>>{};
  for (final m in matches) { by.putIfAbsent(m['round'] as int, () => []).add(m); }
  final keys = by.keys.toList()..sort();
  final knockout = [for (final k in keys) if (by[k]!.first['kind'] == 'KNOCKOUT') k];
  return [for (final k in keys) () {
    final list = by[k]!..sort((a, b) => '${a['startsAt'] ?? '9'}'.compareTo('${b['startsAt'] ?? '9'}'));
    final i = knockout.indexOf(k);
    if (i >= 0) { final name = bracketRoundName(knockout.length - 1 - i, k); return FixtureRound(name, name, list); }
    return list.first['kind'] == 'GROUP' ? FixtureRound('Vòng bảng · Lượt $k', 'Lượt $k', list) : FixtureRound('Vòng $k', '$k', list);
  }()];
}

/// The round to open first: the earliest one still being played, otherwise the last.
int currentRound(List<FixtureRound> rounds) { final i = rounds.indexWhere((r) => !r.done); return i < 0 ? rounds.length - 1 : i; }

const _weekdays = ['Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm', 'Thứ Sáu', 'Thứ Bảy', 'Chủ nhật'];
DateTime? _start(Map m) => m['startsAt'] == null ? null : DateTime.tryParse('${m['startsAt']}')?.toLocal();
/// "Thứ Bảy, 12/12/2026", or "Chưa xếp ngày" when the match has no time yet.
String dayTitle(Map m) { final d = _start(m); return d == null ? 'Chưa xếp ngày' : '${_weekdays[d.weekday - 1]}, ${_two(d.day)}/${_two(d.month)}/${d.year}'; }
/// "15:00" or "--:--".
String kickOff(Map m) { final d = _start(m); return d == null ? '--:--' : '${_two(d.hour)}:${_two(d.minute)}'; }
String _two(int v) => v.toString().padLeft(2, '0');

/// Schedule and results, one round at a time (or every match of one team), grouped by day.
class FixturesTab extends StatefulWidget {
  const FixturesTab({super.key, required this.matches, required this.onMatch});
  final List<Map> matches; final void Function(Map match) onMatch;
  @override
  State<FixturesTab> createState() => _FixturesTabState();
}

class _FixturesTabState extends State<FixturesTab> with AutomaticKeepAliveClientMixin {
  late final List<FixtureRound> _rounds = fixtureRounds(widget.matches);
  late int _round = _rounds.isEmpty ? 0 : currentRound(_rounds);
  late final List<String> _teams = {for (final m in widget.matches) for (final s in const ['home', 'away']) if (m[s] != null) m[s] as String}.toList()..sort();
  late final ScrollController _strip = ScrollController();
  String? _team;
  @override
  bool get wantKeepAlive => true;
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) => _centre(jump: true)); }
  @override
  void dispose() { _strip.dispose(); super.dispose(); }

  static const _gap = 8.0;
  double get _pill => _rounds.any((r) => r.short.length > 2) ? 104 : 48;
  /// Scrolls only the strip itself (Scrollable.ensureVisible would also move the page and the tab view).
  void _centre({bool jump = false}) {
    if (!mounted || !_strip.hasClients) return;
    final p = _strip.position; final to = (_round * (_pill + _gap) - (p.viewportDimension - _pill) / 2).clamp(0.0, p.maxScrollExtent);
    jump ? _strip.jumpTo(to) : _strip.animateTo(to, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
  }
  void _pick(int i) { setState(() => _round = i); WidgetsBinding.instance.addPostFrameCallback((_) => _centre()); }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_rounds.isEmpty) return const EmptyState(keeper: true, icon: Icons.event_busy_outlined, message: 'Chưa có lịch thi đấu được công bố.');
    final team = _team;
    final shown = team == null ? _rounds[_round].matches
        : ([for (final m in widget.matches) if (m['home'] == team || m['away'] == team) m]..sort((a, b) => '${a['startsAt'] ?? '9'}'.compareTo('${b['startsAt'] ?? '9'}')));
    final days = <String, List<Map>>{};
    for (final m in shown) { days.putIfAbsent(dayTitle(m), () => []).add(m); }
    final roundOf = {for (final r in _rounds) for (final m in r.matches) m['id']: r};
    return PageBody(maxWidth: 1100, children: [
      _header(context),
      if (shown.isEmpty) const EmptyState(icon: Icons.event_busy_outlined, message: 'Đội này chưa có trận nào.'),
      for (final e in days.entries) DayCard(title: e.key, count: e.value.length, children: [
        for (final m in e.value) FixtureRow(m: m, team: team, tag: team != null ? roundOf[m['id']]!.title : m['group'] != null ? 'Bảng ${m['group']}' : null, onTap: () => widget.onMatch(m)),
      ]),
    ]);
  }

  Widget _header(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final r = _rounds[_round]; final team = _team;
    final filter = DropdownButtonFormField<String?>(
      initialValue: _team, isExpanded: true, menuMaxHeight: 420,
      decoration: const InputDecoration(labelText: 'Đội', prefixIcon: Icon(Icons.shield_outlined), contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
      items: [const DropdownMenuItem(value: null, child: Text('Tất cả đội')), for (final x in _teams) DropdownMenuItem(value: x, child: Text(x, overflow: TextOverflow.ellipsis))],
      onChanged: (v) => setState(() => _team = v));
    final title = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text(team ?? r.title, style: t.headlineSmall, maxLines: 2, overflow: TextOverflow.ellipsis)),
      Text(team != null ? 'Toàn bộ lịch và kết quả của đội' : r.played == 0 ? '${r.matches.length} trận · chưa thi đấu' : 'Đã đá ${r.played}/${r.matches.length} trận · ${r.goals} bàn thắng',
        style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
    ]);
    Widget step(IconData icon, String tip, int to) => IconButton.outlined(tooltip: tip, onPressed: to < 0 || to >= _rounds.length ? null : () => _pick(to), icon: Icon(icon));
    return LayoutBuilder(builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (box.maxWidth >= 620) Row(children: [Expanded(child: title), const SizedBox(width: Space.md), SizedBox(width: 260, child: filter)])
      else ...[title, const SizedBox(height: Space.md), filter],
      if (team == null && _rounds.length > 1) Padding(padding: const EdgeInsets.only(top: Space.md), child: Row(children: [
        step(Icons.chevron_left, 'Vòng trước', _round - 1), const SizedBox(width: Space.sm),
        Expanded(child: SizedBox(height: 46, child: ListView.separated(controller: _strip, scrollDirection: Axis.horizontal, itemCount: _rounds.length,
          separatorBuilder: (_, _) => const SizedBox(width: _gap),
          itemBuilder: (context, i) => _RoundPill(round: _rounds[i], width: _pill, selected: i == _round, onTap: () => _pick(i))))),
        const SizedBox(width: Space.sm), step(Icons.chevron_right, 'Vòng sau', _round + 1),
      ])),
    ]));
  }
}

class _RoundPill extends StatelessWidget {
  const _RoundPill({required this.round, required this.width, required this.selected, required this.onTap});
  final FixtureRound round; final double width; final bool selected; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme; final t = Theme.of(context).textTheme;
    return Semantics(button: true, selected: selected, label: '${round.title}${round.done ? ', đã xong' : ''}', onTap: onTap, excludeSemantics: true, child: Material(
      color: selected ? AppColors.brand : c.surfaceContainerLow, shape: StadiumBorder(side: BorderSide(color: selected ? AppColors.brand : c.outlineVariant)), clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: SizedBox(width: width, child: Center(child: Text(round.short, maxLines: 1, overflow: TextOverflow.ellipsis, textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
        style: t.labelLarge?.copyWith(color: selected ? Colors.white : round.played > 0 ? c.onSurface : c.onSurfaceVariant, fontWeight: selected ? FontWeight.w800 : FontWeight.w600))))),
    ));
  }
}

/// Card for one day: date heading, number of matches and the rows.
class DayCard extends StatelessWidget {
  const DayCard({super.key, required this.title, required this.count, required this.children, this.unit = 'trận'});
  final String title, unit; final int count; final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme; final t = Theme.of(context).textTheme;
    return Padding(padding: const EdgeInsets.only(top: Space.lg), child: Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(color: c.surfaceContainer, padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 10), child: Row(children: [
        Icon(Icons.calendar_today_outlined, size: 16, color: c.primary), const SizedBox(width: Space.sm),
        Expanded(child: Semantics(header: true, child: Text(title, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)))),
        Text('$count $unit', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
      ])),
      for (final (i, w) in children.indexed) ...[if (i > 0) Divider(height: 1, indent: Space.md, endIndent: Space.md, color: c.outlineVariant), w],
    ])));
  }
}

/// One match row: one line on wide cards, stacked teams on phones. [showDate] adds the day for lists that are not grouped by day.
class FixtureRow extends StatelessWidget {
  const FixtureRow({super.key, required this.m, required this.onTap, this.tag, this.team, this.showDate = false});
  final Map m; final String? tag, team; final VoidCallback onTap; final bool showDate;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme; final t = Theme.of(context).textTheme;
    final home = '${m['home'] ?? 'Chờ xác định'}', away = '${m['away'] ?? 'Chờ xác định'}';
    final hg = officialGoals(m, 'home'), ag = officialGoals(m, 'away'); final win = m['official']?['winnerSide'] as String?;
    final status = '${m['status']}'; final live = status == 'LIVE'; final played = hg != null; final d = _start(m);
    final time = kickOff(m);
    final note = [?tag, ?officialNote(m), if (m['singleApprover'] == true) singleApproverLabel].join(' · ');
    const figures = [FontFeature.tabularFigures()];
    TextStyle? name(String side) => t.titleSmall?.copyWith(fontWeight: win == side ? FontWeight.w800 : FontWeight.w600, color: win != null && win != side ? c.onSurfaceVariant : null);
    Widget crest(String side, String label, double size) => m[side] == null ? Icon(Icons.help_outline, size: size, color: c.onSurfaceVariant) : TeamCrest(name: label, size: size);
    final when = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (showDate && d != null) Text('${_two(d.day)}/${_two(d.month)}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
      Text(time, style: t.labelLarge?.copyWith(fontWeight: FontWeight.w700, fontFeatures: figures)),
      if (m['pitch'] != null) Text('${m['pitch']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
    ]);
    // A confirmed result needs no badge (the score says it); anything unusual keeps one.
    final badge = live ? const LiveIndicator() : played || status == 'SCHEDULED' ? null : StatusBadge(matchStatusLabel(status), tone: StatusBadge.toneForMatch(status));
    final mine = team == null || !played ? null : win == null ? ('H', AppColors.muted) : (win == 'HOME' ? home : away) == team ? ('T', AppColors.success) : ('B', AppColors.live);
    final outcome = mine == null ? null : Container(width: 26, height: 26, alignment: Alignment.center, decoration: BoxDecoration(color: mine.$2, borderRadius: BorderRadius.circular(8)),
      child: Text(mine.$1, textScaler: TextScaler.noScaling, style: t.labelMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)));
    final label = '$home ${played ? '$hg – $ag' : 'gặp'} $away, ${d == null ? 'chưa xếp lịch' : shortDate('${m['startsAt']}', time: true)}${m['pitch'] == null ? '' : ', ${m['pitch']}'}, ${matchStatusLabel(status)}${note.isEmpty ? '' : ', $note'}';

    return Semantics(button: true, label: label, onTap: onTap, excludeSemantics: true, child: InkWell(onTap: onTap, child: LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= 600) {
        return Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 12), child: Row(children: [
          SizedBox(width: 92, child: when),
          Expanded(child: Text(home, textAlign: TextAlign.right, maxLines: 2, overflow: TextOverflow.ellipsis, style: name('HOME'))), const SizedBox(width: 12), crest('home', home, 32),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Container(width: 84, padding: const EdgeInsets.symmetric(vertical: 7), alignment: Alignment.center,
            decoration: BoxDecoration(color: live ? AppColors.live : played ? c.surfaceContainerHighest : null, borderRadius: BorderRadius.circular(10), border: played || live ? null : Border.all(color: c.outlineVariant)),
            child: Text(played ? '$hg – $ag' : 'vs', style: (played ? t.titleMedium : t.labelLarge)?.copyWith(fontWeight: FontWeight.w800, fontFeatures: figures, color: live ? Colors.white : played ? null : c.onSurfaceVariant)))),
          crest('away', away, 32), const SizedBox(width: 12), Expanded(child: Text(away, maxLines: 2, overflow: TextOverflow.ellipsis, style: name('AWAY'))),
          SizedBox(width: 128, child: Align(alignment: Alignment.centerRight, child: Wrap(spacing: 6, runSpacing: 4, alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (note.isNotEmpty) Text(note, textAlign: TextAlign.right, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)), ?badge, ?outcome,
            if (badge == null && outcome == null && note.isEmpty) Icon(Icons.chevron_right, size: 20, color: c.onSurfaceVariant),
          ]))),
        ]));
      }
      // Phone: teams stacked so long club names stay readable, scores aligned in one column.
      Widget line(String side, String label, int? g) => Row(children: [crest(side, label, 24), const SizedBox(width: 10),
        Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: name(side.toUpperCase()))), const SizedBox(width: Space.sm),
        Text(g == null ? '–' : '$g', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: figures, color: live ? AppColors.live : win != null && win != side.toUpperCase() || g == null ? c.onSurfaceVariant : null))]);
      return Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 12), child: Row(children: [
        SizedBox(width: 62, child: when),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          line('home', home, hg), const SizedBox(height: 6), line('away', away, ag),
          if (note.isNotEmpty || badge != null) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [?badge, if (note.isNotEmpty) Text(note, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))])),
        ])),
        if (outcome != null) ...[const SizedBox(width: Space.sm), outcome],
      ]));
    })));
  }
}
