import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../auth/auth_repository.dart';
import '../exports/export_actions.dart';
import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import 'bracket_view.dart';
import 'fixtures_tab.dart';
import 'stats_tab.dart';

String matchStatusLabel(String s) => matchStatusLabels[s] ?? 'Chưa rõ trạng thái';

/// Text for an official score: regular time, then extra time and shootout when they exist.
String officialScore(Map? o) {
  if (o == null) return '–';
  final r = o['regular'] as Map; final e = o['extra'] as Map; final s = o['shootout'] as Map?;
  var t = '${(r['home'] as int) + (e['home'] as int)} – ${(r['away'] as int) + (e['away'] as int)}';
  if ((e['home'] as int) + (e['away'] as int) > 0) t += ' (hiệp phụ)';
  if (s != null) t += ' (luân lưu ${s['home']}–${s['away']})';
  return t;
}

/// Groups knockout matches by round for the bracket columns; later rounds sit to the right.
Map<int, List<Map>> bracketRounds(List<Map> matches) {
  final out = <int, List<Map>>{};
  for (final m in matches.where((m) => m['kind'] == 'KNOCKOUT')) { out.putIfAbsent(m['round'] as int, () => []).add(m); }
  return Map.fromEntries(out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)));
}

/// Column title counted from the last round: Chung kết, Bán kết, Tứ kết, otherwise "Vòng n".
String bracketRoundName(int fromLast, int round) => switch (fromLast) { 0 => 'Chung kết', 1 => 'Bán kết', 2 => 'Tứ kết', _ => 'Vòng $round' };

/// W12: official standings, fixtures, bracket and statistics. Only confirmed results are official; the page says so.
class StandingsPage extends ConsumerStatefulWidget {
  const StandingsPage({super.key, required this.slug, this.tab});
  final String slug;
  /// First tab to show (`?tab=` in the URL): bxh, lich, nhanh or thongke.
  final String? tab;
  static const tabs = ['bxh', 'lich', 'nhanh', 'thongke'];
  @override
  ConsumerState<StandingsPage> createState() => _StandingsPageState();
}

