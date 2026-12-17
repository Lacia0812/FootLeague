import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'decor.dart';
import 'layout.dart';

/// App bar whose back button, title and actions line up with the centred [PageBody] column of the same [maxWidth].
/// Phones keep the ordinary Material app bar.
class PageBar extends StatelessWidget implements PreferredSizeWidget {
  const PageBar({super.key, required this.title, this.leading, this.actions = const [], this.tabs, this.maxWidth = Space.maxContent});
  final Widget title; final Widget? leading; final List<Widget> actions; final double maxWidth;
  /// Labels of a scrollable tab strip under the title (needs a DefaultTabController above).
  final List<String>? tabs;
  @override
  Size get preferredSize => Size.fromHeight(kToolbarHeight + (tabs == null ? 0 : kTextTabBarHeight));
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final wide = box.maxWidth >= Breakpoints.compact;
    final side = pageSidePadding(box.maxWidth, maxWidth: maxWidth).left;
    const inset = 12.0; // an icon button draws its 24 px icon 12 px inside its 48 px box
    return AppBar(
      automaticallyImplyLeading: false, title: title, actions: actions,
      leading: leading == null || !wide ? leading : Padding(padding: EdgeInsets.only(left: side - inset), child: leading),
      leadingWidth: leading == null || !wide ? null : side - inset + 48,
      titleSpacing: !wide ? null : leading == null ? side : 4,
      actionsPadding: wide ? EdgeInsets.only(right: side - inset) : null,
      bottom: tabs == null ? null : TabBar(isScrollable: true, tabAlignment: TabAlignment.start,
        padding: EdgeInsets.only(left: wide ? side - 16 : 0), tabs: [for (final t in tabs!) Tab(text: t)]), // 16 = Material tab label padding
    );
  });
}

/// Full-bleed navy banner that replaces the app bar: back button and actions on top, [child] below, aligned with [PageBody].
class PageHero extends StatelessWidget {
  const PageHero({super.key, required this.title, required this.onBack, required this.child, this.actions = const [], this.maxWidth = Space.maxContent, this.tint});
  final Color? tint;
  final String title; final VoidCallback onBack; final Widget child; final List<Widget> actions; final double maxWidth;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(builder: (context, box) => HeroBackdrop(tint: tint, child: Padding(
      padding: pageSidePadding(box.maxWidth, maxWidth: maxWidth).add(EdgeInsets.only(top: Space.sm, bottom: box.maxWidth < Breakpoints.compact ? Space.xl : 36)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        IconTheme.merge(data: const IconThemeData(color: Colors.white), child: Row(children: [
          Transform.translate(offset: const Offset(-12, 0), child: BackButton(color: Colors.white, onPressed: onBack)),
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(color: Colors.white.withValues(alpha: .8)))),
          ...actions,
        ])),
        const SizedBox(height: Space.md),
        child,
      ]),
    )));
  }
}

/// Small translucent label for dark banners.
class HeroChip extends StatelessWidget {
  const HeroChip(this.label, {super.key, this.icon});
  final String label; final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(999), border: Border.all(color: Colors.white.withValues(alpha: .25))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) ...[Icon(icon, size: 16, color: const Color(0xffffb27a)), const SizedBox(width: 6)],
      Flexible(child: Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Colors.white))),
    ]));
}

/// Outlined button style readable on a dark banner.
ButtonStyle heroOutlinedStyle() => OutlinedButton.styleFrom(backgroundColor: Colors.transparent, foregroundColor: Colors.white, iconColor: Colors.white, side: BorderSide(color: Colors.white.withValues(alpha: .6)));

/// Text that wraps between words but never inside one: the font shrinks until the longest word fits the width.
class WordFitText extends StatelessWidget {
  const WordFitText(this.text, {super.key, required this.style, this.textAlign = TextAlign.center, this.maxLines = 3, this.minFontSize = 9});
  final String text; final TextStyle style; final TextAlign textAlign; final int maxLines; final double minFontSize;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final scaler = MediaQuery.textScalerOf(context); final full = DefaultTextStyle.of(context).style.merge(style);
    var widest = 0.0;
    for (final word in text.trim().split(RegExp(' +'))) {
      final p = TextPainter(text: TextSpan(text: word, style: full), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout();
      if (p.width > widest) widest = p.width;
      p.dispose();
    }
    final size = full.fontSize ?? 14;
    final double fit = widest + 1 > box.maxWidth ? (size * box.maxWidth / (widest + 1)).clamp(math.min<double>(size, minFontSize * size / scaler.scale(size)), size).toDouble() : size; // the minimum is the size on screen
    return Text(text, textAlign: textAlign, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style.copyWith(fontSize: fit));
  });
}
