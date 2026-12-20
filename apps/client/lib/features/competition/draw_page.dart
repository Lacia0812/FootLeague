import '../../shared/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'draw_show.dart';
import '../teams/teams_pages.dart' show ApiPage;

/// W06: preview and generate draft fixtures. The engine runs on the server; this screen only displays what it returns.
class DrawPage extends ConsumerStatefulWidget {
  const DrawPage({super.key, required this.seasonId});
  final String seasonId;
  @override
  ConsumerState<DrawPage> createState() => _DrawPageState();
}

class _DrawPageState extends ConsumerState<DrawPage> with ApiPage {
  final _seed = TextEditingController(), _reason = TextEditingController(text: 'Sinh lịch dự thảo');
  Map<String, dynamic>? _plan;
  List<dynamic> _fixtures = [];
  bool _saved = false;
  // P21.K1: knockout only — teams the organizer does not allow to receive a first-round bye (the draw stays random otherwise).
  String? _format; List<Map> _teams = []; int _byes = 0; final Set<String> _noBye = {};
  @override
  void initState() { super.initState(); Future.microtask(() => run(_loadActive)); }
  @override
  void dispose() { _seed.dispose(); _reason.dispose(); super.dispose(); }

  Map<String, dynamic> get _body => {if (_seed.text.trim().isNotEmpty) 'seed': int.tryParse(_seed.text.trim()) ?? -1, 'reason': _reason.text.trim(),
    if (_format == 'KNOCKOUT' && _noBye.isNotEmpty) 'noBye': _noBye.toList()};

  Future<void> _loadActive() async {
    try {
      final o = (await auth.dio.get('seasons/${widget.seasonId}/draws/options')).data as Map;
      _format = o['format'] as String?; _teams = (o['teams'] as List).cast<Map>(); _byes = (o['byes'] as num?)?.toInt() ?? 0;
    } on Exception { /* season not locked yet: the generate button reports why */ }
    try {
      final active = Map<String, dynamic>.from((await auth.dio.get('seasons/${widget.seasonId}/draws/active')).data as Map);
      _fixtures = active['fixtures'] as List; _saved = true;
      _plan = {'seed': active['seed'], 'matches': active['matches'], 'checksum': active['checksum'], 'groups': active['groups'], 'byes': active['byes']};
      _noBye..clear()..addAll(((active['noBye'] as List?) ?? const []).cast<String>());
      if (active['seed'] != null && _seed.text.isEmpty) _seed.text = '${active['seed']}';
    } on Exception { /* no draft yet is a normal state */ }
  }

