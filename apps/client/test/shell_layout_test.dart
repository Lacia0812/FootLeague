import 'dart:async';
// Regression (P21.04d → found in the Android demo 14/12/2026): on a phone the shell body gets loose constraints; when the floating
// assistant button is hidden (AI off, /assistant, operation screens) the page must still fill the screen instead of collapsing to 0×0.
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/app.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/theme/app_theme.dart';
import 'package:footleague_client/core/realtime/live_sync.dart';
import 'package:footleague_client/core/realtime/providers.dart';
import 'package:footleague_client/features/admin/admin_audit_page.dart';
import 'package:footleague_client/features/auth/auth_repository.dart';
import 'package:footleague_client/features/booking/venues_pages.dart';
import 'package:footleague_client/shared/main_shell.dart';

class _Http implements HttpClientAdapter {
  _Http({required this.aiOn});
  final bool aiOn;
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async {
    if (options.path.contains('assistant/status')) {
      return aiOn
          ? ResponseBody.fromString(jsonEncode({'enabled': true, 'mode': 'BASIC', 'maxMessageLength': 500, 'maxTurns': 10, 'readOnly': true}), 200, headers: {Headers.contentTypeHeader: ['application/json']})
          : ResponseBody.fromString('{"code":"NOT_FOUND"}', 404, headers: {Headers.contentTypeHeader: ['application/json']});
    }
    return ResponseBody.fromString(jsonEncode({'items': <dynamic>[], 'venues': <dynamic>[], 'total': 0, 'available': false}), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

class _Admin extends AuthRepository {
  _Admin(super.dio) { user = {'roles': [{'role': 'ADMIN'}]}; }
  @override
  Future<void> restore() async {}
}

class _Late extends AuthRepository {
  _Late(super.dio);
  void become(String role) { user = {'roles': [{'role': role}]}; notifyListeners(); }
  @override
  Future<void> restore() => Completer<void>().future;
}

class _AuditHttp implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async => ResponseBody.fromString(
    jsonEncode({'items': [{'action': 'VENUE_BOOKING_SETTINGS_UPDATED', 'actor': 'Chủ sân Demo', 'at': '2026-12-15T03:49:00Z', 'objectType': 'venue', 'reason': 'Booking settings updated'}], 'actions': ['VENUE_BOOKING_SETTINGS_UPDATED'], 'hasMore': false, 'total': 1}),
    200, headers: {Headers.contentTypeHeader: ['application/json']});
  @override
  void close({bool force = false}) {}
}

class _Socket extends LiveSync {
  @override
  bool get isConnected => false;
  @override
  Future<Map> subscribe(String matchId) async => {'ok': false};
  @override
  void unsubscribe(String matchId) {}
}

Future<void> _pump(WidgetTester t, String route, {required bool aiOn, Size size = const Size(400, 800), bool admin = false}) async {
  t.view.physicalSize = size; t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  t.binding.platformDispatcher.defaultRouteNameTestValue = route;
  addTearDown(t.binding.platformDispatcher.clearDefaultRouteNameTestValue);
  final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Http(aiOn: aiOn);
  await t.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), liveSyncProvider.overrideWithValue(_Socket()),
    if (admin) authRepositoryProvider.overrideWithValue(_Admin(dio))], child: const FootLeagueApp()));
  for (var i = 0; i < 5; i++) { await t.pump(const Duration(milliseconds: 200)); }
}

Future<void> _done(WidgetTester t) async { await t.pumpWidget(const SizedBox()); await t.pump(const Duration(seconds: 1)); }

