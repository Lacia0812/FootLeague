import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/competition/bracket_view.dart';
import 'package:footleague_client/features/competition/fixtures_tab.dart';
import 'package:footleague_client/features/competition/standings_page.dart';
import 'package:footleague_client/features/competition/stats_tab.dart';

Map match(String id, int round, String home, String away, {List<int>? score, String kind = 'LEAGUE', String? group, Map? shootout, String? winner, String? at}) => {
  'id': id, 'kind': kind, 'group': group, 'round': round, 'status': score == null ? 'SCHEDULED' : 'CONFIRMED', 'startsAt': at ?? '2026-10-1${round}T10:00:00Z', 'pitch': 'Sân 1', 'home': home, 'away': away,
  'official': score == null ? null : {'regular': {'home': score[0], 'away': score[1]}, 'extra': {'home': 0, 'away': 0}, 'shootout': shootout, 'winnerSide': winner ?? (score[0] > score[1] ? 'HOME' : score[0] < score[1] ? 'AWAY' : null)},
};

void main() {
  final league = [match('a', 1, 'Đội Một', 'Đội Hai', score: [2, 1]), match('b', 1, 'Đội Ba', 'Đội Bốn', score: [0, 0]), match('c', 2, 'Đội Hai', 'Đội Ba'), match('d', 3, 'Đội Một', 'Đội Ba')];

  test('P22.25 rounds, current round and notes', () {
    final r = fixtureRounds(league);
    expect([for (final x in r) x.title], ['Vòng 1', 'Vòng 2', 'Vòng 3']);
    expect((r[0].played, r[0].goals, r[0].done), (2, 3, true));
    expect(currentRound(r), 1);
    expect(currentRound(fixtureRounds([league.first])), 0, reason: 'a finished season opens its last round');
    final cup = fixtureRounds([match('g', 1, 'A', 'B', kind: 'GROUP', group: 'A'), match('s', 2, 'A', 'B', kind: 'KNOCKOUT'), match('f', 3, 'A', 'B', kind: 'KNOCKOUT')]);
    expect([for (final x in cup) x.title], ['Vòng bảng · Lượt 1', 'Bán kết', 'Chung kết']);
    expect(officialNote(match('p', 1, 'A', 'B', score: [1, 1], shootout: {'home': 5, 'away': 4}, winner: 'HOME')), 'Luân lưu 5–4');
    expect(officialNote(league.first), isNull);
  });

  for (final (name, size, scale) in [('phone, large text', const Size(360, 740), 1.5), ('desktop', const Size(1280, 800), 1.0)]) {
    Future<void> show(WidgetTester tester, Widget child) async {
      tester.view..physicalSize = size..devicePixelRatio = 1; addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: MediaQuery(data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)), child: Scaffold(body: child))));
      await tester.pumpAndSettle();
    }
    testWidgets('P22.25 fixtures: opens the current round, moves and filters ($name)', (tester) async {
      Map? opened;
      await show(tester, FixturesTab(matches: league, onMatch: (m) => opened = m));
      expect(find.text('Vòng 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Vòng trước')); await tester.pumpAndSettle();
      expect(find.text('Vòng 1'), findsOneWidget); expect(find.textContaining('3 bàn thắng'), findsOneWidget);
      await tester.ensureVisible(find.text('Đội Bốn')); await tester.tap(find.text('Đội Bốn')); expect(opened?['id'], 'b');
      await tester.tap(find.byType(DropdownButtonFormField<String?>)); await tester.pumpAndSettle();
      await tester.tap(find.text('Đội Một').last); await tester.pumpAndSettle();
      expect(find.text('Đội Bốn'), findsNothing); expect(find.text('Đội Hai'), findsOneWidget); expect(find.byTooltip('Vòng trước'), findsNothing);
      expect(tester.takeException(), isNull);
    });
    testWidgets('P22.25 bracket shows the champion or a placeholder ($name)', (tester) async {
      Widget bracket(List<int>? last) => KnockoutBracket(onMatch: (_) {}, rounds: bracketRounds([
        match('x', 1, 'Đội Một', 'Đội Hai', kind: 'KNOCKOUT', score: [2, 1]), match('y', 1, 'Đội Ba', 'Đội Bốn', kind: 'KNOCKOUT', score: [1, 3]), match('z', 2, 'Đội Một', 'Đội Bốn', kind: 'KNOCKOUT', score: last)]));
      await show(tester, bracket(null)); expect(find.text('Nhà vô địch'), findsOneWidget);
      await show(tester, bracket([0, 2])); expect(find.text('VÔ ĐỊCH'), findsOneWidget);
      if (size.width < 700) {
        expect(find.text('Đội Ba'), findsNothing);
        await tester.tap(find.text('Bán kết')); await tester.pumpAndSettle(); expect(find.text('Đội Ba'), findsOneWidget);
        await tester.tap(find.text('Sơ đồ')); await tester.pumpAndSettle(); expect(find.text('VÔ ĐỊCH'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
    testWidgets('P22.25 statistics: podium, totals and readable suspension reasons ($name)', (tester) async {
      Map p(int i, {int goals = 0, int y = 0, int r = 0}) => {'playerId': '$i', 'player': 'Cầu thủ số $i', 'team': 'Đội Một', 'goals': goals, 'assists': 0, 'yellowCards': y, 'redCards': r};
      await show(tester, StatsTab(matches: league, onPlayer: (_) {}, stats: {
        'topScorers': [for (var i = 1; i < 6; i++) p(i, goals: 9 - i)], 'topAssists': [], 'cards': [p(7, y: 3)], 'players': [p(7, y: 3)],
        'suspended': [{'id': '1', 'player': 'Cầu thủ số 9', 'team': 'Đội Hai', 'reason': 'YELLOW_ACCUMULATION', 'remaining': 1}]}));
      expect(find.text('2/4'), findsOneWidget); expect(find.text('1,50'), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('Đủ số thẻ vàng'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('YELLOW_ACCUMULATION'), findsNothing); expect(find.text('Nghỉ 1 trận'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
