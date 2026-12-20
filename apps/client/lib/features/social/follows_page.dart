import 'package:dio/dio.dart';
import 'package:go_router/go_router.dart';
import '../../shared/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../seasons/competition_logo.dart';
import '../seasons/public_seasons_page.dart' show seasonStatusLabels;
import '../teams/teams_pages.dart' show ApiPage;

/// A07/A10: what I follow. Following is idempotent on the server; unfollow removes it.
class FollowsPage extends ConsumerStatefulWidget {
  const FollowsPage({super.key});
  @override
  ConsumerState<FollowsPage> createState() => _FollowsPageState();
}

class _FollowsPageState extends ConsumerState<FollowsPage> with ApiPage {
  List<Map> _rows = [], _seasons = [], _teams = [];
  @override
  void initState() { super.initState(); Future.microtask(() async { await run(_load); await _suggest(); }); }
  Future<void> _load() async { _rows = ((await auth.dio.get('me/follows')).data['follows'] as List).cast<Map>(); }

  /// Public competitions and the best teams of a running one. Extra content only: when it fails the page simply shows no suggestions.
  Future<void> _suggest() async {
    if (!mounted || auth.user == null) return;
    try {
      final seasons = ((await auth.dio.get('public/seasons')).data['items'] as List).cast<Map>(); var teams = <Map>[];
      for (final s in seasons.where((s) => s['status'] == 'ONGOING').take(2)) {
        teams = (((await auth.dio.get('public/seasons/${Uri.encodeComponent('${s['slug']}')}/standings')).data['rows'] as List?) ?? const []).cast<Map>().where((r) => r['clubId'] != null).toList();
        if (teams.isNotEmpty) break;
      }
      if (mounted) setState(() { _seasons = seasons; _teams = teams; });
    } on DioException { /* no suggestions */ }
  }

  Future<void> _follow(String name, Future<Map<String, dynamic>> Function() target) => run(() async {
    await auth.dio.put('me/follows', data: await target()); await _load(); notice = 'Đã theo dõi $name.';
  });

  String? _logo(Map f) {
    if (f['teamId'] != null) return null;
    for (final s in _seasons) { if ((s['competition'] as Map?)?['name'] == f['name']) return competitionLogoUrl(s['competition']); }
    return null;
  }
  String? _route(Map f) {
    if (f['teamId'] != null) return '/clubs/${f['teamId']}';
    for (final s in _seasons) { if ((s['competition'] as Map?)?['name'] == f['name']) return '/seasons/${Uri.encodeComponent('${s['slug']}')}'; }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final followed = {for (final f in _rows) '${f['kind']}:${f['name']}'};
    final competitions = <String, Map>{}; // one tile per competition, newest season first as the server sorts them
    for (final s in _seasons) { final name = '${(s['competition'] as Map?)?['name'] ?? ''}'; if (name.isNotEmpty && !followed.contains('COMPETITION:$name')) competitions.putIfAbsent(name, () => s); }
    final teams = [for (final r in _teams) if (!followed.contains('TEAM:${r['team']}')) r].take(6).toList();
    final none = competitions.isEmpty && teams.isEmpty;
    Widget list(String title, String kind) {
      final rows = [for (final f in _rows) if (f['kind'] == kind) f];
      return rows.isEmpty ? const SizedBox.shrink() : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader(title, subtitle: '${rows.length} ${kind == 'TEAM' ? 'đội' : 'giải'}'),
        Card(child: Column(children: [for (final (i, f) in rows.indexed) ...[
          if (i > 0) const Divider(height: 1),
          () { final to = _route(f); return ListTile(
            leading: TeamCrest(name: '${f['name']}', logoUrl: _logo(f), size: 40), title: Text('${f['name']}', style: t.titleSmall),
            onTap: to == null ? null : () => context.go(to),
            trailing: TextButton(onPressed: busy ? null : () => run(() async { await auth.dio.delete('me/follows/${f['id']}'); await _load(); notice = 'Đã bỏ theo dõi.'; }), child: const Text('Bỏ theo dõi')),
          ); }(),
        ]])),
      ]);
    }
    Widget tile(String name, String detail, VoidCallback open, Future<Map<String, dynamic>> Function() target, {String? logo}) => Card(child: InkWell(onTap: open, child: Padding(padding: const EdgeInsets.all(Space.md), child: Row(children: [
      TeamCrest(name: name, logoUrl: logo, size: 40), const SizedBox(width: Space.md),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall), Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))])),
      const SizedBox(width: Space.sm),
      IconButton.filledTonal(tooltip: 'Theo dõi $name', onPressed: busy ? null : () => _follow(name, target), icon: const Icon(Icons.star_outline)),
    ]))));
    return Scaffold(
      appBar: PageBar(maxWidth: 800, title: const Text('Theo dõi')),
      body: PageBody(maxWidth: 800, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: NoticeBanner(notice!))),
        Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text('Bạn nhận thông báo khi giải hoặc đội đang theo dõi có kết quả chính thức hoặc tin mới.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
        if (!busy && _rows.isEmpty) Padding(padding: const EdgeInsets.only(top: Space.md), child: Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Row(children: [
          Icon(Icons.star_outline, size: 32, color: c.primary), const SizedBox(width: Space.md),
          Expanded(child: Text('Bạn chưa theo dõi giải hoặc đội nào. ${none ? 'Mở một mùa giải công khai và chọn "Theo dõi giải".' : 'Bấm ngôi sao ở phần gợi ý bên dưới để bắt đầu.'}')),
          if (none) TextButton(onPressed: () => context.go('/seasons'), child: const Text('Khám phá')),
        ])))),
        list('Giải đang theo dõi', 'COMPETITION'), list('Đội đang theo dõi', 'TEAM'),
        if (competitions.isNotEmpty) ...[const SectionHeader('Gợi ý giải đấu'), CardGrid(children: [for (final e in competitions.entries.take(4))
          tile(e.key, seasonStatusLabels[e.value['status']] ?? '${e.value['status']}', () => context.go('/seasons/${Uri.encodeComponent('${e.value['slug']}')}'),
            () async => {'competitionId': ((await auth.dio.get('public/seasons/${Uri.encodeComponent('${e.value['slug']}')}')).data['competition'] as Map)['id']}, logo: competitionLogoUrl(e.value['competition']))])],
        if (teams.isNotEmpty) ...[const SectionHeader('Gợi ý đội bóng', subtitle: 'Các đội đang dẫn đầu'), CardGrid(children: [for (final r in teams)
          tile('${r['team']}', 'Hạng ${r['rank']} · ${r['points']} điểm', () => context.go('/clubs/${r['clubId']}'), () async => {'teamId': r['clubId']})])],
      ]),
    );
  }
}
