import '../../shared/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../teams/teams_pages.dart' show ApiPage;
import '../competition/fixtures_tab.dart' show DayCard, dayTitle, kickOff;
import '../matches/referee_response.dart';

/// A02/A09 work list: matches I referee (open the match centre) and upcoming matches of teams I manage (lineup).
class MySchedulePage extends ConsumerStatefulWidget {
  const MySchedulePage({super.key});
  @override
  ConsumerState<MySchedulePage> createState() => _MySchedulePageState();
}

class _MySchedulePageState extends ConsumerState<MySchedulePage> with ApiPage {
  List<Map> _rows = [];
  @override
  void initState() { super.initState(); Future.microtask(_reload); }
  Future<void> _reload() => run(() async { _rows = ((await auth.dio.get('me/matches')).data['matches'] as List).cast<Map>(); });
  /// P21.U5: the linked player answers Có / Không / Chưa chắc before kick-off; the team manager sees it on the lineup page.
  Widget _playerAnswer(Map m) {
    final open = m['status'] == 'SCHEDULED' || m['status'] == 'POSTPONED';
    return Wrap(spacing: Space.sm, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text('Bạn có tham gia?', style: Theme.of(context).textTheme.bodyMedium),
      for (final (v, label) in const [('AVAILABLE', 'Có'), ('UNAVAILABLE', 'Không'), ('MAYBE', 'Chưa chắc')])
        ChoiceChip(label: Text(label), selected: m['availability'] == v, onSelected: !open || busy ? null : (_) => run(() async {
          await auth.dio.put('matches/${m['id']}/lineups/${m['ownTeamId']}/availability', data: {'seasonPlayerId': m['seasonPlayerId'], 'status': v});
          _rows = ((await auth.dio.get('me/matches')).data['matches'] as List).cast<Map>(); notice = 'Đã gửi: $label.';
        })),
      _watch(m),
    ]);
  }
  Widget _watch(Map m) => TextButton.icon(onPressed: () => context.go('/matches/${m['id']}'), icon: const Icon(Icons.visibility_outlined, size: 18), label: const Text('Xem trận'));

  /// One match: time and role on the left of the two teams, the actions for that role underneath.
  Widget _row(Map m) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final task = m['task'];
    Widget team(Object? value) {
      final name = '${value ?? ''}'.isEmpty ? null : '$value';
      return Row(children: [name == null ? Icon(Icons.help_outline, size: 26, color: c.onSurfaceVariant) : TeamCrest(name: name, size: 26), const SizedBox(width: 10),
        Expanded(child: Text(name ?? 'Chưa xác định', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall))]);
    }
    final action = task == 'REFEREE' ? FilledButton.icon(onPressed: () => context.go('/matches/${m['id']}/live'), icon: const Icon(Icons.sports), label: const Text('Mở trận'))
      : task != 'PLAYER' && m['ownTeamId'] != null ? OutlinedButton.icon(onPressed: () => context.go('/lineups/${m['id']}/${m['ownTeamId']}'), icon: const Icon(Icons.groups_outlined), label: const Text('Đội hình'))
      : _watch(m);
    // A plain upcoming match needs no badge: its day and time already say so.
    final badge = m['status'] == 'LIVE' ? const LiveIndicator() : m['status'] == 'SCHEDULED' ? null : StatusBadge(labelOf(matchStatusLabels, m['status']), tone: StatusBadge.toneForMatch(m['status'] as String?));
    return Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 12), child: LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 560;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SizedBox(width: 64, child: Text(kickOff(m), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()]))),
          Expanded(child: Semantics(label: '${'${m['home'] ?? ''}'.isEmpty ? 'Chưa xác định' : m['home']} – ${'${m['away'] ?? ''}'.isEmpty ? 'Chưa xác định' : m['away']}, ${kickOff(m)}', excludeSemantics: true,
            child: Column(children: [team(m['home']), const SizedBox(height: 6), team(m['away'])]))),
          if (wide && task != 'PLAYER') ...[const SizedBox(width: Space.sm), action],
        ]),
        const SizedBox(height: Space.sm),
        Padding(padding: const EdgeInsets.only(left: 64), child: Wrap(spacing: Space.sm, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(task == 'REFEREE' ? Icons.sports : task == 'FOLLOW' ? Icons.star_outline : task == 'PLAYER' ? Icons.directions_run : Icons.shield_outlined, size: 16, color: c.primary), const SizedBox(width: 6),
            Flexible(child: Text(task == 'REFEREE' ? 'Điều hành trận' : task == 'FOLLOW' ? 'Đang theo dõi' : task == 'PLAYER' ? 'Bạn thi đấu' : 'Đội của bạn', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)))]),
          ?badge,
          if (!wide && task != 'PLAYER') action,
        ])),
        if (task == 'REFEREE') Padding(padding: const EdgeInsets.only(left: 64, top: Space.xs), child: RefereeResponse(match: m, onChanged: _reload)),
        if (task == 'PLAYER') Padding(padding: const EdgeInsets.only(left: 64, top: Space.sm), child: _playerAnswer(m)),
      ]);
    }));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final days = <String, List<Map>>{}; for (final m in _rows) { (days[dayTitle(m)] ??= []).add(m); }
    return Scaffold(
      appBar: PageBar(maxWidth: 800, title: const Text('Lịch của tôi')),
      body: PageBody(maxWidth: 800, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: NoticeBanner(notice!)),
        Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text('Trận bạn điều hành (trọng tài), trận sắp tới của đội bạn quản lý và của giải/đội bạn theo dõi.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
        if (!busy && _rows.isEmpty) Card(child: EmptyState(keeper: true, icon: Icons.event_available_outlined, message: 'Chưa có trận nào. Theo dõi một giải hoặc đội ở mục Khám phá để thấy lịch thi đấu tại đây.', action: FilledButton.tonalIcon(onPressed: () => context.go('/seasons'), icon: const Icon(Icons.explore_outlined), label: const Text('Khám phá giải đấu')))),
        for (final day in days.entries) DayCard(title: day.key, count: day.value.length, children: [for (final m in day.value) _row(m)]),
      ]),
    );
  }
}
