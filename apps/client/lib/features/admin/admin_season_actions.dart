import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/auth_repository.dart';
import '../../shared/ui/ui.dart';
import 'admin_roles_page.dart' show adminMessage;

/// P21.U6 (moved 14/12/2026 from "Quản trị phân quyền" to "Quản lý mùa giải"): admin-only buttons on a season card —
/// suspend (hide from the public, block writes, reversible), reopen, or delete (soft delete; data and audit stay).
/// Every action needs a reason and is audited by the server; deleting also requires typing the season name.
/// [season] is a row of `me/seasons` (id, name, suspended: {reason}|null). [onDone] receives the notice text.
class AdminSeasonActions extends ConsumerStatefulWidget {
  const AdminSeasonActions({super.key, required this.season, required this.onDone});
  final Map season;
  final void Function(String notice, {bool error}) onDone;
  @override
  ConsumerState<AdminSeasonActions> createState() => _AdminSeasonActionsState();
}

class _AdminSeasonActionsState extends ConsumerState<AdminSeasonActions> {
  bool _busy = false;
  Map get s => widget.season;
  String get _name => '${s['name']}';

  Future<void> _act(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    try { await action(); widget.onDone(done); }
    on DioException catch (e) { widget.onDone(adminMessage(e), error: true); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<String?> _askReason(String title, String hint) {
    final c = TextEditingController();
    return showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, maxLength: 500, onChanged: (_) => set(() {}), decoration: InputDecoration(labelText: 'Lý do (ghi vào nhật ký kiểm toán)', hintText: hint)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
        FilledButton(onPressed: c.text.trim().length < 5 ? null : () => Navigator.pop(ctx, c.text.trim()), child: const Text('Xác nhận')),
      ],
    ))).whenComplete(c.dispose);
  }

  Future<void> _suspend(bool on) async {
    final reason = await _askReason(on ? 'Treo mùa giải $_name? Mùa giải bị ẩn khỏi trang công khai, BTC/đội/trọng tài không thao tác được cho tới khi mở lại.' : 'Mở lại mùa giải $_name?',
      on ? 'Ví dụ: khiếu nại về tổ chức đang được xác minh' : 'Ví dụ: đã xác minh xong');
    if (reason == null) return;
    final dio = ref.read(authRepositoryProvider).dio;
    await _act(() => dio.post('admin/seasons/${s['id']}/suspend', data: {'suspended': on, 'reason': reason}), on ? 'Đã treo mùa giải $_name.' : 'Đã mở lại mùa giải $_name.');
  }

  Future<void> _delete() async {
    final dio = ref.read(authRepositoryProvider).dio;
    // Number of officially confirmed matches, for the warning (admin scope search returns it).
    int confirmed = 0;
    try {
      final rows = ((await dio.get('admin/scopes', queryParameters: {'type': 'SEASON', 'q': _name})).data as List).cast<Map>();
      confirmed = (rows.firstWhere((r) => r['id'] == s['id'], orElse: () => const {})['confirmedMatches'] as int?) ?? 0;
    } on DioException catch (_) {}
    if (!mounted) return;
    final why = TextEditingController(), confirm = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(scrollable: true,
      title: Text('Xóa mùa giải $_name?'),
      content: SizedBox(width: 480, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Mùa giải sẽ biến mất khỏi mọi danh sách và trang công khai; BTC, đội và trọng tài không truy cập được nữa.${confirmed > 0 ? ' Mùa giải đã có $confirmed trận có kết quả chính thức.' : ''} Dữ liệu và nhật ký vẫn được giữ để đối soát.'),
        const SizedBox(height: Space.sm),
        TextField(controller: why, maxLength: 500, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Lý do xóa (ghi vào nhật ký kiểm toán)')),
        TextField(controller: confirm, onChanged: (_) => set(() {}), decoration: InputDecoration(labelText: 'Gõ đúng tên mùa giải để xác nhận', hintText: _name)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error), onPressed: why.text.trim().length < 5 || confirm.text.trim() != _name ? null : () => Navigator.pop(ctx, true), child: const Text('Xóa mùa giải'))],
    )));
    final reason = why.text.trim(), typed = confirm.text.trim(); why.dispose(); confirm.dispose();
    if (ok != true) return;
    await _act(() => dio.post('admin/seasons/${s['id']}/delete', data: {'reason': reason, 'confirmName': typed}), 'Đã xóa mùa giải $_name.');
  }

  @override
  Widget build(BuildContext context) {
    final suspended = s['suspended'] != null;
    return Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
      suspended
        ? OutlinedButton.icon(onPressed: _busy ? null : () => _suspend(false), icon: const Icon(Icons.play_circle_outline), label: const Text('Mở lại mùa giải'))
        : FilledButton.tonalIcon(onPressed: _busy ? null : () => _suspend(true), icon: const Icon(Icons.pause_circle_outline), label: const Text('Treo mùa giải')),
      TextButton.icon(onPressed: _busy ? null : _delete, style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
        icon: const Icon(Icons.delete_outline), label: const Text('Xóa mùa giải')),
    ]);
  }
}
