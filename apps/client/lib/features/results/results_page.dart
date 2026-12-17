import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../teams/teams_pages.dart' show ApiPage;
import '../exports/export_actions.dart';
import '../../shared/ui/ui.dart';

const _statusText = {'LIVE': 'Đang diễn ra', 'FINISHED': 'Chờ biên bản', 'SUBMITTED': 'Chờ duyệt', 'CONFIRMED': 'Đã duyệt'};
const _decisionText = {'PROPOSED': 'Đề xuất', 'APPROVED': 'Đã duyệt', 'REJECTED': 'Từ chối', 'REVOKED': 'Thu hồi', 'REVIEW_REQUIRED': 'Cần xem lại'};
const _reasonText = {'YELLOW_ACCUMULATION': 'Tích lũy thẻ vàng', 'SECOND_YELLOW': 'Hai thẻ vàng trong một trận', 'RED_CARD': 'Thẻ đỏ trực tiếp'};
String statusLabel(String s) => _statusText[s] ?? s;
String decisionLabel(String s) => _decisionText[s] ?? s;

/// W10/W14: organizer confirms or returns referee reports, reopens results and decides suspensions. Official data is produced only by the server.
class ResultsPage extends ConsumerStatefulWidget {
  const ResultsPage({super.key, required this.seasonId});
  final String seasonId;
  @override
  ConsumerState<ResultsPage> createState() => _ResultsPageState();
}

class _ResultsPageState extends ConsumerState<ResultsPage> with ApiPage {
  List<Map> _matches = [], _decisions = [], _appeals = [];
  // Filters of the match list; '' = every status. The first load opens on the reports waiting for approval when there are any.
  String? _status, _team; int? _round; int _shown = _page, _shownDecisions = _page;
  static const _page = 10;
  static const _order = ['SUBMITTED', 'FINISHED', 'LIVE', 'CONFIRMED'];
  Map? _single; // season-level one-person approval exception, set by the season's organizers (P21.U6)
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  Future<void> _load() async {
    final results = (await auth.dio.get('seasons/${widget.seasonId}/results')).data as Map;
    _matches = (results['matches'] as List).cast<Map>(); _single = results['singleApprover'] as Map?;
    _status ??= _matches.any((m) => m['status'] == 'SUBMITTED') ? 'SUBMITTED' : '';
    final discipline = (await auth.dio.get('seasons/${widget.seasonId}/discipline')).data as Map;
    _decisions = [...(discipline['decisions'] as List).cast<Map>().where(_undecided), ...(discipline['decisions'] as List).cast<Map>().where((d) => !_undecided(d))];
    _appeals = ((discipline['appeals'] as List?) ?? const []).cast<Map>(); // same response; shown read-only (P20)
  }
  static bool _undecided(Map d) => const {'PROPOSED', 'REVIEW_REQUIRED'}.contains(d['status']);
  Future<void> _act(Future<void> Function() f, String done) => run(() async { await f(); await _load(); notice = done; });

