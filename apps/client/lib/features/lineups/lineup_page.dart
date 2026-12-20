import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../teams/teams_pages.dart' show ApiPage, positionLabels;

const _issueText = {
  'STARTERS_TOO_FEW': 'Chưa đủ số cầu thủ xuất phát tối thiểu',
  'STARTERS_TOO_MANY': 'Quá số cầu thủ xuất phát tối đa',
  'SUBSTITUTES_TOO_MANY': 'Quá số cầu thủ dự bị tối đa',
  'DUPLICATE_PLAYER': 'Một cầu thủ xuất hiện hai lần',
  'PLAYER_NOT_IN_TEAM': 'Cầu thủ không thuộc danh sách đã duyệt của đội',
  'PLAYER_NOT_APPROVED': 'Cầu thủ chưa được duyệt hoặc đã rút',
  'PLAYER_SUSPENDED': 'Cầu thủ đang bị treo giò ở trận này',
  'GOALKEEPER_REQUIRED': 'Cần chọn một thủ môn',
  'GOALKEEPER_NOT_STARTER': 'Thủ môn phải nằm trong đội hình xuất phát',
  'CAPTAIN_REQUIRED': 'Cần chọn đội trưởng',
  'CAPTAIN_NOT_IN_LINEUP': 'Đội trưởng phải có trong đội hình',
  'FORMATION_INVALID': 'Sơ đồ không khớp số cầu thủ xuất phát (ví dụ 4-4-2 cho 11 người)',
  'DISCIPLINE_PENDING': 'Kỷ luật của cầu thủ chưa được quyết định',
  'MISSING_LINEUP': 'Chưa nộp đội hình',
};
String issueLabel(Map i) => '${_issueText[i['code']] ?? i['code']}${i['severity'] == 'WARNING' ? ' (cảnh báo)' : ''}';

/// W08: lineup for one team in one match. Eligibility is decided by the server; this form only collects choices.
class LineupPage extends ConsumerStatefulWidget {
  const LineupPage({super.key, required this.matchId, required this.seasonTeamId});
  final String matchId, seasonTeamId;
  @override
  ConsumerState<LineupPage> createState() => _LineupPageState();
}

class _LineupPageState extends ConsumerState<LineupPage> with ApiPage {
  Map<String, dynamic>? _data;
  final Map<String, String> _role = {}; // seasonPlayerId -> 'S' | 'B'
  String? _captain, _goalkeeper;
  final _formation = TextEditingController(), _exception = TextEditingController();
  List<Map> _issues = [];
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { _formation.dispose(); _exception.dispose(); super.dispose(); }
  String get _path => 'matches/${widget.matchId}/lineups/${widget.seasonTeamId}';

  Future<void> _load() async {
    final d = Map<String, dynamic>.from((await auth.dio.get(_path)).data as Map); _data = d;
    final l = d['lineup'] as Map?; _role.clear();
    if (l != null) {
      for (final s in (l['starters'] as List).cast<Map>()) { _role[s['seasonPlayerId'] as String] = 'S'; }
      for (final s in (l['substitutes'] as List)) { _role[s as String] = 'B'; }
      _captain = l['captainId'] as String?; _goalkeeper = l['goalkeeperId'] as String?; _formation.text = (l['formation'] ?? '') as String;
    }
    _issues = (d['issues'] as List).cast<Map>();
  }

  Future<void> _save(bool submit) => run(() async {
    final starters = _role.entries.where((e) => e.value == 'S').map((e) => {'seasonPlayerId': e.key}).toList();
    final r = (await auth.dio.put(_path, data: {'starters': starters, 'substitutes': _role.entries.where((e) => e.value == 'B').map((e) => e.key).toList(), 'captainId': _captain, 'goalkeeperId': _goalkeeper,
      'formation': _formation.text.trim(), 'submit': submit, 'expectedVersion': _data!['version'], if (_exception.text.trim().isNotEmpty) 'exceptionReason': _exception.text.trim()})).data as Map;
    await _load(); notice = submit ? 'Đã nộp đội hình (phiên bản ${r['versionNo']}).' : 'Đã lưu nháp.';
  });

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _when(String? iso) {
    if (iso == null) return '—';
    final d = DateTime.parse(iso).toUtc().add(const Duration(hours: 7));
    return '${_two(d.hour)}:${_two(d.minute)} ${_two(d.day)}/${_two(d.month)}/${d.year}';
  }

