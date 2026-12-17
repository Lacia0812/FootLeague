import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/shared/ui/feature_gate.dart';

/// P20: a switched-off optional module (server answers 404) is shown as "chưa khả dụng", never as a working page.
class _Fake implements HttpClientAdapter {
  _Fake(this.status);
  final int? status; // null = network failure
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    if (status == null) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    return ResponseBody.fromString(jsonEncode({'code': status == 404 ? 'NOT_FOUND' : 'UNAUTHENTICATED'}), status!, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Widget _app(int? status) => ProviderScope(
  overrides: [apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Fake(status))],
  child: const MaterialApp(home: FeatureGate(module: OptionalModule.booking, child: Text('Trang đặt sân'))),
);

void main() {
  testWidgets('404 from the module probe shows a clear unavailable state', (t) async {
    await t.pumpWidget(_app(404)); await t.pumpAndSettle();
    expect(find.text('Trang đặt sân'), findsNothing);
    expect(find.textContaining('chưa khả dụng'), findsOneWidget);
  });
  testWidgets('a live module (401 for guests) opens the page', (t) async {
    await t.pumpWidget(_app(401)); await t.pumpAndSettle();
    expect(find.text('Trang đặt sân'), findsOneWidget);
  });
  testWidgets('no answer is reported as unknown with a retry, not as disabled', (t) async {
    await t.pumpWidget(_app(null)); await t.pumpAndSettle();
    expect(find.text('Trang đặt sân'), findsNothing);
    expect(find.textContaining('Không kiểm tra được'), findsOneWidget);
    expect(find.text('Thử lại'), findsOneWidget);
  });
}
