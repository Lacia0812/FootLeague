import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/ui/ui.dart';
import 'assistant_controller.dart';
import 'assistant_models.dart';

/// Conversation body shared by the side panel (wide Web) and the conversation page (narrow / Android).
/// Answers are plain text; only server-built sources/links (allow-listed routes) are tappable.
class AssistantChat extends ConsumerStatefulWidget {
  const AssistantChat({super.key, this.onNavigate});
  /// Called before leaving for a source/link route (the page variant closes itself).
  final VoidCallback? onNavigate;
  @override
  ConsumerState<AssistantChat> createState() => _AssistantChatState();
}

class _AssistantChatState extends ConsumerState<AssistantChat> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  @override
  void dispose() { _input.dispose(); _focus.dispose(); _scroll.dispose(); super.dispose(); }

  void _send([String? text]) {
    final q = (text ?? _input.text).trim();
    if (q.isEmpty) return;
    _input.clear();
    ref.read(assistantProvider.notifier).ask(q);
    _focus.requestFocus();
  }

  void _go(String route) {
    if (!isAllowedRoute(route)) return;
    widget.onNavigate?.call();
    GoRouter.of(context).go(route);
  }

  List<String> _suggestions(AssistantTopic? t) {
    if (t?.matchId != null) return const ['Tóm tắt trận đấu này', 'Tỷ số đã là kết quả chính thức chưa?'];
    if (t?.seasonSlug != null) return const ['Bảng xếp hạng hiện tại thế nào?', 'Ai đang dẫn đầu danh sách ghi bàn?', 'Lịch thi đấu sắp tới?', 'Điều lệ thẻ vàng của giải này?'];
    return const ['Có những giải nào đang mở đăng ký?', 'Tối nay đội tôi đá lúc mấy giờ?'];
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(assistantProvider);
    final c = ref.read(assistantProvider.notifier);
    final scheme = Theme.of(context).colorScheme; final text = Theme.of(context).textTheme;
    ref.listen(assistantProvider.select((x) => x.entries.length), (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }));
    final atLimit = s.entries.isNotEmpty && s.entries.last.reply?.status == ReplyStatus.limit;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Topic being asked about + change / restart.
      Container(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.sm, Space.sm),
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.5), border: Border(bottom: BorderSide(color: scheme.outlineVariant))),
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: Space.xs, runSpacing: Space.xs, children: [
          Semantics(container: true, label: 'Đang hỏi về: ${s.topic?.label ?? 'câu hỏi chung'}', child: ExcludeSemantics(child: Chip(
            avatar: Icon(s.topic?.matchId != null ? Icons.sports_soccer : s.topic != null ? Icons.emoji_events_outlined : Icons.public, size: 18),
            label: Text(s.topic == null ? 'Câu hỏi chung' : 'Đang hỏi về: ${s.topic!.label}', overflow: TextOverflow.ellipsis),
          ))),
          if (s.topic != null) TextButton(onPressed: () => c.restart(clearTopic: true), child: const Text('Đổi chủ đề')),
          if (s.entries.isNotEmpty) TextButton.icon(onPressed: () => c.restart(), icon: const Icon(Icons.restart_alt, size: 18), label: const Text('Bắt đầu lại')),
        ]),
      ),
      Expanded(child: s.entries.isEmpty
        ? ListView(padding: const EdgeInsets.all(Space.md), children: [
            Card(clipBehavior: Clip.antiAlias, child: TicketBackdrop(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: Colors.white.withValues(alpha: .16), shape: BoxShape.circle), child: const Icon(Icons.auto_awesome, color: Colors.white)), const SizedBox(width: Space.md),
                Expanded(child: Text('Bạn muốn hỏi gì?', style: text.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800))),
              ]),
              const SizedBox(height: Space.sm),
              Text('Hỏi về lịch thi đấu, kết quả, bảng xếp hạng, thống kê hoặc điều lệ. Trợ lý chỉ tra cứu và giải thích, không thay đổi dữ liệu.', style: text.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: .85))),
            ])))),
            const SizedBox(height: Space.lg),
            Text('Gợi ý', style: text.titleSmall),
            const SizedBox(height: Space.xs),
            for (final q in _suggestions(s.topic)) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Card(child: ListTile(leading: Icon(Icons.chat_bubble_outline, color: scheme.primary), title: Text(q), trailing: const Icon(Icons.north_east, size: 18), enabled: !s.sending, onTap: () => _send(q)))),
          ])
        : ListView.builder(controller: _scroll, padding: const EdgeInsets.all(Space.md), itemCount: s.entries.length, itemBuilder: (context, i) {
            final e = s.entries[i]; final last = i == s.entries.length - 1;
            if (e.fromUser) return _Bubble(mine: true, child: Text(e.text));
            if (e.problem != null) return _ProblemView(problem: e.problem!, last: last, onRetry: c.retry, onLogin: () => _go('/dashboard'));
            return _ReplyView(reply: e.reply!, last: last, busy: s.sending, onChoose: c.choose, onGo: _go, onRestart: () => c.restart());
          })),
      if (s.sending) Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs), child: Row(children: [
        const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: Space.sm),
        const Expanded(child: Text('Đang tra cứu…')),
        TextButton.icon(onPressed: c.stop, icon: const Icon(Icons.stop_circle_outlined, size: 18), label: const Text('Dừng chờ')),
      ]))),
      Padding(padding: const EdgeInsets.fromLTRB(Space.md, Space.xs, Space.sm, Space.md), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.enter): () { if (!s.sending && !atLimit) _send(); }},
          child: TextField(
            key: const Key('assistant-input'), controller: _input, focusNode: _focus, enabled: !atLimit,
            minLines: 1, maxLines: 4, maxLength: 500, textInputAction: TextInputAction.send,
            onSubmitted: (_) { if (!s.sending) _send(); },
            decoration: InputDecoration(labelText: atLimit ? 'Hãy bắt đầu cuộc hội thoại mới' : 'Câu hỏi của bạn', counterText: '', border: const OutlineInputBorder()),
          ),
        )),
        const SizedBox(width: Space.xs),
        IconButton.filled(tooltip: 'Gửi câu hỏi', onPressed: s.sending || atLimit ? null : _send, icon: const Icon(Icons.send)),
      ])),
    ]);
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.mine, required this.child});
  final bool mine; final Widget child;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: Container(
      constraints: const BoxConstraints(maxWidth: 560), margin: const EdgeInsets.only(bottom: Space.sm), padding: const EdgeInsets.all(Space.sm + 2),
      decoration: BoxDecoration(color: mine ? scheme.primaryContainer : scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
      child: DefaultTextStyle.merge(style: TextStyle(color: mine ? scheme.onPrimaryContainer : scheme.onSurface), child: child),
    ));
  }
}

