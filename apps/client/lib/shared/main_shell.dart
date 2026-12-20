import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/feature_flags.dart';
import '../core/network/public_cache.dart';
import '../core/push/push_platform.dart';
import '../core/push/push_session.dart';
import '../core/realtime/providers.dart';
import '../core/site_info.dart';
import 'external_link.dart' if (dart.library.js_interop) 'external_link_web.dart' as ext;
import 'back_override.dart';
import 'ui/ui.dart';
import '../features/assistant/assistant_controller.dart';
import '../features/assistant/assistant_entry.dart';
import '../features/auth/auth_repository.dart';
import '../features/auth/profile_photo.dart';
import '../features/social/notifications_page.dart' show pushRoute;

const shellTabs = [
  ('/seasons', 'Khám phá', Icons.explore_outlined, Icons.explore),
  ('/schedule', 'Lịch', Icons.event_outlined, Icons.event),
  ('/follows', 'Theo dõi', Icons.star_outline, Icons.star),
  ('/notifications', 'Thông báo', Icons.notifications_none, Icons.notifications),
  ('/dashboard', 'Tài khoản', Icons.person_outline, Icons.person),
];

/// Role-based management destinations shown on tablet/desktop rail (phones reach them from the account hub).
typedef ManageItem = (String path, String label, IconData icon, IconData selected);
List<ManageItem> manageItemsFor(List roles) {
  bool has(String r) => roles.any((x) => x is Map && x['role'] == r);
  return [
    if (has('ADMIN')) ('/admin', 'Quản trị phân quyền', Icons.admin_panel_settings_outlined, Icons.admin_panel_settings),
    if (has('ORGANIZER') || has('ADMIN')) ('/manage', 'Quản lý mùa giải', Icons.dashboard_customize_outlined, Icons.dashboard_customize),
    ('/teams', 'Đội của tôi', Icons.shield_outlined, Icons.shield),
  ];
}

/// Which destination a path belongs to; detail pages light up their parent tab.
int tabIndexFor(String location) {
  final i = shellTabs.indexWhere((t) => location == t.$1 || location.startsWith('${t.$1}/'));
  if (i >= 0) return i;
  if (location.startsWith('/matches/') && !location.endsWith('/live')) return 0;
  if (location == '/settings/notifications') return 3;
  return -1;
}

/// A system admin works in the back office: the public tabs (Khám phá, Lịch, Theo dõi, Thông báo) give way to labelled admin
/// destinations, on every layout (top header, rail, phone bar). Public pages stay reachable by link.
bool isAdminMode(List roles) => roles.any((x) => x is Map && x['role'] == 'ADMIN');

/// Public venue search and the user's own bookings (the header's "Đặt sân" pill lights up on these).
bool isBookingLocation(String location) => location == '/venues' || location.startsWith('/venues/') || location == '/bookings' || location.startsWith('/bookings/');

String unreadLabel(int n) => n > 99 ? '99+' : '$n';

/// Admin pages opened by address: anyone else gets one clear line instead of an empty admin form. The server refuses the data anyway.
class AdminGate extends ConsumerWidget {
  const AdminGate({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authRepositoryProvider);
    // No user yet = the session is still being restored, or a guest: the page itself waits or sends them to sign-in.
    return ListenableBuilder(listenable: auth, builder: (context, _) => auth.user == null || isAdminMode(auth.user!['roles'] as List? ?? const []) ? child : _refused(context));
  }
  Widget _refused(BuildContext context) => Scaffold(body: Center(child: EmptyState(icon: Icons.lock_outline, message: 'Trang này chỉ dành cho quản trị hệ thống.',
        action: FilledButton.tonal(onPressed: () => context.go('/seasons'), child: const Text('Về Khám phá')))));
}
List<ManageItem> adminNavItems(List roles) {
  bool has(String r) => roles.any((x) => x is Map && x['role'] == r);
  return [
    ('/admin', 'Phân quyền', Icons.admin_panel_settings_outlined, Icons.admin_panel_settings),
    ('/admin/audit', 'Nhật ký', Icons.manage_search_outlined, Icons.manage_search),
    ('/admin/organizer-requests', 'Yêu cầu BTC', Icons.how_to_reg_outlined, Icons.how_to_reg),
    ('/manage', 'Mùa giải', Icons.dashboard_customize_outlined, Icons.dashboard_customize),
    if (has('TEAM_MANAGER')) ('/teams', 'Đội của tôi', Icons.shield_outlined, Icons.shield),
  ];
}

