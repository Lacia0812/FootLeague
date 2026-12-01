import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/standings.dart';

class TableApi extends LeagueApi {
  TableApi() : super('http://test');
  bool fail = true;
  int played = 0;
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (fail) {
      fail = false;
      throw ApiError('Mất kết nối');
    }
    return {
      'pointsForWin': 3,
      'pointsForDraw': 1,
      'pointsForLoss': 0,
      'tiebreakers': [
        {'criterionCode': 'GOAL_DIFFERENCE', 'direction': 'DESC'},
      ],
      'rows': [
        {
          'rank': 1,
          'teamId': 'a',
          'teamName': 'Đội bóng sinh viên Đại học Thủ Dầu Một tên rất dài',
          'played': played,
          'won': 0,
          'drawn': played,
          'lost': 0,
          'goalsFor': 0,
          'goalsAgainst': 0,
          'goalDifference': 0,
          'points': played,
        },
      ],
    };
  }
}

void main() {
  testWidgets('retry and refresh read latest stats on narrow screen', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final api = TableApi();
    await t.pumpWidget(MaterialApp(home: StandingsPage(api, 'league')));
    await t.pumpAndSettle();
    expect(find.text('Mất kết nối'), findsOneWidget);
    await t.tap(find.text('Thử lại'));
    await t.pumpAndSettle();
    expect(find.textContaining('Đội bóng sinh viên'), findsOneWidget);
    expect(t.takeException(), isNull);
    api.played = 1;
    await t.tap(find.byTooltip('Tải lại'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Bảng xếp hạng'), findsOneWidget);
  });
}
