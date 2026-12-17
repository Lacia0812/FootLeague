import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/theme/app_theme.dart';
import 'package:footleague_client/features/auth/auth_page.dart';

class _Ok implements HttpClientAdapter {
  final calls = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    if (o.path != 'auth/providers') calls.add(o.path); // asks whether Google sign-in is on
    return ResponseBody.fromString('{"message":"ok"}', 202, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

void main() {
  Future<_Ok> open(WidgetTester tester, {Size size = const Size(390, 844), double scale = 1, Brightness brightness = Brightness.light}) async {
    tester.view.physicalSize = size; tester.view.devicePixelRatio = 1; addTearDown(tester.view.reset);
    final http = _Ok();
    await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://x/'))..httpClientAdapter = http)],
      child: MaterialApp(theme: buildTheme(brightness), home: MediaQuery(data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)), child: const AuthPage()))));
    await tester.pumpAndSettle();
    return http;
  }
  Future<void> tap(WidgetTester tester, String label) async { final f = find.text(label); await tester.ensureVisible(f); await tester.pumpAndSettle(); await tester.tap(f); await tester.pumpAndSettle(); }

  testWidgets('verification mail is not offered on sign-in, only under "forgot password"; the typed email is kept', (tester) async {
    final http = await open(tester);
    expect(find.textContaining('xác thực'), findsNothing);
    await tester.enterText(find.byType(TextFormField).first, 'a@example.test');
    await tap(tester, 'Quên mật khẩu?');
    expect(find.text('a@example.test'), findsOneWidget);
    await tap(tester, 'Gửi lại email xác thực');
    await tap(tester, 'Gửi lại email');
    expect(http.calls, ['auth/resend-verification']);
    expect(find.text('Kiểm tra hộp thư'), findsOneWidget);
  });

  testWidgets('after asking for a reset link the inbox screen can ask again for the same kind of mail', (tester) async {
    final http = await open(tester);
    await tester.enterText(find.byType(TextFormField).first, 'a@example.test');
    await tap(tester, 'Quên mật khẩu?'); await tap(tester, 'Gửi liên kết');
    await tap(tester, 'Chưa nhận được? Gửi lại');
    expect(http.calls, ['auth/forgot-password', 'auth/forgot-password']);
    expect(find.textContaining('Đã gửi lại yêu cầu'), findsOneWidget);
    await tap(tester, 'Về trang đăng nhập'); expect(find.text('Quên mật khẩu?'), findsOneWidget);
  });

  testWidgets('sign-in accepts a short account name, sign-up still needs an email', (tester) async {
    final http = await open(tester);
    await tester.enterText(find.byType(TextFormField).first, 'admin'); await tester.enterText(find.byType(TextFormField).last, 'ngan'); await tester.tap(find.widgetWithText(FilledButton, 'Đăng nhập')); await tester.pumpAndSettle();
    expect(http.calls, ['auth/login']); expect(find.text('Nhập email hợp lệ'), findsNothing);
    await tap(tester, 'Đăng ký'); await tap(tester, 'Đăng ký');
    expect(find.text('Nhập email hợp lệ'), findsOneWidget); expect(http.calls, ['auth/login']);
  });

  testWidgets('system back on a sub-screen returns to sign-in instead of closing the app', (tester) async {
    await open(tester); await tap(tester, 'Quên mật khẩu?'); expect(find.text('Gửi liên kết'), findsOneWidget);
    await tester.binding.handlePopRoute(); await tester.pumpAndSettle();
    expect(find.text('Quên mật khẩu?'), findsOneWidget);
  });

  for (final (size, scale) in [(const Size(320, 568), 1.3), (const Size(390, 844), 1.0), (const Size(960, 540), 1.3), (const Size(1440, 900), 1.0)]) {
    testWidgets('no overflow at ${size.width.toInt()}x${size.height.toInt()}, text ×$scale', (tester) async {
      await open(tester, size: size, scale: scale, brightness: scale > 1 ? Brightness.dark : Brightness.light);
      await tap(tester, 'Đăng ký'); expect(find.text('Tạo tài khoản'), findsOneWidget);
      await tap(tester, 'Đăng ký'); // empty form: shows errors, sends nothing
      expect(find.text('Nhập email hợp lệ'), findsOneWidget); expect(tester.takeException(), isNull);
    });
  }
}
