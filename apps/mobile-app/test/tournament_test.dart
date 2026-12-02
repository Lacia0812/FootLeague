import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/pages.dart';
import 'package:footleague_mobile/leagues/tournament.dart';

class CupApi extends LeagueApi {
  CupApi({this.manage = true}) : super('http://test');
  final bool manage;
  Json? created;
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (path == '/competitions') {
      created = data;
      return {'id': 'cup'};
    }
    return {
      'canManage': manage,
      'approvedTeams': [],
      'teams': [
        {'id': 'a', 'name': 'Đội A'},
        {'id': 'b', 'name': 'Đội B'},
      ],
      'tables': [],
      'state': {
        'seeds': ['a', 'b'],
        'groups': [],
        'champion': 'a',
        'nodes': [
          {
            'round': 1,
            'position': 0,
            'homeSource': 'Hạt giống 1',
            'awaySource': 'Hạt giống 2',
            'home': 'a',
            'away': 'b',
            'winner': 'a',
            'resolved': true,
            'matches': [
              {
                'id': 'match',
                'home': 'a',
                'away': 'b',
                'round': 1,
                'leg': 1,
                'score': {
                  'home': 0,
                  'away': 0,
                  'penaltyHome': 5,
                  'penaltyAway': 4,
                },
              },
            ],
          },
        ],
      },
    };
  }
}

void main() {
  testWidgets('HLV sees champion and separate penalties without edit', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(home: TournamentPage(CupApi(manage: false), 'cup')),
    );
    await t.pumpAndSettle();
    expect(find.text('Vô địch: Đội A'), findsOneWidget);
    expect(find.textContaining('Luân lưu: 5–4'), findsOneWidget);
    expect(find.byIcon(Icons.edit), findsNothing);
  });
  testWidgets('create knockout from actual form persists chosen options', (
    t,
  ) async {
    final api = CupApi();
    await t.pumpWidget(MaterialApp(home: LeagueForm(api)));
    await t.pumpAndSettle();
    await t.tap(find.text('League hai lượt').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Loại trực tiếp').last);
    await t.pumpAndSettle();
    final name = find.widgetWithText(TextFormField, 'Tên giải');
    await t.ensureVisible(name);
    await t.enterText(name, 'Cup Android');
    final start = find.widgetWithText(TextFormField, 'Ngày bắt đầu');
    await t.ensureVisible(start);
    await t.enterText(start, '2027-01-10');
    final end = find.widgetWithText(TextFormField, 'Ngày kết thúc');
    await t.ensureVisible(end);
    await t.enterText(end, '2027-03-14');
    await t.ensureVisible(find.text('Lưu giải'));
    await t.tap(find.text('Lưu giải'));
    await t.pumpAndSettle();
    expect(api.created?['formatCode'], 'KNOCKOUT');
    expect(api.created?['cup']['finalSingle'], true);
  });
}
