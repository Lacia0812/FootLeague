import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import 'motion.dart';
import 'site_footer.dart';

/// Scrollable page body: centred, max 1200 wide, gutter by breakpoint.
/// Centring is done with side padding so children stay direct ListView children: wrapping every child in the same widget
/// made inserted/removed rows (e.g. the busy bar) shift-update whole subtrees, and Flutter Web then dropped changed text
/// from the semantics tree (P20 regression found by the Playwright specs).
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.maxWidth = Space.maxContent, this.controller, this.padTop = true, this.hero, this.footer = false});
  final List<Widget> children; final double maxWidth; final ScrollController? controller; final bool padTop;
  /// Optional full-bleed banner above the centred content (explore page, season header).
  final Widget? hero;
  /// Show the site footer (public pages); it sits at the bottom of the screen when the content is short.
  final bool footer;
  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).top; final body = SafeArea(bottom: false, child: LayoutBuilder(builder: _build)); // no AppBar above: stay clear of the phone status bar
    if (inset == 0) return body; // web, or an AppBar above that already styles the status bar
    // Without an AppBar nothing sets the clock/signal colour: light on a navy strip above a banner, otherwise by theme.
    final light = hero != null || Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(statusBarColor: Colors.transparent, statusBarIconBrightness: light ? Brightness.light : Brightness.dark, statusBarBrightness: light ? Brightness.dark : Brightness.light),
      child: hero == null ? body : Stack(children: [body, Positioned(top: 0, left: 0, right: 0, height: inset, child: const ColoredBox(color: AppColors.navyDeep))]));
  }

  Widget _build(BuildContext context, BoxConstraints box) {
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final g = Space.gutter(box.maxWidth);
    final side = box.maxWidth - 2 * g > maxWidth ? (box.maxWidth - maxWidth) / 2 : g;
    // Each block is its own semantics node: plain Text children of a ListView
    // otherwise merge into the scrollable node, whose label Flutter Web drops.
    final items = [for (final (i, c) in children.indexed) Semantics(container: true, child: FadeSlideIn(index: i, child: c))];
    // Phone: room below the last row so it can scroll clear of the gesture bar and the floating assistant button (56 + margins).
    final padding = EdgeInsets.fromLTRB(side, padTop ? g : 0, side, g + Space.lg + (phone && !footer ? 56 + MediaQuery.paddingOf(context).bottom : 0));
    if (hero == null && !footer) return ListView(controller: controller, padding: padding, children: items);
    return CustomScrollView(controller: controller, slivers: [
      if (hero != null) SliverToBoxAdapter(child: Semantics(container: true, child: hero)),
      SliverPadding(padding: padding, sliver: SliverList.list(children: items)),
      if (footer) _SliverFillBottom(child: Align(alignment: Alignment.bottomCenter, child: Semantics(container: true, child: SiteFooter(width: box.maxWidth)))),
    ]);
  }
}

/// Last sliver of a page: as tall as its child's real height, or the space left in the viewport if that is larger,
/// so a footer sits at the bottom of short pages. Unlike SliverFillRemaining(hasScrollBody: false) it measures the child
/// by laying it out instead of trusting intrinsic heights (ConstrainedBox(maxWidth) under-reports them → overflow).
class _SliverFillBottom extends SingleChildRenderObjectWidget {
  const _SliverFillBottom({required Widget super.child});
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSliverFillBottom();
}

class _RenderSliverFillBottom extends RenderSliverSingleBoxAdapter {
  @override
  void performLayout() {
    final box = child;
    if (box == null) { geometry = SliverGeometry.zero; return; }
    double extentOf(RenderBox b) => constraints.axis == Axis.vertical ? b.size.height : b.size.width;
    box.layout(constraints.asBoxConstraints(), parentUsesSize: true); // natural size first
    final remaining = math.max(0.0, constraints.viewportMainAxisExtent - constraints.precedingScrollExtent);
    final extent = math.max(extentOf(box), remaining);
    if (extent > extentOf(box)) box.layout(constraints.asBoxConstraints(minExtent: extent, maxExtent: extent), parentUsesSize: true);
    final painted = calculatePaintOffset(constraints, from: 0, to: extent);
    geometry = SliverGeometry(scrollExtent: extent, paintExtent: painted, cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
      maxPaintExtent: extent, hitTestExtent: painted, hasVisualOverflow: extent > constraints.remainingPaintExtent || constraints.scrollOffset > 0);
    setChildParentData(box, constraints, geometry!);
  }
}

