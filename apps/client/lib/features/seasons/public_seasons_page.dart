import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'competition_logo.dart';
import '../../core/network/api_client.dart';
import '../../core/site_info.dart';
import '../../shared/external_link.dart' if (dart.library.js_interop) '../../shared/external_link_web.dart' as ext;
import '../../core/feature_flags.dart';
import '../../shared/main_shell.dart' show headerDownloadMinWidth, isAdminMode, topNavMinWidth;
import '../../shared/ui/ui.dart';
import '../auth/auth_repository.dart';
import 'explore_sections.dart';

const seasonStatusLabels = {
  'REGISTRATION_OPEN': 'Đang mở đăng ký', 'REGISTRATION_LOCKED': 'Đã chốt đăng ký', 'SCHEDULED': 'Đã có lịch', 'ONGOING': 'Đang diễn ra',
  'COMPLETED': 'Đã kết thúc', 'ARCHIVED': 'Lưu trữ', 'CANCELLED': 'Đã hủy', 'DRAFT': 'Bản nháp',
};
const formatLabels = {'LEAGUE': 'Vòng tròn', 'GROUP_KNOCKOUT': 'Vòng bảng + loại trực tiếp', 'KNOCKOUT': 'Loại trực tiếp'};

/// Public list reads only published seasons; filters live in the URL so Back/refresh/deep links keep them (FR-03).
class PublicSeasonsPage extends ConsumerStatefulWidget {
  const PublicSeasonsPage({super.key, this.query = const {}});
  final Map<String, String> query;
  @override
  ConsumerState<PublicSeasonsPage> createState() => _PublicSeasonsPageState();
}

class _PublicSeasonsPageState extends ConsumerState<PublicSeasonsPage> {
  late final _q = TextEditingController(text: widget.query['q']);
  late String _area = widget.query['area'] ?? '';
  Map<String, dynamic>? _data;
  bool _loading = true;
  String? _error;
  ExploreShowcase? _showcase;
  bool _showcaseLoading = false;
  int _seq = 0;
  /// The unfiltered first page doubles as the landing page (benefit sections + live showcase).
  bool get _landing => widget.query.isEmpty;
  int get _page => int.tryParse(widget.query['page'] ?? '') ?? 1;

  @override
  void initState() { super.initState(); _load(); }
  @override
  void didUpdateWidget(covariant PublicSeasonsPage old) {
    super.didUpdateWidget(old);
    if (old.query.toString() != widget.query.toString()) { _area = widget.query['area'] ?? ''; _load(); }
  }
  @override
  void dispose() { _q.dispose(); super.dispose(); }

  Future<void> _load() async {
    final seq = ++_seq;
    setState(() { _loading = true; _error = null; });
    try {
      final response = await ref.read(apiClientProvider).get('public/seasons', queryParameters: {...widget.query, 'pageSize': '10'});
      if (mounted && seq == _seq) setState(() { _data = Map<String, dynamic>.from(response.data as Map); });
    } on DioException {
      if (mounted && seq == _seq) setState(() { _error = 'Không tải được danh sách giải. Kiểm tra kết nối và thử lại.'; });
    } finally { if (mounted && seq == _seq) setState(() { _loading = false; }); }
    if (mounted && seq == _seq && _landing) unawaited(_loadShowcase(seq));
  }

  /// Landing only: official standings + results of one featured season. Optional — any failure just keeps the placeholder.
  Future<void> _loadShowcase(int seq) async {
    final season = ExploreShowcase.pick(((_data?['items'] as List?) ?? const []).cast<Map>());
    if (season == null) { setState(() => _showcase = null); return; }
    setState(() => _showcaseLoading = true);
    final api = ref.read(apiClientProvider);
    final slug = Uri.encodeComponent('${season['slug']}');
    Future<List<Map>> list(String path, String key) async {
      try { final r = await api.get(path); return (((r.data as Map)[key] as List?) ?? const []).cast<Map>(); } catch (_) { return const []; }
    }
    final parts = await Future.wait([list('public/seasons/$slug/standings', 'rows'), list('public/seasons/$slug/matches', 'matches')]);
    if (!mounted || seq != _seq) return;
    setState(() {
      _showcaseLoading = false;
      _showcase = parts[0].isEmpty && parts[1].isEmpty ? null : ExploreShowcase(season: season, standings: parts[0], matches: parts[1]);
    });
  }