  Widget _stat(String value, String label, {bool ok = true}) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Container(width: 120, padding: const EdgeInsets.symmetric(vertical: Space.sm), decoration: BoxDecoration(color: (ok ? c.primaryContainer : c.errorContainer).withValues(alpha: .45), borderRadius: BorderRadius.circular(12)), child: Column(children: [
      Text(value, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: ok ? c.onPrimaryContainer : c.onErrorContainer)),
      Text(label, style: t.bodySmall?.copyWith(color: ok ? c.onPrimaryContainer : c.onErrorContainer)),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final d = _data; final roster = ((d?['roster'] as List?) ?? const []).cast<Map>().toList()
      ..sort((a, b) => ((a['shirtNo'] as num?) ?? 999).compareTo((b['shirtNo'] as num?) ?? 999));
    final l = d?['lineup'] as Map?;
    final locked = l?['locked'] == true; final organizer = d?['viewer'] == 'organizer';
    final starters = _role.values.where((v) => v == 'S').length, subs = _role.values.where((v) => v == 'B').length;
    final c = Theme.of(context).colorScheme;
    final limits = (d?['limits'] as Map?) ?? const {};
    final min = (limits['startersMin'] as num?) ?? 0, max = (limits['startersMax'] as num?) ?? 99;
    return Scaffold(
      appBar: PageBar(maxWidth: 1000, title: const Text('Đội hình trận đấu'), leading: BackButton(onPressed: () => goBack(context, '/dashboard'))),
      body: PageBody(maxWidth: 1000, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(12)), child: Text(notice!)))),
        if (d != null) ...[
          const SizedBox(height: Space.sm),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (l == null) const StatusBadge('Chưa có đội hình', icon: Icons.edit_note)
              else StatusBadge('Phiên bản ${l['versionNo']} · ${l['submitted'] == true ? 'đã nộp' : 'nháp'}', tone: l['submitted'] == true ? BadgeTone.success : BadgeTone.warning, icon: Icons.description_outlined),
              if (locked) const StatusBadge('Đã khóa', tone: BadgeTone.success, icon: Icons.lock_outline),
              if (l?['late'] == true) const StatusBadge('Nộp muộn', tone: BadgeTone.danger),
            ]),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.lg, runSpacing: Space.xs, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.sports_soccer_outlined, size: 18, color: c.onSurfaceVariant), const SizedBox(width: 6), Text('Bóng lăn: ${_when(d['kickoff'] as String?)}')]),
              Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.timer_outlined, size: 18, color: c.error), const SizedBox(width: 6), Text('Hạn nộp: ${_when(d['deadline'] as String?)}', style: TextStyle(color: c.error, fontWeight: FontWeight.w600))]),
            ]),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
              _stat('$starters', 'Xuất phát ($min–$max)', ok: starters >= min && starters <= max),
              _stat('$subs', 'Dự bị${limits['substitutesMax'] != null ? ' (≤ ${limits['substitutesMax']})' : ''}', ok: limits['substitutesMax'] == null || subs <= (limits['substitutesMax'] as num)),
              _stat(_goalkeeper == null ? '—' : '✓', 'Thủ môn', ok: _goalkeeper != null),
              _stat(_captain == null ? '—' : '✓', 'Đội trưởng', ok: _captain != null),
            ]),
          ]))),
          SectionHeader('Danh sách (${roster.length})', subtitle: 'Chọn Xuất phát/Dự bị cho từng cầu thủ; bấm găng để chọn thủ môn, ngôi sao để chọn đội trưởng. Biểu tượng trước nút chọn là tình trạng tham gia (bấm để ghi thay cầu thủ).'),
          Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Wrap(spacing: Space.sm, children: [
            StatusBadge('Có mặt: ${roster.where((p) => p['availability'] == 'AVAILABLE').length}', tone: BadgeTone.success),
            StatusBadge('Vắng: ${roster.where((p) => p['availability'] == 'UNAVAILABLE').length}', tone: BadgeTone.danger),
            StatusBadge('Chưa chắc: ${roster.where((p) => p['availability'] == 'MAYBE').length}', tone: BadgeTone.warning),
            StatusBadge('Chưa báo: ${roster.where((p) => p['availability'] == null).length}'),
          ])),
          Card(child: Column(children: [for (final (i, p) in roster.indexed) ...[if (i > 0) Divider(height: 1, color: c.outlineVariant.withValues(alpha: .5)), _row(p, locked)]])),
          const SizedBox(height: Space.lg),
          // P22.46: stacked on phones so neither label is cut.
          if (MediaQuery.sizeOf(context).width < 560) Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Space.md, children: [
            TextField(controller: _formation, enabled: !locked, decoration: const InputDecoration(labelText: 'Sơ đồ (ví dụ 4-4-2)')),
            if (organizer) TextField(controller: _exception, enabled: !locked, decoration: const InputDecoration(labelText: 'Lý do nộp muộn (chỉ BTC)')),
          ]) else Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: TextField(controller: _formation, enabled: !locked, decoration: const InputDecoration(labelText: 'Sơ đồ (ví dụ 4-4-2)'))),
            if (organizer) const SizedBox(width: Space.md),
            if (organizer) Expanded(child: TextField(controller: _exception, enabled: !locked, decoration: const InputDecoration(labelText: 'Lý do nộp muộn (chỉ BTC)'))),
          ]),
          if (_issues.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.md), child: Container(padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: c.errorContainer.withValues(alpha: .5), borderRadius: BorderRadius.circular(12)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final i in _issues) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.warning_amber_rounded, size: 18, color: c.error), const SizedBox(width: 6),
              Expanded(child: Text('${issueLabel(i)}${i['playerId'] != null ? ': ${roster.where((p) => p['id'] == i['playerId']).map((p) => p['name']).join()}' : ''}', style: TextStyle(color: c.onErrorContainer))),
            ])),
          ]))),
          const SizedBox(height: Space.lg),
          Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            FilledButton.icon(onPressed: busy || locked ? null : () => _save(true), icon: const Icon(Icons.send_rounded), label: const Text('Nộp đội hình')),
            OutlinedButton(onPressed: busy || locked ? null : () => _save(false), child: const Text('Lưu nháp')),
            OutlinedButton(onPressed: busy ? null : () => run(() async { final r = (await auth.dio.post('$_path/recheck')).data as Map; _issues = (r['issues'] as List).cast<Map>(); notice = r['ready'] == true ? 'Đội hình đủ điều kiện.' : 'Đội hình chưa đủ điều kiện.'; }), child: const Text('Kiểm tra lại')),
            if (organizer) TextButton(onPressed: busy || locked ? null : () async { if (await confirmAction(context, 'Khóa đội hình hai đội?', detail: 'Sau khi khóa, hai đội không tự sửa đội hình được nữa.', action: 'Khóa đội hình') && mounted) await run(() async { await auth.dio.post('matches/${widget.matchId}/lineups/lock'); await _load(); notice = 'Đã khóa đội hình hai đội.'; }); }, child: const Text('Khóa đội hình (BTC)')),
          ]),
          const SizedBox(height: Space.lg),
        ],
      ]),
    );
  }

  static const _avail = {'AVAILABLE': ('Có mặt', Icons.check_circle, Colors.green), 'UNAVAILABLE': ('Vắng', Icons.cancel, Colors.red), 'MAYBE': ('Chưa chắc', Icons.help, Colors.orange)};

  /// P21.U5: availability marker; the manager can record it for the player (the player can answer from "Lịch của tôi" when their account is linked).
  Widget _availability(Map p, bool locked) {
    final a = _avail[p['availability']];
    final tip = a == null ? 'Tham gia: chưa báo' : 'Tham gia: ${a.$1}${p['selfReported'] == true ? ' (cầu thủ tự báo)' : ''}${p['availabilityNote'] != null ? ' – ${p['availabilityNote']}' : ''}';
    return PopupMenuButton<String>(tooltip: tip, enabled: !locked && !busy,
      icon: Icon(a?.$2 ?? Icons.radio_button_unchecked, color: a?.$3 ?? Theme.of(context).colorScheme.outline),
      onSelected: (v) => run(() async { await auth.dio.put('$_path/availability', data: {'seasonPlayerId': p['id'], 'status': v}); await _load(); notice = 'Đã ghi tình trạng tham gia của ${p['name']}.'; }),
      itemBuilder: (_) => [for (final e in _avail.entries) PopupMenuItem(value: e.key, child: Row(children: [Icon(e.value.$2, color: e.value.$3), const SizedBox(width: Space.sm), Text(e.value.$1)]))]);
  }

  Widget _row(Map p, bool locked) {
    final id = p['id'] as String; final blocked = p['eligibility'] != 'APPROVED' || p['suspended'] == true;
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final role = _role[id] ?? '-';
    final meta = [
      if (p['position'] != null) positionLabels[p['position']] ?? '${p['position']}',
      if (blocked) p['suspended'] == true ? 'treo giò' : 'không đủ điều kiện',
      if (p['pendingDiscipline'] == true) 'kỷ luật chờ quyết định',
      if (_goalkeeper == id) 'Thủ môn',
      if (_captain == id) 'Đội trưởng',
    ].join(' · ');
    void setRole(String v) => setState(() { if (v == '-') { _role.remove(id); } else { _role[id] = v; } if (_role[id] != 'S' && _goalkeeper == id) _goalkeeper = null; if (!_role.containsKey(id) && _captain == id) _captain = null; });
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final choice = SegmentedButton<String>(
      showSelectedIcon: false,
      style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      segments: const [ButtonSegment(value: 'S', label: Text('Xuất phát')), ButtonSegment(value: 'B', label: Text('Dự bị')), ButtonSegment(value: '-', label: Text('Không'))],
      selected: {role},
      onSelectionChanged: locked ? null : (v) => setRole(v.first),
    );
    final line = Row(children: [
      Container(width: 40, height: 40, alignment: Alignment.center, decoration: BoxDecoration(color: blocked ? c.surfaceContainerHighest : c.primaryContainer, shape: BoxShape.circle),
        child: Text('${p['shirtNo']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: blocked ? c.onSurfaceVariant : c.onPrimaryContainer))),
      const SizedBox(width: Space.md),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: blocked ? c.onSurfaceVariant : null)),
        if (meta.isNotEmpty) Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: blocked ? c.error : c.onSurfaceVariant)),
      ])),
      _availability(p, locked),
      const SizedBox(width: Space.xs),
      if (!phone) ...[choice, const SizedBox(width: Space.xs)],
      IconButton(tooltip: 'Thủ môn', isSelected: _goalkeeper == id, icon: Icon(_goalkeeper == id ? Icons.sports_handball : Icons.sports_handball_outlined, color: _goalkeeper == id ? c.primary : null), onPressed: locked || role != 'S' ? null : () => setState(() => _goalkeeper = id)),
      IconButton(tooltip: 'Đội trưởng', isSelected: _captain == id, icon: Icon(_captain == id ? Icons.star : Icons.star_border, color: _captain == id ? Colors.amber.shade700 : null), onPressed: locked || role == '-' ? null : () => setState(() => _captain = id)),
    ]);
    // On a phone the choice needs its own line: next to it the name had no room left and the last buttons fell off the card.
    return Container(color: role == 'S' ? c.primaryContainer.withValues(alpha: .18) : null, padding: EdgeInsets.fromLTRB(Space.md, Space.sm, phone ? Space.xs : Space.md, Space.sm),
      child: !phone ? line : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [line, const SizedBox(height: Space.xs), Padding(padding: const EdgeInsets.only(right: Space.sm), child: choice)]));
  }
}