class _StandingsPageState extends ConsumerState<StandingsPage> {
  Map<String, dynamic>? _s, _t, _f; String? _error; bool _loading = true;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final dio = ref.read(authRepositoryProvider).dio; final base = 'public/seasons/${widget.slug}';
      final r = await Future.wait([dio.get('$base/standings'), dio.get('$base/stats'), dio.get('$base/matches')]);
      if (mounted) setState(() { _s = Map<String, dynamic>.from(r[0].data as Map); _t = Map<String, dynamic>.from(r[1].data as Map); _f = Map<String, dynamic>.from(r[2].data as Map); });
    } on DioException { if (mounted) setState(() => _error = 'Không tải được dữ liệu. Mùa giải có thể chưa công khai hoặc mạng đang gián đoạn.'); }
    finally { if (mounted) setState(() => _loading = false); }
  }

  Widget _standings() {
    final rows = ((_s?['rows'] as List?) ?? const []).cast<Map>();
    final matches = ((_f?['matches'] as List?) ?? const []).cast<Map>();
    final knockoutOnly = matches.isNotEmpty && matches.every((m) => m['kind'] == 'KNOCKOUT');
    return PageBody(maxWidth: 1100, children: [
      Row(children: [
        const StatusBadge('Chính thức', tone: BadgeTone.success, icon: Icons.verified_outlined), const SizedBox(width: Space.sm),
        Expanded(child: Text('Bản ${_s?['publishedRevision']} · chỉ tính các trận đã được BTC duyệt.', style: Theme.of(context).textTheme.bodySmall)),
      ]),
      const SizedBox(height: Space.md),
      if (rows.isEmpty && knockoutOnly) Builder(builder: (context) => EmptyState(icon: Icons.account_tree_outlined, message: 'Giải loại trực tiếp không có bảng xếp hạng điểm. Kết quả từng vòng nằm ở tab Nhánh đấu.',
        action: FilledButton.tonalIcon(onPressed: () => DefaultTabController.of(context).animateTo(2), icon: const Icon(Icons.account_tree_outlined), label: const Text('Xem nhánh đấu'))))
      else if (rows.isEmpty) const EmptyState(keeper: true, icon: Icons.leaderboard_outlined, message: 'Chưa có trận nào được duyệt.') else ...[
        _highlights(rows), const SizedBox(height: Space.md),
        StandingsTable(rows: rows, form: recentForm(matches.where((m) => m['kind'] != 'KNOCKOUT').toList()), onTeam: (r) => context.go('/clubs/${r['clubId']}')),
      ],
      if (rows.any((r) => r['tied'] == true)) const Padding(padding: EdgeInsets.only(top: Space.sm), child: Text('* Đồng hạng, chờ quyết định của BTC.')),
      if (rows.isNotEmpty) const Padding(padding: EdgeInsets.only(top: Space.md), child: Text('Tr: số trận · T/H/B: thắng/hòa/bại · BT/BB: bàn thắng/thua · HS: hiệu số · Đ: điểm')),
      if (rows.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Wrap(children: [
        ExportButtons(label: 'Tải bảng xếp hạng', kind: 'standings', path: 'public/seasons/${widget.slug}/export/standings'),
        ExportButtons(label: 'Tải lịch thi đấu', kind: 'schedule', path: 'public/seasons/${widget.slug}/export/schedule'),
      ])),
    ]);
  }

  /// P21.U7: three quick facts above the table – leader, best attack, best defence (from the official rows).
  Widget _highlights(List<Map> rows) {
    int n(Map r, String k) => r[k] is int ? r[k] as int : int.tryParse('${r[k]}') ?? 0;
    final leader = rows.firstWhere((r) => n(r, 'rank') == 1, orElse: () => rows.first);
    final attack = rows.reduce((a, b) => n(b, 'goalsFor') > n(a, 'goalsFor') ? b : a);
    final defence = rows.reduce((a, b) => n(b, 'goalsAgainst') < n(a, 'goalsAgainst') ? b : a);
    final grouped = rows.any((r) => r['group'] != null);
    final facts = [
      if (!grouped) (Icons.emoji_events, AppColors.trophy, 'Dẫn đầu', '${leader['team']}', '${n(leader, 'points')} điểm'),
      (Icons.sports_soccer, AppColors.success, 'Hàng công', '${attack['team']}', '${n(attack, 'goalsFor')} bàn'),
      (Icons.shield_outlined, AppColors.skyDeep, 'Hàng thủ', '${defence['team']}', 'Thua ${n(defence, 'goalsAgainst')}'),
    ];
    final tiles = [
      if (!grouped) _fact(Icons.emoji_events, AppColors.trophy, 'Dẫn đầu', '${leader['team']}', '${n(leader, 'points')} điểm · ${n(leader, 'won')} thắng'),
      _fact(Icons.sports_soccer, AppColors.success, 'Hàng công tốt nhất', '${attack['team']}', '${n(attack, 'goalsFor')} bàn thắng'),
      _fact(Icons.shield_outlined, AppColors.skyDeep, 'Hàng thủ tốt nhất', '${defence['team']}', '${n(defence, 'goalsAgainst')} bàn thua'),
    ];
    return LayoutBuilder(builder: (context, box) => box.maxWidth < 640
      ? _factStrip(facts)
      : Row(children: [for (final (i, t) in tiles.indexed) ...[if (i > 0) const SizedBox(width: Space.md), Expanded(child: FadeSlideIn(index: i, child: t))]]));
  }

  /// Phones: one row, so the table itself starts on the first screen.
  Widget _factStrip(List<(IconData, Color, String, String, String)> facts) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4), child: IntrinsicHeight(child: Row(children: [
      for (final (i, f) in facts.indexed) ...[
        if (i > 0) const VerticalDivider(width: 1),
        Expanded(child: Semantics(label: '${f.$3}: ${f.$4}, ${f.$5}', excludeSemantics: true, child: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(f.$1, size: 15, color: f.$2), const SizedBox(width: 4), Flexible(child: Text(f.$3, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)))]),
          const SizedBox(height: 6), TeamCrest(name: f.$4, size: 30), const SizedBox(height: 4),
          CountUp(f.$5, maxLines: 1, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        ]))),
      ],
    ]))));
  }

  Widget _fact(IconData icon, Color color, String title, String team, String detail) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(Space.md), child: Row(children: [
      Container(width: 44, height: 44, decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: color)),
      const SizedBox(width: Space.md),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)),
        Row(children: [TeamCrest(name: team, size: 20), const SizedBox(width: 6), Flexible(child: Text(team, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)))]),
        CountUp(detail, style: t.bodySmall),
      ])),
    ])));
  }

  Widget _bracket(List<Map> matches) {
    final rounds = bracketRounds(matches);
    if (rounds.isEmpty) {
      return Builder(builder: (context) => EmptyState(icon: Icons.account_tree_outlined, message: 'Thể thức này không có nhánh đấu loại trực tiếp.',
        action: FilledButton.tonalIcon(onPressed: () => DefaultTabController.of(context).animateTo(1), icon: const Icon(Icons.event_outlined), label: const Text('Xem lịch và kết quả'))));
    }
    return KnockoutBracket(rounds: rounds, onMatch: _open);
  }

  void _open(Map m) => context.go('/matches/${m['id']}');

  @override
  Widget build(BuildContext context) {
    final matches = ((_f?['matches'] as List?) ?? const []).cast<Map>();
    return DefaultTabController(length: 4, initialIndex: StandingsPage.tabs.indexOf(widget.tab ?? 'bxh').clamp(0, 3), child: Scaffold(
      appBar: PageBar(maxWidth: 1100, title: Text(_s?['season'] as String? ?? 'Mùa giải'), leading: BackButton(onPressed: () => goBack(context, '/seasons/${Uri.encodeComponent(widget.slug)}')),
        actions: [IconButton(tooltip: 'Tải lại', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh))],
        tabs: const ['Bảng xếp hạng', 'Lịch và kết quả', 'Nhánh đấu', 'Thống kê']),
      body: _loading ? const BallLoader() : _error != null
        ? ErrorState(message: _error!, onRetry: _load)
        : _TabMemory(slug: widget.slug, child: TabBarView(children: [_standings(), FixturesTab(matches: matches, onMatch: _open), _bracket(matches), StatsTab(stats: _t ?? const {}, matches: matches, onPlayer: (p) => context.go('/players/${p['playerId']}'), onMatch: _open)])),
    ));
  }
}

/// Keeps the open tab in the page trail, so back from a match or player returns to that tab (below the DefaultTabController).
class _TabMemory extends ConsumerStatefulWidget {
  const _TabMemory({required this.slug, required this.child});
  final String slug; final Widget child;
  @override
  ConsumerState<_TabMemory> createState() => _TabMemoryState();
}
class _TabMemoryState extends ConsumerState<_TabMemory> {
  TabController? _tabs;
  void _remember() => ref.read(pageTrailProvider).refine(Uri(path: '/seasons/${widget.slug}/standings', queryParameters: {'tab': StandingsPage.tabs[_tabs!.index]}));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final now = DefaultTabController.of(context); if (now == _tabs) return;
    _tabs?.removeListener(_remember); _tabs = now..addListener(_remember);
  }
  @override
  void dispose() { _tabs?.removeListener(_remember); super.dispose(); }
  @override
  Widget build(BuildContext context) => widget.child;
}