/// Short labels for the phone bar (five items, ~80 px each); the full name stays as the tooltip.
String shortNavLabel(ManageItem item) => switch (item.$1) {
  '/admin' => 'Vai trò', '/admin/audit' => 'Nhật ký', '/admin/organizer-requests' => 'Yêu cầu', '/manage' => 'Mùa giải', '/teams' => 'Đội', _ => item.$2,
};

int? manageIndexFor(String location, List<ManageItem> items, [List roles = const []]) {
  // Most specific item first (e.g. /admin/audit before /admin).
  var best = -1;
  for (final (i, m) in items.indexed) {
    if ((location == m.$1 || location.startsWith('${m.$1}/')) && (best < 0 || m.$1.length > items[best].$1.length)) best = i;
  }
  if (best >= 0) return best;
  String? root;
  if (location.startsWith('/manage')) {
    root = '/manage';
  } else if (location == '/admin' || location.startsWith('/admin/')) {
    root = '/admin';
  } else if (location.startsWith('/teams') || location.startsWith('/registrations') || location.startsWith('/lineups')) {
    root = '/teams';
  }
  // An organizer who manages no team reviews registrations from season management.
  if (location.startsWith('/registrations') && !roles.any((x) => x is Map && x['role'] == 'TEAM_MANAGER') && roles.any((x) => x is Map && x['role'] == 'ORGANIZER')) root = '/manage';
  final i = items.indexWhere((m) => m.$1 == root);
  return i < 0 ? null : i;
}

/// Phones show the bottom bar only on top-level tabs; detail/operation pages get the full height and a back button.
bool isTabRoot(String location) => shellTabs.any((t) => t.$1 == location);

/// Where the Android system back goes when there is no page to pop (pages are opened with context.go, so the stack is often
/// one page deep): the same parent the AppBar back buttons use. null only on the home tab, where back leaves the app.
String? backTarget(String location) {
  if (location == shellTabs.first.$1) return null;
  if (location.startsWith('/lineups/') || (location.startsWith('/matches/') && location.endsWith('/live'))) return '/dashboard';
  if (location == '/teams' || location == '/manage' || location == '/admin') return '/dashboard';
  if (location.startsWith('/teams/') || location.startsWith('/registrations')) return '/teams';
  // P22: booking pages (venue staff reach the rental screen without season management, so it backs to the account page).
  if (location.startsWith('/bookings/')) return '/bookings';
  if (location.startsWith('/venues/')) return '/venues';
  if (location == '/venues') return shellTabs.first.$1; // P22.40: reached from Explore or the header
  if (location == '/bookings' || location == '/manage/rental') return '/dashboard';
  if (location.startsWith('/manage/')) return '/manage';
  if (location.startsWith('/admin/')) return '/admin';
  final tab = tabIndexFor(location);
  if (tab >= 0 && !isTabRoot(location)) return shellTabs[tab].$1;
  return shellTabs.first.$1;
}

/// Phone bar whose labels all stay on one line at one size. On narrow screens or with large system text the longest label
/// ("Thông báo") used to wrap to two lines while its neighbours kept one.
class OneLineNavBar extends StatelessWidget {
  const OneLineNavBar({super.key, required this.selectedIndex, required this.onDestinationSelected, required this.destinations});
  final int selectedIndex; final ValueChanged<int> onDestinationSelected; final List<NavigationDestination> destinations;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final theme = NavigationBarTheme.of(context);
    final base = theme.labelTextStyle?.resolve(const {WidgetState.selected}) ?? Theme.of(context).textTheme.labelMedium!;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3); // the same cap NavigationBar puts on its labels
    var widest = 0.0;
    for (final d in destinations) {
      final p = TextPainter(text: TextSpan(text: d.label, style: base), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout();
      if (p.width > widest) widest = p.width;
      p.dispose();
    }
    final slot = box.maxWidth / destinations.length - 4; // 2 px of air on each side
    final k = widest <= slot ? 1.0 : slot / widest;
    final bar = NavigationBar(selectedIndex: selectedIndex, onDestinationSelected: onDestinationSelected, destinations: destinations);
    return k == 1 ? bar : NavigationBarTheme(data: theme.copyWith(labelTextStyle: WidgetStateProperty.resolveWith((s) {
      final t = theme.labelTextStyle?.resolve(s) ?? base;
      return t.copyWith(fontSize: (t.fontSize ?? 12) * k, letterSpacing: (t.letterSpacing ?? 0) * k);
    })), child: bar);
  });
}

