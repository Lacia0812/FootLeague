import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../auth/auth_repository.dart';
import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import '../teams/teams_pages.dart' show positionLabels;
import 'player_card.dart';

// P21.U5: public team page (/clubs/:id) and player page (/players/:id). Official data only (confirmed matches of public seasons); no private fields.
mixin _Loader<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  Map<String, dynamic>? data; String? error; bool loading = true;
  Future<void> load(String path) async {
    setState(() { loading = true; error = null; });
    try { final r = await ref.read(authRepositoryProvider).dio.get(path); if (mounted) setState(() => data = Map<String, dynamic>.from(r.data as Map)); }
    on DioException catch (e) { if (mounted) setState(() => error = e.response?.statusCode == 404 ? 'Không tìm thấy trang công khai này.' : 'Không tải được dữ liệu, hãy thử lại.'); }
    finally { if (mounted) setState(() => loading = false); }
  }
}

class ClubPage extends ConsumerStatefulWidget {
  const ClubPage({super.key, required this.teamId});
  final String teamId;
  @override
  ConsumerState<ClubPage> createState() => _ClubPageState();
}

class _ClubPageState extends ConsumerState<ClubPage> with _Loader<ClubPage> {
  @override
  void initState() { super.initState(); Future.microtask(() => load('public/teams/${widget.teamId}')); }

  Future<void> _follow() async {
    final messenger = ScaffoldMessenger.of(context); final auth = ref.read(authRepositoryProvider);
    try { await auth.dio.put('me/follows', data: {'teamId': widget.teamId}); messenger.showSnackBar(const SnackBar(content: Text('Đã theo dõi đội. Lịch và kết quả sẽ có trong "Lịch của tôi" và thông báo.'))); }
    on DioException catch (e) { messenger.showSnackBar(SnackBar(content: Text(e.response?.statusCode == 401 ? 'Hãy đăng nhập để theo dõi đội.' : 'Không theo dõi được, hãy thử lại.'))); }
  }

  // P21.U9: redesigned public team page. Neutral-venue league: no home/away wording; every match reads "this team score – score opponent" with its pitch.
  static const _posColors = {'GK': Color(0xffb45309), 'DEF': Color(0xff1d4ed8), 'MID': Color(0xff15803d), 'FWD': Color(0xffc2410c)};
  static Color? _medal(int? rank) => switch (rank) { 1 => AppColors.trophy, 2 => const Color(0xff8a94a6), 3 => const Color(0xffb45309), _ => null };
  List<Map> _list(String k) => ((data?[k] as List?) ?? const []).cast<Map>();

