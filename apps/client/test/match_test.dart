import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/matches/live_match_page.dart';
import 'package:footleague_client/features/results/results_page.dart';
import 'package:footleague_client/features/competition/standings_page.dart';
import 'package:footleague_client/features/competition/bracket_view.dart';
import 'package:footleague_client/shared/ui/standings_table.dart';

void main() {
  test('commands follow the match phase', () {
    expect(commandsFor('NOT_STARTED', false), ['KICK_OFF']);
    expect(commandsFor('FIRST_HALF', true), ['END_FIRST_HALF', 'RESUME']);
    expect(commandsFor('ENDED', false), isEmpty);
  });
  test('client ids are UUID v4 and labels are Vietnamese', () {
    expect(newClientId(), matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(statusLabel('SUBMITTED'), 'Chờ duyệt');
    expect(scoreText({'home': 2, 'away': 1}), '2 – 1');
  });
  test('official score and bracket grouping', () {
    expect(officialScore(null), '–');
    expect(officialScore({'regular': {'home': 1, 'away': 1}, 'extra': {'home': 0, 'away': 0}, 'shootout': {'home': 5, 'away': 4}}), '1 – 1 (luân lưu 5–4)');
    final r = bracketRounds([{'kind': 'KNOCKOUT', 'round': 2}, {'kind': 'KNOCKOUT', 'round': 1}, {'kind': 'LEAGUE', 'round': 1}]);
    expect(r.keys.toList(), [1, 2]); expect(r[1]!.length, 1);
    expect([for (var i = 3; i >= 0; i--) bracketRoundName(i, 4 - i)], ['Vòng 1', 'Tứ kết', 'Bán kết', 'Chung kết']);
  });

  test('P21.U7 recent form and bracket feeders', () {
    Map o(int h, int a, [String? w]) => {'regular': {'home': h, 'away': a}, 'extra': {'home': 0, 'away': 0}, 'winnerSide': w};
    final f = recentForm([
      {'home': 'A', 'away': 'B', 'startsAt': '2027-01-02', 'official': o(2, 1, 'HOME')},
      {'home': 'B', 'away': 'A', 'startsAt': '2027-01-01', 'official': o(1, 1)},
      {'home': 'A', 'away': 'C', 'startsAt': '2027-01-03', 'official': null},
    ]);
    expect([for (final x in f['A']!) x.r], ['D', 'W']); expect([for (final x in f['B']!) x.r], ['D', 'L']);
    expect(f['A']!.last.tip, 'Thắng 2–1 trước B'); expect(f.containsKey('C'), isFalse);
    // semi-finals listed out of order: layout puts the feeder of the final's home team first
    final l = KnockoutBracket.layout({
      1: [{'home': 'C', 'away': 'D', 'official': o(0, 1, 'AWAY')}, {'home': 'A', 'away': 'B', 'official': o(1, 0, 'HOME')}],
      2: [{'home': 'A', 'away': 'D'}],
    });
    expect(l.cols[0].first['home'], 'A'); expect(l.feeders[1][0], [0, 1]);
  });
}
