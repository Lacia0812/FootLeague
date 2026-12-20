import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'effects.dart';
import 'keeper.dart';

/// Empty result: icon + message (+ optional action). Not a live region: Flutter Web would duplicate the text in an aria-live node.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.message, this.icon = Icons.inbox_outlined, this.action, this.keeper = false});
  /// The goalkeeper instead of the icon: for a page that has nothing else on it.
  final bool keeper;
  final String message; final IconData icon; final Widget? action;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(padding: const EdgeInsets.symmetric(vertical: Space.xxl, horizontal: Space.lg), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (keeper) const KeeperBadge() else ExcludeSemantics(child: Container(padding: const EdgeInsets.all(Space.lg), decoration: BoxDecoration(color: c.surfaceContainerHighest, shape: BoxShape.circle), child: Icon(icon, size: 32, color: c.onSurfaceVariant))),
      const SizedBox(height: Space.md),
      Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: c.onSurfaceVariant)),
      if (action != null) ...[const SizedBox(height: Space.md), action!],
    ])));
  }
}

/// Error with a retry button; the message should already be Vietnamese (apiMessage or page text).
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.message, this.onRetry});
  final String message; final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) {
    return Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.all(Space.xl), child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const KeeperBadge(mood: KeeperMood.sad),
      const SizedBox(height: Space.sm),
      Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
      if (onRetry != null) ...[const SizedBox(height: Space.md), FilledButton.tonalIcon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Thử lại'))],
    ]))));
  }
}

/// Skeleton placeholder rows while loading (no spinner flash on fast loads).
class LoadingList extends StatelessWidget {
  const LoadingList({super.key, this.count = 4, this.height = 84});
  final int count; final double height;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Semantics(label: 'Đang tải', child: AmbientClock(builder: (_, time) => AnimatedBuilder(animation: time, builder: (_, child) => Opacity(opacity: .72 + .28 * math.cos(time.value * 3.6), child: child), child: Column(children: [
      for (var i = 0; i < count; i++) Container(height: height, margin: const EdgeInsets.only(bottom: Space.md), decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(16))),
    ]))));
  }
}

/// Inline page message that tells success and failure apart (colour + icon). [error] null = guess from the text.
class NoticeBanner extends StatelessWidget {
  const NoticeBanner(this.message, {super.key, this.error, this.onClose});
  final String message; final bool? error; final VoidCallback? onClose;
  static bool looksLikeError(String s) { final t = s.toLowerCase(); return t.startsWith('không') || t.contains('lỗi') || t.contains('thất bại') || t.contains('chưa thể') || t.contains('vui lòng'); }
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme; final bad = error ?? looksLikeError(message);
    return Card(color: bad ? cs.errorContainer : cs.secondaryContainer, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), child: Row(children: [
      Icon(bad ? Icons.error_outline : Icons.check_circle_outline, color: bad ? cs.onErrorContainer : cs.onSecondaryContainer, size: 20), const SizedBox(width: 10),
      Expanded(child: Text(message, style: TextStyle(color: bad ? cs.onErrorContainer : cs.onSecondaryContainer))),
      if (onClose != null) IconButton(visualDensity: VisualDensity.compact, onPressed: onClose, icon: const Icon(Icons.close, size: 18), tooltip: 'Đóng'),
    ])));
  }
}
