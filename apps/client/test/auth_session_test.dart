import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/auth/auth_repository.dart';

/// Review 12/12/2026: a transient refresh failure (offline, 429, 5xx) must not sign the user out or delete the stored refresh
/// token; only a refused session (401/403) does. Android path (kIsWeb=false) with an in-memory secure storage.
class _Api implements HttpClientAdapter {
  /// What auth/refresh answers next: a status code, or null for "no network".
  int? refreshStatus = 200;
  int dataStatus = 200;
  final calls = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    calls.add(o.path);
    ResponseBody json(Object body, int status) => ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: ['application/json']});
    switch (o.path) {
      case 'auth/login': return json({'accessToken': 'a1', 'refreshToken': 'r1', 'expiresIn': 900}, 200);
      case 'auth/refresh':
        if (refreshStatus == null) throw DioException.connectionError(requestOptions: o, reason: 'offline');
        return refreshStatus == 200 ? json({'accessToken': 'a2', 'refreshToken': 'r2', 'expiresIn': 900}, 200) : json({'code': 'X'}, refreshStatus!);
      case 'me': return json({'id': 'u1', 'roles': []}, 200);
      default: return json({'ok': dataStatus == 200}, dataStatus);
    }
  }
  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, String> storage; late _Api api; late AuthRepository auth;
  setUp(() {
    storage = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (call) async {
      final args = Map<String, dynamic>.from(call.arguments as Map); final key = args['key'] as String?;
      switch (call.method) {
        case 'read': return storage[key];
        case 'write': storage[key!] = args['value'] as String; return null;
        case 'delete': storage.remove(key); return null;
      }
      return null;
    });
    api = _Api(); auth = AuthRepository(Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = api);
  });

  Future<void> signIn() async { await auth.login('a@example.test', 'Correct-Horse-9'); expect(auth.user?['id'], 'u1'); expect(storage.values, ['r1']); }
  Future<int?> getProtected() async { try { return (await auth.dio.get('teams')).statusCode; } on DioException catch (e) { return e.response?.statusCode; } }

  for (final (label, status) in [('offline', null), ('rate limited', 429), ('server error', 503)]) {
    test('401 + refresh $label keeps the session and the stored token', () async {
      await signIn(); api.dataStatus = 401; api.refreshStatus = status;
      expect(await getProtected(), 401);
      expect(auth.user, isNotNull);
      expect(storage.values, ['r1']);
    });
  }

  test('401 + refresh refused (401) signs out and deletes the token', () async {
    await signIn(); api.dataStatus = 401; api.refreshStatus = 401;
    await getProtected();
    expect(auth.user, isNull);
    expect(storage, isEmpty);
  });

  test('cold start offline keeps the token and restores once the network is back', () async {
    storage['footleague.refresh'] = 'r1'; api.refreshStatus = null;
    await auth.restore();
    expect(auth.user, isNull);
    expect(storage['footleague.refresh'], 'r1');
    api.refreshStatus = 200;
    await auth.restore(); // a transient failure must not latch restore() as done
    expect(auth.user?['id'], 'u1');
    expect(storage['footleague.refresh'], 'r2');
  });

  // P23.11: pages used to send a signed-in person to the login page when the session could not be restored for a passing reason.
  for (final (label, status) in [('offline', null), ('rate limited', 429), ('server error', 503)]) {
    test('requireUser: $label is an error to show, not a sign-out', () async {
      storage['footleague.refresh'] = 'r1'; api.refreshStatus = status;
      await expectLater(auth.requireUser(), throwsA(isA<DioException>()));
      expect(storage['footleague.refresh'], 'r1');
      api.refreshStatus = 200;
      expect(await auth.requireUser(), isTrue);
    });
  }
  test('requireUser: a refused session means signed out', () async {
    storage['footleague.refresh'] = 'r1'; api.refreshStatus = 401;
    expect(await auth.requireUser(), isFalse);
    expect(await auth.requireUser(), isFalse);
  });
}
