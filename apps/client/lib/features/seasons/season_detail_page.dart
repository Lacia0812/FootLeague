import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'competition_logo.dart';
import '../../shared/back_override.dart';
import '../../core/network/api_client.dart';
import 'public_seasons_page.dart';
import '../assistant/assistant_entry.dart';
import '../assistant/assistant_models.dart';
import '../auth/auth_repository.dart';
import '../competition/fixtures_tab.dart';
import '../content/season_content.dart';
import '../../shared/ui/ui.dart';

/// Public season page by slug. A draft/unpublished/unknown slug shows the same not-found state (no existence leak).
class SeasonDetailPage extends ConsumerStatefulWidget {
  const SeasonDetailPage({super.key, required this.slug});
  final String slug;
  @override
  ConsumerState<SeasonDetailPage> createState() => _SeasonDetailPageState();
}

class _SeasonDetailPageState extends ConsumerState<SeasonDetailPage> {
  final _search = TextEditingController();
  Map<String, dynamic>? _season;
  List<dynamic> _results = [];
  List<Map> _matches = [], _table = []; // previews only: the standings page has the full lists and its own error state
  String _type = 'team';
  bool _loading = true, _missing = false, _searched = false;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _search.dispose(); super.dispose(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final response = await ref.read(apiClientProvider).get('public/seasons/${Uri.encodeComponent(widget.slug)}');
      if (mounted) setState(() { _season = Map<String, dynamic>.from(response.data as Map); _missing = false; });
      if (mounted) _preview();
    } on DioException catch (error) {
      if (!mounted) return;
      setState(() { if (error.response?.statusCode == 404) { _missing = true; } else { _error = 'Không tải được mùa giải. Thử lại sau.'; } });
    } finally { if (mounted) setState(() { _loading = false; }); }
  }

  Future<void> _preview() async {
    final base = 'public/seasons/${Uri.encodeComponent(widget.slug)}'; final dio = ref.read(apiClientProvider);
    Future<List<Map>> list(String path, String key) async {
      try { final data = (await dio.get('$base/$path')).data; return data is Map && data[key] is List ? (data[key] as List).whereType<Map>().toList() : const []; }
      on DioException { return const []; }
    }
    final r = await Future.wait([list('matches', 'matches'), list('standings', 'rows')]);
    if (mounted) setState(() { _matches = r[0]; _table = r[1]; });
  }

  Future<void> _follow(String? competitionId) async {
    final auth = ref.read(authRepositoryProvider);
    try {
      final signedIn = await auth.requireUser();
      if (!mounted) return; if (!signedIn || competitionId == null) { context.go('/login'); return; }
      await auth.dio.put('me/follows', data: {'competitionId': competitionId}); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã theo dõi giải này. Bạn sẽ nhận thông báo khi có kết quả chính thức.'))); }
    on DioException { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không thể theo dõi lúc này. Vui lòng thử lại.'))); }
  }
  Future<void> _find() async {
    if (_search.text.trim().isEmpty) return;
    try {
      final response = await ref.read(apiClientProvider).get('public/seasons/${Uri.encodeComponent(widget.slug)}/search', queryParameters: {'q': _search.text.trim(), 'type': _type, 'pageSize': '20'});
      if (mounted) setState(() { _results = response.data['items'] as List; _searched = true; _error = null; });
    } on DioException { if (mounted) setState(() { _error = 'Không tìm được. Thử lại sau.'; }); }
  }

  @override
  Widget build(BuildContext context) {
    final s = _season; final c = Theme.of(context).colorScheme;
    void back() => goBack(context, '/seasons');
    return Scaffold(
      appBar: s != null ? null : PageBar(maxWidth: _maxWidth, title: const Text('Mùa giải'), leading: BackButton(onPressed: back)),
      body: PageBody(maxWidth: _maxWidth, footer: true, padTop: s == null, hero: s == null ? null : _hero(s, back), children: [
        if (_loading && s == null) const LoadingList(count: 2, height: 160),
        if (_missing) const EmptyState(keeper: true, key: Key('season-missing'), icon: Icons.search_off, message: 'Mùa giải không tồn tại hoặc chưa được công bố.'),
        if (_error != null && s == null) ErrorState(message: _error!, onRetry: _load),
        if (s != null) ...[
          _overview(s),
          SeasonContentSection(slug: widget.slug),
          SectionHeader('Điều lệ', subtitle: 'Phiên bản ${s['rules']['versionNo']}${s['rules']['locked'] == true ? ' · đã khóa' : ' · chưa khóa'}'),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: RulesView(Map<String, dynamic>.from(s['rules']['rules'] as Map)))),
          const SectionHeader('Tìm đội / cầu thủ trong mùa'),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SegmentedButton<String>(segments: const [ButtonSegment(value: 'team', label: Text('Đội'), icon: Icon(Icons.shield_outlined)), ButtonSegment(value: 'player', label: Text('Cầu thủ'), icon: Icon(Icons.person_outline))],
              selected: {_type}, onSelectionChanged: (v) => setState(() { _type = v.first; _results = []; _searched = false; })),
            const SizedBox(height: Space.md),
            Row(children: [
              Expanded(child: AppSearchField(controller: _search, label: 'Tên (có hoặc không dấu)', onSubmitted: (_) => _find())),
              const SizedBox(width: Space.sm),
              FilledButton(onPressed: _find, child: const Text('Tìm')),
            ]),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: c.error)))),
            if (_searched && _results.isEmpty) const EmptyState(icon: Icons.search_off, message: 'Không tìm thấy kết quả.'),
            for (final r in _results.cast<Map>()) ListTile(contentPadding: EdgeInsets.zero,
              leading: TeamCrest(name: (r['name'] ?? r['displayName'] ?? '?') as String, size: 36),
              title: Text((r['name'] ?? r['displayName']) as String),
              subtitle: Text(_type == 'team' ? (r['locality'] as String? ?? '') : '${r['teamName']} • #${r['shirtNo']} ${r['position'] ?? ''}'),
            ),
          ]))),
        ],
      ]),
    );
  }

  static const _maxWidth = 1100.0;
  String get _standings => '/seasons/${Uri.encodeComponent(widget.slug)}/standings';

  Widget _hero(Map s, VoidCallback back) {
    final t = Theme.of(context).textTheme; final name = '${s['name']}'; final competition = '${s['competition']['name']}';
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    Widget meta(IconData icon, String text) => Padding(padding: const EdgeInsets.only(top: Space.sm), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 18, color: const Color(0xffffb27a)), const SizedBox(width: Space.sm),
      Expanded(child: Text(text, style: t.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: .85)))),
    ]));
    final crest = Container(padding: const EdgeInsets.all(4), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: TeamCrest(name: competition, logoUrl: competitionLogoUrl(s['competition']), size: phone ? 60 : 88));
    final title = Semantics(header: true, child: Text(name, maxLines: 3, overflow: TextOverflow.ellipsis, style: (phone ? t.headlineSmall : t.headlineMedium)?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)));
    final about = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (!phone) title,
      // The competition name is shown only when the season name does not already start with it.
      if (!name.startsWith(competition)) Padding(padding: const EdgeInsets.only(top: 2), child: Text(competition, style: t.titleMedium?.copyWith(color: Colors.white.withValues(alpha: .8)))),
      const SizedBox(height: Space.md),
      Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
        HeroChip(seasonStatusLabels[s['status']] ?? '${s['status']}', icon: Icons.flag_outlined),
        HeroChip(formatLabels[s['format']] ?? '${s['format']}', icon: Icons.emoji_events_outlined),
        HeroChip('${s['teamCount']} đội', icon: Icons.groups_outlined),
      ]),
      const SizedBox(height: Space.xs),
      if (dayRange(s['startAt'], s['endAt']).isNotEmpty) meta(Icons.calendar_today_outlined, dayRange(s['startAt'], s['endAt'])),
      if (s['location'] != null) meta(Icons.place_outlined, '${s['location']}'),
      const SizedBox(height: Space.lg),
      Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
        FilledButton.icon(onPressed: () => context.go(_standings), icon: const Icon(Icons.leaderboard_outlined), label: const Text('BXH, lịch và nhánh đấu')),
        OutlinedButton.icon(style: heroOutlinedStyle(), onPressed: () => _follow(s['competition']['id'] as String?), icon: const Icon(Icons.star_outline), label: const Text('Theo dõi giải')),
      ]),
    ]);
    return PageHero(title: 'Mùa giải', onBack: back, maxWidth: _maxWidth,
      actions: [AssistantPageTopic(route: '/seasons/${widget.slug}', topic: AssistantTopic(seasonSlug: widget.slug, label: name))],
      child: phone
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Row(children: [crest, const SizedBox(width: Space.md), Expanded(child: title)]), about])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [crest, const SizedBox(width: Space.xl), Expanded(child: about)]));
  }

  /// Next matches and latest results beside the top of the table; parts without data are left out.
  Widget _overview(Map s) {
    final now = DateTime.now(); DateTime? at(Map m) => DateTime.tryParse('${m['startsAt']}');
    int byTime(Map a, Map b) => (at(a) ?? DateTime(9999)).compareTo(at(b) ?? DateTime(9999));
    final next = [for (final m in _matches) if (m['status'] == 'LIVE' || (const {'SCHEDULED', 'POSTPONED'}.contains(m['status']) && (at(m)?.isAfter(now) ?? false))) m]..sort(byTime);
    final done = [for (final m in _matches) if (m['official'] != null) m]..sort((a, b) => byTime(b, a));
    Widget matches(String title, List<Map> list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader(title, action: TextButton(onPressed: () => context.go('$_standings?tab=lich'), child: const Text('Xem tất cả'))),
      Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, m) in list.take(4).indexed) ...[if (i > 0) const Divider(height: 1), FixtureRow(m: m, showDate: true, tag: m['group'] == null ? null : 'Bảng ${m['group']}', onTap: () => context.go('/matches/${m['id']}'))],
      ])),
    ]);
    final left = [if (next.isNotEmpty) matches('Trận sắp tới', next), if (done.isNotEmpty) matches('Kết quả mới nhất', done)];
    final right = [if (_table.isNotEmpty) _topTable(), _facts(s)];
    return LayoutBuilder(builder: (context, box) {
      final l = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left), r = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right);
      if (left.isEmpty) return r;
      if (box.maxWidth < 900) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [l, r]);
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 6, child: l), const SizedBox(width: Space.xl), Expanded(flex: 5, child: r)]);
    });
  }

  /// Top five of a league, or the first two of each group.
  Widget _topTable() {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final grouped = _table.any((r) => r['group'] != null);
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact; // no goal difference there: club names need the room
    final rows = grouped ? [for (final r in _table) if (r['rank'] is int && (r['rank'] as int) <= 2) r] : _table.take(5).toList();
    const figures = [FontFeature.tabularFigures()];
    Widget number(String v, {TextStyle? style}) => SizedBox(width: 40, child: Text(v, textAlign: TextAlign.center, style: style ?? t.bodyMedium?.copyWith(fontFeatures: figures)));
    final head = t.labelMedium?.copyWith(color: c.onSurfaceVariant, fontWeight: FontWeight.w700);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader(grouped ? 'Đầu các bảng' : 'Dẫn đầu bảng', action: TextButton(onPressed: () => context.go('$_standings?tab=bxh'), child: const Text('Xem tất cả'))),
      Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(color: c.surfaceContainer, padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 10), child: Row(children: [
          SizedBox(width: 36, child: Text(grouped ? 'Bảng' : '#', style: head, softWrap: false, overflow: TextOverflow.visible)), const SizedBox(width: Space.sm),
          Expanded(child: Text('Đội', style: head)), number('Trận', style: head), if (!phone) number('HS', style: head), number('Điểm', style: head)])),
        for (final (i, r) in rows.indexed) ...[if (i > 0) const Divider(height: 1), () {
          final gd = r['goalDifference'] as int? ?? 0; final tap = r['clubId'] == null ? null : () => context.go('/clubs/${r['clubId']}');
          return Semantics(label: 'Hạng ${r['rank']}${grouped ? ' bảng ${r['group']}' : ''}, ${r['team']}, ${r['points']} điểm', button: tap != null, onTap: tap, excludeSemantics: true, child: InkWell(onTap: tap, child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 11), child: Row(children: [
              SizedBox(width: 36, child: Text(grouped ? '${r['group']}${r['rank']}' : '${r['rank']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: r['rank'] == 1 ? c.primary : c.onSurfaceVariant))), const SizedBox(width: Space.sm),
              TeamCrest(name: '${r['team']}', size: 28), const SizedBox(width: Space.sm),
              Expanded(child: Text('${r['team']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall)),
              number('${r['played']}'), if (!phone) number(gd > 0 ? '+$gd' : '$gd'), number('${r['points']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800, fontFeatures: figures)),
            ]))));
        }()],
      ])),
    ]);
  }

  Widget _facts(Map s) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final lines = [
      if (dayLabel(s['registrationDeadline']).isNotEmpty) (Icons.how_to_reg_outlined, 'Hạn đăng ký', dayLabel(s['registrationDeadline'])),
      if (s['organizerContact'] != null) (Icons.call_outlined, 'Liên hệ BTC', '${s['organizerContact']}'),
      if (s['timezone'] != null) (Icons.schedule, 'Múi giờ', '${s['timezone']}'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Thông tin giải'),
      Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (s['description'] != null) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Text('${s['description']}')),
        for (final l in lines) Padding(padding: const EdgeInsets.symmetric(vertical: Space.xs), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(l.$1, size: 18, color: c.primary), const SizedBox(width: Space.sm),
          Expanded(child: Text.rich(TextSpan(children: [TextSpan(text: '${l.$2}: ', style: TextStyle(color: c.onSurfaceVariant)), TextSpan(text: l.$3)]), style: t.bodyMedium)),
        ])),
      ]))),
    ]);
  }
}