/// Adaptive navigation: NavigationBar (<600), NavigationRail (600–1279), extended rail with brand + management group (≥1280).
/// Same destinations and routes everywhere; every page (public and private) lives inside this shell.
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key, required this.location, required this.child, this.uri});
  final String location;
  /// Full address, so back returns to the same filter or tab.
  final Uri? uri;
  final Widget child;
  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  StreamSubscription<Map>? _sub;
  /// Phones: the assistant button steps aside while the user scrolls down and returns on scrolling up.
  final _fabAside = ValueNotifier(false);
  void _visit() => ref.read(pageTrailProvider).visit(widget.uri ?? Uri(path: widget.location), root: isTabRoot(widget.location));
  bool _scrolled(UserScrollNotification n) {
    if (n.metrics.axis == Axis.vertical && n.direction != ScrollDirection.idle) _fabAside.value = n.direction == ScrollDirection.reverse;
    return false;
  }
  @override
  void didUpdateWidget(MainShell old) { super.didUpdateWidget(old); _visit(); if (old.location != widget.location) _fabAside.value = false; }
  @override
  void initState() {
    super.initState();
    _visit();
    Future.microtask(() async {
      final auth = ref.read(authRepositoryProvider);
      try { await auth.restore(); } catch (_) { return; }
      if (!mounted) return;
      _startPush(auth);
      if (auth.user != null) { await _refreshUnread(); _sub = ref.read(liveSyncProvider).notifications.listen((_) => _refreshUnread()); }
    });
  }
  /// Router and messenger belong to the app, so they outlive this shell (it is rebuilt after every sign-in; the session starts once).
  void _startPush(AuthRepository auth) {
    final router = GoRouter.of(context); final messenger = ScaffoldMessenger.of(context);
    void open(PushNote n) {
      final id = n.data['notificationId'];
      if (id != null && auth.user != null) unawaited(auth.dio.post('me/notifications/$id/read').then((_) {}, onError: (_) {}));
      router.go(pushRoute(n.data));
    }
    ref.read(pushSessionProvider).start(onOpened: open, onForeground: (n) => messenger.showSnackBar(SnackBar(
      content: Text(n.body.isEmpty ? n.title : '${n.title}\n${n.body}'), action: SnackBarAction(label: 'Xem', onPressed: () => open(n)))));
  }
  Future<void> _refreshUnread() async {
    try { final r = await ref.read(authRepositoryProvider).dio.get('me/notifications'); if (mounted) ref.read(unreadProvider.notifier).state = r.data['unread'] as int; } catch (_) {}
  }
  @override
  void dispose() { _sub?.cancel(); _fabAside.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authRepositoryProvider);
    // Android back is claimed for pages with a parent in FootLeagueApp.onNavigationNotification (predictive back, targetSdk 36).
    return BackButtonListener(onBackButtonPressed: _onSystemBack,
      child: ListenableBuilder(listenable: auth, builder: (context, _) => _build(context, (auth.user?['roles'] as List?) ?? const [], auth.user != null)));
  }

  /// Android system back: pop when a page (or dialog) is stacked; otherwise go to the parent instead of closing the app.
  Future<bool> _onSystemBack() async {
    final router = GoRouter.of(context);
    if (router.canPop()) return false;
    final target = ref.read(pageTrailProvider).previous ?? resolveBackTarget(widget.location, ref.read(backOverrideProvider), backTarget);
    if (target == null) return false;
    router.go(target);
    return true;
  }

  Widget _build(BuildContext context, List roles, bool signedIn) {
    final loc = widget.location; final unread = ref.watch(unreadProvider);
    final width = MediaQuery.sizeOf(context).width;
    final scheme = Theme.of(context).colorScheme;
    final tab = tabIndexFor(loc);
    final admin = isAdminMode(roles);
    final manage = roles.isEmpty ? const <ManageItem>[] : admin ? adminNavItems(roles) : manageItemsFor(roles);
    final manageIndex = manageIndexFor(loc, manage, roles);
    Widget icon(int i, {bool selected = false}) {
      final ic = Icon(selected ? shellTabs[i].$4 : shellTabs[i].$3);
      return i == 3 && unread > 0 ? Badge(label: Text(unreadLabel(unread)), child: ic) : ic;
    }
    final page = ValueListenableBuilder<DateTime?>(valueListenable: PublicCache.servedFrom, builder: (context, at, _) => Column(children: [
      // On a phone the banner takes the status-bar inset (it was drawn under the system status bar) and the page below drops its own.
      if (at != null) SafeArea(bottom: false, child: Semantics(liveRegion: true, child: MaterialBanner(leading: const Icon(Icons.wifi_off),
        content: Text('Đang xem dữ liệu đã lưu lúc ${at.toLocal().toString().substring(0, 16)} (không có mạng).'), actions: const [SizedBox.shrink()]))),
      // The page navigator is its own semantics container: the route's modal barrier (BlockSemantics) would otherwise drop the
      // shell parts painted before it (top header, offline banner) from the accessibility tree. The MediaQuery wrapper is always
      // present (only removeTop changes) so the page keeps its state when the banner appears or goes away.
      Expanded(child: Semantics(container: true, child: MediaQuery.removePadding(context: context, removeTop: at != null, child: widget.child))),
    ]));
    // P21.04d: floating assistant button over the page (hidden on operation screens and while the side panel is open).
    // fit: expand — the hidden button is a zero-size child; a loose Stack (phone Scaffold body) would otherwise shrink the page to 0×0.
    final body = Stack(fit: StackFit.expand, children: [
      NotificationListener<UserScrollNotification>(onNotification: _scrolled, child: page),
      AssistantFab(location: loc, aside: width < Breakpoints.compact ? _fabAside : null),
    ]);

    if (width < Breakpoints.compact && admin) {
      // Phone, admin: back-office destinations + account.
      final items = [...manage, ('/dashboard', 'Tài khoản', Icons.person_outline, Icons.person)];
      final at = loc == '/dashboard' ? items.length - 1 : manageIndex;
      final showBar = items.any((m) => m.$1 == loc);
      return Scaffold(
        body: body,
        bottomNavigationBar: showBar ? OneLineNavBar(selectedIndex: at ?? 0, onDestinationSelected: (i) => context.go(items[i].$1),
          destinations: [for (final m in items) NavigationDestination(icon: Icon(m.$3), selectedIcon: Icon(m.$4), label: shortNavLabel(m), tooltip: m.$2)]) : null,
      );
    }
    if (width < Breakpoints.compact) {
      final showBar = isTabRoot(loc);
      return Scaffold(
        body: body,
        bottomNavigationBar: showBar ? OneLineNavBar(selectedIndex: tab < 0 ? 0 : tab, onDestinationSelected: (i) => context.go(shellTabs[i].$1),
          destinations: [for (var i = 0; i < shellTabs.length; i++) NavigationDestination(icon: icon(i), selectedIcon: icon(i, selected: true), label: shellTabs[i].$2)]) : null,
      );
    }

    // Desktop: portal-style top header (brand · main tabs · management + account on the right).
    if (width >= topNavMinWidth) {
      // P21: assistant side panel next to the page (never on its own conversation page).
      final docked = ref.watch(assistantProvider.select((s) => s.docked)) && !assistantDockHidden(loc) && !assistantForbiddenRoles(roles);
      return Scaffold(body: Column(children: [
        _TopHeader(location: loc, tab: tab, manage: manage, manageIndex: manageIndex, signedIn: signedIn, unread: unread, admin: admin),
        Expanded(child: docked ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: body), const AssistantDock()]) : body),
      ]));
    }

    if (admin) {
      final items = [...manage, ('/dashboard', 'Tài khoản', Icons.person_outline, Icons.person)];
      return Scaffold(body: Row(children: [
        NavigationRail(
          selectedIndex: loc == '/dashboard' ? items.length - 1 : manageIndex, onDestinationSelected: (i) => context.go(items[i].$1), labelType: NavigationRailLabelType.all,
          leading: const Padding(padding: EdgeInsets.symmetric(vertical: Space.md), child: _Brand(extended: false, home: '/admin')), trailing: const Column(mainAxisSize: MainAxisSize.min, children: [_PublicSiteButton(), ThemeToggle()]),
          destinations: [for (final m in items) NavigationRailDestination(icon: Icon(m.$3), selectedIcon: Icon(m.$4), label: Text(m.$2))],
        ),
        VerticalDivider(width: 1, color: scheme.outlineVariant),
        Expanded(child: body),
      ]));
    }
    final all = [
      for (var i = 0; i < shellTabs.length; i++) NavigationRailDestination(icon: icon(i), selectedIcon: icon(i, selected: true), label: Text(shellTabs[i].$2)),
      for (final (n, m) in manage.indexed) NavigationRailDestination(icon: Icon(m.$3), selectedIcon: Icon(m.$4), label: Text(m.$2),
        padding: n == 0 ? const EdgeInsets.only(top: Space.lg) : EdgeInsets.zero),
    ];
    final selected = tab >= 0 ? tab : manageIndex != null ? shellTabs.length + manageIndex : null;
    void go(int i) => context.go(i < shellTabs.length ? shellTabs[i].$1 : manage[i - shellTabs.length].$1);
    return Scaffold(body: Row(children: [
      NavigationRail(
        selectedIndex: selected, onDestinationSelected: go, labelType: NavigationRailLabelType.all,
        leading: const Padding(padding: EdgeInsets.symmetric(vertical: Space.md), child: _Brand(extended: false)), trailing: const ThemeToggle(),
        destinations: all,
      ),
      VerticalDivider(width: 1, color: scheme.outlineVariant),
      Expanded(child: body),
    ]));
  }
}

