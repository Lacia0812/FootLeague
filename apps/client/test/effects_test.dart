import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/competition/draw_show.dart';
import 'package:footleague_client/features/competition/stats_tab.dart';
import 'package:footleague_client/features/matches/goal_celebration.dart';
import 'package:footleague_client/features/profiles/player_card.dart';
import 'package:footleague_client/shared/ui/ui.dart';

Map _m(String h, String a, int hg, int ag) => {'home': h, 'away': a, 'official': {'regular': {'home': hg, 'away': ag}, 'winnerSide': hg == ag ? null : hg > ag ? 'HOME' : 'AWAY'}};

void main() {
  test('numbers run up and end on the exact text', () {
    expect(CountUp.at('100/190', .5), '50/95'); expect(CountUp.at('3,08', .5), '1,54'); expect(CountUp.at('+14', 1), '+14'); expect(CountUp.at('–', .3), '–');
  });

  test('memorable matches: most goals, widest win, never the same match twice', () {
    final a = _m('A', 'B', 4, 3), b = _m('C', 'D', 5, 0), c = _m('E', 'F', 1, 1);
    expect([for (final x in memorableMatches([c, b, a])) (x.$1, x.$3)], [('Nhiều bàn nhất', a), ('Thắng đậm', b)]);
    expect(memorableMatches([c]).length, 1); expect(memorableMatches([_m('A', 'B', 0, 0)]), isEmpty);
  });

  test('draw show: first-round pairs, byes and groups; undecided knockout sides are left out', () {
    Map side(String n) => {'name': n};
    final ko = drawSlots({'rounds_detail': [{'matches': [{'home': side('A'), 'away': side('B')}, {'home': side('Thắng trận 1'), 'away': side('C')}]}], 'byes': [side('C')]}, const []);
    expect([for (final s in ko) (s.title, s.teams.join('-'))], [('Cặp 1', 'A-B'), ('Miễn vòng đầu', 'C')]);
    final groups = drawSlots({'groups': [{'name': 'A', 'teams': [side('1'), side('2')]}, {'name': 'B', 'teams': [side('3')]}]}, const []);
    expect(drawOrder(groups), [(0, 0), (1, 0), (0, 1)]);
    expect(drawOrder(ko), [(0, 0), (0, 1), (1, 0)]);
    expect(drawSlots({'groups': null}, [{'round': 1, 'home': side('X'), 'away': side('Y')}, {'round': 2, 'home': side('Z'), 'away': side('X')}]).single.teams, ['X', 'Y']);
  });

  testWidgets('an effect uncovered by a single last scroll step still plays', (t) async {
    Motion.ambient = true; addTearDown(() => Motion.ambient = false); var seen = -1.0; final scroll = ScrollController(); addTearDown(scroll.dispose);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(controller: scroll, child: Column(children: [const SizedBox(height: 900), Reveal(builder: (_, v) { seen = v; return const SizedBox(height: 40); }), const SizedBox(height: 900)])))));
    await t.pump(const Duration(seconds: 2)); expect(seen, 0);
    scroll.jumpTo(600); await t.pump(); await t.pump(); await t.pump(const Duration(seconds: 2)); expect(seen, 1);
  });

  for (final size in const [Size(360, 720), Size(1280, 800)]) {
    testWidgets('draw show, goal, player card and keeper run and fit at ${size.width.toInt()} px', (t) async {
      t.view..physicalSize = size..devicePixelRatio = 1; addTearDown(t.view.reset); Motion.ambient = true; addTearDown(() => Motion.ambient = false);
      Future<void> play(int ms) async { for (var i = 0; i < ms; i += 100) { await t.pump(const Duration(milliseconds: 100)); } }
      await t.pumpWidget(MaterialApp(home: DrawShow(title: 'Vòng 1', slots: [for (var i = 0; i < 4; i++) (title: 'Cặp ${i + 1}', teams: ['Đội có tên khá là dài số ${2 * i}', 'Đội ${2 * i + 1}'], pair: true)])));
      await play(2000); expect(find.text('Xem kết quả ngay'), findsOneWidget); expect(t.takeException(), isNull);
      await t.tap(find.text('Xem kết quả ngay')); await play(400); expect(find.text('Bốc thăm xong!'), findsOneWidget); expect(find.text('Đội 7'), findsOneWidget); expect(t.takeException(), isNull);
      Widget board(int h) => MaterialApp(home: Scaffold(body: GoalCelebration(home: h, away: 0, homeName: 'Chelsea', awayName: 'Arsenal', winner: null, child: const SizedBox(height: 260, width: double.infinity))));
      await t.pumpWidget(board(0)); await play(300); expect(find.text('VÀO!'), findsNothing);
      await t.pumpWidget(board(1)); await play(800); expect(find.text('VÀO!'), findsOneWidget); expect(find.text('Chelsea'), findsOneWidget); await play(3500); expect(find.text('VÀO!'), findsNothing);
      await t.pumpWidget(board(0)); await play(500); expect(find.text('VÀO!'), findsNothing); // a corrected goal is not celebrated
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Column(children: [PlayerCard(name: 'Nguyễn Trần Hoàng Phương Nam', team: 'Chelsea', position: 'Tiền đạo', shirtNo: 10, stats: [('Trận', 10), ('Bàn', 7), ('Kiến tạo', 3)]), EmptyState(keeper: true, message: 'Trống'), ErrorState(message: 'Lỗi')]))))); await play(1500);
      expect(t.takeException(), isNull); await t.pumpWidget(const SizedBox());
    });
  }
}