IconData _kindIcon(String kind) => switch (kind) {
  'STANDINGS' => Icons.leaderboard_outlined, 'STATS' => Icons.query_stats, 'SCHEDULE' || 'FIXTURES' => Icons.event_note_outlined,
  'MATCH' => Icons.sports_soccer, 'RULES' => Icons.gavel_outlined, 'CHARTER' => Icons.menu_book_outlined, 'GUIDE' => Icons.help_outline, 'WORK' => Icons.checklist_rtl, 'ACCOUNT' => Icons.person_outline, _ => Icons.emoji_events_outlined,
};

class _ReplyView extends StatelessWidget {
  const _ReplyView({required this.reply, required this.last, required this.busy, required this.onChoose, required this.onGo, required this.onRestart});
  final AssistantReply reply; final bool last, busy;
  final void Function(AssistantOption) onChoose; final void Function(String) onGo; final VoidCallback onRestart;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme; final text = Theme.of(context).textTheme;
    final t = reply.generatedAt.toLocal();
    final meta = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} · ${reply.llm ? 'Trợ lý AI' : 'Tra cứu trực tiếp'}';
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (reply.status == ReplyStatus.refused || reply.status == ReplyStatus.noData) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(reply.status == ReplyStatus.refused ? Icons.block : Icons.info_outline, size: 16, color: scheme.onSurfaceVariant),
        const SizedBox(width: 4), Text(reply.status == ReplyStatus.refused ? 'Ngoài phạm vi tra cứu' : 'Chưa có dữ liệu', style: text.labelMedium),
      ])),
      Text(reply.text),
      if (reply.degraded) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Trợ lý AI tạm thời không phản hồi; đây là câu trả lời tra cứu cơ bản.', style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant))),
      if (reply.options.isNotEmpty) ...[
        const SizedBox(height: Space.sm),
        Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [for (final o in reply.options) ActionChip(label: Text(o.label), onPressed: busy || !last ? null : () => onChoose(o))]),
      ],
      if (reply.sources.isNotEmpty) ...[
        const SizedBox(height: Space.sm),
        Text('Nguồn', style: text.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 4),
        for (final src in reply.sources) _SourceTile(source: src, onTap: () => onGo(src.route)),
      ],
      if (reply.links.isNotEmpty) ...[
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [for (final l in reply.links) OutlinedButton.icon(onPressed: () => onGo(l.route), icon: const Icon(Icons.arrow_forward, size: 16), label: Text(l.label))]),
      ],
      if (reply.status == ReplyStatus.limit && last) ...[
        const SizedBox(height: Space.sm), FilledButton.tonalIcon(onPressed: onRestart, icon: const Icon(Icons.restart_alt), label: const Text('Bắt đầu cuộc hội thoại mới')),
      ],
      const SizedBox(height: 4),
      Text(meta, style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
    ]);
    return Semantics(liveRegion: last, container: true, child: _Bubble(mine: false, child: body));
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({required this.source, required this.onTap});
  final AssistantSource source; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final u = source.updatedAt?.toLocal();
    final details = [
      if (source.official == true) 'chính thức' else if (source.official == false) 'tạm thời',
      if (u != null) 'cập nhật ${u.day.toString().padLeft(2, '0')}/${u.month.toString().padLeft(2, '0')}/${u.year} ${u.hour.toString().padLeft(2, '0')}:${u.minute.toString().padLeft(2, '0')}',
      if (source.timezone != null) 'giờ ${source.timezone}',
    ].join(' · ');
    return Padding(padding: const EdgeInsets.only(bottom: 4), child: Material(color: scheme.surface, borderRadius: BorderRadius.circular(10), child: InkWell(
      borderRadius: BorderRadius.circular(10), onTap: onTap,
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.xs), child: Row(children: [
        Icon(_kindIcon(source.kind), size: 18, color: scheme.primary), const SizedBox(width: Space.xs),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(source.label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (details.isNotEmpty) Text(details, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ])),
        const Icon(Icons.chevron_right, size: 18),
      ])),
    )));
  }
}

class _ProblemView extends StatelessWidget {
  const _ProblemView({required this.problem, required this.last, required this.onRetry, required this.onLogin});
  final AssistantProblem problem; final bool last; final VoidCallback onRetry, onLogin;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final retry = last && const {AssistantProblem.network, AssistantProblem.server, AssistantProblem.stopped, AssistantProblem.busy}.contains(problem);
    return Semantics(liveRegion: last, container: true, child: Container(
      margin: const EdgeInsets.only(bottom: Space.sm), padding: const EdgeInsets.all(Space.sm),
      decoration: BoxDecoration(color: scheme.errorContainer.withValues(alpha: problem == AssistantProblem.stopped ? 0.35 : 0.7), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(problem == AssistantProblem.network ? Icons.wifi_off : Icons.error_outline, size: 18, color: scheme.onErrorContainer), const SizedBox(width: Space.xs),
          Expanded(child: Text(problemText[problem]!, style: TextStyle(color: scheme.onErrorContainer)))]),
        if (retry) Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh, size: 18), label: const Text('Thử lại'))),
        if (problem == AssistantProblem.session && last) Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: onLogin, icon: const Icon(Icons.login, size: 18), label: const Text('Đăng nhập lại'))),
      ]),
    ));
  }
}
