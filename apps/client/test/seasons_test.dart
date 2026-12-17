import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/features/seasons/public_seasons_page.dart';
import 'package:footleague_client/features/seasons/season_detail_page.dart';

class _Fake implements HttpClientAdapter {
  _Fake(this.reply);
  final (int, Object) Function(RequestOptions) reply;
  final calls = <Uri>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    calls.add(o.uri);
    final (status, body) = reply(o);
    return ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Widget _app(_Fake fake, Widget home) => ProviderScope(
  overrides: [apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = fake)],
  child: MaterialApp(home: home),
);

void main() {
  testWidgets('public list sends filters from the URL, renders items, and shows an empty state', (tester) async {
    final fake = _Fake((o) => o.queryParameters['q'] == 'khong-co'
        ? (200, {'items': [], 'page': 1, 'pageSize': 10, 'total': 0})
        : (200, {'items': [{'slug': 'giai-a', 'name': 'Mùa Xuân', 'competition': {'name': 'Giải A', 'slug': 'giai-a'}, 'format': 'LEAGUE', 'status': 'REGISTRATION_OPEN', 'location': 'Đà Nẵng', 'teamCount': 3}], 'page': 1, 'pageSize': 10, 'total': 1}));
    // P20.12: the explore page opens with a full-bleed hero + stat cards, so use a desktop-sized surface to keep the list on screen.
    tester.view.physicalSize = const Size(1280, 1600); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(fake, const PublicSeasonsPage(query: {'q': 'xuan', 'status': 'REGISTRATION_OPEN'})));
    await tester.pumpAndSettle();
    expect(find.text('Mùa Xuân'), findsOneWidget);
    expect(fake.calls.single.queryParameters, containsPair('q', 'xuan'));
    expect(fake.calls.single.queryParameters, containsPair('status', 'REGISTRATION_OPEN'));
    // Filtered results are not the landing page: no benefit sections, no extra showcase requests.
    expect(find.text('Mọi thứ cần để vận hành một giải bóng phong trào'), findsNothing);
    await tester.pumpWidget(_app(fake, const PublicSeasonsPage(query: {'q': 'khong-co'})));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('seasons-empty')), findsOneWidget);
  });

  for (final (w, h, scale) in [(1280.0, 6000.0, 1.0), (360.0, 14000.0, 1.3)]) {
  testWidgets('landing page (${w.toInt()}px, text ×$scale) shows the benefit sections with the latest official results of a featured season', (tester) async {
    tester.view.physicalSize = Size(w, h); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map result(String id, int round, String day, String home, String away, int h, int a) => {'id': id, 'stage': 'League', 'kind': 'LEAGUE', 'round': round,
      'status': 'CONFIRMED', 'startsAt': '2027-03-${day}T09:00:00.000Z', 'home': home, 'away': away,
      'official': {'regular': {'home': h, 'away': a}, 'extra': {'home': 0, 'away': 0}, 'shootout': null, 'winnerSide': h > a ? 'HOME' : h < a ? 'AWAY' : null}};
    final fake = _Fake((o) => o.path.endsWith('/standings')
        ? (200, {'season': 'Mùa Xuân', 'official': true, 'rows': [
            for (final (i, team) in ['Đội Sóng Biển', 'Đội Núi Đá', 'Đội Gió Lộng', 'Đội Mây Trắng'].indexed) {'group': null, 'team': team, 'rank': i + 1, 'points': 9 - 3 * i, 'played': 3},
          ]})
        : o.path.endsWith('/matches')
            ? (200, {'season': 'Mùa Xuân', 'matches': [
                result('m1', 1, '01', 'Đội Sóng Biển', 'Đội Mây Trắng', 5, 0),
                result('m2', 3, '15', 'Đội Núi Đá', 'Đội Gió Lộng', 2, 1),
                {'id': 'm3', 'stage': 'League', 'kind': 'LEAGUE', 'round': 4, 'status': 'SCHEDULED', 'startsAt': '2027-03-22T09:00:00.000Z', 'home': 'Đội Mây Trắng', 'away': 'Đội Núi Đá', 'official': null},
              ]})
            : (200, {'items': [{'slug': 'giai-a', 'name': 'Mùa Xuân', 'competition': {'name': 'Giải A', 'slug': 'giai-a'}, 'format': 'LEAGUE', 'status': 'ONGOING', 'location': 'Đà Nẵng', 'teamCount': 4}], 'page': 1, 'pageSize': 10, 'total': 1}));
    await tester.pumpWidget(_app(fake, MediaQuery.withClampedTextScaling(minScaleFactor: scale, maxScaleFactor: scale, child: const PublicSeasonsPage())));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Mọi thứ cần để vận hành một giải bóng phong trào'), findsOneWidget);
    expect(find.text('Tổ chức giải như một ban điều hành chuyên nghiệp'), findsOneWidget);
    expect(find.text('Sẵn sàng tổ chức giải đấu của bạn?'), findsOneWidget);
    expect(find.text('KẾT QUẢ MỚI NHẤT'), findsOneWidget);
    // Latest confirmed round only (round 1's 5–0 is left out); podium = top three, so the 4th team never appears.
    expect(find.text('Đội Gió Lộng'), findsNWidgets(2)); // latest result + podium
    expect(find.text('Đội Mây Trắng'), findsNothing);
    if (w >= 1000) {
      expect(find.text('2 : 1'), findsOneWidget); // one-line row on wide cards
      expect(find.text('5 : 0'), findsNothing);
    }
    expect(find.text('9 điểm'), findsOneWidget);
    expect(find.text('0 điểm'), findsNothing);
    expect(fake.calls.where((u) => u.path.endsWith('/standings')), hasLength(1));
    expect(fake.calls.where((u) => u.path.endsWith('/matches')), hasLength(1));
  });
  }

  testWidgets('unknown or unpublished slug shows the neutral not-found state', (tester) async {
    final fake = _Fake((_) => (404, {'code': 'NOT_FOUND'}));
    await tester.pumpWidget(_app(fake, const SeasonDetailPage(slug: 'draft-season')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('season-missing')), findsOneWidget);
  });
}
