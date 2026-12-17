import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/theme_mode.dart';

/// One-tap light/dark switch (header, rail, phone heroes). "Theo hệ thống" stays in the account settings.
class ThemeToggle extends ConsumerWidget {
  const ThemeToggle({super.key, this.color});
  /// Icon colour on a banner that is dark in both themes.
  final Color? color;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = Theme.of(context).brightness == Brightness.dark; // what is on screen now, also when following the system
    return IconButton(
      tooltip: dark ? 'Chuyển sang giao diện sáng' : 'Chuyển sang giao diện tối', color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
      onPressed: () => ref.read(themeModeProvider.notifier).set(dark ? ThemeMode.light : ThemeMode.dark),
      icon: AnimatedSwitcher(duration: const Duration(milliseconds: 220),
        transitionBuilder: (child, a) => RotationTransition(turns: Tween(begin: .75, end: 1.0).animate(a), child: FadeTransition(opacity: a, child: child)),
        child: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, key: ValueKey(dark), size: 22)));
  }
}
