import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:footleague_client/app.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/realtime/live_sync.dart';
import 'package:footleague_client/core/realtime/providers.dart';

class _Socket extends LiveSync { @override bool get isConnected => false; }

class _Api implements HttpClientAdapter {
  _Api(this.role); final String role; final calls = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    calls.add('${o.method} ${o.path}');
    final spectator = {'role': 'SPECTATOR', 'scope_type': 'SYSTEM'};
    final Object body = switch (o.path) {
      'auth/refresh' => {'accessToken': 'a', 'refreshToken': 'r'},
      'me' => {'id': 'u', 'displayName': 'Ban tổ chức Phường Có Tên Rất Dài Để Thử Giao Diện', 'email': 'ten.dai.de.thu.giao.dien@example.invalid', 'version': 1,
        'roles': [spectator, if (role == 'ORGANIZER') {'role': role, 'scope_type': 'ORGANIZATION', 'organization_id': 'org'}, if (role == 'ADMIN') {'role': role, 'scope_type': 'SYSTEM'}]},
      'me/sessions' => [for (var i = 0; i < 7; i++) {'id': 's$i', 'deviceLabel': 'Chrome · Windows $i', 'platform': i.isEven ? 'WEB' : 'MOBILE', 'current': i == 0}],
      'me/matches' => {'matches': [if (role == 'ORGANIZER') {'id': 'm', 'task': 'REFEREE', 'home': 'Arsenal', 'away': '', 'status': 'SCHEDULED'}]},
      'me/dashboard' => {'review': role == 'ORGANIZER' ? {'seasons': 2, 'registrations': 3, 'reports': 0} : null, 'teams': role == 'ORGANIZER' ? [{'id': 't', 'name': 'Arsenal'}] : [], 'followed': role == 'ORGANIZER' ? [for (var i = 0; i < 7; i++) {'competition_id': null, 'team_id': 't$i', 'team': 'Đội $i'}] : []},
      'me/scopes/ORGANIZATION/org' => {'id': 'org', 'name': 'Hội bóng đá Phú Lợi'},
      'me/organizer-requests' => [],
      'me/notifications' => {'unread': 0, 'items': []},
      _ => {},
    };
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

void main() {
  Future<_Api> open(WidgetTester tester, {required String role, required Size size, double scale = 1}) async {
    SharedPreferences.setMockInitialValues({});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => c.method == 'read' ? 'r' : null);
    tester.view..physicalSize = size..devicePixelRatio = 1; addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale; addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.platformDispatcher.defaultRouteNameTestValue = '/dashboard'; addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    final api = _Api(role);
    await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://x.invalid/'))..httpClientAdapter = api), liveSyncProvider.overrideWithValue(_Socket())], child: const FootLeagueApp()));
    for (var i = 0; i < 8; i++) { await tester.pump(const Duration(milliseconds: 250)); }
    return api;
  }
  Future<void> close(WidgetTester tester) async { await tester.pumpWidget(const SizedBox()); await tester.pump(const Duration(seconds: 2)); }
  // Top-level page list, not the horizontal header tabs.
  Future<void> reach(WidgetTester tester, Finder f) => tester.scrollUntilVisible(f, 250, scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);

  for (final (size, scale) in [(const Size(360, 740), 1.4), (const Size(800, 1000), 1.2), (const Size(1120, 800), 1.0), (const Size(1440, 900), 1.2)]) {
    for (final role in ['ORGANIZER', 'SPECTATOR', 'ADMIN']) {
      testWidgets('account page: $role at ${size.width.toInt()}px, text ×$scale', (tester) async {
        final semantics = tester.ensureSemantics();
        await open(tester, role: role, size: size, scale: scale);
        expect(find.text('Tài khoản'), findsWidgets); expect(find.text('Sửa hồ sơ'), findsOneWidget);
        if (role == 'ORGANIZER') {
          expect(find.text('Khán giả'), findsNothing); // only worth a mention when it is the sole role
          await reach(tester, find.text('Đăng ký chờ duyệt')); expect(find.bySemanticsLabel('Đăng ký chờ duyệt: 3'), findsOneWidget);
          await reach(tester, find.text('Xem tất cả'));
        } else { expect(find.text('Việc cần duyệt'), findsNothing); }
        if (role == 'ORGANIZER') await reach(tester, find.textContaining('Hội bóng đá Phú Lợi'));
        await reach(tester, find.text('Xem thêm 3 thiết bị')); await tester.pump(const Duration(seconds: 1));
        await tester.ensureVisible(find.text('Xem thêm 3 thiết bị')); await tester.pump(); await tester.tap(find.text('Xem thêm 3 thiết bị')); await tester.pump(const Duration(seconds: 1));
        await reach(tester, find.text('Đăng xuất tất cả thiết bị'));
        await close(tester); semantics.dispose();
      });
    }
  }

  for (final size in const [Size(390, 844), Size(800, 1000), Size(1360, 900)]) {
    testWidgets('light/dark switch at ${size.width.toInt()}px flips the theme and is remembered', (tester) async {
      await open(tester, role: 'SPECTATOR', size: size);
      Future<void> settle() async { for (var i = 0; i < 5; i++) { await tester.pump(const Duration(milliseconds: 200)); } }
      Brightness now() => Theme.of(tester.element(find.text('Sửa hồ sơ'))).brightness;
      expect(now(), Brightness.light); expect(find.byTooltip('Chuyển sang giao diện tối'), findsOneWidget);
      await tester.tap(find.byTooltip('Chuyển sang giao diện tối')); await settle();
      expect(now(), Brightness.dark); expect((await SharedPreferences.getInstance()).getString('fl_theme_mode'), 'dark');
      await tester.tap(find.byTooltip('Chuyển sang giao diện sáng')); await settle(); expect(now(), Brightness.light);
      await close(tester);
    });
  }
}
