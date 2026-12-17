import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../shared/ui/ui.dart';

/// Landing-page benefit sections (P20.14), laid out like the reference sports portal: centred "one platform" module cards,
/// a two-column "operations" block whose showcase card shows REAL official data of a featured season, and a call to action.
/// Every link goes to an existing route; claims only describe features the app has.

/// Featured season data for the showcase card (straight from the public API, never invented).
class ExploreShowcase {
  const ExploreShowcase({required this.season, required this.standings, required this.matches});
  final Map season; final List<Map> standings; final List<Map> matches;

  String get name => '${season['name']}';
  String get standingsPath => '/seasons/${Uri.encodeComponent('${season['slug']}')}/standings';

  /// A season being played first, then finished, then scheduled; league tables read best, then group stages.
  static Map? pick(List<Map> seasons) {
    const formats = ['LEAGUE', 'GROUP_KNOCKOUT', 'KNOCKOUT'];
    int rank(Map s) { final i = formats.indexOf('${s['format']}'); return i < 0 ? formats.length : i; }
    for (final status in const ['ONGOING', 'COMPLETED', 'SCHEDULED']) {
      final candidates = seasons.where((s) => s['status'] == status).toList();
      if (candidates.isEmpty) continue;
      candidates.sort((a, b) => rank(a).compareTo(rank(b)));
      return candidates.first;
    }
    return null;
  }

  /// Up to three confirmed results of the most recent round (same stage and round as the latest confirmed match).
  List<Map> get latestResults {
    final done = matches.where((m) => m['status'] == 'CONFIRMED' && m['official'] is Map).toList()
      ..sort((a, b) => '${b['startsAt']}'.compareTo('${a['startsAt']}'));
    if (done.isEmpty) return const [];
    final last = done.first;
    final round = done.where((m) => m['stage'] == last['stage'] && m['round'] == last['round']).toList()
      ..sort((a, b) => '${a['startsAt']}'.compareTo('${b['startsAt']}'));
    return round.take(3).toList();
  }

  /// Top three of the first group (or of the single table).
  List<Map> get podium {
    if (standings.isEmpty) return const [];
    final group = standings.first['group'];
    return standings.where((r) => r['group'] == group).take(3).toList();
  }
}

TextStyle? _eyebrow(BuildContext context, {Color? color}) => Theme.of(context).textTheme.labelLarge
    ?.copyWith(color: color ?? Theme.of(context).colorScheme.primary, letterSpacing: 1.4, fontWeight: FontWeight.w800);

/// Accent text colour: the deep shade on light surfaces, a lifted shade in dark mode (both ≥4.5:1).
Color _ink(BuildContext context, Color c) => Theme.of(context).brightness == Brightness.dark ? Color.lerp(c, Colors.white, .45)! : c;

/// Text link with a north-east arrow; a link (not a button) for assistive tech.
class ArrowLink extends StatelessWidget {
  const ArrowLink({super.key, required this.label, required this.path, required this.color});
  final String label, path; final Color color;
  @override
  Widget build(BuildContext context) => Semantics(container: true, link: true, child: InkWell(
    borderRadius: BorderRadius.circular(8), onTap: () => context.go(path),
    child: Padding(padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2), child: Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text(label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color, fontWeight: FontWeight.w800))),
      const SizedBox(width: 6), Icon(Icons.north_east_rounded, size: 16, color: color),
    ])),
  ));
}

typedef _Module = ({IconData icon, Color color, String title, String tagline, String body, List<String> bullets, (String, String)? link});

