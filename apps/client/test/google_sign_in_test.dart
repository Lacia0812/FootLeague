import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/theme/app_theme.dart';
import 'package:footleague_client/features/auth/auth_page.dart';

class _Api implements HttpClientAdapter {
  _Api(this.clientId, this.error);
  final String? clientId, error; final calls = <String>[]; Object? sent;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    if (o.path != 'auth/providers') calls.add(o.path);
    if (o.path == 'auth/google') sent = o.data;
    final (status, body) = switch (o.path) {
      'auth/providers' => (200, {'google': clientId}),
      'auth/google' when error != null => (403, {'code': error}),
      'auth/google' => (200, {'accessToken': 'a', 'refreshToken': 'r', 'expiresIn': 900}),
      _ => (200, {'id': 'u', 'displayName': 'Test', 'roles': []}),
    };
    return ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

class _Google extends GoogleSignInPlatform {
  Object? fail; String? serverClientId; int asked = 0;
  @override
  Future<void> init(InitParameters p) async => serverClientId = p.serverClientId;
  @override
  Future<AuthenticationResults> authenticate(AuthenticateParameters p) async {
    asked++; if (fail != null) throw fail!;
    return const AuthenticationResults(user: GoogleSignInUserData(email: 'a@gmail.com', id: '1'), authenticationTokens: AuthenticationTokenData(idToken: 'id-token'));
  }
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  const label = 'Tiếp tục với Google';
  Future<(_Api, _Google)> open(WidgetTester tester, {String? clientId = 'web-id', String? error, Object? fail, Size size = const Size(390, 844), double scale = 1}) async {
    FlutterSecureStorageStub.install(tester);
    tester.view.physicalSize = size; tester.view.devicePixelRatio = 1; addTearDown(tester.view.reset);
    final api = _Api(clientId, error); final google = _Google()..fail = fail; GoogleSignInPlatform.instance = google;
    final router = GoRouter(initialLocation: '/login', routes: [GoRoute(path: '/login', builder: (_, _) => const AuthPage()), GoRoute(path: '/dashboard', builder: (_, _) => const Text('đã vào'))]);
    await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://x/'))..httpClientAdapter = api)],
      child: MaterialApp.router(theme: buildTheme(Brightness.light), routerConfig: router, builder: (c, w) => MediaQuery(data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)), child: w!))));
    await tester.pumpAndSettle();
    return (api, google);
  }
  Future<void> press(WidgetTester tester) async { await tester.ensureVisible(find.text(label)); await tester.pumpAndSettle(); await tester.tap(find.text(label)); await tester.pumpAndSettle(); }

  testWidgets('the token from the account picker goes to the server once and opens the account', (tester) async {
    final (api, google) = await open(tester); await press(tester);
    expect(google.serverClientId, 'web-id'); expect((api.sent as Map)['credential'], 'id-token');
    expect(api.calls, ['auth/google', 'me']); expect(find.text('đã vào'), findsOneWidget);
  });
  testWidgets('no button while the server has Google sign-in off, nor on phones other than Android', (tester) async {
    await open(tester, clientId: null); expect(find.text(label), findsNothing); expect(find.text('hoặc'), findsNothing);
    await tester.pumpWidget(const SizedBox()); debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await open(tester); expect(find.text(label), findsNothing); debugDefaultTargetPlatformOverride = null;
  });
  testWidgets('offered for sign-in and sign-up only, and fits a small phone with large text', (tester) async {
    await open(tester, size: const Size(320, 640), scale: 2); expect(find.text(label), findsOneWidget);
    Future<void> tap(String t) async { await tester.ensureVisible(find.text(t)); await tester.pumpAndSettle(); await tester.tap(find.text(t)); await tester.pumpAndSettle(); }
    await tap('Đăng ký'); expect(find.text(label), findsOneWidget);
    await tap('Đăng nhập'); await tap('Quên mật khẩu?'); expect(find.text(label), findsNothing); expect(tester.takeException(), isNull);
  });
  testWidgets('closing the picker says nothing; a refused account and a phone without Google get a clear message', (tester) async {
    var (api, google) = await open(tester, fail: const GoogleSignInException(code: GoogleSignInExceptionCode.canceled)); await press(tester);
    expect(api.calls, isEmpty); expect(find.byIcon(Icons.error_outline), findsNothing);
    google.fail = const GoogleSignInException(code: GoogleSignInExceptionCode.providerConfigurationError); await press(tester); expect(find.textContaining('Google Play'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    (api, google) = await open(tester, error: 'GOOGLE_ACCOUNT_REFUSED'); await press(tester);
    expect(find.textContaining('không dùng được đăng nhập Google'), findsOneWidget); expect(find.text('đã vào'), findsNothing);
  });
}

/// The session is written to secure storage after sign-in; tests have no platform behind it.
class FlutterSecureStorageStub {
  static void install(WidgetTester tester) => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (_) async => null);
}
