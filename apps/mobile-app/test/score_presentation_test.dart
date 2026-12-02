import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/score_presentation.dart';
import 'package:footleague_mobile/platform/platform_shell.dart';
import 'package:footleague_mobile/ui/footleague_ui.dart';
import 'package:footleague_mobile/ui/sports_widgets.dart';

class ScoreApi extends LeagueApi {
  ScoreApi() : super('http://test');
  Json game = {
    'id': 'match',
    'competitionId': 'cup',
    'competitionName': 'ExtraTime Cup',
    'homeId': 'a',
    'awayId': 'b',
    'homeName': 'Team A',
    'awayName': 'Team B',
    'round': 1,
    'leg': 1,
    'score': {'home': 1, 'away': 1, 'extraHome': 1, 'extraAway': 0},
    'startsAt': null,
    'venue': null,
  };
  @override
  Future<dynamic> request(String path, [Json? body]) async => game;
}

void main() {
  test('penalties excluded from match and canonical two-leg totals', () {
    final s = <String, dynamic>{
      'home': 1,
      'away': 1,
      'extraHome': 0,
      'extraAway': 0,
      'penaltyHome': 5,
      'penaltyAway': 4,
    };
    expect(homeGoals(s), 1);
    expect(awayGoals(s), 1);
    expect(scoreDetails(s), contains('Luân lưu: 5–4'));
    expect(
      nodeAggregate({
        'home': 'a',
        'matches': [
          {
            'home': 'a',
            'score': {'home': 2, 'away': 0},
          },
          {
            'home': 'b',
            'score': {'home': 1, 'away': 0, 'penaltyHome': 5, 'penaltyAway': 4},
          },
        ],
      }),
      'Tổng hai lượt: 2–1 (2/2 lượt)',
    );
  });
  testWidgets(
    'extra time card and fetched detail show 2-1 and preserve regulation score',
    (t) async {
      final api = ScoreApi();
      t.view.physicalSize = const Size(360, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: footLeagueTheme(),
          home: Scaffold(body: PublicGameTile(api, api.game)),
        ),
      );
      expect(t.widget<FlMatchCard>(find.byType(FlMatchCard)).homeScore, 2);
      expect(t.widget<FlMatchCard>(find.byType(FlMatchCard)).awayScore, 1);
      expect(find.textContaining('2–1 sau hiệp phụ'), findsOneWidget);
      await t.tap(find.byType(PublicGameTile));
      await t.pumpAndSettle();
      expect(find.textContaining('2–1 sau hiệp phụ'), findsOneWidget);
      expect(find.textContaining('90 phút: 1–1'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'two-leg card separates this leg score from canonical aggregate',
    (t) async {
      final api = ScoreApi();
      api.game = {
        ...api.game,
        'homeId': 'b',
        'awayId': 'a',
        'homeName': 'Team B',
        'awayName': 'Team A',
        'leg': 2,
        'score': {'home': 1, 'away': 0},
        'aggregate': {
          'homeId': 'a',
          'awayId': 'b',
          'home': 2,
          'away': 1,
          'played': 2,
          'legs': 2,
        },
      };
      await t.pumpWidget(
        MaterialApp(home: Scaffold(body: PublicGameTile(api, api.game))),
      );
      expect(t.widget<FlMatchCard>(find.byType(FlMatchCard)).homeScore, 1);
      expect(
        find.textContaining('Tổng hai lượt: Team A 2–1 Team B'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );
}
