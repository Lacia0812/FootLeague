import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/app.dart';
import 'package:footleague_client/core/network/api_client.dart';

class _Fake implements HttpClientAdapter {
  final calls = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    calls.add('${o.method} ${o.path}');
    return ResponseBody.fromString('{"code":"UNAUTHENTICATED"}', 401, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets('guests land on Explore with sign-up and sign-in; the account page redirects to login; invalid form sends nothing', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (_) async => null);
    final fake = _Fake();
    await tester.pumpWidget(ProviderScope(overrides: [
      apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = fake),
    ], child: const FootLeagueApp()));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Khám phá giải đấu', findRichText: true), findsOneWidget);
    expect(find.text('Đăng ký'), findsOneWidget);
    expect(find.text('Đăng nhập'), findsWidgets);
    expect(find.text('Tạo giải đấu'), findsNothing);
    GoRouter.of(tester.element(find.text('Khám phá giải đấu', findRichText: true))).go('/dashboard');
    for (var i = 0; i < 4; i++) { await tester.pump(const Duration(seconds: 1)); }
    expect(find.text('Chào mừng bạn trở lại!'), findsOneWidget);
    await tester.tap(find.byType(FilledButton).first);
    await tester.pump(const Duration(seconds: 1));
    expect(fake.calls.where((c) => c.contains('auth/login')), isEmpty);
  });
}