  Widget _hero(Map team, Map totals) {
    final t = Theme.of(context).textTheme; final d = data!; final form = (d['form'] as List).cast<Object>();
    final played = (totals['played'] as num?) ?? 0; final won = (totals['won'] as num?) ?? 0;
    final gf = (totals['goalsFor'] as num?) ?? 0; final ga = (totals['goalsAgainst'] as num?) ?? 0;
    final scale = MediaQuery.textScalerOf(context).scale;
    Widget stat(String v, String l) => Container(constraints: const BoxConstraints(minWidth: 72), padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.sm),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.white.withValues(alpha: .22))),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(height: scale(28), child: FittedBox(fit: BoxFit.scaleDown, child: CountUp(v, style: t.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)))), SizedBox(height: scale(18), child: FittedBox(fit: BoxFit.scaleDown, child: Text(l, maxLines: 1, style: t.labelMedium?.copyWith(color: Colors.white.withValues(alpha: .85)))))]));
    return Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: HeroBackdrop(tint: TeamCrest.colorOf('${team['name']}'), child: Padding(
      padding: const EdgeInsets.all(Space.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: Space.xl, runSpacing: Space.lg, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(padding: const EdgeInsets.all(4), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: TeamCrest(name: '${team['name']}', size: 76)),
            const SizedBox(width: Space.lg),
            Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('ĐỘI BÓNG', style: t.labelSmall?.copyWith(color: Colors.white70, letterSpacing: 1.6, fontWeight: FontWeight.w700)),
              Text('${team['name']}', style: t.headlineMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
              if ((team['locality'] as String?)?.isNotEmpty == true) Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.place_outlined, size: 16, color: Colors.white70), const SizedBox(width: 4),
                Flexible(child: Text('${team['locality']}', style: t.bodyMedium?.copyWith(color: Colors.white70)))]),
            ])),
          ]),
          if (form.isNotEmpty) Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Phong độ gần đây', style: t.labelMedium?.copyWith(color: Colors.white70)), const SizedBox(height: 6),
            Wrap(spacing: 6, children: [for (final o in form.reversed) Builder(builder: (_) {
              final (fg, l, name) = switch ('$o') { 'W' => (Colors.green.shade700, 'T', 'Thắng'), 'L' => (Colors.red.shade700, 'B', 'Thua'), _ => (Colors.grey.shade700, 'H', 'Hòa') };
              return Semantics(label: name, excludeSemantics: true, child: Container(width: 30, height: 30, alignment: Alignment.center,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 1))]),
                child: Text(l, style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 14))));
            })]),
          ]),
        ]),
        const SizedBox(height: Space.lg),
        LayoutBuilder(builder: (context, box) {
          final narrow = box.maxWidth < 560; final w = narrow ? (box.maxWidth - 3 * Space.sm) / 4 : null;
          Widget cell(String v, String l) => narrow ? SizedBox(width: w, child: stat(v, l)) : stat(v, l);
          return Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            cell('$played', 'Trận'), cell('$won', 'Thắng'), cell('${totals['drawn'] ?? 0}', 'Hòa'), cell('${totals['lost'] ?? 0}', 'Thua'),
            cell('$gf–$ga', narrow ? 'Bàn T–B' : 'Bàn thắng–thua'), cell('${gf - ga > 0 ? '+' : ''}${gf - ga}', 'Hiệu số'),
            cell(played == 0 ? '–' : '${(won * 100 / played).round()}%', narrow ? 'Thắng %' : 'Tỉ lệ thắng'),
          ]);
        }),
        const SizedBox(height: Space.md),
        Text('${d['scope']}', style: t.bodySmall?.copyWith(color: Colors.white70)),
      ]),
    )));
  }

  Widget _match(Map m, {required bool result}) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final name = '${(data!['team'] as Map)['name']}';
    final meta = [m['season'], if (m['startsAt'] != null) shortDate(m['startsAt'] as String, time: !result), m['venue']].whereType<String>().join(' · ');
    final narrow = MediaQuery.sizeOf(context).width < 600;
    Widget side(String n, {bool end = false}) => (narrow && !end) ? TeamCrest(name: n, size: 32) : Expanded(child: Row(mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start, children: [
      if (end) Flexible(child: Text(n, textAlign: TextAlign.right, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: n == name ? FontWeight.w800 : FontWeight.w500))),
      if (end) const SizedBox(width: Space.sm), TeamCrest(name: n, size: 28), if (!end) const SizedBox(width: Space.sm),
      if (!end) Flexible(child: Text(n, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: n == name ? FontWeight.w800 : FontWeight.w500)))]));
    final tone = switch ('${m['outcome']}') { 'W' => Colors.green.shade600, 'L' => Colors.red.shade600, _ => Colors.grey.shade600 };
    final centre = result
      ? Container(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 6), decoration: BoxDecoration(color: tone, borderRadius: BorderRadius.circular(8)),
          child: Text('${m['goalsFor']} – ${m['goalsAgainst']}', style: t.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)))
      : Container(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 6), decoration: BoxDecoration(color: c.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
          child: Text(m['startsAt'] != null ? shortDate(m['startsAt'] as String, time: true).split(' ').last : 'vs', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)));
    return Semantics(button: true, label: '$name ${result ? '${m['goalsFor']}–${m['goalsAgainst']}' : 'gặp'} ${m['opponent']}, $meta', excludeSemantics: true, child: InkWell(
      onTap: () => context.go('/matches/${m['id']}'),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.md), child: Column(children: [
        Row(children: [side(name), Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md), child: centre), if (narrow) Expanded(child: Text('${m['opponent']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w600))) else side('${m['opponent']}', end: true), if (narrow) TeamCrest(name: '${m['opponent']}', size: 32)]),
        const SizedBox(height: 6),
        Wrap(alignment: WrapAlignment.center, spacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (m['penalties'] != null) StatusBadge('Luân lưu ${m['penalties']}', tone: BadgeTone.info),
          if (!result) StatusBadge(labelOf(matchStatusLabels, m['status']), tone: StatusBadge.toneForMatch(m['status'] as String?)),
          Text(meta, textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
        ]),
      ]))));
  }

  Widget _matches(String title, List<Map> ms, {required bool result, String? empty}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    SectionHeader(title),
    if (ms.isEmpty) Card(child: EmptyState(icon: Icons.sports_soccer_outlined, message: empty ?? 'Chưa có trận.'))
    else Card(clipBehavior: Clip.antiAlias, child: Column(children: [for (final (i, m) in ms.indexed) ...[if (i > 0) const Divider(height: 1), _match(m, result: result)]])),
  ]);

  Widget _seasonsCard() {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Thành tích theo mùa', subtitle: 'Theo bảng xếp hạng chính thức.'),
      Card(clipBehavior: Clip.antiAlias, child: Column(children: [for (final (i, s) in _list('seasons').indexed) ...[
        if (i > 0) const Divider(height: 1),
        InkWell(onTap: () => context.go('/seasons/${s['slug']}/standings'), child: Padding(padding: const EdgeInsets.all(Space.md), child: Row(children: [
          Container(width: 44, height: 44, alignment: Alignment.center, decoration: BoxDecoration(shape: BoxShape.circle,
              color: _medal(s['rank'] as int?) ?? c.surfaceContainerHighest),
            child: Text(s['rank'] == null ? '–' : '${s['rank']}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: _medal(s['rank'] as int?) != null ? Colors.white : c.onSurface))),
          const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s['name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            Text(s['rank'] == null ? 'Chưa có trận được xác nhận' : '${s['group'] != null ? 'Bảng ${s['group']} · ' : ''}${s['played']} trận · ${s['won']}T ${s['drawn']}H ${s['lost']}B · ${s['goalsFor']}–${s['goalsAgainst']}',
              style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          ])),
          if (s['points'] != null) Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(20)),
            child: Text('${s['points']} đ', style: t.labelLarge?.copyWith(color: c.onPrimary, fontWeight: FontWeight.w800))),
        ]))),
      ]])),
    ]);
  }

  Widget _h2h() {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Đối đầu', subtitle: 'Các trận đã xác nhận với từng đối thủ.'),
      Card(clipBehavior: Clip.antiAlias, child: Column(children: [for (final (i, h) in _list('headToHead').indexed) ...[
        if (i > 0) const Divider(height: 1),
        InkWell(onTap: () => context.go('/clubs/${h['teamId']}'), child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm), child: Row(children: [
          TeamCrest(name: '${h['opponent']}', size: 30), const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${h['opponent']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            ClipRRect(borderRadius: BorderRadius.circular(4), child: SizedBox(height: 6, child: Row(children: [
              if (h['won'] as int > 0) Expanded(flex: h['won'] as int, child: Container(color: Colors.green.shade600)),
              if (h['drawn'] as int > 0) Expanded(flex: h['drawn'] as int, child: Container(color: Colors.grey.shade500)),
              if (h['lost'] as int > 0) Expanded(flex: h['lost'] as int, child: Container(color: Colors.red.shade600)),
            ]))),
            const SizedBox(height: 2),
            Text('${h['played']} trận · ${h['won']}T ${h['drawn']}H ${h['lost']}B · bàn ${h['goalsFor']}–${h['goalsAgainst']}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          ])),
          const Icon(Icons.chevron_right),
        ]))),
      ]])),
    ]);
  }

  Widget _squad() {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final sq = data!['squad'] as Map; final ps = (sq['players'] as List).cast<Map>();
    Widget chip(IconData i, String v, String tip) => Tooltip(message: tip, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(i, size: 14, color: c.onSurfaceVariant), const SizedBox(width: 2), Text(v, style: t.labelMedium)]));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Cầu thủ${sq['season'] != null ? ' – ${sq['season']}' : ''}', subtitle: 'Bấm vào cầu thủ để xem thống kê chi tiết.'),
      if (ps.isEmpty) const Card(child: EmptyState(icon: Icons.groups_outlined, message: 'Chưa có danh sách cầu thủ công khai.'))
      else CardGrid(minTileWidth: 280, spacing: Space.sm, children: [for (final p in ps) Builder(builder: (_) {
        final col = _posColors[p['position']] ?? c.primary;
        return Lift(child: Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: InkWell(onTap: () => context.go('/players/${p['id']}'), child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: col, width: 4))), padding: const EdgeInsets.all(Space.md), child: Row(children: [
            CircleAvatar(radius: 20, backgroundColor: col, child: Text('${p['shirtNo'] ?? ''}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
            const SizedBox(width: Space.md),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text(positionLabels[p['position']] ?? 'Cầu thủ', style: t.bodySmall?.copyWith(color: col, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Wrap(spacing: Space.md, children: [
                chip(Icons.calendar_today_outlined, '${p['played']}', 'Trận'), chip(Icons.sports_soccer, '${p['goals']}', 'Bàn thắng'), chip(Icons.assistant_outlined, '${p['assists']}', 'Kiến tạo'),
                if ((p['yellowCards'] as num) > 0 || (p['redCards'] as num) > 0) Text('${p['yellowCards']}🟨 ${p['redCards']}🟥', style: t.labelMedium),
              ]),
            ])),
          ])))));
      })]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = data; final team = d?['team'] as Map?; final totals = (d?['totals'] as Map?) ?? const {};
    return Scaffold(
      appBar: PageBar(maxWidth: 1200, title: Text('${team?['name'] ?? 'Đội bóng'}'), leading: BackButton(onPressed: () => goBack(context, '/seasons')),
        actions: [if (team != null) TextButton.icon(onPressed: _follow, icon: const Icon(Icons.star_outline), label: const Text('Theo dõi đội'))]),
      body: loading ? const BallLoader() : error != null ? ErrorState(message: error!, onRetry: () => load('public/teams/${widget.teamId}')) : PageBody(maxWidth: 1200, children: [
        _hero(team!, totals),
        LayoutBuilder(builder: (context, box) {
          final left = [if (_list('upcoming').isNotEmpty) _matches('Trận sắp tới', _list('upcoming'), result: false),
            _matches('Kết quả gần đây', _list('results'), result: true, empty: 'Chưa có trận nào được xác nhận.')];
          final right = [_seasonsCard(), if (_list('headToHead').isNotEmpty) _h2h()];
          if (box.maxWidth < 900) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...left, ...right]);
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left)), const SizedBox(width: Space.lg),
            Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right))]);
        }),
        _squad(),
        const SizedBox(height: Space.lg),
      ]),
    );
  }
}

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key, required this.seasonPlayerId});
  final String seasonPlayerId;
  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> with _Loader<PlayerPage> {
  static const _maxWidth = 900.0;
  static const _columns = [('Trận', 'played'), ('Bàn thắng', 'goals'), ('Kiến tạo', 'assists'), ('Thẻ vàng', 'yellowCards'), ('Thẻ đỏ', 'redCards')];
  @override
  void initState() { super.initState(); Future.microtask(() => load('public/players/${widget.seasonPlayerId}')); }

  Widget _hero(Map p, VoidCallback back) {
    final t = Theme.of(context).textTheme; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final career = (data!['career'] as Map?) ?? const {}; int n(String k) => (career[k] as num?)?.toInt() ?? 0;
    final card = Semantics(header: phone, label: '${phone ? '${p['name']}, ' : ''}áo số ${p['shirtNo']}', excludeSemantics: true, child: PlayerCard(width: phone ? 210 : 236, name: '${p['name']}', team: '${p['team']}', position: positionLabels[p['position']] ?? 'Cầu thủ',
      shirtNo: p['shirtNo'] as int?, stats: [('Trận', n('played')), ('Bàn', n('goals')), ('Kiến tạo', n('assists'))]));
    final name = Semantics(header: true, child: WordFitText('${p['name']}', textAlign: TextAlign.left, style: (phone ? t.headlineMedium : t.displaySmall)!.copyWith(color: Colors.white, fontWeight: FontWeight.w800)));
    final about = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // On a phone the card right above already carries the name.
      if (!phone) ...[name, const SizedBox(height: Space.md)],
      Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
        HeroChip(positionLabels[p['position']] ?? 'Cầu thủ', icon: Icons.sports_soccer),
        HeroChip('${p['team']}', icon: Icons.shield_outlined),
      ]),
      const SizedBox(height: Space.lg),
      OutlinedButton.icon(style: heroOutlinedStyle(), onPressed: () => context.go('/clubs/${p['teamId']}'), icon: const Icon(Icons.shield_outlined), label: const Text('Trang đội')),
    ]);
    return PageHero(title: 'Cầu thủ', onBack: back, maxWidth: _maxWidth, tint: TeamCrest.colorOf('${p['team']}'), child: phone
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Center(child: card), const SizedBox(height: Space.lg), about])
      : Row(children: [Expanded(child: about), const SizedBox(width: Space.xl), card]));
  }

  /// Career totals: one card, five equal cells.
  Widget _totals(Map k) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: Space.lg, horizontal: Space.xs), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final col in _columns) Expanded(child: Column(children: [
        CountUp('${k[col.$2] ?? 0}', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: c.primary, fontFeatures: const [FontFeature.tabularFigures()])),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: WordFitText(col.$1, maxLines: 2, style: t.labelMedium!.copyWith(color: c.onSurfaceVariant))),
      ])),
    ])));
  }

  Widget _seasons(List<Map> seasons) => LayoutBuilder(builder: (context, box) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final wide = box.maxWidth >= 640;
    final head = t.labelMedium?.copyWith(color: c.onSurfaceVariant, fontWeight: FontWeight.w700);
    final figure = t.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    Widget cells(Widget Function((String, String) col) cell) => Row(children: [for (final col in _columns) wide ? SizedBox(width: 76, child: cell(col)) : Expanded(child: cell(col))]);
    return Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (wide) Container(color: c.surfaceContainer, padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: 10), child: Row(children: [
        Expanded(child: Text('Mùa giải', style: head)), cells((col) => Text(col.$1, textAlign: TextAlign.center, style: head))])),
      for (final (i, s) in seasons.indexed) ...[if (i > 0) const Divider(height: 1), () {
        final title = Row(children: [
          TeamCrest(name: '${s['team']}', size: 32), const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s['season']}', style: t.titleSmall), Text('${s['team']} · áo số ${s['shirtNo']}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          ])),
        ]);
        void open() => context.go('/seasons/${s['slug']}/standings');
        return Semantics(button: true, onTap: open, excludeSemantics: true,
          label: '${s['season']}, ${s['team']}, áo số ${s['shirtNo']}, ${[for (final col in _columns) '${col.$1.toLowerCase()} ${s[col.$2] ?? 0}'].join(', ')}',
          child: InkWell(onTap: open, child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: 12), child: wide
            ? Row(children: [Expanded(child: title), cells((col) => Text('${s[col.$2] ?? 0}', textAlign: TextAlign.center, style: figure))])
            : Column(children: [title, const SizedBox(height: Space.md), cells((col) => Column(children: [Text('${s[col.$2] ?? 0}', style: figure), WordFitText(col.$1, maxLines: 2, style: t.labelSmall!.copyWith(color: c.onSurfaceVariant))]))]))));
      }()],
    ]));
  });

  @override
  Widget build(BuildContext context) {
    final d = data; final p = d?['player'] as Map?; final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    void back() => goBack(context, '/seasons');
    if (loading || error != null || p == null) {
      return Scaffold(appBar: PageBar(maxWidth: _maxWidth, title: const Text('Cầu thủ'), leading: BackButton(onPressed: back)),
        body: loading ? const BallLoader() : ErrorState(message: error ?? 'Không tải được dữ liệu, hãy thử lại.', onRetry: () => load('public/players/${widget.seasonPlayerId}')));
    }
    return Scaffold(body: PageBody(maxWidth: _maxWidth, padTop: false, hero: _hero(p, back), children: [
      const SectionHeader('Tổng cộng'),
      _totals((d!['career'] as Map?) ?? const {}),
      const SectionHeader('Theo từng mùa giải'),
      _seasons(((d['seasons'] as List?) ?? const []).cast<Map>()),
      Padding(padding: const EdgeInsets.symmetric(vertical: Space.md), child: Text('${d['scope'] ?? ''}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
    ]));
  }
}
