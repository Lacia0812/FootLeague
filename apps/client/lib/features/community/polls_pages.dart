import 'package:flutter/material.dart';
import '../../shared/ui/states.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../teams/teams_pages.dart' show ApiPage;
import '../../shared/ui/dialogs.dart';
import 'community_models.dart';
import '../../shared/ui/page_bar.dart';

/// EX-07: list of award polls visible to the signed-in account (public seasons + seasons they organise).
class PollsPage extends ConsumerStatefulWidget {
  const PollsPage({super.key});
  @override
  ConsumerState<PollsPage> createState() => _PollsPageState();
}

class _PollsPageState extends ConsumerState<PollsPage> with ApiPage {
  List<Map> _polls = [];
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  Future<void> _load() async { _polls = ((await auth.dio.get('award-polls')).data['polls'] as List).cast<Map>(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(maxWidth: 752, title: const Text('Bình chọn giải thưởng'), leading: BackButton(onPressed: () => context.go('/dashboard')), actions: [IconButton(tooltip: 'Tải lại', onPressed: busy ? null : () => run(_load), icon: const Icon(Icons.refresh))]),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 800), child: ListView(padding: const EdgeInsets.all(24), children: [
      if (busy) const LinearProgressIndicator(),
      if (notice != null) Semantics(liveRegion: true, child: NoticeBanner(notice!)),
      Text(advisoryNotice, style: Theme.of(context).textTheme.bodySmall),
      if (!busy && _polls.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Chưa có cuộc bình chọn nào.')),
      for (final p in _polls) Card(child: ListTile(
        title: Text(p['title'] as String),
        subtitle: Text('${p['category']} • ${(p['season'] as Map)['name']}\n${pollStatusLabels[p['status']] ?? p['status']} • Hạn ${deadlineLabel(p['closesAt'] as String)}${p['voted'] == true ? ' • Bạn đã bình chọn' : ''}'),
        isThreeLine: true, trailing: const Icon(Icons.chevron_right), onTap: () => context.go('/polls/${p['id']}'),
      )),
    ]))),
  );
}

/// One poll: candidates + one final vote, aggregated results (shown only when the poll allows it), organiser close/cancel and aggregate log.
class PollPage extends ConsumerStatefulWidget {
  const PollPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<PollPage> createState() => _PollPageState();
}

class _PollPageState extends ConsumerState<PollPage> with ApiPage {
  Map<String, dynamic>? _p;
  List<Map> _log = [];
  String? _choice;
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  Future<void> _load() async {
    _p = Map<String, dynamic>.from((await auth.dio.get('award-polls/${widget.id}')).data as Map);
    _log = _p!['organizer'] == true ? ((await auth.dio.get('award-polls/${widget.id}/log')).data['entries'] as List).cast<Map>() : [];
  }