class RulesView extends StatelessWidget {
  const RulesView(this.rules, {super.key});
  final Map<String, dynamic> rules;
  @override
  Widget build(BuildContext context) {
    String range(dynamic m) => '${m['min']}–${m['max']}';
    final lines = <(IconData, String, String)>[
      if (rules['teamCount'] is Map) (Icons.groups_outlined, 'Số đội', range(rules['teamCount'])),
      if (rules['roster'] is Map) (Icons.badge_outlined, 'Danh sách cầu thủ', range(rules['roster'])),
      if (rules['match'] is Map) (Icons.timer_outlined, 'Thời lượng', '${rules['match']['halves']} hiệp × ${rules['match']['halfMinutes']} phút'),
      if (rules['points'] is Map) (Icons.scoreboard_outlined, 'Điểm', 'thắng ${rules['points']['win']}, hòa ${rules['points']['draw']}, thua ${rules['points']['loss']}'),
      if (rules['ranking'] is List) (Icons.format_list_numbered, 'Xếp hạng', (rules['ranking'] as List).map((r) => labelOf(rankingLabels, r)).join(' → ')),
      if (rules['discipline'] is Map) (Icons.style_outlined, 'Kỷ luật', '${rules['discipline']['yellowCardsForSuspension']} thẻ vàng hoặc thẻ đỏ (${rules['discipline']['redCardSuspensionMatches']} trận)'),
      if (rules['groups'] is Map) (Icons.grid_view_outlined, 'Vòng bảng', '${rules['groups']['count']} bảng, ${rules['groups']['advancePerGroup']} đội đi tiếp mỗi bảng'),
    ];
    if (lines.isEmpty) return const Text('Điều lệ chưa được công bố chi tiết.');
    final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final l in lines) Padding(padding: const EdgeInsets.symmetric(vertical: Space.xs), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(l.$1, size: 18, color: c.primary), const SizedBox(width: Space.sm),
        Expanded(flex: 2, child: Padding(padding: const EdgeInsets.only(right: Space.md), child: Text(l.$2, style: TextStyle(color: c.onSurfaceVariant)))),
        Expanded(flex: 5, child: Text(l.$3)),
      ])),
    ]);
  }
}