/// The admin console has no public tabs; this is the way to what visitors see.
class _PublicSiteButton extends StatelessWidget {
  const _PublicSiteButton();
  @override
  Widget build(BuildContext context) => IconButton(tooltip: 'Xem trang công khai', onPressed: () => context.go('/seasons'), icon: const Icon(Icons.explore_outlined));
}

/// Width from which the shell uses the top header instead of the rail.
const topNavMinWidth = 1100.0;
/// Width from which the header also has room for the Android download (narrower: it sits in the Explore hero).
const headerDownloadMinWidth = 1500.0;

class _TopHeader extends StatelessWidget {
  const _TopHeader({required this.location, required this.tab, required this.manage, required this.manageIndex, required this.signedIn, required this.unread, this.admin = false});
  final String location; final int tab; final List<ManageItem> manage; final int? manageIndex; final bool signedIn; final int unread; final bool admin;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme; final t = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    final roomy = width >= 1600; // full management labels and "Tải app Android"; narrower they would push the main tabs off the bar
    final gutter = Space.gutter(width);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final onAuthPage = location == '/login' || location == '/register' || location.startsWith('/auth');
    return Material(color: dark ? c.surfaceContainerLow : Colors.white, elevation: 0, child: Column(mainAxisSize: MainAxisSize.min, children: [
      // Thin navy strip, like a sports portal's top bar.
      Container(width: double.infinity, color: AppColors.navy, padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 7),
        child: Row(children: [
          const Icon(Icons.sports_soccer, size: 15, color: Color(0xffffb4b8)), const SizedBox(width: Space.sm),
          Expanded(child: Text('Nền tảng quản lý giải bóng đá phong trào', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium?.copyWith(color: Colors.white70, fontWeight: FontWeight.w500))),
          Text('Web · Android', style: t.labelMedium?.copyWith(color: Colors.white54, fontWeight: FontWeight.w500)),
        ])),
      DecoratedBox(
        // Opaque: otherwise the shadow shows through the bar as a grey smear.
        decoration: BoxDecoration(color: dark ? c.surfaceContainerLow : Colors.white, border: Border(bottom: BorderSide(color: c.outlineVariant)), boxShadow: softShadow(context)),
        child: Padding(padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 12), child: Row(children: [
          _Brand(extended: true, home: admin ? '/admin' : '/seasons'),
          const SizedBox(width: Space.xl),
          if (admin) Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            for (final (i, m) in manage.indexed) Padding(padding: const EdgeInsets.only(right: 4), child: NavPill(
              label: m.$2, icon: manageIndex == i ? m.$4 : m.$3, selected: manageIndex == i, onTap: () => context.go(m.$1))),
          ])))
          else Expanded(child: Consumer(builder: (context, ref, _) {
            // P22.40: venue booking for guests and every signed-in role except admin (phones get a card on Explore instead).
            final booking = flagsOf(ref).booking;
            final items = [
              for (var i = 0; i < 4; i++) (label: shellTabs[i].$2, icon: tab == i ? shellTabs[i].$4 : shellTabs[i].$3, selected: tab == i,
                badge: i == 3 && unread > 0 ? unreadLabel(unread) : null, path: shellTabs[i].$1),
              if (booking) (label: 'Đặt sân', icon: isBookingLocation(location) ? Icons.stadium : Icons.stadium_outlined, selected: isBookingLocation(location), badge: null, path: '/venues'),
            ];
            return LayoutBuilder(builder: (context, box) {
              // Every label stays whole: when the row does not fit, the pills tighten, then fall back to icons (name in the tooltip).
              final density = navDensityFor(context, [for (final m in items) m.label], box.maxWidth - (unread > 0 ? 32 : 0)); // the unread count beside its label
              return SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                for (final m in items) Padding(padding: EdgeInsets.only(right: density == NavDensity.regular ? 4 : 2), child: NavPill(
                  label: m.label, icon: m.icon, selected: m.selected, badge: m.badge, dense: density == NavDensity.dense, iconOnly: density == NavDensity.icons, onTap: () => context.go(m.path))),
              ]));
            });
          })),
          const SizedBox(width: Space.md),
          if (!admin) for (final (i, m) in manage.indexed) Padding(padding: const EdgeInsets.only(right: 4), child: NavPill(
            label: m.$2, icon: manageIndex == i ? m.$4 : m.$3, selected: manageIndex == i, iconOnly: !roomy, onTap: () => context.go(m.$1))),
          if (admin) const _PublicSiteButton(), const ThemeToggle(), const SizedBox(width: Space.xs),
          if (signedIn) ...[
            const SizedBox(width: Space.xs),
            Consumer(builder: (context, ref, _) { final auth = ref.watch(authRepositoryProvider); return NavPill(label: 'Tài khoản', leading: auth.avatar == null ? null : ProfileAvatar(auth: auth, size: 24), icon: location == '/dashboard' ? Icons.person : Icons.person_outline, selected: location == '/dashboard', style: NavPillStyle.outlined, onTap: () => context.go('/dashboard')); }),
          ] else if (!onAuthPage) ...[
            // Web only: the installed app has nothing to download.
            if (ext.canOpenExternal && width >= headerDownloadMinWidth) ...[
              NavPill(label: roomy ? 'Tải app Android' : 'Tải app', icon: Icons.android, style: NavPillStyle.outlined, onTap: () => ext.openExternal(SiteInfo.androidApk)),
              const SizedBox(width: Space.sm),
            ],
            NavPill(label: 'Đăng nhập', icon: Icons.login, style: NavPillStyle.outlined, onTap: () => context.go('/login')),
            const SizedBox(width: Space.sm),
            NavPill(label: 'Đăng ký', icon: Icons.person_add_alt_1, style: NavPillStyle.filled, onTap: () => context.go('/register')),
          ],
        ])),
      ),
    ]));
  }
}

