import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/auth_repository.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import '../../shared/ui/ui.dart';

/// P21.U5: a referee's answer to an assignment (me/matches task REFEREE). Shows the current answer and lets the referee accept or decline (reason required);
/// the server checks the crew in the published schedule and tells the organizers on a decline. [onChanged] reloads the caller's list.
class RefereeResponse extends ConsumerStatefulWidget {
  const RefereeResponse({super.key, required this.match, required this.onChanged});
  final Map match;
  final VoidCallback onChanged;
  @override
  ConsumerState<RefereeResponse> createState() => _RefereeResponseState();
}

class _RefereeResponseState extends ConsumerState<RefereeResponse> {
  bool _busy = false;

  Future<void> _send(String decision, [String? reason]) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).dio.post('me/matches/${widget.match['id']}/referee-response', data: {'decision': decision, if (reason != null) 'reason': reason});
      messenger.showSnackBar(SnackBar(content: Text(decision == 'ACCEPTED' ? 'Đã nhận phân công.' : 'Đã từ chối; ban tổ chức đã được thông báo.')));
      widget.onChanged();
    } on DioException catch (e) { messenger.showSnackBar(SnackBar(content: Text(apiMessage(e)))); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _decline() async {
    final ctl = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Từ chối phân công'),
      content: TextField(controller: ctl, autofocus: true, maxLength: 300, decoration: const InputDecoration(labelText: 'Lý do (bắt buộc)', hintText: 'Ví dụ: trùng lịch công tác')),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Gửi từ chối'))]));
    final reason = ctl.text.trim(); ctl.dispose();
    if (ok != true) return;
    if (reason.length < 3) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Lý do cần ít nhất 3 ký tự.'))); return; }
    await _send('DECLINED', reason);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.match; final answer = m['response'] as String?;
    if (m['status'] != 'SCHEDULED' && answer == null) return const SizedBox.shrink();
    return Wrap(spacing: Space.sm, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (answer == 'ACCEPTED') const StatusBadge('Đã nhận', tone: BadgeTone.success, icon: Icons.check_circle_outline)
      else if (answer == 'DECLINED') StatusBadge('Đã từ chối: ${m['responseReason'] ?? ''}', tone: BadgeTone.danger)
      else const StatusBadge('Chờ bạn xác nhận', tone: BadgeTone.warning),
      // Kept together: on a phone both answers move to the next line, never one without the other.
      Wrap(children: [
      if (m['status'] == 'SCHEDULED' && answer != 'ACCEPTED') TextButton.icon(onPressed: _busy ? null : () => _send('ACCEPTED'), icon: const Icon(Icons.check), label: const Text('Nhận')),
      if (m['status'] == 'SCHEDULED' && answer != 'DECLINED') TextButton.icon(onPressed: _busy ? null : _decline, icon: const Icon(Icons.close), label: const Text('Từ chối')),
      ]),
    ]);
  }
}
