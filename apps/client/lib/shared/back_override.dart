import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

/// A page may name its own parent for back when the parent depends on who is viewing, not on the path alone
/// (P22 F3: venue staff on /bookings/:id go back to /manage/rental, customers to /bookings). Matched by route.
final backOverrideProvider = StateProvider<({String route, String target})?>((ref) => null);

/// Parent for back: the page's override when it matches the current route, else the path rule.
String? resolveBackTarget(String location, ({String route, String target})? override, String? Function(String) byPath) =>
  override != null && override.route == location ? override.target : byPath(location);

/// Pages opened since the last top-level tab, newest last (P22.34). Pages are opened with go(), which keeps no stack, so without
/// this back jumped from a match to Khám phá instead of the schedule, statistics or club page it was opened from.
class PageTrail {
  final List<Uri> _pages = [];
  static const _limit = 30;

  /// The shell shows [uri]; [root]: a top-level tab, where a new trail starts.
  void visit(Uri uri, {bool root = false}) {
    if (root) { _pages..clear()..add(uri); return; }
    if (_pages.isNotEmpty && _pages.last.path == uri.path) { _pages.last = uri; return; }
    if (_pages.length > 1 && _pages[_pages.length - 2].path == uri.path) { _pages.removeLast(); _pages.last = uri; return; }
    _pages.add(uri); if (_pages.length > _limit) _pages.removeAt(0);
  }

  /// The page on screen switched to a part with its own address (a tab): coming back opens that part again.
  void refine(Uri uri) { if (_pages.isNotEmpty && _pages.last.path == uri.path) _pages.last = uri; }

  String? get previous => _pages.length > 1 ? '${_pages[_pages.length - 2]}' : null;
}
final pageTrailProvider = Provider((_) => PageTrail());

/// Back arrow of a page: the stacked page below, else the page the user came from, else [parent] (page opened by a direct link).
void goBack(BuildContext context, String parent) {
  if (context.canPop()) { context.pop(); return; }
  context.go(ProviderScope.containerOf(context, listen: false).read(pageTrailProvider).previous ?? parent);
}
