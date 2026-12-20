import 'package:flutter/material.dart';
import '../../shared/ui/dialogs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../teams/teams_pages.dart' show ApiPage;
import 'community_models.dart';
import '../../shared/ui/page_bar.dart';

/// EX-06: friendly matchmaking for team managers (browse, post, request, accept/decline). Server enforces ownership, one winner and contact consent.
class FriendlyPage extends ConsumerStatefulWidget {
  const FriendlyPage({super.key});
  @override
  ConsumerState<FriendlyPage> createState() => _FriendlyPageState();
}

class _FriendlyPageState extends ConsumerState<FriendlyPage> with ApiPage {
  List<Map> _teams = [], _browse = [];
  Map<String, dynamic> _mine = {'invitations': [], 'requests': [], 'matches': []};
  final _filterArea = TextEditingController();
  String? _filterLevel;
  // post form
  final _form = GlobalKey<FormState>();
  final _area = TextEditingController(), _notes = TextEditingController(), _contactName = TextEditingController(), _contactPhone = TextEditingController();
  String? _teamId, _level = 'INTERMEDIATE';
  DateTime? _from, _to;

  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { for (final c in [_filterArea, _area, _notes, _contactName, _contactPhone]) { c.dispose(); } super.dispose(); }

  Future<void> _load() async {
    _teams = ((await auth.dio.get('me/teams')).data as List).cast<Map>();
    _teamId ??= _teams.isEmpty ? null : _teams.first['id'] as String;
    if (_teams.isEmpty) { _browse = []; return; }
    await _reload();
  }

  Future<void> _reload() async {
    final q = <String, dynamic>{if (_filterArea.text.trim().isNotEmpty) 'area': _filterArea.text.trim(), if (_filterLevel != null) 'level': _filterLevel};
    _browse = ((await auth.dio.get('friendly/invitations', queryParameters: q)).data['invitations'] as List).cast<Map>();
    _mine = Map<String, dynamic>.from((await auth.dio.get('friendly/mine')).data as Map);
  }

  Future<DateTime?> _pick(DateTime first, DateTime last, DateTime initial) => showDatePicker(context: context, firstDate: first, lastDate: last, initialDate: initial.isBefore(first) ? first : (initial.isAfter(last) ? last : initial));

  Future<void> _post() async {
    if (!_form.currentState!.validate() || _from == null || _to == null) { setState(() { notice = 'Chọn khoảng ngày và điền đủ thông tin.'; }); return; }
    await run(() async {
      await auth.dio.post('friendly/invitations', data: {'teamId': _teamId, 'area': _area.text.trim(), 'level': _level, 'windowStart': ymdOf(_from!), 'windowEnd': ymdOf(_to!),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(), 'contactName': _contactName.text.trim(), 'contactPhone': _contactPhone.text.trim()});
      _area.clear(); _notes.clear(); _from = null; _to = null;
      notice = 'Đã đăng lời mời. Liên hệ của bạn chỉ lộ cho đối thủ nếu bạn chấp nhận và đồng ý chia sẻ.';
      await _reload();
    });
  }