/// "Một nền tảng cho cả giải đấu": three role modules (organiser, team, referee & fans).
class PlatformSection extends StatelessWidget {
  const PlatformSection({super.key, this.featuredPath});
  /// Public standings page of the featured season, if there is one (link of the third card).
  final String? featuredPath;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final big = MediaQuery.sizeOf(context).width >= 900;
    final List<_Module> modules = [
      (icon: Icons.emoji_events_rounded, color: AppColors.brand, title: 'Ban tổ chức', tagline: 'Từ lập giải đến ngày trao cúp',
        body: 'Tạo giải và mùa giải, duyệt hồ sơ đội, bốc thăm, xếp lịch và xác nhận kết quả chính thức.',
        bullets: const ['Vòng tròn, loại trực tiếp hoặc vòng bảng + loại trực tiếp', 'Xếp lịch tự động, kiểm tra trùng sân và trùng giờ', 'Duyệt biên bản, kỷ luật và nhật ký kiểm toán'],
        link: ('Bắt đầu tổ chức', '/manage')),
      (icon: Icons.groups_rounded, color: AppColors.orangeDeep, title: 'Đội bóng', tagline: 'Hồ sơ đội và cầu thủ gọn một nơi',
        body: 'Tạo đội, quản lý danh sách cầu thủ, nộp hồ sơ đăng ký mùa giải và khai báo đội hình trước mỗi trận.',
        bullets: const ['Số áo, vị trí và hồ sơ cầu thủ theo mùa', 'Nhập danh sách cầu thủ từ tệp CSV', 'Đội hình xuất phát, dự bị và án treo giò'],
        link: ('Quản lý đội bóng', '/teams')),
      (icon: Icons.sports, color: AppColors.skyDeep, title: 'Trọng tài & khán giả', tagline: 'Tỷ số cập nhật từng phút',
        body: 'Trọng tài ghi bàn thắng, thẻ phạt, thay người ngay trên sân; khán giả xem tỷ số, diễn biến và bảng xếp hạng.',
        bullets: const ['Hiệp phụ và luân lưu tính riêng', 'Theo dõi giải, nhận thông báo trong ứng dụng', 'Xem dữ liệu đã lưu khi mất mạng'],
        link: featuredPath == null ? null : ('Xem giải nổi bật', featuredPath!)),
    ];
    return Column(children: [
      Text('MỘT NỀN TẢNG CHO CẢ GIẢI ĐẤU', textAlign: TextAlign.center, style: _eyebrow(context)),
      const SizedBox(height: Space.sm),
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: Semantics(header: true, child: Text('Mọi thứ cần để vận hành một giải bóng phong trào',
        textAlign: TextAlign.center, style: big ? t.displaySmall : t.headlineMedium))),
      const SizedBox(height: Space.md),
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Text(
        'Ban tổ chức, đội bóng, trọng tài và khán giả dùng chung một hệ thống — lịch, kết quả và bảng xếp hạng luôn đồng bộ.',
        textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(color: c.onSurfaceVariant))),
      const SizedBox(height: Space.xxl),
      LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth >= 900 ? 3 : box.maxWidth >= 620 ? 2 : 1;
        // Rows of equal-height cards (IntrinsicHeight), so the links line up whatever the text length.
        final rows = <Widget>[];
        for (var i = 0; i < modules.length; i += cols) {
          final chunk = modules.skip(i).take(cols).toList();
          rows.add(IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var j = 0; j < cols; j++) ...[
              if (j > 0) const SizedBox(width: Space.lg),
              Expanded(child: j < chunk.length ? _ModuleCard(chunk[j]) : const SizedBox.shrink()),
            ],
          ])));
        }
        return Column(children: [for (final (i, r) in rows.indexed) ...[if (i > 0) const SizedBox(height: Space.lg), r]]);
      }),
    ]);
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard(this.m);
  final _Module m;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final ink = _ink(context, m.color);
    final link = m.link;
    // The whole card is clickable for pointer users; assistive tech gets the single link at the bottom instead.
    return Lift(enabled: link != null, child: Card(child: InkWell(excludeFromSemantics: true, onTap: link == null ? null : () => context.go(link.$2), child: Padding(
      padding: const EdgeInsets.all(Space.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconTile(icon: m.icon, color: m.color, solid: true, size: 56),
          const Spacer(),
          if (link != null) ExcludeSemantics(child: Icon(Icons.north_east_rounded, color: c.onSurfaceVariant)),
        ]),
        const SizedBox(height: Space.lg),
        Semantics(header: true, child: Text(m.title, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
        const SizedBox(height: 4),
        Text(m.tagline, style: t.titleSmall?.copyWith(color: ink, fontWeight: FontWeight.w700)),
        const SizedBox(height: Space.sm),
        Text(m.body, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
        const SizedBox(height: Space.md),
        for (final b in m.bullets) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 7, height: 7, margin: const EdgeInsets.only(top: 8), decoration: BoxDecoration(color: m.color, shape: BoxShape.circle)),
          const SizedBox(width: Space.sm),
          Expanded(child: Text(b, style: t.bodyMedium)),
        ])),
        const Spacer(),
        if (link != null) Padding(padding: const EdgeInsets.only(top: Space.md), child: ArrowLink(label: link.$1, path: link.$2, color: ink)),
      ]),
    ))));
  }
}

/// "Vận hành giải đấu": four benefits on the left, a live showcase of official data on the right, inside a white panel.
class OperationsSection extends StatelessWidget {
  const OperationsSection({super.key, required this.showcase, required this.loading, this.statusLabel, this.statusCode});
  final ExploreShowcase? showcase; final bool loading; final String? statusLabel, statusCode;

