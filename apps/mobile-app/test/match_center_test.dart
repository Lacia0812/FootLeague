import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/match_center.dart';
import 'package:footleague_mobile/ui/footleague_ui.dart';

class ReportApi extends LeagueApi {
  ReportApi() : super('http://test');
  bool referee = true, fail = false;
  int version = 1;
  String status = 'DRAFT';
  String? reason;
  Json document = {
    'homeLineup': ['p1'],
    'awayLineup': ['p2'],
    'events': [
      {'id': 'e1', 'type': 'GOAL', 'minute': 10, 'playerId': 'p1'},
      {'id': 'e2', 'type': 'OWN_GOAL', 'minute': 20, 'playerId': 'p2'},
      {'id': 'e3', 'type': 'GOAL', 'minute': 30, 'playerId': 'p2'},
    ],
  };
  Json get view => {
    'id': 'match',
    'competitionId': 'league',
    'homeId': 'h',
    'awayId': 'a',
    'homeName': 'Đội A',
    'awayName': 'Đội B',
    'canAssign': false,
    'canEdit': referee && status == 'DRAFT',
    'canSubmit': referee && status == 'DRAFT',
    'canConfirm': !referee && status == 'PENDING',
    'canReturn': !referee && status == 'PENDING',
    'report': {
      'status': status,
      'version': version,
      'document': jsonDecode(jsonEncode(document)),
      'score': {'home': 2, 'away': 1},
      'returnReason': reason,
    },
    'officialResult': null,
    'history': [],
    'players': [
      {'id': 'p1', 'teamId': 'h', 'fullName': 'Cầu thủ A'},
      {'id': 'p2', 'teamId': 'a', 'fullName': 'Cầu thủ B'},
    ],
  };
  @override
  Future<dynamic> request(String path, [Json? body]) async {
    if (body != null) {
      if (fail) {
        fail = false;
        throw ApiError('Mất kết nối khi lưu');
      }
      if (path.endsWith('/return')) {
        status = 'DRAFT';
        reason = body['reason'];
      }
      if (path.endsWith('/draft') || path.endsWith('/submit')) {
        document = jsonDecode(jsonEncode(body['document'])) as Json;
      }
      if (path.endsWith('/submit')) status = 'PENDING';
      version++;
    }
    return view;
  }
}

void main() {
  testWidgets(
    'referee draft keeps minute after connection failure and reads saved draft on reopen',
    (t) async {
      final api = ReportApi()..fail = true;
      await t.pumpWidget(
        MaterialApp(
          theme: footLeagueTheme(),
          home: MatchCenterPage(api, 'league', 'match'),
        ),
      );
      await t.pumpAndSettle();
      final minute = find.byKey(const ValueKey('minute-e1-1'));
      await t.scrollUntilVisible(
        minute,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await t.enterText(minute, '42');
      await t.scrollUntilVisible(
        find.text('Lưu nháp'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.text('Lưu nháp'));
      await t.pumpAndSettle();
      expect(find.textContaining('Mất kết nối khi lưu'), findsOneWidget);
      await t.ensureVisible(find.text('Lưu nháp'));
      await t.pumpAndSettle();
      await t.tap(find.text('Lưu nháp'));
      await t.pumpAndSettle();
      expect(api.document['events'][0]['minute'], 42);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        MaterialApp(
          theme: footLeagueTheme(),
          home: MatchCenterPage(api, 'league', 'match'),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('minute-e1-2')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('42'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'organizer sees review controls without referee draft controls and returns a reason',
    (t) async {
      final api = ReportApi()
        ..referee = false
        ..status = 'PENDING';
      await t.pumpWidget(
        MaterialApp(
          theme: footLeagueTheme(),
          home: MatchCenterPage(api, 'league', 'match'),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Xác nhận'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Lưu nháp'), findsNothing);
      expect(find.text('Gửi biên bản'), findsNothing);
      final field = find.widgetWithText(TextField, 'Lý do trả lại');
      await t.scrollUntilVisible(
        field,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.enterText(field, 'Sửa phút ghi bàn');
      await t.ensureVisible(find.text('Trả lại'));
      await t.pumpAndSettle();
      await t.tap(find.text('Trả lại'));
      await t.pumpAndSettle();
      expect(api.status, 'DRAFT');
      expect(api.reason, 'Sửa phút ghi bàn');
      expect(t.takeException(), isNull);
    },
  );
}