enum NavPillStyle { nav, outlined, filled }
enum NavDensity { regular, dense, icons }

/// How the header's main pills fit in [maxWidth]: measured with the real label style and text scale (selected weight, the widest).
NavDensity navDensityFor(BuildContext context, List<String> labels, double maxWidth) {
  final style = Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800);
  final scaler = MediaQuery.textScalerOf(context);
  var text = 0.0;
  for (final l in labels) {
    final p = TextPainter(text: TextSpan(text: l, style: style), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout();
    text += p.width; p.dispose();
  }
  final icon = scaler.scale(20) + 8; // icon + gap, per pill
  if (text + labels.length * (icon + 32 + 4) <= maxWidth) return NavDensity.regular;
  if (text + labels.length * (icon + 20 + 2) <= maxWidth) return NavDensity.dense;
  return NavDensity.icons;
}

/// Header navigation pill. Exposed to assistive tech as a link (not a button) so it never shadows a page's own action of the same name.
class NavPill extends StatefulWidget {
  const NavPill({super.key, required this.label, required this.icon, required this.onTap, this.selected = false, this.badge, this.iconOnly = false, this.dense = false, this.style = NavPillStyle.nav, this.leading});
  /// Shown instead of the icon (own profile photo).
  final Widget? leading;
  final String label; final IconData icon; final VoidCallback onTap; final bool selected; final String? badge; final bool iconOnly; final NavPillStyle style;
  /// Narrower padding, used when the header row is short of room.
  final bool dense;
  @override
  State<NavPill> createState() => _NavPillState();
}

