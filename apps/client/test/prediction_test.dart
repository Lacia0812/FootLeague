import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/features/prediction/match_prediction.dart';

class _Fake implements HttpClientAdapter {
  _Fake(this.status, this.body);
  final int status; final Object body; final calls = <Uri>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    calls.add(o.uri);
    return ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Widget _app(_Fake fake) => ProviderScope(
  key: UniqueKey(), // a fresh state per pump: the card loads once in initState
  overrides: [apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = fake)],
  child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: MatchPredictionCard(matchId: 'm1', homeName: 'Sao Đỏ', awayName: 'Thiên Long')))),
);

void main() {
  test('basis points render as percentages that add up to 100', () {
    final bp = predictionBasisPoints({'basisPoints': {'home': 4531, 'draw': 2469, 'away': 3000}})!;
    expect(percentFromBasisPoints(bp.home), '45,3%'); expect(percentFromBasisPoints(bp.away), '30,0%');
    expect(bp.home + bp.draw + bp.away, 10000);
    final fromProbabilities = predictionBasisPoints({'probabilities': {'home': 0.5, 'draw': 0.25, 'away': 0.25}})!;
    expect((fromProbabilities.home, fromProbabilities.draw, fromProbabilities.away), (5000, 2500, 2500));
    expect(predictionBasisPoints({'available': true}), isNull);
  });

  testWidgets('available prediction shows version, training date, three probabilities and the disclaimer', (t) async {
    final fake = _Fake(200, {'available': true, 'matchId': 'm1', 'modelVersion': 'lr-2027-01', 'trainedAt': '2027-01-05T10:00:00.000Z',
      'probabilities': {'home': 0.4531, 'draw': 0.2469, 'away': 0.3}, 'basisPoints': {'home': 4531, 'draw': 2469, 'away': 3000}, 'disclaimer': 'Chỉ mang tính tham khảo'});
    await t.pumpWidget(_app(fake)); await t.pumpAndSettle();
    expect(fake.calls.single.path, '/api/v1/public/matches/m1/prediction');
    expect(find.byKey(const Key('prediction-card')), findsOneWidget);
    expect(find.text('45,3%'), findsOneWidget); expect(find.text('24,7%'), findsOneWidget); expect(find.text('30,0%'), findsOneWidget);
    expect(find.text('Sao Đỏ thắng'), findsOneWidget); expect(find.text('Thiên Long thắng'), findsOneWidget); expect(find.text('Hòa'), findsOneWidget);
    expect(find.textContaining('lr-2027-01'), findsOneWidget); expect(find.textContaining('05/01/2027'), findsOneWidget);
    expect(find.textContaining('Chỉ mang tính tham khảo'), findsOneWidget);
    expect(find.byKey(const Key('prediction-unavailable')), findsNothing);
  });

  testWidgets('insufficient data, disabled feature and API errors never show a probability', (t) async {
    for (final reply in <(int, Object)>[
      (200, {'available': false, 'reason': 'INSUFFICIENT_DATA', 'counts': {'total': 120, 'HOME': 60, 'DRAW': 40, 'AWAY': 20}, 'required': {'minMatches': 1000, 'minPerClass': 100}, 'message': 'Chưa đủ dữ liệu để dự đoán'}),
      (200, {'available': false, 'reason': 'FEATURE_DISABLED'}),
      (404, {'code': 'NOT_FOUND'}),
      (500, {'code': 'INTERNAL'}),
    ]) {
      await t.pumpWidget(_app(_Fake(reply.$1, reply.$2))); await t.pumpAndSettle();
      expect(find.byKey(const Key('prediction-unavailable')), findsOneWidget, reason: '${reply.$1}');
      final disabled = reply.$2 is Map && (reply.$2 as Map)['reason'] == 'FEATURE_DISABLED'; // P20: a switched-off module says so
      expect(find.text(disabled ? predictionDisabledText : predictionInsufficientText), findsOneWidget);
      expect(find.byKey(const Key('prediction-card')), findsNothing); expect(find.textContaining('%'), findsNothing);
    }
  });

  testWidgets('a match that already started explains why there is no prediction; a malformed available payload is treated as unavailable', (t) async {
    await t.pumpWidget(_app(_Fake(200, {'available': false, 'reason': 'MATCH_STARTED', 'message': 'Dự đoán chỉ hiển thị trước giờ khai cuộc'}))); await t.pumpAndSettle();
    expect(find.text('Dự đoán chỉ hiển thị trước giờ khai cuộc'), findsOneWidget); expect(find.byKey(const Key('prediction-card')), findsNothing);
    await t.pumpWidget(_app(_Fake(200, {'available': true, 'modelVersion': 'x'}))); await t.pumpAndSettle();
    expect(find.byKey(const Key('prediction-card')), findsNothing); expect(find.text(predictionInsufficientText), findsOneWidget);
  });
}
