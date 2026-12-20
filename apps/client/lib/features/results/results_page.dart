import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../teams/teams_pages.dart' show ApiPage;
import '../exports/export_actions.dart';
import '../../shared/ui/ui.dart';

const _statusText = {'DRAFT': 'Chưa xếp lịch', 'SCHEDULED': 'Đã xếp lịch', 'POSTPONED': 'Tạm hoãn', 'LIVE': 'Đang diễn ra', 'FINISHED': 'Chờ biên bản', 'SUBMITTED': 'Chờ duyệt', 'CONFIRMED': 'Đã duyệt'};
const _decisionText = {'PROPOSED': 'Đề xuất', 'APPROVED': 'Đã duyệt', 'REJECTED': 'Từ chối', 'REVOKED': 'Thu hồi', 'REVIEW_REQUIRED': 'Cần xem lại'};
const _reasonText = {'YELLOW_ACCUMULATION': 'Tích lũy thẻ vàng', 'SECOND_YELLOW': 'Hai thẻ vàng trong một trận', 'RED_CARD': 'Thẻ đỏ trực tiếp'};
String statusLabel(String s) => _statusText[s] ?? 'Chưa rõ trạng thái';
String decisionLabel(String s) => _decisionText[s] ?? 'Chưa rõ trạng thái';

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
  static const _order = ['SUBMITTED', 'FINISHED', 'LIVE', 'CONFIRMED', 'SCHEDULED', 'POSTPONED', 'DRAFT'];
  Map? _single; // season-level one-person approval exception, set by the season's organizers (P21.U6)
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  bool _organizer = false, _viewResults = false;
  String get _season => 'seasons/${widget.seasonId}';

  Future<void> _load() async {
    final discipline = (await auth.dio.get('$_season/discipline')).data as Map;
    _organizer = discipline['organizer'] == true;
    _viewResults = discipline['viewResults'] == true;
    final decisions = (discipline['decisions'] as List).cast<Map>();
    _decisions = [...decisions.where(_undecided), ...decisions.where((d) => !_undecided(d))];
    _appeals = ((discipline['appeals'] as List?) ?? const []).cast<Map>();
    if (!_viewResults) { _matches = []; _single = null; return; }
    final results = (await auth.dio.get('$_season/results')).data as Map;
    _matches = (results['matches'] as List).cast<Map>();
    _single = results['singleApprover'] as Map?;
    _status ??= _matches.any((m) => m['status'] == 'SUBMITTED') ? 'SUBMITTED' : '';
  }

  Future<void> _post(String path, Map<String, dynamic> data, String done) => run(() async {
    await auth.dio.post(path, data: data);
    await _load();
    if (mounted) showDone(context, done);
  });

  Future<void> _toggleSingle(bool on) async {
    final reason = await askReason(context, on ? 'Bật ngoại lệ duyệt một người?' : 'Tắt ngoại lệ duyệt một người?',
      minLength: 5, maxLength: 500, hint: 'Ít nhất 5 ký tự');
    if (!mounted || reason == null) return;
    await _post('$_season/single-approver', {'enabled': on, 'reason': reason},
      on ? 'Đã bật ngoại lệ duyệt một người.' : 'Đã tắt ngoại lệ duyệt một người.');
  }

  Future<void> _result(Map m, String score, String action) async {
    final path = "matches/${m['id']}/$action";
    if (action == 'confirm') {
      if (!await confirmAction(context, 'Duyệt biên bản?', action: 'Duyệt',
        detail: '$score\nKết quả sẽ được công bố và dùng để cập nhật bảng xếp hạng, nhánh đấu.') || !mounted) { return; }
      await _post(path, {'reportId': m['report']['id']}, 'Đã duyệt kết quả.');
      return;
    }
    final reopen = action == 'reopen';
    final reason = await askReason(context, reopen ? 'Mở lại kết quả chính thức?' : 'Trả lại biên bản?',
      detail: reopen ? '$score\nKết quả sẽ bị gỡ khỏi bảng xếp hạng. Các suất đi tiếp liên quan sẽ được xét lại.'
        : '$score\nTrọng tài cần sửa và gửi lại. Bảng xếp hạng và nhánh đấu chưa thay đổi.',
      action: reopen ? 'Mở lại' : 'Trả lại');
    if (!mounted || reason == null) return;
    await _post(path, {'reason': reason, if (!reopen) 'reportId': m['report']['id']},
      reopen ? 'Đã mở lại kết quả.' : 'Đã trả biên bản.');
  }

  Future<void> _admin(Map m) async {
    var kind = 'FORFEIT', loser = 'home', home = '0', away = '3', reason = '';
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final h = int.tryParse(home), a = int.tryParse(away);
      final valid = h != null && a != null && h >= 0 && a >= 0 && h <= 20 && a <= 20 && (loser == 'home' ? h < a : h > a);
      return AlertDialog(scrollable: true, title: const Text('Xử lý hành chính'),
        content: Column(mainAxisSize: MainAxisSize.min, spacing: Space.md, children: [
          DropdownButtonFormField<String>(initialValue: kind, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Quyết định'),
            items: const [DropdownMenuItem(value: 'FORFEIT', child: Text('Xử thua')),
              DropdownMenuItem(value: 'WITHDRAWAL', child: Text('Rút lui'))],
            onChanged: (v) => set(() => kind = v!)),
          DropdownButtonFormField<String>(initialValue: loser, isExpanded: true,
            decoration: InputDecoration(labelText: kind == 'FORFEIT' ? 'Đội bị xử thua' : 'Đội rút lui'),
            items: [for (final s in ['home', 'away']) DropdownMenuItem(value: s, child: Text('${m[s]}'))],
            onChanged: (v) => set(() {
              if (v != loser) { loser = v!; (home, away) = (away, home); }
            })),
          for (final s in ['home', 'away']) TextFormField(key: ValueKey('$loser-$s'),
            initialValue: s == 'home' ? home : away, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'Số bàn của ${m[s]}'),
            onChanged: (v) => set(() { if (s == 'home') { home = v; } else { away = v; } })),
          if (!valid) const Text('Nhập 0–20 bàn mỗi đội. Đội thua phải có ít bàn hơn.'),
          TextField(maxLength: 300, decoration: const InputDecoration(labelText: 'Lý do (ít nhất 3 ký tự)'),
            onChanged: (v) => set(() => reason = v.trim())),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
          FilledButton(onPressed: valid && reason.length >= 3 ? () => Navigator.pop(ctx, true) : null, child: const Text('Tiếp tục')),
        ]);
    }));
    if (!mounted || ok != true) return;
    if (!await confirmAction(context, 'Công bố kết quả hành chính?',
      detail: "${kind == 'FORFEIT' ? 'Xử thua' : 'Rút lui'}: ${m[loser]}\n${m['home']} $home – $away ${m['away']}\n$reason\nBảng xếp hạng và nhánh đấu sẽ được cập nhật.",
      action: 'Công bố', danger: true) || !mounted) { return; }
    await _post("matches/${m['id']}/administrative", {'kind': kind, 'reason': reason,
      'winnerSeasonTeamId': m[loser == 'home' ? 'awayTeamId' : 'homeTeamId'],
      'decisionHome': int.parse(home), 'decisionAway': int.parse(away)}, 'Đã công bố kết quả hành chính.');
  }

  Future<void> _discipline(Map d, String action) async {
    final detail = "${d['player']} · ${d['team']}";
    final appeal = action == 'APPEAL';
    var games = "${d['games'] ?? 1}";
    String? reason;
    if (action == 'APPROVE') {
      var note = '';
      reason = await showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final n = int.tryParse(games);
        return AlertDialog(scrollable: true, title: const Text('Duyệt án'), content: Column(
          mainAxisSize: MainAxisSize.min, spacing: Space.md, children: [
            Text(detail),
            TextFormField(initialValue: games, keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Số trận treo giò (1–20)'), onChanged: (v) => set(() => games = v)),
            TextField(maxLength: 300, decoration: const InputDecoration(labelText: 'Lý do (ít nhất 3 ký tự)'),
              onChanged: (v) => set(() => note = v.trim())),
          ]), actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
            FilledButton(onPressed: n != null && n >= 1 && n <= 20 && note.length >= 3
              ? () => Navigator.pop(ctx, note) : null, child: const Text('Duyệt án')),
          ]);
      }));
    } else {
      final title = appeal ? 'Gửi khiếu nại' : action == 'REVOKE' ? 'Thu hồi án' : 'Từ chối án';
      reason = await askReason(context, title, detail: detail, action: title, maxLength: appeal ? 2000 : 300);
    }
    if (!mounted || reason == null) return;
    if (appeal) {
      await _post('$_season/appeals', {'disciplineId': d['id'], 'body': reason}, 'Đã gửi khiếu nại.');
    } else {
      await _post("$_season/discipline/${d['id']}/decide", {'action': action, 'reason': reason,
        if (action == 'APPROVE') 'games': int.parse(games), 'expectedVersion': d['version']}, 'Đã cập nhật án kỷ luật.');
    }
  }

  Future<void> _decideAppeal(Map a, bool accept) async {
    final action = accept ? 'Chấp nhận' : 'Bác bỏ';
    final reason = await askReason(context, '$action khiếu nại?', action: action,
      detail: accept ? "${a['body']}\nÁn kỷ luật còn hiệu lực sẽ được thu hồi." : "${a['body']}");
    if (reason == null || !mounted) { return; }
    await _post("$_season/appeals/${a['id']}/decide", {'outcome': accept ? 'ACCEPTED' : 'REJECTED',
      'decision': reason, 'expectedVersion': a['version']}, 'Đã xử lý khiếu nại.');
  }

  static bool _undecided(Map d) => const {'PROPOSED', 'REVIEW_REQUIRED'}.contains(d['status']);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final shown = [for (final m in _matches) if ((_status ?? '').isEmpty || m['status'] == _status) if (_round == null || m['round'] == _round) if (_team == null || m['home'] == _team || m['away'] == _team) m]
      ..sort((a, b) { final s = _order.indexOf('${a['status']}') - _order.indexOf('${b['status']}'); return s != 0 ? s : (b['round'] as int? ?? 0) - (a['round'] as int? ?? 0); });
    final pending = _matches.where((m) => m['status'] == 'SUBMITTED').length;
    return Scaffold(
      appBar: PageBar(maxWidth: 1000, actions: [IconButton(tooltip: 'Tải lại', onPressed: busy ? null : () => run(_load), icon: const Icon(Icons.refresh))], title: Text(_viewResults ? 'Duyệt kết quả và kỷ luật' : 'Kỷ luật và khiếu nại'), leading: BackButton(onPressed: () => _viewResults ? context.go('/manage/${widget.seasonId}') : context.go('/teams'))),
      body: PageBody(maxWidth: 1000, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) NoticeBanner(notice!, error: true),
        if (_viewResults) ...[
        // P21.U6: BTC of the season turns the one-person approval exception on/off (owner decision; was admin-only per SRS §3.3).
        if (_organizer) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Container(padding: const EdgeInsets.all(Space.md),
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
        ],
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
            Padding(padding: const EdgeInsets.only(left: 32), child: Text('${_reasonText[d['reason']] ?? 'Vi phạm kỷ luật'} • ${d['games'] ?? '-'} trận • đã chấp hành ${d['served']}', style: t.bodySmall)),
            Wrap(spacing: Space.sm, children: [
              if (_organizer && _undecided(d)) ...[
                FilledButton(onPressed: busy ? null : () => _discipline(d, 'APPROVE'), child: const Text('Duyệt án')),
                TextButton(onPressed: busy ? null : () => _discipline(d, 'REJECT'), child: const Text('Từ chối')),
              ],
              if (_organizer && d['status'] == 'APPROVED')
                OutlinedButton(onPressed: busy ? null : () => _discipline(d, 'REVOKE'), child: const Text('Thu hồi án')),
              if (d['canAppeal'] == true && (_undecided(d) || d['status'] == 'APPROVED') &&
                  !_appeals.any((a) => a['disciplineId'] == d['id'] && ['OPEN', 'IN_REVIEW'].contains(a['status'])))
                OutlinedButton(onPressed: busy ? null : () => _discipline(d, 'APPEAL'), child: const Text('Gửi khiếu nại')),
            ]),
          ])),
        ]])),
        if (_decisions.length > _shownDecisions) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Center(child: TextButton.icon(onPressed: () => setState(() => _shownDecisions += 20), icon: const Icon(Icons.expand_more), label: Text('Xem thêm (còn ${_decisions.length - _shownDecisions} án)')))),
        if (_appeals.isNotEmpty) ...[
          SectionHeader('Khiếu nại (${_appeals.length})'),
          Card(child: Column(children: [for (final (i, a) in _appeals.indexed) ...[
            if (i > 0) const Divider(),
            Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              StatusBadge(_appealStatus[a['status']] ?? 'Chưa rõ trạng thái', tone: switch (a['status']) {
                'ACCEPTED' => BadgeTone.success, 'REJECTED' => BadgeTone.neutral, _ => BadgeTone.warning }),
              for (final d in _decisions.where((d) => d['id'] == a['disciplineId']))
                Text("${d['player']} · ${d['team']} · ${_reasonText[d['reason']] ?? 'Kỷ luật'}", style: t.titleSmall),
              Text("${a['body'] ?? ''}"),
              if (a['deadline'] != null) Text("Hạn xử lý: ${ymdLabel(DateTime.tryParse(a['deadline'].toString())?.toLocal().toIso8601String() ?? '')}"),
              if (a['decision'] != null) Text("Căn cứ quyết định: ${a['decision']}"),
              if (_organizer && ['OPEN', 'IN_REVIEW'].contains(a['status'])) Wrap(spacing: Space.sm, children: [
                FilledButton(onPressed: busy ? null : () => _decideAppeal(a, true), child: const Text('Chấp nhận')),
                OutlinedButton(onPressed: busy ? null : () => _decideAppeal(a, false), child: const Text('Bác bỏ')),
              ]),
            ])),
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
    final note = [if (m['report'] != null) 'Biên bản lần ${(m['report'] as Map)['versionNo']}', if (shootout != null) 'Luân lưu ${shootout['home']}–${shootout['away']}', if (official?['administrative'] == true) 'Xử hành chính', if ('${body?['notes'] ?? ''}'.isNotEmpty) 'Ghi chú: ${body!['notes']}'].join(' · ');
    final head = [
      Text('Vòng ${m['round']}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
      StatusBadge(statusLabel(m['status'] as String), tone: StatusBadge.toneForMatch(m['status'] as String?)),
      if (m['singleApprover'] == true) const StatusBadge(singleApproverLabel, tone: BadgeTone.warning, icon: Icons.person_outline),
    ];
    final teams = Semantics(label: '${m['home']} – ${m['away']}${goals('home') == null ? '' : ', ${goals('home')} – ${goals('away')}'}', excludeSemantics: true, child: Column(children: [team('home'), const SizedBox(height: 6), team('away')]));
    final score = "${m['home']} ${goals('home')} – ${goals('away')} ${m['away']}${shootout == null ? '' : " (luân lưu ${shootout['home']}–${shootout['away']})"}";
    final actions = Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (_organizer && m['status'] == 'SUBMITTED' && m['report'] != null) ...[
        FilledButton(onPressed: busy ? null : () => _result(m, score, 'confirm'), child: const Text('Duyệt')),
        OutlinedButton(onPressed: busy ? null : () => _result(m, score, 'report/return'), child: const Text('Trả lại')),
      ],
      if (_organizer && m['status'] == 'CONFIRMED')
        OutlinedButton(onPressed: busy ? null : () => _result(m, score, 'reopen'), child: const Text('Mở lại')),
      if (_organizer && ['DRAFT', 'SCHEDULED', 'POSTPONED'].contains(m['status']))
        OutlinedButton(onPressed: busy ? null : () => _admin(m), child: const Text('Xử lý hành chính')),
      if (_organizer && ['LIVE', 'FINISHED'].contains(m['status']))
        TextButton(onPressed: () => context.go('/matches/${m['id']}/live'), child: const Text('Điều hành')),
      if (m['report'] != null || official != null)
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

const _appealStatus = {'CLOSED': 'Đã đóng', 'OPEN': 'Mới nộp', 'IN_REVIEW': 'Đang xem xét', 'ACCEPTED': 'Chấp nhận', 'REJECTED': 'Bác bỏ'};
