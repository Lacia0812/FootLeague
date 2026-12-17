import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'team_crest.dart';

/// Titled group (a round, a day, a status) whose rows sit in one card separated by thin dividers.
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.title, this.subtitle, this.icon, this.trailing, required this.children});
  final String title; final String? subtitle; final IconData? icon; final Widget? trailing; final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.only(top: Space.md, bottom: Space.xs), child: Row(children: [
        if (icon != null) ...[Icon(icon, size: 20, color: c.primary), const SizedBox(width: Space.sm)],
        Text(title, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (subtitle != null) ...[const SizedBox(width: Space.sm), Expanded(child: Text('· $subtitle', overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)))],
        if (subtitle == null) const Spacer(), ?trailing,
      ])),
      Card(child: Column(children: [for (final (i, w) in children.indexed) ...[
        if (i > 0) Divider(height: 1, color: c.outlineVariant.withValues(alpha: .5)),
        w,
      ]])),
    ]);
  }
}

/// One fixture inside a [GroupCard]: crests and names either side of "vs", optional tag and trailing action.
class FixtureLine extends StatelessWidget {
  const FixtureLine({super.key, required this.home, required this.away, this.tag, this.trailing, this.onTap});
  final String home, away; final String? tag; final Widget? trailing; final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final name = t.titleSmall?.copyWith(fontWeight: FontWeight.w600);
    return InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm + 2), child: Row(children: [
      if (tag != null) SizedBox(width: 64, child: Text(tag!, style: t.labelMedium?.copyWith(color: c.onSurfaceVariant))),
      Expanded(child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Flexible(child: Text(home, style: name, textAlign: TextAlign.right, maxLines: 2, overflow: TextOverflow.ellipsis)), const SizedBox(width: Space.sm), TeamCrest(name: home, size: 26),
      ])),
      Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md), child: Text('vs', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
      Expanded(child: Row(children: [
        TeamCrest(name: away, size: 26), const SizedBox(width: Space.sm), Flexible(child: Text(away, style: name, maxLines: 2, overflow: TextOverflow.ellipsis)),
      ])),
      if (trailing != null) ...[const SizedBox(width: Space.sm), trailing!],
    ])));
  }
}
