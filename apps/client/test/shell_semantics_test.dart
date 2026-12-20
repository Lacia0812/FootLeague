import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/app.dart';
import 'package:footleague_client/features/admin/admin_audit_page.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/network/public_cache.dart';
import 'package:footleague_client/core/realtime/live_sync.dart';
import 'package:footleague_client/core/realtime/providers.dart';
import 'package:footleague_client/features/admin/admin_roles_page.dart';
import 'package:footleague_client/shared/back_override.dart';
import 'package:footleague_client/shared/main_shell.dart';
import 'package:go_router/go_router.dart';

class _Http implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async {
    final data = options.path.endsWith('/live')
        ? {'homeName': 'Đội A', 'awayName': 'Đội B', 'status': 'LIVE', 'phase': 'FIRST_HALF', 'liveVersion': 0, 'events': <dynamic>[], 'score': {'regular': {'home': 1, 'away': 0}}}
        : {'available': false, 'videos': <dynamic>[]};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

class _Socket extends LiveSync {
  _Socket({this.up = false});
  final bool up;
  @override
  bool get isConnected => up;
  @override
  Future<Map> subscribe(String matchId) async => up
      ? {'ok': true, 'watermark': 0, 'snapshot': {'homeName': 'Đội A', 'awayName': 'Đội B', 'status': 'LIVE', 'phase': 'FIRST_HALF', 'liveVersion': 0, 'events': <dynamic>[], 'score': {'regular': {'home': 3, 'away': 0}}}}
      : {'ok': false};
  @override
  void unsubscribe(String matchId) {}
}

void main() {
  test('page trail: back returns to the page (and tab) the user came from; tabs start a new trail', () {
    final t = PageTrail(); Uri u(String s) => Uri.parse(s);
    t.visit(u('/seasons'), root: true); expect(t.previous, isNull);
    t.visit(u('/seasons/a')); t.visit(u('/seasons/a/standings')); t.refine(u('/seasons/a/standings?tab=thongke'));
    t.visit(u('/players/p1')); expect(t.previous, '/seasons/a/standings?tab=thongke');
    t.visit(u('/seasons/a/standings?tab=thongke')); expect(t.previous, '/seasons/a'); // went back
    t.visit(u('/seasons/a')); expect(t.previous, '/seasons');
    t.visit(u('/schedule'), root: true); t.visit(u('/matches/m1')); expect(t.previous, '/schedule');
  });

  // The page route inside the ShellRoute navigator must not hide the shell (header tabs, offline banner) from screen readers.
  for (final (name, size) in [('desktop', const Size(1400, 900)), ('phone', const Size(400, 800))]) {
    testWidgets('$name: offline cache banner and shell navigation stay in the semantics tree', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = size; tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.platformDispatcher.defaultRouteNameTestValue = '/matches/m1';
      addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
      PublicCache.servedFrom.value = DateTime(2026, 12, 13, 1, 14);
      addTearDown(() => PublicCache.servedFrom.value = null);
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Http();
      await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), liveSyncProvider.overrideWithValue(_Socket())], child: const FootLeagueApp()));
      await tester.pump(); await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Đang xem dữ liệu đã lưu lúc'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Đang xem dữ liệu đã lưu lúc 2026-12-13 01:14')), findsOneWidget);
      if (name == 'desktop') expect(find.bySemanticsLabel(RegExp('Khám phá')), findsWidgets);
      await tester.pumpWidget(const SizedBox()); await tester.pump(const Duration(seconds: 1));
      semantics.dispose();
    });
  }

  testWidgets('phone with a status bar: the cached-data banner sits below the status bar and the page adds no second inset', (tester) async {
    tester.view.physicalSize = const Size(400, 800); tester.view.devicePixelRatio = 1; tester.view.padding = const FakeViewPadding(top: 40);
    addTearDown(tester.view.reset);
    tester.binding.platformDispatcher.defaultRouteNameTestValue = '/matches/m1';
    addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    PublicCache.servedFrom.value = DateTime(2026, 12, 13, 1, 14);
    addTearDown(() => PublicCache.servedFrom.value = null);
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Http();
    await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), liveSyncProvider.overrideWithValue(_Socket())], child: const FootLeagueApp()));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 300));
    final banner = find.byType(MaterialBanner);
    expect(tester.getTopLeft(banner).dy, greaterThanOrEqualTo(40)); // Android TC-23: it was drawn under the system status bar
    expect(tester.getTopLeft(find.byType(AppBar)).dy, closeTo(tester.getBottomLeft(banner).dy, 1)); // no empty status-bar gap below it
    await tester.pumpWidget(const SizedBox()); await tester.pump(const Duration(seconds: 1));
  });

  test('Android system back target: parent page, never closing the app below the home tab', () {
    expect(backTarget('/seasons'), isNull);
    expect(backTarget('/seasons/mua-1'), '/seasons');
    expect(backTarget('/matches/m1'), '/seasons');
    expect(backTarget('/bookings/b1'), '/bookings'); expect(backTarget('/venues/v1'), '/venues'); expect(backTarget('/manage/rental'), '/dashboard'); expect(backTarget('/bookings'), '/dashboard'); expect(backTarget('/venues'), '/seasons'); // P22, P22.40
    expect(backTarget('/matches/m1/live'), '/dashboard');
    expect(backTarget('/lineups/m1/t1'), '/dashboard');
    expect(backTarget('/teams/t1'), '/teams');
    expect(backTarget('/teams'), '/dashboard');
    expect(backTarget('/manage/s1/schedule'), '/manage');
    expect(backTarget('/settings/notifications'), '/notifications');
    expect(backTarget('/dashboard'), '/seasons');
    expect(backTarget('/admin'), '/dashboard');
  });

  test('admin console: each grantable role offers only the scopes the API accepts', () {
    expect(scopeTypesFor('ORGANIZER'), ['ORGANIZATION', 'SEASON']);
    expect(scopeTypesFor('TEAM_MANAGER'), ['TEAM']);
    expect(scopeTypesFor('REFEREE'), ['MATCH']);
    expect(scopeTypesFor('VENUE_STAFF'), ['VENUE']);
    expect(scopeTypesFor('ADMIN'), ['SYSTEM']);
    expect(grantableRoles, isNot(contains('SPECTATOR')));
  });

  testWidgets('Android system back on a page opened with go() returns to its parent instead of leaving the app', (tester) async {
    tester.view.physicalSize = const Size(400, 800); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.platformDispatcher.defaultRouteNameTestValue = '/matches/m1';
    addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    // Predictive back (targetSdk 36): Android only sends back to Flutter while the framework claims it.
    final claims = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') claims.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Http();
    await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), liveSyncProvider.overrideWithValue(_Socket())], child: const FootLeagueApp()));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 300));
    final router = GoRouter.of(tester.element(find.byType(MainShell)));
    expect(router.routeInformationProvider.value.uri.path, '/matches/m1');
    expect(claims, isNotEmpty); expect(claims.last, isTrue); // detail page: back stays in the app
    expect(await tester.binding.handlePopRoute(), isTrue); // handled in the app: Android does not close it
    await tester.pump(); await tester.pump(const Duration(milliseconds: 300));
    expect(router.routeInformationProvider.value.uri.path, '/seasons');
    await tester.pump(const Duration(seconds: 1)); // page transition finished
    expect(claims.last, isFalse); // home tab: back leaves the app as usual
    await tester.pumpWidget(const SizedBox()); await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('TC-23: a fresh live snapshot after reconnect clears the cached-data banner', (tester) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = '/matches/m1';
    addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    PublicCache.servedFrom.value = DateTime(2026, 12, 13, 1, 14);
    addTearDown(() => PublicCache.servedFrom.value = null);
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Http();
    await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), liveSyncProvider.overrideWithValue(_Socket(up: true))], child: const FootLeagueApp()));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 300));
    expect(PublicCache.servedFrom.value, isNull);
    expect(find.textContaining('Đang xem dữ liệu đã lưu lúc'), findsNothing);
    expect(find.text('Cập nhật trực tiếp đang bật'), findsOneWidget);
    await tester.pumpWidget(const SizedBox()); await tester.pump(const Duration(seconds: 1));
  });

  test('Admin audit/lock/single-approver helpers: query, titles, back target', () {
    expect(auditQuery(), {'page': '1'});
    final q = auditQuery(action: 'ACCOUNT_LOCKED', actor: '  an ', from: DateTime(2026, 12, 1), to: DateTime(2026, 12, 13), page: 2);
    expect(q['action'], 'ACCOUNT_LOCKED'); expect(q['actor'], 'an'); expect(q['page'], '2');
    expect(DateTime.parse(q['to']!).toLocal(), DateTime(2026, 12, 14), reason: 'to = day after, exclusive');
    expect(DateTime.parse(q['from']!).toLocal(), DateTime(2026, 12, 1));
    expect(adminAuditTitle({'action': 'ACCOUNT_LOCKED', 'actor': 'Admin', 'targetName': 'An'}), 'Admin khóa tài khoản · An');
    expect(adminAuditTitle({'action': 'SINGLE_APPROVER_ENABLED', 'actor': 'Admin', 'seasonName': 'Mùa Xuân'}), 'Admin bật ngoại lệ duyệt một người · Mùa Xuân');
    expect(adminAuditTitle({'action': 'ROLE_GRANTED', 'actor': 'Admin', 'role': 'ORGANIZER', 'scopeType': 'SEASON', 'targetName': 'B'}), contains('cấp'));
    expect(backTarget('/admin/audit'), '/admin');
    final adminRoles = [{'role': 'SPECTATOR'}, {'role': 'ADMIN'}];
    expect(isAdminMode(adminRoles), isTrue); expect(isAdminMode([{'role': 'ORGANIZER'}]), isFalse);
    expect(adminNavItems(adminRoles).map((m) => m.$1), ['/admin', '/admin/audit', '/admin/organizer-requests', '/manage']);
    expect(adminNavItems([...adminRoles, {'role': 'TEAM_MANAGER'}]).map((m) => m.$1), contains('/teams'));
    expect(manageIndexFor('/admin/audit', adminNavItems(adminRoles)), 1, reason: 'most specific item wins');
    expect(manageIndexFor('/admin', adminNavItems(adminRoles)), 0);
    expect(manageIndexFor('/manage/abc/results', adminNavItems(adminRoles)), 3);
    expect(manageIndexFor('/admin/organizer-requests', adminNavItems(adminRoles)), 2);
    expect(manageIndexFor('/registrations/x', manageItemsFor([{'role': 'TEAM_MANAGER'}])), isNotNull);
    expect(accountBadge('LOCKED', null), 'Khóa vĩnh viễn');
    expect(userFilters.first.$1, 'ALL'); expect(userFilters.map((f) => f.$1), contains('PLAYER'));
    expect(playerLine(const []), isNull);
    expect(playerLine([{'name': 'An', 'teams': ['Đội A']}, {'name': 'An', 'teams': ['Đội B', 'Đội A']}]), 'Cầu thủ · Đội A, Đội B');
    expect(playerLine([{'name': 'An', 'teams': []}]), 'Cầu thủ (chưa thuộc đội nào)');
    final until = DateTime(2026, 12, 20, 5, 40);
    expect(accountBadge('LOCKED', until.toUtc().toIso8601String()), 'Khóa đến 20/12/2026 05:40');
    expect(accountBadge('PENDING', null), 'Chưa xác minh email');
    expect(lockDurations.map((d) => d.$1), ['1D', '3D', '7D', '1M', 'PERMANENT']);
    expect(adminAuditTitle({'action': 'ACCOUNT_LOCKED', 'actor': 'Admin', 'targetName': 'An', 'duration': '7D'}), 'Admin khóa tài khoản (7 ngày) · An');
    expect(adminAuditTitle({'action': 'ACCOUNT_LOCK_EXPIRED', 'targetName': 'An'}), 'Hết thời hạn khóa, tự mở lại · An');
    expect(manageIndexFor('/admin/audit', manageItemsFor([{'role': 'ADMIN'}])), isNotNull);
  });
}
