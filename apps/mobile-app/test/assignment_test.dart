import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/assignment.dart';

class AssignmentApi extends LeagueApi {
  AssignmentApi() : super('http://test');
  Json? sent;
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    sent = data;
    throw ApiError(
      'Không thể lưu',
      fields: {'venueName': 'Sân đã có trận cùng giờ.'},
    );
  }
}

void main() {
  test('Vietnamese date rendering is independent of device timezone', () {
    expect(assignmentLabel(null), 'Chưa xếp sân/giờ');
    expect(
      assignmentLabel({
        'venueName': 'Sân A',
        'localDate': '2027-01-10',
        'localTime': '00:15',
      }),
      'Sân A · 10/01/2027 · 00:15 (giờ Việt Nam)',
    );
  });
  testWidgets('Failed save keeps edited values and displays field reason', (
    t,
  ) async {
    final api = AssignmentApi();
    await t.pumpWidget(
      MaterialApp(
        home: AssignmentForm(api, '/assignment', {
          'homeTeamName': 'Đại Bàng',
          'awayTeamName': 'Sư Tử',
          'assignment': {
            'venueName': 'Sân cũ',
            'localDate': '2027-01-10',
            'localTime': '08:00',
          },
        }),
      ),
    );
    await t.enterText(find.byType(TextFormField).at(0), 'Sân mới');
    await t.enterText(find.byType(TextFormField).at(2), '09:30');
    await t.tap(find.text('Lưu sân và giờ'));
    await t.pumpAndSettle();
    expect(find.text('Sân đã có trận cùng giờ.'), findsOneWidget);
    expect(find.text('Sân mới'), findsOneWidget);
    expect(find.text('09:30'), findsOneWidget);
    final venueField = t.widget<TextField>(find.byType(TextField).first);
    expect(venueField.decoration?.errorMaxLines, greaterThanOrEqualTo(3));
    expect(api.sent, {
      'venueName': 'Sân mới',
      'localDate': '2027-01-10',
      'localTime': '09:30',
    });
  });
}
