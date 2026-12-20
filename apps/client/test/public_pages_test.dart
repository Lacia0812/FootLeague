import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/realtime/live_sync.dart';
import 'package:footleague_client/core/realtime/providers.dart';
import 'package:footleague_client/features/booking/venues_pages.dart';
import 'package:footleague_client/features/matches/public_match_page.dart';
import 'package:footleague_client/features/profiles/profile_pages.dart';
import 'package:footleague_client/features/results/results_page.dart';
import 'package:footleague_client/features/seasons/manage_seasons_page.dart';
import 'package:footleague_client/features/seasons/season_detail_page.dart';
import 'package:footleague_client/features/social/follows_page.dart';
import 'package:footleague_client/features/social/my_schedule_page.dart';
import 'package:footleague_client/features/social/notifications_page.dart';
import 'package:footleague_client/shared/ui/ui.dart';

class _Socket extends LiveSync { @override bool get isConnected => false; }

class _Fake implements HttpClientAdapter {
  _Fake(this.reply);
  final Object? Function(String path) reply;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    final body = reply(o.path);
    return ResponseBody.fromString(jsonEncode(body ?? {'code': 'NOT_FOUND'}), body == null ? 404 : 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Widget _app(Object? Function(String path) reply, Widget home, {double scale = 1}) {
  final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Fake(reply);
  return ProviderScope(key: UniqueKey(), overrides: [apiClientProvider.overrideWithValue(dio), liveSyncProvider.overrideWithValue(_Socket())],
    child: MaterialApp(theme: buildTheme(Brightness.light), home: MediaQuery.withClampedTextScaling(minScaleFactor: scale, maxScaleFactor: scale, child: home)));
}

void _size(WidgetTester tester, double w, double h) { tester.view.physicalSize = Size(w, h); tester.view.devicePixelRatio = 1; addTearDown(tester.view.reset); }

Map _goal(String side, String player, int minute, {String type = 'GOAL', int added = 0}) => {'type': type, 'side': side, 'player': player, 'related': null, 'period': minute > 45 ? 'SECOND_HALF' : 'FIRST_HALF', 'minute': minute, 'addedMinute': added};

const _sizes = [(320.0, 1.3), (390.0, 1.0), (760.0, 1.0), (1280.0, 1.0)];

void main() {
  // The real font: the test default draws every glyph one em wide, so widths would mean nothing.
  setUpAll(() async {
    final font = FontLoader('BeVietnamPro');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) { font.addFont(rootBundle.load('assets/fonts/BeVietnamPro-$w.ttf')); }
    await font.load();
  });
  test('match helpers: own goals count for the opponent; the running score is dropped when it disagrees with the server', () {
    final events = [_goal('HOME', 'An', 10), _goal('HOME', 'An', 45, added: 2), _goal('HOME', 'Bình', 60, type: 'OWN_GOAL')];
    expect(matchScorers(events, 'HOME'), ["An\u00a010', 45+2'"]);
    expect(matchScorers(events, 'AWAY'), ["Bình (phản lưới)\u00a060'"]);
    expect(runningScores(events, {'home': 2, 'away': 1}), {0: '1–0', 1: '2–0', 2: '2–1'});
    expect(runningScores(events, {'home': 3, 'away': 0}), isEmpty);
    expect(matchTotal({'regular': {'home': 1, 'away': 1}, 'extra': {'home': 1, 'away': 0}}), {'home': 2, 'away': 1});
  });

  for (final (w, scale) in _sizes) {
    testWidgets('public pages fit ${w.toInt()} px, text ×$scale', (tester) async {
      _size(tester, w, 3000);
      await tester.pumpWidget(_app((p) => p.endsWith('/live') ? {
        'homeName': 'Nottingham Forest', 'awayName': 'Wolverhampton Wanderers', 'homeTeamId': 'h', 'awayTeamId': 'a', 'status': 'CONFIRMED', 'phase': 'ENDED', 'liveVersion': 3,
        'score': {'regular': {'home': 1, 'away': 1}, 'extra': {'home': 0, 'away': 0}, 'shootout': null},
        'events': [_goal('HOME', 'Callum Hudson-Odoi', 22), _goal('HOME', 'Nikola Milenković', 70, type: 'OWN_GOAL')],
      } : p.endsWith('/videos') ? {'videos': []} : null, const PublicMatchPage(matchId: 'm'), scale: scale));
      await tester.pump(); await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      // No word of a club name is split: the longest word fits the width it was given.
      for (final name in ['Nottingham Forest', 'Wolverhampton Wanderers']) {
        final box = find.descendant(of: find.widgetWithText(WordFitText, name), matching: find.byType(RichText)).first; final text = tester.widget<RichText>(box);
        final word = TextPainter(text: TextSpan(text: name.split(' ').first, style: text.text.style), textDirection: TextDirection.ltr, textScaler: text.textScaler)..layout();
        expect(word.width, lessThanOrEqualTo(tester.getSize(find.ancestor(of: box, matching: find.byType(WordFitText)).first).width + .5), reason: name);
      }
      expect(find.text('1–1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      const season = 'Giải Vô địch Thủ Dầu Một 2026/27';
      Map match(String id, String status, DateTime at, Object? official) => {'id': id, 'kind': 'LEAGUE', 'round': 1, 'group': null, 'status': status, 'startsAt': at.toUtc().toIso8601String(), 'pitch': 'Sân 1', 'home': 'Nottingham Forest', 'away': 'Brighton & Hove Albion', 'official': official};
      final now = DateTime.now();
      await tester.pumpWidget(_app((p) => p.endsWith('/matches') ? {'matches': [
          match('1', 'CONFIRMED', now.subtract(const Duration(days: 2)), {'regular': {'home': 2, 'away': 0}, 'extra': {'home': 0, 'away': 0}, 'shootout': null, 'winnerSide': 'HOME'}),
          match('2', 'SCHEDULED', now.add(const Duration(days: 2)), null)]}
        : p.endsWith('/standings') ? {'rows': [for (var i = 1; i <= 7; i++) {'group': null, 'rank': i, 'team': 'Đội $i', 'clubId': 'c$i', 'played': 3, 'points': 10 - i, 'goalDifference': 4 - i}]}
        : p.endsWith('/content') ? {'news': []}
        : {'slug': 's', 'name': season, 'competition': {'id': 'c', 'name': 'Giải Vô địch Thủ Dầu Một'}, 'format': 'LEAGUE', 'status': 'ONGOING', 'teamCount': 20, 'startAt': '2026-10-09T17:00:00Z', 'endAt': '2027-02-28T16:00:00Z', 'location': 'Phường Thủ Dầu Một, TP. Hồ Chí Minh', 'rules': {'versionNo': 1, 'locked': true, 'rules': {}}},
        const SeasonDetailPage(slug: 's'), scale: scale));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(season), findsOneWidget);
      expect(find.text('Giải Vô địch Thủ Dầu Một'), findsNothing); // already in the season name
      expect(find.text('Trận sắp tới'), findsOneWidget); expect(find.text('Kết quả mới nhất'), findsOneWidget);
      expect(find.text('Đội 5'), findsOneWidget); expect(find.text('Đội 6'), findsNothing);

      final stats = {'played': 10, 'goals': 3, 'assists': 2, 'yellowCards': 1, 'redCards': 0};
      await tester.pumpWidget(_app((p) => {
        'player': {'name': 'Gabriel Magalhães', 'shirtNo': 6, 'position': 'DF', 'teamId': 't', 'team': 'Arsenal'}, 'career': stats, 'scope': 'Chỉ mùa giải công khai.',
        'seasons': [{'season': season, 'slug': 's', 'team': 'Arsenal', 'shirtNo': 6, ...stats}],
      }, const PlayerPage(seasonPlayerId: 'p'), scale: scale));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Gabriel Magalhães'), findsNWidgets(tester.view.physicalSize.width / tester.view.devicePixelRatio < 600 ? 1 : 2)); expect(find.text('6'), findsNWidgets(2)); // the card: number and watermark

      Map mine(String id, String task, Map extra) => {'id': id, 'task': task, 'status': 'SCHEDULED', 'startsAt': '2027-01-0${id}T08:00:00Z', 'home': 'Nottingham Forest', 'away': '', ...extra};
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => c.method == 'read' ? 'r' : null);
      await tester.pumpWidget(_app((p) => p == 'auth/refresh' ? {'accessToken': 'a', 'refreshToken': 'r'} : p == 'me' ? {'id': 'u', 'displayName': 'An', 'email': 'an@example.invalid', 'version': 1, 'roles': []} : {'matches': [
        mine('1', 'REFEREE', {'response': null}), mine('1', 'FOLLOW', {}), mine('2', 'TEAM', {'ownTeamId': 't'}), mine('3', 'PLAYER', {'ownTeamId': 't', 'seasonPlayerId': 'p', 'availability': 'AVAILABLE'}),
      ]}, const MySchedulePage(), scale: scale));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final label in ['Mở trận', 'Đội hình', 'Bạn có tham gia?']) { expect(find.text(label), findsOneWidget, reason: label); }
      expect(find.text('Xem trận'), findsNWidgets(2));
      expect(find.text('2 trận'), findsOneWidget); // two rows share the first day
    });
  }