void main() {
  testWidgets('phone, AI off (no floating button): the page still fills the screen', (t) async {
    await _pump(t, '/seasons', aiOn: false);
    expect(find.bySemanticsLabel('Mở trợ lý FootLeague'), findsNothing);
    final nav = find.byType(NavigationBar);
    expect(nav.hitTestable(), findsOneWidget);
    expect(find.textContaining('Khám phá giải đấu').hitTestable(), findsWidgets);
    await _done(t);
  });

  testWidgets('phone, AI on: the conversation page (button hidden there) is visible', (t) async {
    await _pump(t, '/assistant', aiOn: true);
    expect(find.text('Trợ lý FootLeague').hitTestable(), findsOneWidget);
    expect(t.getSize(find.byType(Scaffold).last).height, greaterThan(400));
    await _done(t);
  });

  testWidgets('phone, admin audit log: long action codes do not squeeze the title; header stays below the status bar', (t) async {
    t.view.physicalSize = const Size(411, 914); t.view.devicePixelRatio = 1; t.view.padding = const FakeViewPadding(top: 52);
    addTearDown(t.view.reset);
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _AuditHttp();
    await t.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), authRepositoryProvider.overrideWithValue(_Admin(dio))], child: const MaterialApp(home: AdminAuditPage())));
    for (var i = 0; i < 8; i++) { await t.pump(const Duration(milliseconds: 200)); }
    expect(t.getTopLeft(find.text('Nhật ký hệ thống')).dy, greaterThanOrEqualTo(52));
    final title = find.textContaining('Chủ sân Demo');
    await t.scrollUntilVisible(title, 200, scrollable: find.byType(Scrollable).first);
    expect(t.getSize(title).width, greaterThan(200)); // was ~20 px (one letter per line) with the code in `trailing`
    expect(find.textContaining('VENUE_BOOKING_SETTINGS_UPDATED'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _done(t);
  });

  testWidgets('admin address opened without the admin role: one clear line, no admin form', (t) async {
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _AuditHttp(); final auth = _Late(dio);
    await t.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), authRepositoryProvider.overrideWithValue(auth)], child: const MaterialApp(home: AdminGate(child: AdminAuditPage()))));
    await t.pump(); expect(find.byType(AdminAuditPage), findsOneWidget); // page opened by address, session still being restored
    auth.become('ADMIN'); await t.pump(); expect(find.byType(AdminAuditPage), findsOneWidget);
    auth.become('SPECTATOR'); await t.pump();
    expect(find.text('Trang này chỉ dành cho quản trị hệ thống.'), findsOneWidget); expect(find.byType(AdminAuditPage), findsNothing);
    await _done(t);
  });

  test('a long unread count stays short', () => expect([unreadLabel(5), unreadLabel(99), unreadLabel(120)], ['5', '99', '99+']));

  test('audit log: every match command has a Vietnamese name; fixed English reasons are not shown', () {
    for (final k in ['MATCH_END_FIRST_HALF', 'MATCH_END_REGULAR_TIME', 'MATCH_START_SHOOTOUT', 'MATCH_PAUSE', 'SHOOTOUT_STARTED']) { expect(auditActionLabels[k], isNotNull, reason: k); }
    expect([auditReason('Referee command'), auditReason(null), auditReason(' '), auditReason('Duyệt biên bản trọng tài')], [null, null, null, 'Duyệt biên bản trọng tài']);
  });

  for (final (width, scale) in [(320.0, 1.0), (360.0, 1.0), (360.0, 1.3), (411.0, 1.0), (411.0, 2.0)]) {
    testWidgets('phone bar $width wide, text x$scale: every label on one line at one size', (t) async {
      await t.runAsync(() async {
        final font = FontLoader('BeVietnamPro');
        for (final w in ['Medium', 'SemiBold', 'Bold']) { font.addFont(File('assets/fonts/BeVietnamPro-$w.ttf').readAsBytes().then((b) => ByteData.sublistView(b))); }
        await font.load();
      });
      t.view.physicalSize = Size(width, 800); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: Scaffold(bottomNavigationBar: OneLineNavBar(selectedIndex: 3, onDestinationSelected: (_) {},
          destinations: [for (final s in shellTabs) NavigationDestination(icon: Icon(s.$3), label: s.$2)]))));
      await t.pumpAndSettle();
      final heights = {for (final s in shellTabs) t.getSize(find.text(s.$2)).height}; final tops = {for (final s in shellTabs) t.getTopLeft(find.text(s.$2)).dy};
      expect(heights, hasLength(1)); expect(tops, hasLength(1)); expect(t.takeException(), isNull);
      expect(heights.single, lessThan(30)); // one line
    });
  }

  // P22.40: venue booking entry for guests (and every role but admin): header pill on desktop, card on top of Explore on phones.
  testWidgets('phone guest: "Đặt sân" card on Explore opens the venue search; bottom bar unchanged', (t) async {
    await _pump(t, '/seasons', aiOn: false);
    expect(find.text('Đặt sân'), findsOneWidget);
    expect([for (final d in t.widgetList<NavigationDestination>(find.byType(NavigationDestination))) d.label], [for (final s in shellTabs) s.$2]);
    await t.ensureVisible(find.text('Đặt sân')); await t.pump();
    await t.tap(find.text('Đặt sân')); for (var i = 0; i < 5; i++) { await t.pump(const Duration(milliseconds: 200)); }
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(VenuesPage), findsOneWidget);
    await _done(t);
  });
  testWidgets('desktop guest: "Đặt sân" in the top header, no card on Explore', (t) async {
    await _pump(t, '/seasons', aiOn: false, size: const Size(1300, 900));
    expect(find.widgetWithText(NavPill, 'Đặt sân'), findsOneWidget);
    expect(find.textContaining('Tìm sân bóng'), findsNothing);
    await _done(t);
  });
  testWidgets('admin: no "Đặt sân" on Explore (phone) or in the header (desktop)', (t) async {
    await _pump(t, '/seasons', aiOn: false, admin: true);
    expect(find.text('Đặt sân'), findsNothing);
    await _done(t);
    await _pump(t, '/seasons', aiOn: false, admin: true, size: const Size(1300, 900));
    expect(find.text('Đặt sân'), findsNothing);
    await _done(t);
  });
  testWidgets('header pills: full labels when they fit, tighter, then icons; never a cut-off label', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Builder(builder: (c) { ctx = c; return const SizedBox(); })));
    final labels = [for (final s in shellTabs.take(4)) s.$2, 'Đặt sân'];
    expect(navDensityFor(ctx, labels, 5000), NavDensity.regular);
    expect(navDensityFor(ctx, labels, 100), NavDensity.icons);
    final regular = [for (var w = 100.0; w < 5000; w += 10) navDensityFor(ctx, labels, w)];
    expect(regular.indexOf(NavDensity.dense), lessThan(regular.indexOf(NavDensity.regular))); // tighter is tried before icons
  });
  test('booking pages light up the header pill; venue search backs to Explore', () {
    expect(isBookingLocation('/venues'), isTrue); expect(isBookingLocation('/bookings/b1'), isTrue); expect(isBookingLocation('/manage/rental'), isFalse);
    expect(backTarget('/venues'), '/seasons');
  });

  test('phone admin bar uses short labels (the full name is the tooltip)', () {
    final items = adminNavItems([{'role': 'ADMIN'}, {'role': 'TEAM_MANAGER'}]);
    expect([for (final m in items) shortNavLabel(m)], ['Vai trò', 'Nhật ký', 'Yêu cầu', 'Mùa giải', 'Đội']);
  });
}