  Future<void> _vote() async {
    final label = (_p!['candidates'] as List).cast<Map>().firstWhere((c) => c['id'] == _choice)['label'];
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Xác nhận bình chọn'),
      content: Text('Bạn chọn "$label". Mỗi tài khoản chỉ có một phiếu và không thể đổi sau khi gửi.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Xem lại')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Gửi phiếu'))],
    ));
    if (ok != true) return;
    await run(() async { await auth.dio.post('award-polls/${widget.id}/vote', data: {'candidateId': _choice}); notice = 'Đã ghi nhận phiếu của bạn.'; await _load(); });
  }

  Future<void> _end(String action) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(action == 'close' ? 'Đóng bình chọn' : 'Hủy bình chọn'),
      content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Lý do (tùy chọn)')),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Quay lại')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Xác nhận'))],
    ));
    final reason = c.text.trim(); disposeAfterRoute([c]);
    if (ok != true) return;
    await run(() async { await auth.dio.post('award-polls/${widget.id}/$action', data: reason.isEmpty ? {} : {'reason': reason}); notice = action == 'close' ? 'Đã đóng bình chọn.' : 'Đã hủy bình chọn.'; await _load(); });
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return Scaffold(
      appBar: PageBar(maxWidth: 752, title: const Text('Bình chọn'), leading: BackButton(onPressed: () => context.go('/polls'))),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 800), child: ListView(padding: const EdgeInsets.all(24), children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Semantics(liveRegion: true, child: NoticeBanner(notice!)),
        if (p != null) ..._body(context, p),
      ]))),
    );
  }

  List<Widget> _body(BuildContext context, Map<String, dynamic> p) {
    final candidates = (p['candidates'] as List).cast<Map>(); final results = p['results'] as Map; final mine = p['myBallot'] as Map?;
    return [
      Text(p['title'] as String, style: Theme.of(context).textTheme.headlineSmall),
      Text('${p['category']} • ${(p['season'] as Map)['name']}'),
      Text('${pollStatusLabels[p['status']] ?? p['status']} • Hạn ${deadlineLabel(p['closesAt'] as String)}'),
      if ((p['description'] as String?)?.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: 8), child: Text(p['description'] as String)),
      const SizedBox(height: 8), Card(child: Padding(padding: const EdgeInsets.all(12), child: Text(advisoryNotice))),
      const SizedBox(height: 8),
      if (p['canVote'] == true) ...[
        Text('Chọn một ${p['candidateType'] == 'TEAM' ? 'đội' : 'cầu thủ'}', style: Theme.of(context).textTheme.titleMedium),
        RadioGroup<String>(groupValue: _choice, onChanged: (v) => setState(() { _choice = v; }), child: Column(children: [for (final c in candidates) RadioListTile<String>(value: c['id'] as String, title: Text(c['label'] as String))])),
        FilledButton(onPressed: busy || _choice == null ? null : _vote, child: const Text('Gửi phiếu')),
      ] else if (mine != null) Text('Bạn đã bình chọn cho: ${candidates.firstWhere((c) => c['id'] == mine['candidateId'], orElse: () => {'label': '—'})['label']}')
      else if (p['status'] == 'OPEN') const Text('Bạn chưa thể bình chọn trong cuộc này.'),
      const Divider(height: 32),
      Text('Kết quả', style: Theme.of(context).textTheme.titleMedium),
      if (results['visible'] == true) ...[
        Text('${results['final'] == true ? 'Kết quả cuối cùng' : 'Kết quả tạm thời'} • ${results['ballots']} phiếu'),
        for (final t in (results['tally'] as List).cast<Map>()) ListTile(contentPadding: EdgeInsets.zero, title: Text(t['label'] as String),
          subtitle: LinearProgressIndicator(value: barValue(t['percent'] as num)), trailing: Text('${t['votes']} (${t['percent']}%)')),
      ] else Text(p['status'] == 'CANCELLED' ? 'Cuộc bình chọn đã bị hủy, không công bố kết quả.' : 'Kết quả chỉ được công bố sau khi bình chọn đóng.${results['ballots'] != null ? ' Hiện có ${results['ballots']} phiếu.' : ''}'),
      if (p['organizer'] == true) ...[
        const Divider(height: 32), Text('Ban tổ chức', style: Theme.of(context).textTheme.titleMedium),
        if (p['status'] == 'OPEN') Wrap(spacing: 8, children: [FilledButton(onPressed: busy ? null : () => _end('close'), child: const Text('Đóng bình chọn')), OutlinedButton(onPressed: busy ? null : () => _end('cancel'), child: const Text('Hủy bình chọn'))]),
        const SizedBox(height: 8), Text('Nhật ký tổng hợp (không ghi ai chọn ai)', style: Theme.of(context).textTheme.labelLarge),
        for (final e in _log) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(const {'CREATED': 'Tạo bình chọn', 'CLOSED': 'Ban tổ chức đóng', 'CANCELLED': 'Ban tổ chức hủy', 'DEADLINE_REACHED': 'Hết hạn tự đóng'}[e['event']] ?? e['event'] as String),
          subtitle: Text('${deadlineLabel(e['occurredAt'] as String)}${(e['aggregate'] as Map)['ballots'] != null ? ' • ${(e['aggregate'] as Map)['ballots']} phiếu' : ''}')),
      ],
    ];
  }
}

/// Organiser: create a poll for a season. Candidates are chosen from the server's eligible list; the server re-validates eligibility and deadline.
class PollCreatePage extends ConsumerStatefulWidget {
  const PollCreatePage({super.key, required this.seasonId});
  final String seasonId;
  @override
  ConsumerState<PollCreatePage> createState() => _PollCreatePageState();
}

