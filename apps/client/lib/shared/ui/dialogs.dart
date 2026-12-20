import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Dispose dialog controllers only after the dialog route has finished its exit animation.
/// Disposing right after `await showDialog` (while the TextField — often focused, keyboard open — is still
/// animating out) crashed the Android debug build with `'_dependents.isEmpty': is not true` (KICH-BAN TC-B04).
void disposeAfterRoute(Iterable<TextEditingController> controllers) {
  final list = controllers.toList();
  Future<void>.delayed(const Duration(milliseconds: 600), () { for (final c in list) { c.dispose(); } });
}

/// Reason dialog (≥ [minLength] characters): returns the trimmed text, or null when closed.
/// The controller belongs to the dialog's own State, so it is disposed with the dialog, never before.
Future<String?> askReason(BuildContext context, String title,
    {String? detail, String hint = 'Ít nhất 3 ký tự', String action = 'Xác nhận', String initial = '', int minLength = 3, int maxLength = 300}) =>
  showDialog<String>(context: context, builder: (_) => _ReasonDialog(title: title, detail: detail, hint: hint, action: action, initial: initial, minLength: minLength, maxLength: maxLength));

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.detail, required this.hint, required this.action, required this.initial, required this.minLength, required this.maxLength});
  final String title, hint, action, initial; final String? detail; final int minLength, maxLength;
  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  late final _c = TextEditingController(text: widget.initial);
  @override
  void dispose() { _c.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final ok = _c.text.trim().length >= widget.minLength;
    return AlertDialog(title: Text(widget.title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (widget.detail != null) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Text(widget.detail!)),
        TextField(controller: _c, autofocus: true, maxLength: widget.maxLength, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: 'Lý do', hintText: widget.hint)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Hủy')),
        FilledButton(onPressed: ok ? () => Navigator.pop(context, _c.text.trim()) : null, child: Text(widget.action))]);
  }
}

/// Yes/no confirmation for actions that change official data or cannot be undone. Returns true only on confirm.
Future<bool> confirmAction(BuildContext context, String title, {String? detail, String action = 'Xác nhận', bool danger = false}) async =>
  await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: Text(title),
    content: detail == null ? null : SingleChildScrollView(child: Text(detail)),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')),
      FilledButton(style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error, foregroundColor: Theme.of(ctx).colorScheme.onError) : null,
        onPressed: () => Navigator.pop(ctx, true), child: Text(action))])) ?? false;

/// Floating feedback after a quick action, visible even when the page is scrolled away from its top banner.
void showDone(BuildContext context, String message, {bool error = false}) {
  final m = ScaffoldMessenger.maybeOf(context); if (m == null) return;
  m..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating,
    backgroundColor: error ? Theme.of(context).colorScheme.error : null));
}