  static const _benefits = [
    (Icons.event_available_rounded, AppColors.brand, 'Xếp lịch thông minh', 'Sinh lịch theo vòng, bảng, sân và khung giờ; cảnh báo trùng đội, trùng sân, trùng trọng tài trước khi công bố.'),
    (Icons.leaderboard_rounded, AppColors.skyDeep, 'Bảng xếp hạng chính thức', 'Chỉ tính trận đã được ban tổ chức xác nhận; hiệu số, đối đầu và điểm điều chỉnh minh bạch.'),
    (Icons.notifications_active_rounded, AppColors.orangeDeep, 'Thông báo trong ứng dụng', 'Nhận tin về hồ sơ đăng ký, kết quả trận và các giải đang theo dõi trên web hoặc Android.'),
    (Icons.public_rounded, AppColors.green, 'Trang giải công khai', 'Mỗi mùa giải có trang riêng: lịch, kết quả, nhánh đấu và thống kê cho người hâm mộ.'),
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, outer) {
      final wide = outer.maxWidth >= 1000;
      final pad = wide ? 48.0 : outer.maxWidth >= 600 ? Space.xl : Space.lg;
      final inner = outer.maxWidth - 2 * pad;
      final leftW = wide ? (inner - 56) * 11 / 21 : inner;
      final cols = leftW >= 540 ? 2 : 1;
      final bw = (leftW - Space.xl * (cols - 1)) / cols;
      final left = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('VẬN HÀNH GIẢI ĐẤU', style: _eyebrow(context)),
        const SizedBox(height: Space.sm),
        Semantics(header: true, child: Text('Tổ chức giải như một ban điều hành chuyên nghiệp', style: wide || outer.maxWidth >= 700 ? t.displaySmall : t.headlineMedium)),
        const SizedBox(height: Space.md),
        Text('Từ giải phong trào trong phường đến giải giao hữu nhiều đội — FootLeague lo từ khâu chia bảng, xếp lịch đến tính điểm và vinh danh nhà vô địch.',
          style: t.bodyLarge?.copyWith(color: c.onSurfaceVariant)),
        const SizedBox(height: Space.xl),
        Wrap(spacing: Space.xl, runSpacing: Space.xl, children: [
          for (final (icon, color, title, body) in _benefits) SizedBox(width: bw, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(icon: icon, color: color, size: 46), const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)), const SizedBox(height: 4),
              Text(body, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
            ])),
          ])),
        ]),
      ]);
      final right = showcase == null ? _ShowcasePlaceholder(loading: loading) : ShowcaseCard(showcase: showcase!, statusLabel: statusLabel, statusCode: statusCode);
      return Container(
        padding: EdgeInsets.all(pad),
        decoration: BoxDecoration(color: c.surfaceContainerLowest, borderRadius: BorderRadius.circular(32), border: Border.all(color: c.outlineVariant),
          boxShadow: softShadow(context)),
        child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [SizedBox(width: leftW, child: left), const SizedBox(width: 56), Expanded(child: right)])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [left, const SizedBox(height: Space.xl), right]),
      );
    });
  }
}

/// Latest official results + top three of the featured season (real data); links to its full standings page.
class ShowcaseCard extends StatelessWidget {
  const ShowcaseCard({super.key, required this.showcase, this.statusLabel, this.statusCode});
  final ExploreShowcase showcase; final String? statusLabel, statusCode;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final results = showcase.latestResults; final podium = showcase.podium;
    final group = podium.isEmpty ? null : podium.first['group'];
    return Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // Eyebrow + status share one wrapping line, so the season name always gets the full width.
      Wrap(spacing: Space.sm, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('KẾT QUẢ MỚI NHẤT', style: _eyebrow(context, color: c.onSurfaceVariant)?.copyWith(fontSize: 12.5)),
        if (statusLabel != null) StatusBadge(statusLabel!, tone: StatusBadge.toneForSeason(statusCode)),
      ]),
      const SizedBox(height: 4),
      Text(showcase.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: Space.md),
      Divider(height: 1, color: c.outlineVariant),
      const SizedBox(height: Space.md),
      if (results.isEmpty) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Text('Mùa giải này chưa có trận nào được xác nhận.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
      for (final m in results) _ResultRow(m),
      if (podium.isNotEmpty) ...[
        const SizedBox(height: Space.sm),
        Container(
          padding: const EdgeInsets.all(Space.md),
          decoration: BoxDecoration(color: c.primary.withValues(alpha: .06), borderRadius: BorderRadius.circular(16), border: Border.all(color: c.primary.withValues(alpha: .16))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(group == null ? 'BẢNG XẾP HẠNG' : 'BẢNG XẾP HẠNG · BẢNG $group', style: _eyebrow(context)?.copyWith(fontSize: 12.5)),
            const SizedBox(height: Space.sm),
            for (final r in podium) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
              _MiniRank(rank: r['rank'] is int ? r['rank'] as int : int.tryParse('${r['rank']}') ?? 0),
              const SizedBox(width: Space.sm),
              Expanded(child: Text('${r['team']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
              Text('${r['points']} điểm', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
            ])),
          ]),
        ),
      ],
      const SizedBox(height: Space.sm),
      ArrowLink(label: 'Xem bảng xếp hạng đầy đủ', path: showcase.standingsPath, color: _ink(context, AppColors.brand)),
    ])));
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow(this.m);
  final Map m;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final o = m['official'] as Map;
    int goals(String side) => ((o['regular'] as Map?)?[side] as int? ?? 0) + ((o['extra'] as Map?)?[side] as int? ?? 0);
    final shootout = o['shootout'] as Map?;
    final winner = o['winnerSide'];
    TextStyle? team(bool win) => t.bodyMedium?.copyWith(fontWeight: win ? FontWeight.w800 : FontWeight.w500);
    final score = t.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()]);
    final pens = shootout == null ? null : Text('Luân lưu ${shootout['home']}–${shootout['away']}', style: t.labelSmall?.copyWith(color: c.onSurfaceVariant));
    return Container(
      margin: const EdgeInsets.only(bottom: Space.sm),
      padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 12),
      decoration: BoxDecoration(color: c.surfaceContainer, borderRadius: BorderRadius.circular(12)),
      child: LayoutBuilder(builder: (context, box) => box.maxWidth >= 340
        // Wide: home — score — away on one line.
        ? Row(children: [
            Expanded(child: Text('${m['home']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: team(winner == 'HOME'))),
            Padding(padding: const EdgeInsets.symmetric(horizontal: Space.sm), child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${goals('home')} : ${goals('away')}', style: score), ?pens,
            ])),
            Expanded(child: Text('${m['away']}', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: team(winner == 'AWAY'))),
          ])
        // Narrow (phones): scoreboard style, one team per line with its goals on the right.
        : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final (side, name) in [('home', '${m['home']}'), ('away', '${m['away']}')]) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
              Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: team(winner == side.toUpperCase()))),
              const SizedBox(width: Space.sm),
              Text('${goals(side)}', style: score),
            ])),
            ?pens,
          ])),
    );
  }
}