class _PollCreatePageState extends ConsumerState<PollCreatePage> with ApiPage {
  final _title = TextEditingController(), _category = TextEditingController(), _description = TextEditingController();
  String _type = 'PLAYER', _visibility = 'AFTER_CLOSE';
  int _days = 7;
  List<Map> _eligible = [];
  final _picked = <String>{};
  @override
  void initState() { super.initState(); Future.microtask(() => run(_loadCandidates)); }
  @override
  void dispose() { for (final c in [_title, _category, _description]) { c.dispose(); } super.dispose(); }
  Future<void> _loadCandidates() async {
    _picked.clear();
    _eligible = ((await auth.dio.get('award-polls/candidates', queryParameters: {'seasonId': widget.seasonId, 'type': _type})).data['candidates'] as List).cast<Map>();
  }
  Future<void> _create() => run(() async {
    final r = await auth.dio.post('award-polls', data: {'seasonId': widget.seasonId, 'title': _title.text.trim(), 'category': _category.text.trim(), 'description': _description.text.trim().isEmpty ? null : _description.text.trim(),
      'candidateType': _type, 'candidateIds': _picked.toList(), 'closesAt': DateTime.now().toUtc().add(Duration(days: _days)).toIso8601String(), 'resultsVisibility': _visibility});
    if (mounted) context.go('/polls/${(r.data as Map)['id']}');
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(maxWidth: 752, title: const Text('Tạo bình chọn giải thưởng'), leading: BackButton(onPressed: () => context.go('/manage/${widget.seasonId}'))),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 800), child: ListView(padding: const EdgeInsets.all(24), children: [
      if (busy) const LinearProgressIndicator(),
      if (notice != null) Semantics(liveRegion: true, child: NoticeBanner(notice!)),
      Text(advisoryNotice, style: Theme.of(context).textTheme.bodySmall),
      TextField(controller: _title, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Tiêu đề')),
      TextField(controller: _category, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Hạng mục (vd. Cầu thủ xuất sắc)')),
      TextField(controller: _description, maxLength: 500, decoration: const InputDecoration(labelText: 'Mô tả (tùy chọn)')),
      DropdownButtonFormField<String>(initialValue: _type, decoration: const InputDecoration(labelText: 'Đối tượng bình chọn'), items: const [DropdownMenuItem(value: 'PLAYER', child: Text('Cầu thủ đã ra sân')), DropdownMenuItem(value: 'TEAM', child: Text('Đội của mùa giải'))],
        onChanged: busy ? null : (v) { setState(() { _type = v!; }); run(_loadCandidates); }),
      DropdownButtonFormField<int>(initialValue: _days, decoration: const InputDecoration(labelText: 'Thời hạn bình chọn'), items: const [DropdownMenuItem(value: 1, child: Text('1 ngày')), DropdownMenuItem(value: 3, child: Text('3 ngày')), DropdownMenuItem(value: 7, child: Text('7 ngày')), DropdownMenuItem(value: 14, child: Text('14 ngày'))], onChanged: (v) => setState(() { _days = v!; })),
      DropdownButtonFormField<String>(initialValue: _visibility, decoration: const InputDecoration(labelText: 'Hiển thị kết quả'), items: const [DropdownMenuItem(value: 'AFTER_CLOSE', child: Text('Chỉ sau khi đóng')), DropdownMenuItem(value: 'LIVE', child: Text('Tổng hợp theo thời gian thực'))], onChanged: (v) => setState(() { _visibility = v!; })),
      const SizedBox(height: 12), Text('Ứng viên (${_picked.length}/${_eligible.length} • chọn 2–50)', style: Theme.of(context).textTheme.titleMedium),
      if (!busy && _eligible.isEmpty) const Text('Chưa có ứng viên hợp lệ (cầu thủ phải có tên trong đội hình đã nộp của một trận đã bắt đầu).'),
      for (final c in _eligible) CheckboxListTile(dense: true, value: _picked.contains(c['id']), title: Text(c['label'] as String), subtitle: c['teamName'] == null ? null : Text(c['teamName'] as String),
        onChanged: (v) => setState(() { if (v == true && _picked.length < 50) { _picked.add(c['id'] as String); } else { _picked.remove(c['id']); } })),
      const SizedBox(height: 12),
      FilledButton(onPressed: busy || _picked.length < 2 || _title.text.trim().length < 3 || _category.text.trim().length < 2 ? null : _create, child: const Text('Mở bình chọn')),
    ]))),
  );
}
