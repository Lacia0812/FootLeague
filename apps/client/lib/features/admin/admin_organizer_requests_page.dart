import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/ui/ui.dart';
import '../auth/organizer_request_card.dart' show organizerRequestStatus, organizerRequestTone;
import '../teams/teams_pages.dart' show ApiPage;
import 'admin_roles_page.dart' show AdminPageHeader;

/// P21.U10: the admin queue of "Yêu cầu làm BTC". Approving creates the organization and grants ORGANIZER on it in one server transaction;
/// rejecting needs a reason. Each decision sends the request's version, so a request decided elsewhere answers 409 and the list reloads.
class AdminOrganizerRequestsPage extends ConsumerStatefulWidget {
  const AdminOrganizerRequestsPage({super.key});
  @override
  ConsumerState<AdminOrganizerRequestsPage> createState() => _AdminOrganizerRequestsPageState();
}

class _AdminOrganizerRequestsPageState extends ConsumerState<AdminOrganizerRequestsPage> with ApiPage {
  String _status = 'PENDING';
  List<Map> _items = [];
  String? _done;

  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  Future<void> _load() async { _items = ((await auth.dio.get('admin/organizer-requests', queryParameters: {'status': _status})).data as List).cast<Map>(); }

  Future<void> _decide(Map r, bool approve) async {
    final reason = await _ask(r, approve);
    if (reason == null) return;
    _done = null;
    await run(() async {
      try {
        await auth.dio.post('admin/organizer-requests/${r['id']}/${approve ? 'approve' : 'reject'}', data: {'expectedVersion': r['version'], if (reason.isNotEmpty) 'reason': reason});
        _done = approve ? 'Đã duyệt: tạo tổ chức "${r['orgName']}" và cấp quyền Ban tổ chức cho ${r['displayName']}.' : 'Đã từ chối yêu cầu của ${r['displayName']}.';
      } finally { await _load(); }
    });
    // VERSION_CONFLICT / INVALID_STATE: decided elsewhere meanwhile — say so plainly (the list was reloaded in finally).
    if (notice != null && mounted && (notice!.contains('thay đổi') || notice!.contains('Trạng thái'))) {
      setState(() => notice = 'Yêu cầu đã được xử lý ở nơi khác hoặc vừa thay đổi; danh sách đã tải lại.');
    }
  }

  Future<String?> _ask(Map r, bool approve) {
    final c = TextEditingController();
    return showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(approve ? 'Duyệt ${r['displayName']} làm Ban tổ chức?' : 'Từ chối yêu cầu của ${r['displayName']}?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (approve) Text('Hệ thống sẽ tạo tổ chức "${r['orgName']}" và cấp vai trò Ban tổ chức của tổ chức này.'),
        TextField(controller: c, autofocus: true, maxLength: 500, onChanged: (_) => set(() {}),
          decoration: InputDecoration(labelText: approve ? 'Ghi chú (không bắt buộc)' : 'Lý do từ chối (người xin sẽ thấy)', hintText: approve ? 'Ví dụ: đã xác minh qua điện thoại' : 'Ít nhất 5 ký tự')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
        FilledButton(
          onPressed: (approve ? c.text.trim().isEmpty || c.text.trim().length >= 5 : c.text.trim().length >= 5) ? () => Navigator.pop(ctx, c.text.trim()) : null,
          child: Text(approve ? 'Duyệt' : 'Từ chối')),
      ],
    )));
  }

  String _when(Object? v) => DateTime.tryParse('${v ?? ''}')?.toLocal().toString().substring(0, 16) ?? '';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Scaffold(body: PageBody(maxWidth: 960, children: [
      const AdminPageHeader(icon: Icons.how_to_reg, title: 'Yêu cầu làm BTC',
        description: 'Người dùng xin tổ chức giải. Duyệt sẽ tạo tổ chức mới và cấp vai trò Ban tổ chức cho tổ chức đó; mọi quyết định được ghi nhật ký và báo cho người xin.'),
      Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
        for (final s in ['PENDING', 'APPROVED', 'REJECTED', 'ALL'])
          ChoiceChip(label: Text(s == 'ALL' ? 'Tất cả' : organizerRequestStatus[s]!), selected: _status == s,
            onSelected: busy ? null : (_) { setState(() => _status = s); run(_load); }),
      ]),
      if (busy) const Padding(padding: EdgeInsets.only(top: Space.sm), child: LinearProgressIndicator()),
      if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!, style: TextStyle(color: c.error)))),
      if (notice == null && _done != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_done!))),
      SectionHeader('${_items.length} yêu cầu'),
      if (!busy && _items.isEmpty) const Card(child: EmptyState(keeper: true, icon: Icons.inbox_outlined, message: 'Không có yêu cầu nào.')),
      for (final r in _items) Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          TeamCrest(name: '${r['orgName']}', size: 40), const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${r['orgName']}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            Text('${r['displayName']} · ${r['email']} · gửi ${_when(r['createdAt'])}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          ])),
          StatusBadge(organizerRequestStatus[r['status']] ?? '${r['status']}', tone: organizerRequestTone(r['status'])),
        ]),
        const SizedBox(height: Space.sm),
        Text('${r['reason']}'),
        if (r['status'] != 'PENDING' && r['decidedAt'] != null) Padding(padding: const EdgeInsets.only(top: Space.xs),
          child: Text('${r['decidedBy'] ?? (r['status'] == 'CANCELLED' ? 'Người xin' : '')} · ${_when(r['decidedAt'])}${r['decisionReason'] == null ? '' : ' — ${r['decisionReason']}'}',
            style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
        if (r['userStatus'] == 'LOCKED') Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Tài khoản đang bị khóa — không thể duyệt.', style: t.bodySmall?.copyWith(color: c.error))),
        if (r['status'] == 'PENDING') Padding(padding: const EdgeInsets.only(top: Space.sm), child: Wrap(spacing: Space.sm, alignment: WrapAlignment.end, children: [
          OutlinedButton.icon(onPressed: busy ? null : () => _decide(r, false), icon: const Icon(Icons.block), label: const Text('Từ chối')),
          FilledButton.icon(onPressed: busy || r['userStatus'] == 'LOCKED' ? null : () => _decide(r, true), icon: const Icon(Icons.check), label: const Text('Duyệt')),
        ])),
      ]))),
    ]));
  }
}
