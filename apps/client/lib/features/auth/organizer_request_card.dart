import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/ui/ui.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import 'auth_repository.dart';

const organizerRequestStatus = {'PENDING': 'Đang chờ duyệt', 'APPROVED': 'Đã được duyệt', 'REJECTED': 'Bị từ chối', 'CANCELLED': 'Đã hủy'};
BadgeTone organizerRequestTone(Object? s) => switch (s) { 'PENDING' => BadgeTone.warning, 'APPROVED' => BadgeTone.success, 'REJECTED' => BadgeTone.danger, _ => BadgeTone.neutral };

/// P21.U10 "Muốn tổ chức giải?": a signed-in user asks a system admin to become an organizer (new organization + reason) and follows the
/// request. The server decides everything (one pending request, unique organization name); on approval [onApproved] reloads the roles.
class OrganizerRequestCard extends ConsumerStatefulWidget {
  const OrganizerRequestCard({super.key, required this.isOrganizer, this.onApproved});
  final bool isOrganizer;
  final Future<void> Function()? onApproved;
  @override
  ConsumerState<OrganizerRequestCard> createState() => _OrganizerRequestCardState();
}

class _OrganizerRequestCardState extends ConsumerState<OrganizerRequestCard> {
  final _org = TextEditingController(), _reason = TextEditingController();
  List<Map> _requests = [];
  bool _busy = true, _form = false;
  String? _notice;
  bool _reloadedRoles = false;

  @override
  // A lazy list may drop the card before this runs.
  void initState() { super.initState(); Future.microtask(() { if (mounted) _run(_load); }); }
  @override
  void dispose() { _org.dispose(); _reason.dispose(); super.dispose(); }

  Dio get _dio => ref.read(authRepositoryProvider).dio;
  Future<void> _load() async {
    _requests = ((await _dio.get('me/organizer-requests')).data as List).cast<Map>();
    if (!mounted) return;
    // Approved since the roles were loaded → reload them once so "Quản lý mùa giải" appears without signing in again.
    if (!widget.isOrganizer && !_reloadedRoles && _requests.isNotEmpty && _requests.first['status'] == 'APPROVED') { _reloadedRoles = true; await widget.onApproved?.call(); }
  }
  Future<void> _run(Future<void> Function() action, [String? done]) async {
    if (mounted) setState(() { _busy = true; _notice = null; });
    try { await action(); if (done != null) _notice = done; }
    on DioException catch (e) { _notice = switch ((e.response?.data as Map?)?['code']) {
      'REQUEST_PENDING' => 'Bạn đã có một yêu cầu đang chờ duyệt.',
      'ORG_NAME_TAKEN' => 'Đã có tổ chức trùng tên. Hãy chọn tên khác hoặc liên hệ Ban tổ chức đó.',
      'ALREADY_ADMIN' => 'Quản trị viên đã có toàn quyền, không cần gửi yêu cầu.',
      _ => apiMessage(e) }; }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _submit() => _run(() async {
    await _dio.post('me/organizer-requests', data: {'orgName': _org.text.trim(), 'reason': _reason.text.trim()});
    _org.clear(); _reason.clear(); _form = false; await _load();
  }, 'Đã gửi yêu cầu. Quản trị viên sẽ xem xét và bạn sẽ nhận thông báo.');
  Future<void> _cancel(Map r) => _run(() async { await _dio.post('me/organizer-requests/${r['id']}/cancel'); await _load(); }, 'Đã hủy yêu cầu.');

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final latest = _requests.isEmpty ? null : _requests.first;
    final pending = latest?['status'] == 'PENDING';
    // An organizer sees the card only while a request of theirs is in flight or was just decided.
    if (widget.isOrganizer && (latest == null || latest['status'] == 'CANCELLED')) return const SizedBox.shrink();
    final valid = _org.text.trim().length >= 3 && _reason.text.trim().length >= 10;
    return Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        IconTile(icon: Icons.emoji_events_outlined, color: c.primary, size: 44), const SizedBox(width: Space.md),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Muốn tổ chức giải hoặc cho thuê sân?', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          Text('Gửi yêu cầu làm Ban tổ chức. Khi Quản trị viên duyệt, tổ chức của bạn được tạo: bạn có thể tạo giải, mùa giải và thêm sân của mình để cho thuê (chủ sân và BTC là cùng một tài khoản).',
            style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
        ])),
      ]),
      if (_busy) const Padding(padding: EdgeInsets.only(top: Space.sm), child: LinearProgressIndicator()),
      if (_notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: NoticeBanner(_notice!))),
      if (latest != null) ...[
        const SizedBox(height: Space.md),
        Wrap(spacing: Space.sm, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          StatusBadge(organizerRequestStatus[latest['status']] ?? '${latest['status']}', tone: organizerRequestTone(latest['status'])),
          Text('${latest['orgName']}', style: t.titleSmall),
        ]),
        if (latest['status'] == 'REJECTED' && latest['decisionReason'] != null)
          Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Lý do: ${latest['decisionReason']}', style: t.bodySmall?.copyWith(color: c.error))),
        if (latest['status'] == 'APPROVED')
          Padding(padding: const EdgeInsets.only(top: Space.sm), child: FilledButton.icon(onPressed: () => context.go('/manage'), icon: const Icon(Icons.dashboard_customize_outlined), label: const Text('Tạo mùa giải'))),
        if (pending) Padding(padding: const EdgeInsets.only(top: Space.sm), child: OutlinedButton.icon(onPressed: _busy ? null : () => _cancel(latest), icon: const Icon(Icons.close), label: const Text('Hủy yêu cầu'))),
      ],
      if (!pending && !_form && latest?['status'] != 'APPROVED') Padding(padding: const EdgeInsets.only(top: Space.md),
        child: FilledButton.tonalIcon(onPressed: _busy ? null : () => setState(() => _form = true), icon: const Icon(Icons.send_outlined),
          label: Text(latest == null ? 'Gửi yêu cầu làm Ban tổ chức' : 'Gửi yêu cầu mới'))),
      if (_form && !pending) ...[
        const SizedBox(height: Space.md),
        TextField(controller: _org, maxLength: 120, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Tên tổ chức', hintText: 'Ví dụ: CLB Bóng đá Phường Bến Nghé')),
        TextField(controller: _reason, maxLength: 1000, minLines: 2, maxLines: 4, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Lý do / giải định tổ chức', hintText: 'Ít nhất 10 ký tự: giải gì, quy mô, thời gian…')),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(onPressed: _busy ? null : () => setState(() => _form = false), child: const Text('Hủy')),
          const SizedBox(width: Space.sm),
          FilledButton(onPressed: _busy || !valid ? null : _submit, child: const Text('Gửi yêu cầu')),
        ]),
      ],
    ])));
  }
}