  Future<void> _request(Map invitation) async {
    final name = TextEditingController(text: _contactName.text), phone = TextEditingController(text: _contactPhone.text), message = TextEditingController();
    final first = DateTime.parse(invitation['windowStart'] as String), last = DateTime.parse(invitation['windowEnd'] as String);
    DateTime? date; String? team = _teamId; bool share = false;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text('Gửi yêu cầu tới ${(invitation['team'] as Map)['name']}'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Khung ngày: ${windowLabel(invitation)}'),
        DropdownButtonFormField<String>(initialValue: team, decoration: const InputDecoration(labelText: 'Đội của bạn'), items: [for (final t in _teams) DropdownMenuItem(value: t['id'] as String, child: Text(t['name'] as String))], onChanged: (v) => set(() { team = v; })),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: () async { final d = await _pick(first, last, first); if (d != null) set(() { date = d; }); }, child: Text(date == null ? 'Chọn ngày đề xuất' : 'Ngày đề xuất: ${dayLabel(ymdOf(date!))}')),
        TextField(controller: message, maxLength: 300, decoration: const InputDecoration(labelText: 'Lời nhắn (tùy chọn)')),
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Người liên hệ')),
        TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Số điện thoại')),
        CheckboxListTile(contentPadding: EdgeInsets.zero, value: share, onChanged: (v) => set(() { share = v ?? false; }), title: const Text('Cho phép chủ đội xem liên hệ của tôi nếu yêu cầu được chấp nhận')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')), FilledButton(onPressed: date == null || team == null ? null : () => Navigator.pop(ctx, true), child: const Text('Gửi yêu cầu'))],
    )));
    final data = {'teamId': team, 'proposedDate': date == null ? null : ymdOf(date!), 'message': message.text.trim().isEmpty ? null : message.text.trim(), 'contactName': name.text.trim(), 'contactPhone': phone.text.trim(), 'shareContact': share};
    name.dispose(); phone.dispose(); message.dispose();
    if (ok != true) return;
    await run(() async { await auth.dio.post('friendly/invitations/${invitation['id']}/requests', data: data); notice = 'Đã gửi yêu cầu. Chờ chủ đội chấp nhận.'; await _reload(); });
  }

  Future<void> _accept(Map invitation, Map request) async {
    bool share = false;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text('Chốt cặp với ${(request['team'] as Map)['name']}?'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Chỉ một yêu cầu được chấp nhận; các yêu cầu còn lại sẽ tự động bị từ chối.'),
        CheckboxListTile(contentPadding: EdgeInsets.zero, value: share, onChanged: (v) => set(() { share = v ?? false; }), title: const Text('Chia sẻ liên hệ của tôi với đội được chọn')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Chấp nhận'))],
    )));
    if (ok != true) return;
    await run(() async { await auth.dio.post('friendly/invitations/${invitation['id']}/requests/${request['id']}/accept', data: {'shareContact': share}); notice = 'Đã chốt cặp đấu giao hữu.'; await _reload(); });
  }

  Future<void> _post0(String path, String done, [Map<String, dynamic> data = const {}]) =>
    run(() async { await auth.dio.post(path, data: data); notice = done; await _reload(); });

  Widget _browseTab() => ListView(padding: const EdgeInsets.all(16), children: [
    Text(friendlyNotice, style: Theme.of(context).textTheme.bodySmall),
    Row(children: [
      Expanded(child: TextField(controller: _filterArea, decoration: const InputDecoration(labelText: 'Khu vực'), onSubmitted: (_) => run(_reload))),
      const SizedBox(width: 8),
      DropdownButton<String?>(value: _filterLevel, hint: const Text('Trình độ'), items: [const DropdownMenuItem(value: null, child: Text('Tất cả')), for (final e in friendlyLevels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))], onChanged: (v) { setState(() { _filterLevel = v; }); run(_reload); }),
      IconButton(tooltip: 'Tìm', onPressed: busy ? null : () => run(_reload), icon: const Icon(Icons.search)),
    ]),
    if (!busy && _browse.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Chưa có lời mời giao hữu nào phù hợp.')),
    for (final i in _browse) Card(child: ListTile(
      title: Text('${(i['team'] as Map)['name']} • ${i['area']}'),
      subtitle: Text('${friendlyLevels[i['level']] ?? i['level']} • ${windowLabel(i)}${(i['notes'] as String?)?.isNotEmpty == true ? '\n${i['notes']}' : ''}${(i['myRequests'] as List).isNotEmpty ? '\nBạn đã gửi yêu cầu' : ''}'),
      isThreeLine: true,
      trailing: (i['myRequests'] as List).isEmpty ? FilledButton(onPressed: busy ? null : () => _request(i), child: const Text('Gửi yêu cầu')) : null,
    )),
  ]);

  Widget _mineTab() {
    final invitations = (_mine['invitations'] as List).cast<Map>(), requests = (_mine['requests'] as List).cast<Map>(), matches = (_mine['matches'] as List).cast<Map>();
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Trận giao hữu đã chốt', style: Theme.of(context).textTheme.titleMedium),
      if (matches.isEmpty) const Text('Chưa có trận giao hữu nào được chốt.'),
      for (final m in matches) Card(child: ListTile(title: Text('${(m['host'] as Map)['name']} – ${(m['guest'] as Map)['name']}'),
        subtitle: Text('${dayLabel(m['scheduledOn'] as String)} • ${m['area']} • Bạn là ${m['myRole'] == 'HOST' ? 'bên mời' : 'bên nhận lời'}\nLiên hệ đối phương: ${contactLabel(m['contact'])}\nKhông tính vào bảng xếp hạng'), isThreeLine: true)),
      const SizedBox(height: 16), Text('Lời mời của tôi', style: Theme.of(context).textTheme.titleMedium),
      if (invitations.isEmpty) const Text('Bạn chưa đăng lời mời nào.'),
      for (final i in invitations) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${(i['team'] as Map)['name']} • ${i['area']} • ${friendlyLevels[i['level']] ?? i['level']}', style: Theme.of(context).textTheme.titleSmall),
        Text('${windowLabel(i)} • ${invitationStatusLabels[i['status']] ?? i['status']}'),
        for (final r in (i['requests'] as List).cast<Map>()) ListTile(dense: true, contentPadding: EdgeInsets.zero,
          title: Text('${(r['team'] as Map)['name']} đề xuất ${dayLabel(r['proposedDate'] as String)}'),
          // P22.46: the two buttons go under the text (not in trailing), so the team name is not squeezed on a phone.
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${requestStatusLabels[r['status']] ?? r['status']}${(r['message'] as String?)?.isNotEmpty == true ? ' • ${r['message']}' : ''}${r['status'] == 'ACCEPTED' ? '\nLiên hệ: ${contactLabel(r['contact'])}' : ''}'),
          if (r['status'] == 'PENDING' && i['status'] == 'OPEN') Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 8, runSpacing: 4, children: [
            FilledButton(onPressed: busy ? null : () => _accept(i, r), child: const Text('Chấp nhận')),
            OutlinedButton(onPressed: busy ? null : () async { if (await confirmAction(context, 'Từ chối yêu cầu này?', detail: 'Đội gửi yêu cầu sẽ được thông báo.', action: 'Từ chối', danger: true) && mounted) await _post0('friendly/invitations/${i['id']}/requests/${r['id']}/decline', 'Đã từ chối yêu cầu.'); }, child: const Text('Từ chối')),
          ]))])),
        if (i['status'] == 'OPEN') Align(alignment: Alignment.centerRight, child: TextButton(onPressed: busy ? null : () async { if (await confirmAction(context, 'Hủy lời mời giao hữu?', detail: 'Các yêu cầu đang chờ của lời mời này cũng bị đóng.', action: 'Hủy lời mời', danger: true) && mounted) await _post0('friendly/invitations/${i['id']}/cancel', 'Đã hủy lời mời.'); }, child: const Text('Hủy lời mời'))),
      ]))),
      const SizedBox(height: 16), Text('Yêu cầu tôi đã gửi', style: Theme.of(context).textTheme.titleMedium),
      if (requests.isEmpty) const Text('Bạn chưa gửi yêu cầu nào.'),
      for (final r in requests) Card(child: ListTile(
        title: Text('${(r['team'] as Map)['name']} → ${(r['ownerTeam'] as Map)['name']}'),
        subtitle: Text('${dayLabel(r['proposedDate'] as String)} • ${requestStatusLabels[r['status']] ?? r['status']}${r['status'] == 'ACCEPTED' ? '\nLiên hệ chủ đội: ${contactLabel(r['ownerContact'])}' : ''}'), isThreeLine: r['status'] == 'ACCEPTED',
        trailing: r['status'] == 'PENDING' ? TextButton(onPressed: busy ? null : () async { if (await confirmAction(context, 'Rút yêu cầu giao hữu?', detail: 'Bạn có thể gửi lại nếu lời mời còn mở.', action: 'Rút yêu cầu') && mounted) await _post0('friendly/requests/${r['id']}/withdraw', 'Đã rút yêu cầu.'); }, child: const Text('Rút')) : null)),
    ]);
  }

  Widget _postTab() => ListView(padding: const EdgeInsets.all(16), children: [
    Form(key: _form, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(friendlyNotice, style: Theme.of(context).textTheme.bodySmall),
      DropdownButtonFormField<String>(initialValue: _teamId, decoration: const InputDecoration(labelText: 'Đội đăng lời mời'), items: [for (final t in _teams) DropdownMenuItem(value: t['id'] as String, child: Text(t['name'] as String))], onChanged: (v) => setState(() { _teamId = v; })),
      TextFormField(controller: _area, decoration: const InputDecoration(labelText: 'Khu vực (quận/huyện, sân quen)'), validator: (v) => (v?.trim().runes.length ?? 0) < 2 ? 'Nhập khu vực' : null),
      DropdownButtonFormField<String>(initialValue: _level, decoration: const InputDecoration(labelText: 'Trình độ'), items: [for (final e in friendlyLevels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))], onChanged: (v) => setState(() { _level = v; })),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: () async { final now = DateTime.now(); final d = await _pick(now, now.add(const Duration(days: 180)), _from ?? now); if (d != null) setState(() { _from = d; if (_to != null && _to!.isBefore(d)) _to = d; }); }, child: Text(_from == null ? 'Từ ngày' : 'Từ ${dayLabel(ymdOf(_from!))}'))),
        const SizedBox(width: 8),
        Expanded(child: OutlinedButton(onPressed: () async { final base = _from ?? DateTime.now(); final d = await _pick(base, base.add(const Duration(days: 60)), _to ?? base); if (d != null) setState(() { _to = d; }); }, child: Text(_to == null ? 'Đến ngày' : 'Đến ${dayLabel(ymdOf(_to!))}'))),
      ]),
      TextFormField(controller: _notes, maxLength: 500, maxLines: 2, decoration: const InputDecoration(labelText: 'Ghi chú (loại sân, số người, giờ ưu tiên)')),
      TextFormField(controller: _contactName, decoration: const InputDecoration(labelText: 'Người liên hệ'), validator: (v) => (v?.trim().runes.length ?? 0) < 2 ? 'Nhập tên' : null),
      TextFormField(controller: _contactPhone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Số điện thoại'), validator: (v) => RegExp(r'^[0-9+() .-]{8,20}$').hasMatch(v?.trim() ?? '') ? null : 'Nhập số điện thoại hợp lệ'),
      const Text('Liên hệ chỉ hiện cho đối thủ sau khi bạn chấp nhận một yêu cầu và đồng ý chia sẻ.', style: TextStyle(fontSize: 12)),
      const SizedBox(height: 12),
      FilledButton(onPressed: busy || _teamId == null ? null : _post, child: const Text('Đăng lời mời')),
    ])),
  ]);

  @override
  Widget build(BuildContext context) => DefaultTabController(length: 3, child: Scaffold(
    appBar: PageBar(maxWidth: 752, title: const Text('Bắt đối giao hữu'), leading: BackButton(onPressed: () => context.go('/dashboard')), tabs: const ['Khám phá', 'Của tôi', 'Đăng lời mời'],
      actions: [IconButton(tooltip: 'Tải lại', onPressed: busy ? null : () => run(_load), icon: const Icon(Icons.refresh))]),
    body: Column(children: [
      if (busy) const LinearProgressIndicator(),
      if (notice != null) Padding(padding: const EdgeInsets.all(8), child: Semantics(liveRegion: true, child: Text(notice!))),
      if (!busy && _teams.isEmpty) const Expanded(child: Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Chỉ quản lý đội mới dùng được tính năng này. Hãy tạo hoặc được giao quản lý một đội trước.'))))
      else Expanded(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 800), child: TabBarView(children: [_browseTab(), _mineTab(), _postTab()])))),
    ]),
  ));
}