class _MiniRank extends StatelessWidget {
  const _MiniRank({required this.rank});
  final int rank;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final first = rank == 1;
    return Container(width: 26, height: 26, alignment: Alignment.center,
      decoration: BoxDecoration(color: first ? AppColors.brand : c.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: Text('$rank', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: first ? Colors.white : c.onSurfaceVariant, fontWeight: FontWeight.w800)));
  }
}

class _ShowcasePlaceholder extends StatelessWidget {
  const _ShowcasePlaceholder({required this.loading});
  final bool loading;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Card(child: Padding(padding: const EdgeInsets.all(Space.xl), child: Column(children: [
      const IconTile(icon: Icons.emoji_events_rounded, color: AppColors.amber, size: 64),
      const SizedBox(height: Space.md),
      Text(loading ? 'Đang tải kết quả mới nhất…' : 'Kết quả và bảng xếp hạng của giải nổi bật sẽ hiện ở đây khi có trận được xác nhận.',
        textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
    ])));
  }
}

/// Call-to-action band right above the footer; goes to the account hub (which sends guests to sign in).
class CtaBand extends StatelessWidget {
  const CtaBand({super.key});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 860;
      final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('BẮT ĐẦU NGAY HÔM NAY', style: _eyebrow(context, color: Colors.white.withValues(alpha: .8))),
        const SizedBox(height: Space.xs),
        Semantics(header: true, child: Text('Sẵn sàng tổ chức giải đấu của bạn?', style: (wide ? t.headlineMedium : t.headlineSmall)?.copyWith(color: Colors.white))),
        const SizedBox(height: Space.sm),
        Text('Đăng nhập để tạo giải, mời đội tham gia và cập nhật kết quả ngay trên điện thoại.', style: t.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: .88))),
      ]);
      final button = FilledButton(
        onPressed: () => context.go('/dashboard'),
        style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppColors.brandDeep, minimumSize: const Size(64, 54),
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14)).copyWith(shadowColor: WidgetStatePropertyAll(Colors.black.withValues(alpha: .3))),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: Text('Bắt đầu ngay')), SizedBox(width: Space.sm), Icon(Icons.arrow_forward_rounded)]),
      );
      return ClipRRect(borderRadius: BorderRadius.circular(28), child: DecoratedBox(
        decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.brandDeep, AppColors.brand, AppColors.orange])),
        child: Stack(children: [
          const Positioned.fill(child: CustomPaint(painter: PitchLinesPainter(opacity: .14))),
          Positioned(right: -30, bottom: -60, child: Icon(Icons.sports_soccer, size: 220, color: Colors.white.withValues(alpha: .1))),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: wide ? 48 : Space.lg, vertical: wide ? 44 : Space.xl),
            child: wide
              ? Row(children: [Expanded(child: text), const SizedBox(width: Space.xl), button])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, const SizedBox(height: Space.lg), button]),
          ),
        ]),
      ));
    });
  }
}
