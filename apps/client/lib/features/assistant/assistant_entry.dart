import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import '../auth/auth_repository.dart';
import '../../shared/ui/ui.dart';
import '../../shared/main_shell.dart' show topNavMinWidth;
import 'assistant_controller.dart';
import 'assistant_models.dart';
import 'assistant_repository.dart';
import 'assistant_view.dart';

/// Opens the assistant on [topic]: side panel next to the content on wide screens, conversation page otherwise.
/// [ask] is sent once as the first question (e.g. "Tóm tắt trận đấu này") when the conversation is empty.
void openAssistant(BuildContext context, WidgetRef ref, AssistantTopic? topic, {String? ask}) {
  final wide = MediaQuery.sizeOf(context).width >= topNavMinWidth;
  final c = ref.read(assistantProvider.notifier);
  c.open(topic, docked: wide);
  if (ask != null && ref.read(assistantProvider).entries.isEmpty) c.ask(ask);
  if (!wide) GoRouter.of(context).push('/assistant');
}

/// Contextual entry ("Hỏi về giải này", "Tóm tắt trận đấu"). Hidden while the feature is off (404) or unknown,
/// so the main app looks exactly as before when AI_ASSISTANT_ENABLED=false.
class AssistantEntryButton extends ConsumerWidget {
  const AssistantEntryButton({super.key, required this.label, required this.topic, this.ask, this.icon = Icons.auto_awesome_outlined});
  final String label; final AssistantTopic? topic; final String? ask; final IconData icon;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(assistantAvailableProvider).value != true || assistantBlocked(ref)) return const SizedBox.shrink();
    final narrow = MediaQuery.sizeOf(context).width < 600;
    void go() => openAssistant(context, ref, topic, ask: ask);
    return narrow
      ? IconButton(tooltip: label, onPressed: go, icon: Icon(icon))
      : Padding(padding: const EdgeInsets.only(right: Space.xs), child: TextButton.icon(onPressed: go, icon: Icon(icon), label: Text(label)));
  }
}

/// P21.04d: the page currently shown registers what the assistant should be about (route prefix + topic),
/// so the floating button opens on that season or match. Stale entries are ignored by comparing the route.
final assistantPageTopicProvider = StateProvider<({String route, AssistantTopic topic})?>((ref) => null);

class AssistantPageTopic extends ConsumerStatefulWidget {
  const AssistantPageTopic({super.key, required this.route, required this.topic});
  final String route; final AssistantTopic topic;
  @override
  ConsumerState<AssistantPageTopic> createState() => _AssistantPageTopicState();
}
class _AssistantPageTopicState extends ConsumerState<AssistantPageTopic> {
  void _register() => WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) ref.read(assistantPageTopicProvider.notifier).state = (route: widget.route, topic: widget.topic); });
  @override
  void initState() { super.initState(); _register(); }
  @override
  void didUpdateWidget(AssistantPageTopic old) { super.didUpdateWidget(old); if (old.topic.key != widget.topic.key || old.route != widget.route) _register(); }
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Screens where a floating button would cover match operation or editing controls (or that are the chat itself).
/// Owner decision 15/12/2026: the admin side needs no assistant — no button, panel or entry for system-admin accounts, nor on /admin pages.
bool assistantForbiddenRoles(List roles) => roles.any((x) => x is Map && x['role'] == 'ADMIN');
bool assistantBlocked(WidgetRef ref) => assistantForbiddenRoles((ref.read(authRepositoryProvider).user?['roles'] as List?) ?? const []);
bool assistantDockHidden(String loc) => loc == '/assistant' || loc == '/admin' || loc.startsWith('/admin/');
bool assistantFabHidden(String loc) => loc == '/assistant' || loc.startsWith('/admin') || loc.startsWith('/lineups/') || RegExp(r'^/matches/[^/]+/live').hasMatch(loc);

/// Small round floating button (bottom-right) that opens the assistant on the current page's topic.
/// Hidden while the feature is off, while the side panel is open, and on operation/editing screens.
class AssistantFab extends ConsumerWidget {
  const AssistantFab({super.key, required this.location, this.aside});
  final String location;
  /// True while the button should slide out of the way (phones, scrolling down).
  final ValueListenable<bool>? aside;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(assistantAvailableProvider).value != true) return const SizedBox.shrink();
    if (ref.watch(assistantProvider.select((s) => s.docked)) || assistantFabHidden(location) || assistantBlocked(ref)) return const SizedBox.shrink();
    final reg = ref.watch(assistantPageTopicProvider);
    final topic = reg != null && (location == reg.route || location.startsWith('${reg.route}/')) ? reg.topic : null;
    Widget button() => SafeArea(child: Tooltip(
      message: topic == null ? 'Hỏi trợ lý FootLeague' : 'Hỏi trợ lý về ${topic.label}',
      child: Semantics(button: true, label: 'Mở trợ lý FootLeague', excludeSemantics: true, child: Material(
        shape: const CircleBorder(), elevation: 6, shadowColor: Colors.black45, clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: () => openAssistant(context, ref, topic), child: Ink(width: 56, height: 56,
          decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.brand, AppColors.orangeDeep])),
          child: const Icon(Icons.auto_awesome, color: Colors.white, size: 26))),
      )),
    ));
    final still = Motion.off(context);
    return Positioned(right: Space.lg, bottom: Space.lg, child: aside == null ? button() : ValueListenableBuilder(valueListenable: aside!, child: button(), builder: (context, away, child) =>
      IgnorePointer(ignoring: away, child: AnimatedSlide(offset: Offset(0, away ? 1.8 : 0), duration: still ? Duration.zero : Motion.medium, curve: Motion.curve,
        child: AnimatedOpacity(opacity: away ? 0 : 1, duration: still ? Duration.zero : Motion.fast, child: child)))));
  }
}

/// Conversation page for narrow screens and Android (route /assistant, inside the shell).
class AssistantPage extends ConsumerWidget {
  const AssistantPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final available = ref.watch(assistantAvailableProvider);
    void back() { if (context.canPop()) { context.pop(); } else { context.go('/seasons'); } }
    return Scaffold(
      appBar: PageBar(maxWidth: 860, title: const Text('Trợ lý FootLeague'), leading: BackButton(onPressed: back)),
      body: SafeArea(top: false, child: switch (available) {
        AsyncData(value: true) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 860), child: const AssistantChat())),
        AsyncLoading() => const Center(child: CircularProgressIndicator()),
        _ => Center(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Text(problemText[AssistantProblem.disabled]!, textAlign: TextAlign.center))),
      }),
    );
  }
}

/// Side panel shown by the shell next to the page on wide Web layouts.
class AssistantDock extends ConsumerWidget {
  const AssistantDock({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(container: true, label: 'Khung trợ lý', child: Container(
      width: 400,
      decoration: BoxDecoration(color: scheme.surface, border: Border(left: BorderSide(color: scheme.outlineVariant))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.xs, Space.xs), child: Row(children: [
          Icon(Icons.auto_awesome_outlined, color: scheme.primary), const SizedBox(width: Space.xs),
          Expanded(child: Text('Trợ lý FootLeague', style: Theme.of(context).textTheme.titleMedium)),
          IconButton(tooltip: 'Đóng trợ lý', onPressed: ref.read(assistantProvider.notifier).close, icon: const Icon(Icons.close)),
        ])),
        const Expanded(child: AssistantChat()),
      ]),
    ));
  }
}