  test('notification days and venue filter labels', () {
    final now = DateTime(2026, 12, 16, 9); String day(DateTime at) => notificationDay({'createdAt': at.toUtc().toIso8601String()}, now);
    expect(day(DateTime(2026, 12, 16, 0, 5)), 'Hôm nay'); expect(day(DateTime(2026, 12, 15, 23, 55)), 'Hôm qua'); expect(day(DateTime(2026, 12, 12, 10)), 'Thứ Bảy, 12/12/2026');
    expect(activeVenueFilters({'area': 'x', 'date': '2026-12-16'}), isEmpty);
    final active = activeVenueFilters({'maxPrice': '400000', 'amenity': 'wifi,đèn đêm', 'available': '1'});
    expect(active.map((f) => f.label), ['Đến 400k/giờ', 'wifi', 'đèn đêm', 'Còn khung trống']);
    expect(active[1].clear, {'amenity': 'đèn đêm'});
  });

  // Signed-in pages: `me` and the token refresh are answered for every page.
  Future<void> open(WidgetTester tester, Widget page, double scale, Object? Function(String path) reply) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => c.method == 'read' ? 'r' : null);
    await tester.pumpWidget(_app((p) => p == 'auth/refresh' ? {'accessToken': 'a', 'refreshToken': 'r'} : p == 'me' ? {'id': 'u', 'displayName': 'An', 'email': 'an@example.invalid', 'version': 1, 'roles': []} : reply(p), page, scale: scale));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  for (final (w, scale) in _sizes) {
    testWidgets('work pages fit ${w.toInt()} px, text ×$scale', (tester) async {
      _size(tester, w, 7000);
      Map match(int i, String status, int round) => {'id': 'm$i', 'status': status, 'round': round, 'label': null, 'home': 'Nottingham Forest', 'away': i.isEven ? 'Brighton & Hove Albion' : 'Arsenal', 'singleApprover': false,
        'report': status == 'SUBMITTED' ? {'id': 'r', 'versionNo': 2, 'body': {'notes': '', 'score': {'regular': {'home': 1, 'away': 1}, 'extra': {'home': 1, 'away': 0}, 'shootout': null}}} : null,
        'official': status == 'CONFIRMED' ? {'administrative': false, 'home': 7, 'away': 3, 'shootout': null} : null};
      var waiting = true;
      await open(tester, const ResultsPage(seasonId: 's'), scale, (p) => p.endsWith('/results') ? {'singleApprover': {'enabled': false}, 'matches': [for (var i = 0; i < 14; i++) match(i, 'CONFIRMED', i ~/ 2 + 1), if (waiting) match(20, 'SUBMITTED', 8)]}
        : p.endsWith('/discipline') ? {'organizer': true, 'viewResults': true, 'decisions': [for (final (i, s) in ['APPROVED', 'PROPOSED'].indexed) {'id': 'd$i', 'status': s, 'reason': 'YELLOW_ACCUMULATION', 'games': 1, 'served': 0, 'version': 1, 'player': 'Cầu thủ $i', 'team': 'Arsenal'}], 'appeals': []} : null);
      // Opens on what needs a decision; the reported score includes extra time.
      expect(find.text('Duyệt'), findsOneWidget); expect(find.text('Mở lại'), findsNothing); expect(find.text('2'), findsOneWidget);
      expect(find.textContaining('Tích lũy thẻ vàng'), findsNWidgets(2)); expect(tester.getTopLeft(find.text('Cầu thủ 1 (Arsenal)')).dy, lessThan(tester.getTopLeft(find.text('Cầu thủ 0 (Arsenal)')).dy));
      await tester.tap(find.text('Đã duyệt (14)')); await tester.pumpAndSettle();
      expect(find.text('Mở lại'), findsNWidgets(10)); expect(find.text('7'), findsNWidgets(10)); expect(find.text('Xem thêm (còn 4 trận)'), findsOneWidget);
      await tester.tap(find.text('Xem thêm (còn 4 trận)')); await tester.pumpAndSettle(); expect(find.text('Mở lại'), findsNWidgets(14)); expect(tester.takeException(), isNull);
      waiting = false;

      await open(tester, const FollowsPage(), scale, (p) => p == 'me/follows' ? {'follows': [{'id': 'f', 'teamId': 't1', 'name': 'Arsenal', 'kind': 'TEAM'}]}
        : p == 'public/seasons' ? {'items': [{'slug': 's', 'status': 'ONGOING', 'competition': {'name': 'Giải Vô địch Thủ Dầu Một'}}]}
        : p.endsWith('/standings') ? {'rows': [for (final (i, n) in ['Arsenal', 'Wolverhampton Wanderers'].indexed) {'clubId': 't${i + 1}', 'team': n, 'rank': i + 1, 'points': 9}]} : null);
      expect(find.text('Bỏ theo dõi'), findsOneWidget); expect(find.text('Arsenal'), findsOneWidget, reason: 'already followed, so not suggested again');
      expect(find.text('Wolverhampton Wanderers'), findsOneWidget); expect(find.text('Giải Vô địch Thủ Dầu Một'), findsOneWidget); expect(find.byTooltip('Theo dõi Wolverhampton Wanderers'), findsOneWidget);

      final now = DateTime.now();
      await open(tester, const NotificationsPage(), scale, (p) => {'unread': 1, 'notifications': [
        {'id': '1', 'eventType': 'NEWS_PUBLISHED', 'payload': {'title': 'Khai mạc'}, 'read': false, 'createdAt': now.toUtc().toIso8601String()},
        {'id': '2', 'eventType': 'NEWS_PUBLISHED', 'payload': {'title': 'Cũ hơn'}, 'read': true, 'createdAt': DateTime(2026, 1, 3, 10).toUtc().toIso8601String()}]});
      expect(find.text('Hôm nay'), findsOneWidget); expect(find.text('Thứ Bảy, 03/01/2026'), findsOneWidget);
      await tester.tap(find.text('Chưa đọc (1)')); await tester.pumpAndSettle();
      expect(find.textContaining('Khai mạc'), findsOneWidget); expect(find.textContaining('Cũ hơn'), findsNothing);

      Object? manage(String p, List seasons) => p == 'me/seasons' ? seasons : p == 'me/competitions' ? {'competitions': [], 'organizations': [{'id': 'o', 'name': 'BTC'}]} : null;
      await open(tester, const ManageSeasonsPage(), scale, (p) => manage(p, [{'id': 's', 'name': 'Mùa 2026', 'status': 'ONGOING', 'isPublic': true}]));
      expect(find.text('Tên mùa'), findsNothing);
      await tester.tap(find.text('Mùa mới')); await tester.pumpAndSettle();
      expect(find.text('Tên mùa'), findsOneWidget); expect(find.text('Tạo mùa giải'), findsOneWidget); expect(tester.takeException(), isNull);
      await open(tester, const ManageSeasonsPage(), scale, (p) => manage(p, []));
      expect(find.text('Tên mùa'), findsOneWidget, reason: 'an organizer without seasons starts with the form open');

      await open(tester, const VenuesPage(query: {'maxPrice': '400000'}), scale, (p) => {'venues': [{'id': 'v', 'name': 'Sân Thủ Dầu Một', 'area': 'Phường Thủ Dầu Một', 'address': null, 'amenities': ['wifi'], 'pitchCount': 2, 'fromPricePerHour': 200000, 'toPricePerHour': 300000, 'availableSlots': 4}]});
      if (w < 600) {
        expect(find.text('Bộ lọc (1)'), findsOneWidget); expect(find.text('Mức giá'), findsNothing);
        await tester.tap(find.text('Bộ lọc (1)')); await tester.pumpAndSettle();
        expect(find.text('Mức giá'), findsOneWidget); expect(find.text('Xem kết quả'), findsOneWidget); expect(tester.takeException(), isNull);
      } else { expect(find.text('Mức giá'), findsOneWidget); expect(find.text('Bộ lọc (1)'), findsNothing); }
    });
  }

  testWidgets('phone status bar: light icons on a navy strip above a banner, dark icons on a plain light page', (tester) async {
    _size(tester, 390, 800); tester.view.padding = const FakeViewPadding(top: 40);
    Future<Brightness?> icons(Widget? hero) async {
      await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: PageBody(hero: hero, children: const [Text('Nội dung')]))));
      await tester.pumpAndSettle();
      return tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(find.byType(AnnotatedRegion<SystemUiOverlayStyle>).first).value.statusBarIconBrightness;
    }
    expect(await icons(const SizedBox(key: Key('hero'), height: 100)), Brightness.light);
    expect(tester.getTopLeft(find.byKey(const Key('hero'))).dy, 40);
    expect(await icons(null), Brightness.dark);
  });

  testWidgets('PageBar lines up with the PageBody column on wide screens', (tester) async {
    _size(tester, 1400, 800);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      appBar: PageBar(maxWidth: 800, title: const Text('Tiêu đề'), actions: [IconButton(onPressed: () {}, icon: const Icon(Icons.refresh))]),
      body: const PageBody(maxWidth: 800, children: [SizedBox(key: Key('row'), height: 20, width: double.infinity)]))));
    await tester.pumpAndSettle();
    final row = tester.getRect(find.byKey(const Key('row')));
    expect(tester.getTopLeft(find.text('Tiêu đề')).dx, closeTo(row.left, 1));
    expect(tester.getRect(find.byIcon(Icons.refresh)).right, closeTo(row.right, 1));
  });
}
