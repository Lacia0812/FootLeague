import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/platform/platform_shell.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/health/health_service.dart';
import 'package:footleague_mobile/health/health_result.dart';
import 'package:footleague_mobile/ui/footleague_ui.dart';
import 'package:footleague_mobile/ui/sports_widgets.dart';

class PublicApi extends LeagueApi {
  PublicApi() : super('http://test');
  bool fail = false, empty = false, noMatches = false;
  String format = 'DOUBLE_ROUND_ROBIN';
  String? role;
  bool privateLeague = false, expired = false;
  final game = <String, dynamic>{
    'id': 'match',
    'competitionId': 'league',
    'competitionName': 'Cúp cộng đồng',
    'homeName': 'Đội bóng Sinh viên Công nghệ Thông tin tên dài',
    'awayName': 'Đại học Xanh',
    'homeId': 'a',
    'awayId': 'b',
    'round': 1,
    'leg': 1,
    'score': {'home': 2, 'away': 1},
    'startsAt': null,
    'venue': null,
  };
  Json get league => {
    'id': 'league',
    'name': 'Cúp cộng đồng',
    'formatCode': format,
    'status': 'ONGOING',
    'startsOn': '2026-12-01',
    'endsOn': '2026-12-31',
    'teamCount': 2,
    'matches': noMatches ? [] : [game],
    'teams': [],
    'standings': format == 'DOUBLE_ROUND_ROBIN' && !noMatches
        ? [
            {
              'rank': 1,
              'teamName': game['homeName'],
              'played': 1,
              'goalDifference': 1,
              'points': 3,
            },
          ]
        : [],
    'groups': [],
    'bracket': format == 'DOUBLE_ROUND_ROBIN'
        ? []
        : [
            {
              'round': 1,
              'homeSource': 'Hạt giống 1',
              'awaySource': 'Hạt giống 2',
              'home': 'a',
              'away': 'b',
              'winner': 'a',
            },
          ],
    'champion': null,
  };
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (fail) {
      fail = false;
      throw ApiError('Mất kết nối');
    }
    if (path == '/public/competitions') return empty ? [] : [league];
    if (path == '/public/competitions/league') return league;
    if (path == '/public/matches/match') return game;
    if (path == '/competitions') {
      if (expired) throw ApiError('Phiên đã hết hạn', status: 401);
      return [
        league,
        if (privateLeague)
          {...league, 'id': 'private', 'name': 'Giải nội bộ HLV'},
      ];
    }
    if (path == '/me') {
      return {
        'roles': [
          if (role != null) {'competitionId': 'league', 'roleCode': role},
        ],
      };
    }
    throw ApiError('Unexpected private call $path');
  }
}

class HealthStub implements HealthService {
  @override
  Future<HealthResult> check() async => const HealthResult.success();
}

void main() {
  testWidgets('empty schedule and standings give a readable next step', (
    t,
  ) async {
    final api = PublicApi()..noMatches = true;
    await t.pumpWidget(
      MaterialApp(
        theme: footLeagueTheme(),
        home: PublicLeaguePage(api, 'league', initialTab: 1),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Chưa có lịch thi đấu.'), findsOneWidget);
    await t.tap(find.text('Bảng xếp hạng').first);
    await t.pumpAndSettle();
    expect(
      find.textContaining('Chưa có bảng xếp hạng hoặc nhánh đấu.'),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });
  testWidgets('guest starts at home, finds league and opens public result', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    t.view.physicalSize = const Size(360, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = PublicApi();
    await t.pumpWidget(
      MaterialApp(
        theme: footLeagueTheme(),
        home: PlatformShell(api, HealthStub()),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Xem giải đấu'), findsOneWidget);
    expect(find.text('Kết nối thành công'), findsNothing);
    await t.enterText(find.byType(TextField).first, 'Cúp');
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Xem giải đấu'));
    await t.pumpAndSettle();
    await t.tap(find.text('Xem giải đấu'));
    await t.pumpAndSettle();
    expect(find.text('Quản lý giải'), findsNothing);
    await t.ensureVisible(find.byType(PublicGameTile).first);
    await t.pumpAndSettle();
    await t.tap(find.byType(PublicGameTile).first);
    await t.pumpAndSettle();
    expect(find.text('Chi tiết trận đấu'), findsWidgets);
    final match = t.widget<FlMatchCard>(find.byType(FlMatchCard).first);
    expect(match.homeScore, 2);
    expect(match.awayScore, 1);
    await t.ensureVisible(find.text('Bảng xếp hạng / Nhánh đấu'));
    await t.pumpAndSettle();
    await t.tap(find.text('Bảng xếp hạng / Nhánh đấu'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Điểm'));
    await t.pumpAndSettle();
    expect(find.text('Điểm'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('guest can retry network error into empty catalog', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = PublicApi()
      ..fail = true
      ..empty = true;
    await t.pumpWidget(
      MaterialApp(
        theme: footLeagueTheme(),
        home: PlatformShell(api, HealthStub()),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Mất kết nối'), findsOneWidget);
    await t.tap(find.text('Thử lại'));
    await t.pumpAndSettle();
    expect(find.text('Chưa có giải đã công bố phù hợp.'), findsOneWidget);
  });

  testWidgets(
    'signed in catalog includes only API-authorized private leagues',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'session_http://test': 'real-session',
      });
      final api = PublicApi()..privateLeague = true;
      await t.pumpWidget(
        MaterialApp(
          theme: footLeagueTheme(),
          home: PlatformShell(api, HealthStub()),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Giải đấu').last);
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Giải nội bộ HLV'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Giải nội bộ HLV'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('expired login keeps public discovery without private data', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'session_http://test': 'expired',
    });
    final api = PublicApi()..expired = true;
    await t.pumpWidget(
      MaterialApp(
        theme: footLeagueTheme(),
        home: PlatformShell(api, HealthStub()),
      ),
    );
    await t.pumpAndSettle();
    expect(api.token, isNull);
    expect(find.text('Xem giải đấu'), findsOneWidget);
    expect(find.text('Giải nội bộ HLV'), findsNothing);
  });

  testWidgets('cup route shows bracket and only the scoped role action', (
    t,
  ) async {
    final api = PublicApi()
      ..format = 'KNOCKOUT'
      ..role = 'TEAM_MANAGER'
      ..token = 'test';
    t.view.physicalSize = const Size(320, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: footLeagueTheme(),
        home: PublicLeaguePage(api, 'league', initialTab: 3),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Đội của tôi'), findsOneWidget);
    expect(find.text('Quản lý giải'), findsNothing);
    expect(find.text('Nhánh đấu'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('Đi tiếp: Chờ đội / Miễn đấu'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(t.takeException(), isNull);
  });
}