  void _go(Map<String, String> changes) {
    final next = {...widget.query, ...changes}..removeWhere((_, v) => v.isEmpty);
    context.go(Uri(path: '/seasons', queryParameters: next.isEmpty ? null : next).toString());
  }

  @override
  Widget build(BuildContext context) {
    final items = (_data?['items'] as List?) ?? const [];
    final total = _data?['total'] as int? ?? 0;
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final status = widget.query['status'] ?? '';
    void search() => _go({'q': _q.text.trim(), 'area': _area, 'location': '', 'page': ''});
    final seasons = items.cast<Map>();
    // Figures are computed from what the server returned for this filter (no invented numbers).
    final teams = seasons.fold<int>(0, (sum, s) => sum + ((s['teamCount'] as int?) ?? 0));
    int count(String code) => seasons.where((s) => s['status'] == code).length;
    final partial = total > seasons.length;
    return Scaffold(
      body: SafeArea(top: false, child: PageBody(hero: _Hero(q: _q, area: _area, onArea: (v) { _area = v; search(); }, onSearch: search), footer: true, children: [
        // P22.40: below topNavMinWidth there is no header pill, so venue booking opens from here (guests and every role but admin).
        Consumer(builder: (context, ref, _) { final auth = ref.watch(authRepositoryProvider); return ListenableBuilder(listenable: auth, builder: (context, _) {
          final admin = isAdminMode((auth.user?['roles'] as List?) ?? const []);
          if (admin || MediaQuery.sizeOf(context).width >= topNavMinWidth || !flagsOf(ref).booking) return const SizedBox.shrink();
          return Padding(padding: const EdgeInsets.only(bottom: Space.md), child: ShortcutTile(icon: Icons.stadium_outlined, title: 'Đặt sân',
            description: 'Tìm sân bóng và khung giờ còn trống', onTap: () => context.go('/venues')));
        }); }),
        if (items.isNotEmpty) LayoutBuilder(builder: (context, box) {
          final cols = box.maxWidth >= 900 ? 4 : 2;
          final w = (box.maxWidth - Space.md * (cols - 1)) / cols;
          final stats = [
            (Icons.emoji_events_rounded, '$total', 'Giải đấu', AppColors.brand),
            (Icons.groups_rounded, '$teams', 'Đội tham gia', AppColors.skyDeep),
            (Icons.sports_soccer_rounded, '${count('ONGOING')}', 'Đang diễn ra', AppColors.green),
            (Icons.military_tech_rounded, '${count('COMPLETED')}', 'Đã kết thúc', const Color(0xffb45309)),
          ];
          return Wrap(spacing: Space.md, runSpacing: Space.md, children: [
            for (final (icon, value, label, color) in stats) SizedBox(width: w, child: _StatCard(icon: icon, value: value, label: label, color: color)),
          ]);
        }),
        if (items.isNotEmpty && partial) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text('Số đội và trạng thái tính trên ${seasons.length} giải đang hiển thị.', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
        SectionHeader(status.isEmpty && widget.query.isEmpty ? 'Giải đấu nổi bật' : 'Kết quả tìm kiếm',
          subtitle: items.isEmpty ? null : '$total giải', action: widget.query.isNotEmpty
            ? TextButton.icon(onPressed: () { _q.clear(); context.go('/seasons'); }, icon: const Icon(Icons.filter_alt_off_outlined), label: const Text('Xóa bộ lọc')) : null),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          for (final e in [const MapEntry('', 'Tất cả'), ...seasonStatusLabels.entries.where((e) => e.key != 'DRAFT')])
            Padding(padding: const EdgeInsets.only(right: Space.sm), child: ChoiceChip(label: Text(e.value), selected: status == e.key, onSelected: (_) => _go({'status': e.key, 'page': ''}))),
        ])),
        const SizedBox(height: Space.lg),
        if (_loading && items.isEmpty) const LoadingList(count: 3, height: 120)
        else if (_loading) const LinearProgressIndicator(),
        if (_error != null) ErrorState(key: const Key('seasons-error'), message: _error!, onRetry: _load),
        if (!_loading && _error == null && items.isEmpty) const EmptyState(keeper: true, key: Key('seasons-empty'), icon: Icons.search_off, message: 'Không có giải nào khớp bộ lọc.'),
        if (items.isNotEmpty) CardGrid(children: [
          for (final item in seasons) SeasonCard(
            name: item['name'] as String, competition: '${item['competition']['name']}', logoUrl: competitionLogoUrl(item['competition']),
            statusLabel: seasonStatusLabels[item['status']] ?? '${item['status']}', statusCode: item['status'] as String?,
            format: formatLabels[item['format']], location: item['location'] as String?, teamCount: item['teamCount'] as int?,
            dates: item['startAt'] == null ? null : dayRange(item['startAt'], item['endAt']),
            onTap: () => context.go('/seasons/${item['slug']}'),
          ),
        ]),
        if (total > 10) Padding(padding: const EdgeInsets.only(top: Space.lg), child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton.outlined(tooltip: 'Trang trước', onPressed: _page > 1 ? () => _go({'page': '${_page - 1}'}) : null, icon: const Icon(Icons.chevron_left)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg), child: Text('Trang $_page / ${(total / 10).ceil()}', style: t.labelLarge)),
          IconButton.outlined(tooltip: 'Trang sau', onPressed: _page * 10 < total ? () => _go({'page': '${_page + 1}'}) : null, icon: const Icon(Icons.chevron_right)),
        ])),
        // Landing page only (no filters): benefit sections like the reference portal, then a call to action above the footer.
        if (_landing) ...[
          const SizedBox(height: 72),
          PlatformSection(featuredPath: _showcase?.standingsPath),
          const SizedBox(height: 72),
          OperationsSection(showcase: _showcase, loading: _showcaseLoading,
            statusLabel: seasonStatusLabels[_showcase?.season['status']], statusCode: _showcase?.season['status'] as String?),
          const SizedBox(height: 72),
          const CtaBand(),
          const SizedBox(height: Space.lg),
        ],
      ])),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.icon, required this.value, required this.label, required this.color});
  final IconData icon; final String value, label; final Color color;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final valueText = CountUp(value, style: t.headlineMedium?.copyWith(color: Theme.of(context).brightness == Brightness.dark ? Color.lerp(color, Colors.white, .45) : color, fontFeatures: const [FontFeature.tabularFigures()]));
    final labelText = Text(label, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant, fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis);
    // Narrow (phone, 2 per row): icon on top so the label keeps its full width.
    return Card(child: LayoutBuilder(builder: (context, box) => box.maxWidth < 230
      ? Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IconTile(icon: icon, color: color, size: 44), const SizedBox(height: Space.sm), valueText, labelText]))
      : Padding(padding: const EdgeInsets.all(Space.lg), child: Row(children: [
          IconTile(icon: icon, color: color, size: 52), const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [valueText, labelText])),
        ]))));
  }
}