  static List<MapEntry<Object?, List<Map>>> _byRound(Iterable<Map> fixtures) {
    final m = <Object?, List<Map>>{};
    for (final f in fixtures) { m.putIfAbsent(f['round'], () => []).add(f); }
    return m.entries.toList();
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final rounds = (plan?['rounds_detail'] as List?)?.cast<Map>() ?? const [];
    return Scaffold(
      appBar: PageBar(maxWidth: 900, title: const Text('Chia bảng và cặp đấu (nâng cao)'), leading: BackButton(onPressed: () => context.go('/manage/${widget.seasonId}/schedule'))),
      body: PageBody(maxWidth: 900, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        const SizedBox(height: Space.sm),
        Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Bốc thăm được khi đã chốt đăng ký và khóa điều lệ. Mã bốc thăm được lưu lại để ai cũng kiểm chứng được kết quả.', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(height: Space.md),
        TextField(controller: _seed, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Mã bốc thăm (để trống = ngẫu nhiên)', helperText: 'Cùng mã và cùng danh sách đội cho cùng kết quả')),
        if (_format == 'KNOCKOUT' && _byes > 0) ...[
          const SizedBox(height: Space.md),
          Text('Miễn vòng đầu: ${_teams.length} đội → $_byes đội được bốc thăm miễn vòng 1', style: Theme.of(context).textTheme.titleSmall),
          Text('Đánh dấu các đội KHÔNG được miễn theo yêu cầu của BTC (còn lại vẫn ngẫu nhiên). Cần ít nhất $_byes đội không bị đánh dấu.',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            for (final t in _teams) FilterChip(label: Text('${t['name']}'), selected: _noBye.contains(t['id']), avatar: _noBye.contains(t['id']) ? null : const Icon(Icons.block, size: 16),
              showCheckmark: true, tooltip: 'Không cho ${t['name']} miễn vòng đầu',
              onSelected: busy ? null : (v) => setState(() { v ? _noBye.add(t['id'] as String) : _noBye.remove(t['id']); _plan = null; _saved = false; })),
          ]),
          if (_teams.length - _noBye.length < _byes) Text('Chỉ còn ${_teams.length - _noBye.length} đội được miễn nhưng cần $_byes suất.', style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        const SizedBox(height: Space.md),
        TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Lý do (ghi nhật ký)')),
        const SizedBox(height: 12),
        Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
          OutlinedButton(onPressed: busy ? null : () => run(() async {
            _plan = Map<String, dynamic>.from((await auth.dio.post('seasons/${widget.seasonId}/draws/preview', data: _body)).data as Map); _saved = false; _fixtures = [];
          }), child: const Text('Xem trước')),
          FilledButton(onPressed: busy ? null : () => run(() async {
            final result = Map<String, dynamic>.from((await auth.dio.post('seasons/${widget.seasonId}/draws', data: _body)).data as Map);
            _plan = result; _saved = true; _fixtures = [];
            notice = result['unchanged'] == true ? 'Lịch dự thảo không đổi (cùng mã bốc thăm và danh sách đội).' : 'Đã sinh lịch dự thảo.';
          }), child: const Text('Sinh lịch dự thảo')),
          if (_saved) FilledButton.tonalIcon(onPressed: () => context.go('/manage/${widget.seasonId}/schedule'), icon: const Icon(Icons.calendar_month_outlined), label: const Text('Sang xếp lịch')),
        ]),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(notice!))),
        ]))),
        if (plan != null) ...[
          const SizedBox(height: 16),
          Builder(builder: (context) {
            final summary = '${plan['matches']} trận${plan['rounds'] != null ? ' • ${plan['rounds']} vòng' : ''} • mã bốc thăm ${plan['seed']} ${_saved ? '(đã lưu)' : '(xem trước)'}';
            // Keyed by text so Flutter Web builds a fresh semantics node when it changes.
            final slots = drawSlots(plan, _fixtures.cast<Map>());
            return Wrap(spacing: Space.md, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Semantics(key: ValueKey(summary), container: true, child: Text(summary, style: Theme.of(context).textTheme.titleMedium)),
              if (slots.isNotEmpty) FilledButton.tonalIcon(onPressed: () => showDrawShow(context, title: slots.first.pair ? 'Vòng 1' : 'Chia bảng', slots: slots), icon: const Icon(Icons.celebration_outlined), label: const Text('Xem lễ bốc thăm')),
            ]);
          }),
          if ((plan['perTeam'] as List? ?? const []).isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            for (final t in (plan['perTeam'] as List).cast<Map>()) Chip(avatar: TeamCrest(name: '${t['name']}', size: 22), label: Text('${t['name']}: ${(t['home'] as int) + (t['away'] as int)} trận${(t['rests'] as int) > 0 ? ' · nghỉ ${t['rests']}' : ''}')),
          ])),
          for (final g in (plan['groups'] as List? ?? const []).cast<Map>()) GroupCard(title: 'Bảng ${g['name']}', icon: Icons.grid_view_rounded, subtitle: '${(g['teams'] as List).length} đội', children: [
            Padding(padding: const EdgeInsets.all(Space.md), child: Wrap(spacing: Space.md, runSpacing: Space.sm, children: [
              for (final t in (g['teams'] as List).cast<Map>()) Row(mainAxisSize: MainAxisSize.min, children: [TeamCrest(name: '${t['name']}', size: 24), const SizedBox(width: 6), Text('${t['name']}')]),
            ])),
          ]),
          if ((plan['byes'] as List? ?? const []).isNotEmpty) GroupCard(title: 'Miễn vòng đầu', icon: Icons.fast_forward_rounded, children: [
            for (final b in (plan['byes'] as List).cast<Map>()) ListTile(leading: TeamCrest(name: '${b['name']}', size: 30), title: Text('${b['name']} được bốc thăm miễn vòng đầu (vị trí ${b['seed']}), vào thẳng vòng ${b['entersRound']}')),
          ]),
          for (final r in rounds) GroupCard(
            icon: Icons.sports_soccer_outlined,
            title: r['leg'] != null ? 'Vòng ${r['round']} (lượt ${r['leg']})' : 'Vòng ${r['round']}${r['stage'] == 'GROUP' ? ' – vòng bảng' : r['stage'] != null ? ' – loại trực tiếp' : ''}',
            subtitle: '${(r['matches'] as List).length} trận',
            children: [
              for (final m in (r['matches'] as List).cast<Map>()) FixtureLine(tag: m['label'] as String?, home: '${m['home']['name']}', away: '${m['away']['name']}'),
              for (final t in ((r['rest'] as List?) ?? const []).cast<Map>()) Padding(padding: const EdgeInsets.all(Space.md), child: Row(children: [const Icon(Icons.bedtime_outlined, size: 18), const SizedBox(width: Space.sm), Text('${t['name']} nghỉ vòng này')])),
            ]),
          if (rounds.isEmpty) for (final e in _byRound(_fixtures.cast<Map>().take(200))) GroupCard(icon: Icons.sports_soccer_outlined, title: 'Vòng ${e.key}', subtitle: '${e.value.length} trận', children: [
            for (final f in e.value) FixtureLine(tag: f['label'] as String?, home: '${f['home']['name']}', away: '${f['away']['name']}'),
          ]),
        ],
      ]),
    );
  }
}