  Future<void> _toggleSingle(bool on) async {
    final ctl = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(on ? 'Bật ngoại lệ duyệt một người?' : 'Tắt ngoại lệ duyệt một người?'),
      content: TextField(controller: ctl, autofocus: true, maxLength: 500, onChanged: (_) => set(() {}), decoration: InputDecoration(labelText: 'Lý do (ghi vào nhật ký)', hintText: on ? 'Ví dụ: BTC chỉ có một người' : 'Ví dụ: đã có thêm người duyệt')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')), FilledButton(onPressed: ctl.text.trim().length < 5 ? null : () => Navigator.pop(ctx, true), child: const Text('Xác nhận'))])));
    final reason = ctl.text.trim(); ctl.dispose();
    if (ok != true) return;
    await _act(() async { await auth.dio.post('seasons/${widget.seasonId}/single-approver', data: {'enabled': on, 'reason': reason}); }, on ? 'Đã bật ngoại lệ duyệt một người.' : 'Đã tắt ngoại lệ duyệt một người.');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final shown = [for (final m in _matches) if ((_status ?? '').isEmpty || m['status'] == _status) if (_round == null || m['round'] == _round) if (_team == null || m['home'] == _team || m['away'] == _team) m]
      ..sort((a, b) { final s = _order.indexOf('${a['status']}') - _order.indexOf('${b['status']}'); return s != 0 ? s : (b['round'] as int? ?? 0) - (a['round'] as int? ?? 0); });
    final pending = _matches.where((m) => m['status'] == 'SUBMITTED').length;
    return Scaffold(
      appBar: PageBar(maxWidth: 1000, title: const Text('Duyệt kết quả và kỷ luật'), leading: BackButton(onPressed: () => context.go('/manage/${widget.seasonId}'))),
      body: PageBody(maxWidth: 1000, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(12)), child: Text(notice!)))),
        // P21.U6: BTC of the season turns the one-person approval exception on/off (owner decision; was admin-only per SRS §3.3).
        Padding(padding: const EdgeInsets.only(top: Space.sm), child: Container(padding: const EdgeInsets.all(Space.md),
          decoration: BoxDecoration(color: _single?['enabled'] == true ? c.tertiaryContainer : c.surfaceContainer, borderRadius: BorderRadius.circular(12)),
          child: LayoutBuilder(builder: (context, box) {
            final button = _single?['enabled'] == true
              ? OutlinedButton(onPressed: busy ? null : () => _toggleSingle(false), child: const Text('Tắt ngoại lệ'))
              : FilledButton.tonal(onPressed: busy ? null : () => _toggleSingle(true), child: const Text('Bật ngoại lệ'));
            final text = Row(children: [Icon(_single?['enabled'] == true ? Icons.person_outline : Icons.people_outline), const SizedBox(width: Space.sm),
            Expanded(child: Text(_single?['enabled'] == true
              ? 'Đang bật ngoại lệ duyệt một người: người lập biên bản được tự xác nhận; kết quả được gắn nhãn công khai. Lý do: ${_single?['reason']}'
              : 'Mặc định cần hai người: người gửi biên bản không tự xác nhận kết quả. BTC ít người có thể bật ngoại lệ (cần lý do, ghi nhật ký).')),
            ]);
            return box.maxWidth >= 560 ? Row(children: [Expanded(child: text), const SizedBox(width: Space.sm), button])
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [text, const SizedBox(height: Space.sm), Align(alignment: Alignment.centerRight, child: button)]); // phones: full-width text, button underneath
          }))),
        SectionHeader('Trận (${_matches.length})', subtitle: pending > 0 ? '$pending biên bản chờ duyệt' : 'Không có biên bản chờ duyệt'),
        if (!busy && _matches.isEmpty) const Card(child: EmptyState(icon: Icons.fact_check_outlined, message: 'Chưa có trận nào cần xử lý.')),
        if (_matches.isNotEmpty) _filters(),
        if (_matches.isNotEmpty && shown.isEmpty) Card(child: EmptyState(icon: Icons.task_alt, message: _status == 'SUBMITTED' && _round == null && _team == null ? 'Không còn biên bản chờ duyệt.' : 'Không có trận nào khớp bộ lọc.',
          action: OutlinedButton(onPressed: () => setState(() { _status = ''; _round = null; _team = null; _shown = _page; }), child: const Text('Xem tất cả trận')))),
        if (shown.isNotEmpty) Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, m) in shown.take(_shown).indexed) ...[if (i > 0) const Divider(height: 1), _match(m)]])),
        if (shown.length > _shown) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Center(child: TextButton.icon(onPressed: () => setState(() => _shown += 20), icon: const Icon(Icons.expand_more), label: Text('Xem thêm (còn ${shown.length - _shown} trận)')))),
        SectionHeader('Kỷ luật (${_decisions.length})', subtitle: 'Án đề xuất từ thẻ phạt; BTC duyệt hoặc từ chối.'),
        if (!busy && _decisions.isEmpty) const Card(child: EmptyState(icon: Icons.style_outlined, message: 'Chưa có án kỷ luật.')),
        if (_decisions.isNotEmpty) Card(child: Column(children: [for (final (i, d) in _decisions.take(_shownDecisions).indexed) ...[
          if (i > 0) const Divider(),
          Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              TeamCrest(name: '${d['team']}', size: 24), const SizedBox(width: Space.sm),
              Expanded(child: Text('${d['player']} (${d['team']})', style: t.titleSmall)),
              StatusBadge(decisionLabel(d['status'] as String), tone: d['status'] == 'APPROVED' ? BadgeTone.success : d['status'] == 'REJECTED' || d['status'] == 'REVOKED' ? BadgeTone.neutral : BadgeTone.warning),
            ]),
            Padding(padding: const EdgeInsets.only(left: 32), child: Text('${_reasonText[d['reason']] ?? d['reason']} • ${d['games'] ?? '-'} trận • đã chấp hành ${d['served']}', style: t.bodySmall)),
            if (['PROPOSED', 'REVIEW_REQUIRED'].contains(d['status'])) Padding(padding: const EdgeInsets.only(left: 32, top: Space.sm), child: Wrap(spacing: Space.sm, children: [
              FilledButton(onPressed: busy ? null : () => _act(() async { await auth.dio.post('seasons/${widget.seasonId}/discipline/${d['id']}/decide', data: {'action': 'APPROVE', 'games': d['games'] ?? 1, 'reason': 'BTC duyệt án đình chỉ', 'expectedVersion': d['version']}); }, 'Đã duyệt án.'), child: const Text('Duyệt án')),
              TextButton(onPressed: busy ? null : () => _act(() async { await auth.dio.post('seasons/${widget.seasonId}/discipline/${d['id']}/decide', data: {'action': 'REJECT', 'reason': 'BTC không áp dụng án', 'expectedVersion': d['version']}); }, 'Đã từ chối án.'), child: const Text('Từ chối')),
            ])),
          ])),
        ]])),
        if (_decisions.length > _shownDecisions) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Center(child: TextButton.icon(onPressed: () => setState(() => _shownDecisions += 20), icon: const Icon(Icons.expand_more), label: Text('Xem thêm (còn ${_decisions.length - _shownDecisions} án)')))),
        if (_appeals.isNotEmpty) ...[
          SectionHeader('Khiếu nại (${_appeals.length})', subtitle: 'Chỉ xem trên giao diện này; chưa có nút quyết định khiếu nại.'),
          Card(child: Column(children: [for (final (i, a) in _appeals.indexed) ...[
            if (i > 0) const Divider(),
            ListTile(
              leading: Icon(Icons.gavel_outlined, color: c.primary),
              title: Text('${a['body'] ?? ''}', maxLines: 3, overflow: TextOverflow.ellipsis),
              subtitle: Text([if (a['deadline'] != null) 'Hạn xử lý ${dayLabel(a['deadline'])}', if ((a['decision'] ?? '').toString().isNotEmpty) 'Quyết định: ${a['decision']}'].join(' • ')),
              trailing: StatusBadge(_appealStatus[a['status']] ?? '${a['status']}', tone: switch (a['status']) { 'ACCEPTED' => BadgeTone.success, 'REJECTED' => BadgeTone.neutral, _ => BadgeTone.warning }),
            ),
          ]])),
        ],
      ]),
    );
  }

  Widget _filters() {
    final count = {for (final s in _order) s: _matches.where((m) => m['status'] == s).length};
    final rounds = {for (final m in _matches) if (m['round'] is int) m['round'] as int}.toList()..sort();
    final teams = {for (final m in _matches) for (final s in const ['home', 'away']) if ('${m[s] ?? ''}'.isNotEmpty) '${m[s]}'}.toList()..sort();
    InputDecoration deco(String label, IconData icon) => InputDecoration(labelText: label, prefixIcon: Icon(icon), contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12));
    final round = DropdownButtonFormField<int?>(key: ValueKey('round-$_round'), initialValue: _round, isExpanded: true, menuMaxHeight: 420, decoration: deco('Vòng', Icons.format_list_numbered),
      items: [const DropdownMenuItem(value: null, child: Text('Tất cả vòng')), for (final r in rounds) DropdownMenuItem(value: r, child: Text('Vòng $r'))], onChanged: (v) => setState(() { _round = v; _shown = _page; }));
    final team = DropdownButtonFormField<String?>(key: ValueKey('team-$_team'), initialValue: _team, isExpanded: true, menuMaxHeight: 420, decoration: deco('Đội', Icons.shield_outlined),
      items: [const DropdownMenuItem(value: null, child: Text('Tất cả đội')), for (final x in teams) DropdownMenuItem(value: x, child: Text(x, overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() { _team = v; _shown = _page; }));
    return Padding(padding: const EdgeInsets.only(bottom: Space.md), child: LayoutBuilder(builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
        ChoiceChip(label: Text('Tất cả (${_matches.length})'), selected: (_status ?? '').isEmpty, onSelected: (_) => setState(() { _status = ''; _shown = _page; })),
        for (final s in _order) if (s == 'SUBMITTED' || count[s]! > 0) ChoiceChip(label: Text('${statusLabel(s)} (${count[s]})'), selected: _status == s, onSelected: (_) => setState(() { _status = s; _shown = _page; })),
      ]),
      const SizedBox(height: Space.md),
      if (box.maxWidth >= 480) Row(children: [Expanded(child: round), const SizedBox(width: Space.md), Expanded(child: team)]) else ...[round, const SizedBox(height: Space.sm), team],
    ])));
  }

  /// One match: both teams with the confirmed (or reported) score, and the actions its state allows.
  Widget _match(Map m) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final official = m['official'] as Map?; final body = (m['report'] as Map?)?['body'] as Map?; final reported = body?['score'] as Map?;
    int? goals(String side) {
      if (official != null) return official[side] as int?;
      final r = (reported?['regular'] as Map?)?[side] as int?; return r == null ? null : r + (((reported?['extra'] as Map?)?[side] as int?) ?? 0);
    }
    final shootout = (official != null ? official['shootout'] : reported?['shootout']) as Map?;
    Widget team(String side) { final name = '${m[side] ?? ''}'; final g = goals(side); return Row(children: [
      name.isEmpty ? Icon(Icons.help_outline, size: 26, color: c.onSurfaceVariant) : TeamCrest(name: name, size: 26), const SizedBox(width: 10),
      Expanded(child: Text(name.isEmpty ? 'Chưa xác định' : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall)), const SizedBox(width: Space.sm),
      Text(g == null ? '–' : '$g', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()]))]); }
    final note = [if (m['report'] != null) 'Biên bản v${(m['report'] as Map)['versionNo']}', if (shootout != null) 'Luân lưu ${shootout['home']}–${shootout['away']}', if (official?['administrative'] == true) 'Xử hành chính', if ('${body?['notes'] ?? ''}'.isNotEmpty) 'Ghi chú: ${body!['notes']}'].join(' · ');
    final head = [
      Text('Vòng ${m['round']}${m['label'] != null ? ' · ${m['label']}' : ''}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
      StatusBadge(statusLabel(m['status'] as String), tone: StatusBadge.toneForMatch(m['status'] as String?)),
      if (m['singleApprover'] == true) const StatusBadge(singleApproverLabel, tone: BadgeTone.warning, icon: Icons.person_outline),
    ];
    final teams = Semantics(label: '${m['home']} – ${m['away']}${goals('home') == null ? '' : ', ${goals('home')} – ${goals('away')}'}', excludeSemantics: true, child: Column(children: [team('home'), const SizedBox(height: 6), team('away')]));
    final actions = Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (m['status'] == 'SUBMITTED') ...[
        FilledButton(onPressed: busy ? null : () => _act(() async { await auth.dio.post('matches/${m['id']}/confirm', data: {'reportId': (m['report'] as Map)['id']}); }, 'Đã duyệt; bảng xếp hạng chính thức đã cập nhật.'), child: const Text('Duyệt')),
        OutlinedButton(onPressed: busy ? null : () => _act(() async { await auth.dio.post('matches/${m['id']}/report/return', data: {'reportId': (m['report'] as Map)['id'], 'reason': 'Cần trọng tài kiểm tra lại biên bản'}); }, 'Đã trả biên bản.'), child: const Text('Trả lại')),
      ],
      if (m['status'] == 'CONFIRMED') OutlinedButton(onPressed: busy ? null : () => _act(() async { await auth.dio.post('matches/${m['id']}/reopen', data: {'reason': 'BTC mở lại để hiệu chỉnh kết quả'}); }, 'Đã mở lại kết quả; bảng xếp hạng đã tính lại.'), child: const Text('Mở lại')),
      if (m['status'] == 'LIVE' || m['status'] == 'FINISHED') TextButton(onPressed: () => context.go('/matches/${m['id']}/live'), child: const Text('Điều hành')),
      ExportButtons(label: 'Biên bản', kind: 'report', path: 'seasons/${widget.seasonId}/export/matches/${m['id']}/report'),
    ]);
    final noteText = Text(note, maxLines: 3, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant));
    return Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: 12), child: LayoutBuilder(builder: (context, box) => box.maxWidth >= 760
      ? Row(children: [
          SizedBox(width: 130, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final (i, w) in head.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 4), child: w)])),
          const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [teams, if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: noteText)])),
          const SizedBox(width: Space.xl), SizedBox(width: 330, child: actions)])
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: Space.sm, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: head), const SizedBox(height: Space.sm),
          teams, if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: noteText), const SizedBox(height: Space.sm), actions])));
  }
}

const _appealStatus = {'OPEN': 'Mới nộp', 'IN_REVIEW': 'Đang xem xét', 'ACCEPTED': 'Chấp nhận', 'REJECTED': 'Bác bỏ'};