/// Full-bleed dark banner: heavy headline with coloured words and a white search card (filters stay in the URL).
class _Hero extends StatelessWidget {
  const _Hero({required this.q, required this.area, required this.onArea, required this.onSearch});
  final TextEditingController q; final String area; final ValueChanged<String> onArea; final VoidCallback onSearch;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    final big = width >= 900;
    final head = (big ? t.displaySmall?.copyWith(fontSize: 52, height: 1.1) : t.headlineMedium)?.copyWith(color: Colors.white, fontWeight: FontWeight.w800);
    return HeroBackdrop(scene: Stack(fit: StackFit.expand, children: [
      MatchNightScene(labels: false, centre: big ? .72 : .5, horizon: big ? .46 : .4, fps: 30),
      // Keeps the headline and the search card readable over the moving picture.
      DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: big ? Alignment.centerLeft : Alignment.topCenter, end: big ? Alignment.centerRight : Alignment.bottomCenter,
        colors: [const Color(0xff0b1020).withValues(alpha: big ? .88 : .72), const Color(0xff0b1020).withValues(alpha: big ? .5 : .45), const Color(0xff0b1020).withValues(alpha: big ? .05 : .55)], stops: const [0, .45, 1]))),
    ]), child: Padding(
      padding: pageSidePadding(width).add(EdgeInsets.only(top: big ? 56 : 32, bottom: big ? 56 : 32)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Align(alignment: Alignment.centerLeft, child: Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(color: AppColors.orange.withValues(alpha: .18), borderRadius: BorderRadius.circular(999), border: Border.all(color: AppColors.orange.withValues(alpha: .45))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.local_fire_department_rounded, size: 16, color: Color(0xffffb27a)), const SizedBox(width: 6),
            Flexible(child: Text('Bóng đá phong trào', style: t.labelMedium?.copyWith(color: const Color(0xffffd2b0), fontWeight: FontWeight.w700))),
          ])))),
          // Phones have no header or rail, so the light/dark switch sits here.
          if (width < Breakpoints.compact) const ThemeToggle(color: Colors.white),
        ]),
        const SizedBox(height: Space.md),
        Semantics(header: true, child: Text.rich(TextSpan(children: [
          const TextSpan(text: 'Khám phá '),
          TextSpan(text: 'giải đấu', style: TextStyle(foreground: Paint()..shader = const LinearGradient(colors: [Color(0xffffa94d), Color(0xffff5a5f)]).createShader(Rect.fromLTWH(0, 0, big ? 230 : 150, 60)))),
        ]), style: head)),
        const SizedBox(height: Space.sm),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620), child: Text('Tìm giải bóng đá phong trào đang mở đăng ký, đang diễn ra hoặc đã kết thúc.',
          style: t.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: .78)))),
        SizedBox(height: big ? Space.xl : Space.lg),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1060), child: Theme(
          data: Theme.of(context).copyWith(brightness: Brightness.light),
          child: Container(
            padding: const EdgeInsets.all(Space.sm),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(Radii.card),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .25), blurRadius: 30, offset: const Offset(0, 14))]),
            child: LayoutBuilder(builder: (context, box) {
              final wide = box.maxWidth >= 820;
              final qf = AppSearchField(controller: q, label: 'Tìm giải (có hoặc không dấu)', onSubmitted: (_) => onSearch());
              final (province, ward) = areaFields(context, area: area, onChanged: onArea, filter: true);
              final side = box.maxWidth >= 480; // Phones: full-width fields, the ward one once a province is chosen.
              final go = FilledButton.icon(onPressed: onSearch, icon: const Icon(Icons.search), label: const Text('Tìm'),
                style: FilledButton.styleFrom(minimumSize: const Size(64, 56)));
              return wide
                ? Row(children: [Expanded(flex: 4, child: qf), const SizedBox(width: Space.sm), Expanded(flex: 3, child: province), const SizedBox(width: Space.sm), Expanded(flex: 3, child: ward), const SizedBox(width: Space.sm), go])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [qf, const SizedBox(height: Space.sm), if (side) Row(children: [Expanded(child: province), const SizedBox(width: Space.sm), Expanded(child: ward)]) else province,
                    if (!side && area.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.sm), child: ward), const SizedBox(height: Space.sm), go]);
            }),
          ),
        )),
        // Below topNavMinWidth there is no top header with these actions, so they sit here.
        Consumer(builder: (context, ref, _) { final auth = ref.watch(authRepositoryProvider); return ListenableBuilder(listenable: auth, builder: (context, _) {
          final guest = auth.signedOut && width < topNavMinWidth;
          final download = ext.canOpenExternal && width < headerDownloadMinWidth;
          if (!guest && !download) return const SizedBox.shrink();
          final onDark = OutlinedButton.styleFrom(foregroundColor: Colors.white, iconColor: Colors.white, backgroundColor: Colors.white.withValues(alpha: .1), side: BorderSide(color: Colors.white.withValues(alpha: .45)));
          return Padding(padding: const EdgeInsets.only(top: Space.md), child: Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            if (guest) FilledButton.icon(onPressed: () => context.go('/register'), icon: const Icon(Icons.person_add_alt_1), label: const Text('Đăng ký'),
              style: FilledButton.styleFrom(backgroundColor: AppColors.brand, foregroundColor: Colors.white)),
            if (guest) OutlinedButton.icon(onPressed: () => context.go('/login'), icon: const Icon(Icons.login), label: const Text('Đăng nhập'), style: onDark),
            if (download) OutlinedButton.icon(onPressed: () => ext.openExternal(SiteInfo.androidApk), icon: const Icon(Icons.android), label: const Text('Tải app Android'), style: onDark),
          ]));
        }); }),
      ]),
    ));
  }
}