/// Horizontal padding that aligns full-bleed content with [PageBody]'s centred column.
EdgeInsets pageSidePadding(double width, {double maxWidth = Space.maxContent}) {
  final g = Space.gutter(width);
  final side = width - 2 * g > maxWidth ? (width - maxWidth) / 2 : g;
  return EdgeInsets.symmetric(horizontal: side);
}

/// Rounded square with a tinted background and a coloured icon (portal-style accent tile).
class IconTile extends StatelessWidget {
  const IconTile({super.key, required this.icon, required this.color, this.size = 48, this.solid = false});
  final IconData icon; final Color color; final double size; final bool solid;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(width: size, height: size,
      decoration: BoxDecoration(
        color: solid ? null : color.withValues(alpha: dark ? .22 : .12),
        gradient: solid ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [color, Color.lerp(color, Colors.white, .25)!]) : null,
        borderRadius: BorderRadius.circular(size * .3),
        boxShadow: solid ? [BoxShadow(color: color.withValues(alpha: .35), blurRadius: 12, offset: const Offset(0, 5))] : null),
      child: Icon(icon, size: size * .5, color: solid ? Colors.white : dark ? Color.lerp(color, Colors.white, .45) : color));
  }
}

/// Section title with optional trailing action ("Xem tất cả").
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.subtitle});
  final String title; final String? subtitle; final Widget? action;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(padding: const EdgeInsets.only(top: Space.xl, bottom: Space.md), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(title, style: t.titleLarge)),
        if (subtitle != null) Text(subtitle!, style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ])),
      ?action,
    ]));
  }
}

/// Responsive grid of cards: 1 column on phone, 2 on tablet, 3 on desktop (min tile width ~340).
class CardGrid extends StatelessWidget {
  const CardGrid({super.key, required this.children, this.minTileWidth = 340, this.spacing = Space.md});
  final List<Widget> children; final double minTileWidth, spacing;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    var cols = (box.maxWidth / minTileWidth).floor().clamp(1, 4);
    // Avoid a lonely last row (e.g. 4 tiles as 3 + 1): drop a column when that splits the tiles evenly.
    if (cols > 2 && children.length > cols && children.length % cols != 0 && children.length % (cols - 1) == 0) cols -= 1;
    final w = (box.maxWidth - spacing * (cols - 1)) / cols;
    return Wrap(spacing: spacing, runSpacing: spacing, children: [for (final (i, c) in children.indexed) SizedBox(width: w, child: FadeSlideIn(index: i, child: c))]);
  });
}

/// Big-number tile for dashboards.
class KpiTile extends StatelessWidget {
  const KpiTile({super.key, required this.label, required this.value, this.icon, this.onTap, this.color});
  final String label, value; final IconData? icon; final VoidCallback? onTap; final Color? color;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Lift(enabled: onTap != null, child: Card(child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(Space.lg), child: Row(children: [
      if (icon != null) ...[IconTile(icon: icon!, color: color ?? AppColors.accentFor(label)), const SizedBox(width: Space.md)],
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        Text(label, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis),
      ])),
    ])))));
  }
}

/// Large shortcut tile (icon + title + description) for hubs such as dashboard and season management.
class ShortcutTile extends StatelessWidget {
  const ShortcutTile({super.key, required this.icon, required this.title, this.description, required this.onTap});
  final IconData icon; final String title; final String? description; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Lift(child: Card(child: Semantics(button: true, label: title, onTap: onTap, excludeSemantics: true, child: InkWell(onTap: onTap, child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 112), child: Padding(padding: const EdgeInsets.all(Space.lg), child: Row(children: [
      IconTile(icon: icon, color: AppColors.accentFor(title), size: 46), const SizedBox(width: Space.md),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
        if (description != null) ...[const SizedBox(height: 2), Text(description!, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis)],
      ])),
      Icon(Icons.chevron_right, color: c.onSurfaceVariant),
    ])))))));
  }
}

/// Search field with leading icon and clear button; submits on Enter.
class AppSearchField extends StatelessWidget {
  const AppSearchField({super.key, required this.controller, required this.label, required this.onSubmitted, this.onChanged, this.icon = Icons.search});
  final TextEditingController controller; final String label; final ValueChanged<String> onSubmitted; final ValueChanged<String>? onChanged; final IconData icon;
  @override
  Widget build(BuildContext context) => TextField(
    controller: controller, textInputAction: TextInputAction.search, onSubmitted: onSubmitted, onChanged: onChanged,
    decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
  );
}