class _NavPillState extends State<NavPill> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme; final t = Theme.of(context).textTheme;
    final active = widget.selected || _hover;
    final (bg, fg, border) = switch (widget.style) {
      // Brand red with white text in both themes (dark-mode onPrimary is dark red: unreadable on the hover colour).
      NavPillStyle.filled => (_hover ? AppColors.brandDeep : AppColors.brand, Colors.white, null),
      NavPillStyle.outlined => (widget.selected ? c.primaryContainer : Colors.transparent, active ? c.primary : c.onSurface, active ? c.primary : c.outline),
      NavPillStyle.nav => (widget.selected ? c.primaryContainer : _hover ? c.surfaceContainer : Colors.transparent, widget.selected ? c.primary : _hover ? c.onSurface : c.onSurfaceVariant, null),
    };
    Widget ic = widget.leading ?? Icon(widget.icon, size: 20, color: fg);
    // Next to a label the count follows the text: on the icon it would cover the first letter.
    if (widget.badge != null && widget.iconOnly) ic = Badge(label: Text(widget.badge!), child: ic);
    final pill = AnimatedContainer(
      duration: const Duration(milliseconds: 160), curve: Curves.easeOutCubic,
      padding: EdgeInsets.symmetric(horizontal: widget.iconOnly ? 12 : widget.dense ? 10 : 16, vertical: 10),
      decoration: ShapeDecoration(color: bg, shape: StadiumBorder(side: border == null ? BorderSide.none : BorderSide(color: border)),
        shadows: widget.style == NavPillStyle.filled ? [BoxShadow(color: AppColors.brand.withValues(alpha: _hover ? .45 : .3), blurRadius: _hover ? 18 : 12, offset: const Offset(0, 6))] : null),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ic,
        if (!widget.iconOnly) ...[const SizedBox(width: 8), Text(widget.label, style: t.labelLarge?.copyWith(color: fg, fontWeight: widget.selected || widget.style == NavPillStyle.filled ? FontWeight.w800 : FontWeight.w600)),
          if (widget.badge != null) ...[const SizedBox(width: 6), Badge(label: Text(widget.badge!))]],
      ]),
    );
    final link = Semantics(container: true, link: true, selected: widget.style == NavPillStyle.nav ? widget.selected : null, label: widget.iconOnly ? widget.label : null,
      child: MouseRegion(cursor: SystemMouseCursors.click, onEnter: (_) => setState(() => _hover = true), onExit: (_) => setState(() => _hover = false),
        child: InkWell(customBorder: const StadiumBorder(), onTap: widget.onTap, child: pill)));
    return widget.iconOnly ? Tooltip(message: widget.label, excludeFromSemantics: true, child: link) : link;
  }
}

/// Brand mark: logo tile + two-tone wordmark.
class _Brand extends StatelessWidget {
  const _Brand({required this.extended, this.home = '/seasons'});
  final bool extended; final String home;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    const mark = BrandMark();
    final style = Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.3);
    return Semantics(button: true, label: 'FootLeague', onTap: () => context.go(home), excludeSemantics: true, child: InkWell(borderRadius: BorderRadius.circular(13), onTap: () => context.go(home),
      child: extended ? Row(mainAxisSize: MainAxisSize.min, children: [mark, const SizedBox(width: Space.sm),
        Text.rich(TextSpan(children: [TextSpan(text: 'Foot', style: style?.copyWith(color: c.onSurface)), TextSpan(text: 'League', style: style?.copyWith(color: c.primary))]))]) : mark));
  }
}
