import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/schedule.dart';

class ScheduleApi extends LeagueApi {
  ScheduleApi({this.organizer = true, this.generated = false})
    : super('http://test');
  bool organizer, generated, failRead = false, failWrite = false;
  int reads = 0, writes = 0;
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (data != null) {
      writes++;
      if (failWrite) {
        failWrite = false;
        throw ApiError('Mất kết nối');
      }
      generated = true;
      return {};
    }
    reads++;
    if (failRead) {
      failRead = false;
      throw ApiError('Mất kết nối');
    }
    return {
      'generated': generated,
      'canGenerate': organizer,
      'teamCount': 3,
      'approvedTeams': [
        {'id': 'a', 'name': 'Đại Bàng'},
      ],
      'rounds': generated
          ? [
              for (var i = 1; i <= 6; i++)
                {
                  'number': i,
                  'leg': i <= 3 ? 1 : 2,
                  'byeTeamName': 'Hổ Vàng',
                  'matches': [
                    {
                      'homeTeamName': i <= 3 ? 'Đại Bàng' : 'Sư Tử',
                      'awayTeamName': i <= 3 ? 'Sư Tử' : 'Đại Bàng',
                    },
                  ],
                },
            ]
          : [],
    };
  }
}

void main() {
  testWidgets('BTC retries creation and reads committed schedule', (t) async {
    final api = ScheduleApi()..failWrite = true;
    await t.pumpWidget(MaterialApp(home: SchedulePage(api, 'league')));
    await t.pumpAndSettle();
    await t.tap(find.text('Tạo lịch thi đấu'));
    await t.pumpAndSettle();
    expect(find.text('Mất kết nối'), findsOneWidget);
    await t.tap(find.text('Tạo lịch thi đấu'));
    await t.pumpAndSettle();
    expect(api.reads, 2);
    expect(api.writes, 2);
    expect(find.text('6 vòng · 6 trận'), findsOneWidget);
    expect(find.text('Tạo lịch thi đấu'), findsNothing);
    expect(find.text('Đội nghỉ: Hổ Vàng'), findsWidgets);
    await t.scrollUntilVisible(find.text('Lượt về · Vòng 6'), 300);
    expect(find.text('Lượt về · Vòng 6'), findsOneWidget);
  });
  testWidgets('HLV retries failed read and never sees create', (t) async {
    final api = ScheduleApi(organizer: false, generated: true)..failRead = true;
    await t.pumpWidget(MaterialApp(home: SchedulePage(api, 'league')));
    await t.pumpAndSettle();
    await t.tap(find.text('Thử lại'));
    await t.pumpAndSettle();
    expect(find.text('6 vòng · 6 trận'), findsOneWidget);
    expect(find.text('Tạo lịch thi đấu'), findsNothing);
    expect(api.writes, 0);
  });

  testWidgets('Chuyển đổi giữa Tất cả, Lượt đi và Lượt về trên lịch thi đấu', (
    t,
  ) async {
    final api = _RichScheduleApi(
      canAssign: false,
      rounds: [
        {
          'number': 1,
          'leg': 1,
          'byeTeamName': null,
          'matches': [
            {
              'id': 'm1',
              'homeTeamName': 'Đại Bàng',
              'awayTeamName': 'Sư Tử',
              'assignment': {
                'venueName': 'Sân Thống Nhất',
                'localDate': '2027-01-10',
                'localTime': '19:30',
              },
            },
          ],
        },
        {
          'number': 4,
          'leg': 2,
          'byeTeamName': null,
          'matches': [
            {
              'id': 'm4',
              'homeTeamName': 'Sư Tử',
              'awayTeamName': 'Đại Bàng',
              'assignment': {
                'venueName': 'Sân Phú Nhuận',
                'localDate': '2027-02-14',
                'localTime': '17:00',
              },
            },
          ],
        },
      ],
    );

    await t.pumpWidget(MaterialApp(home: SchedulePage(api, 'league')));
    await t.pumpAndSettle();

    expect(find.text('Lượt đi · Vòng 1'), findsOneWidget);
    expect(find.text('Sân Thống Nhất'), findsOneWidget);
    expect(find.text('10/01/2027 · 19:30 (giờ Việt Nam)'), findsOneWidget);
    expect(find.text('Lượt về · Vòng 4'), findsOneWidget);

    await t.tap(find.text('Lượt đi'));
    await t.pumpAndSettle();
    expect(find.text('Lượt đi · Vòng 1'), findsOneWidget);
    expect(find.text('Lượt về · Vòng 4'), findsNothing);

    await t.tap(find.text('Lượt về'));
    await t.pumpAndSettle();
    expect(find.text('Lượt về · Vòng 4'), findsOneWidget);
    expect(find.text('14/02/2027 · 17:00 (giờ Việt Nam)'), findsOneWidget);
    expect(find.text('Lượt đi · Vòng 1'), findsNothing);

    await t.tap(find.text('Tất cả'));
    await t.pumpAndSettle();
    expect(find.text('Lượt đi · Vòng 1'), findsOneWidget);
    expect(find.text('Lượt về · Vòng 4'), findsOneWidget);
  });

  testWidgets(
    'Hiển thị đầy đủ tên đội và sân rất dài trên màn hình hẹp không tràn',
    (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);

      const home = 'Câu lạc bộ Bóng đá Sinh viên Đại học Thủ Dầu Một Bình Dương';
      const away =
          'Đội bóng Liên quân Khoa Công nghệ Thông tin và Kỹ thuật Phần mềm';
      const bye = 'Đội bóng Đoàn Thanh niên Khối Cơ quan Doanh nghiệp Tỉnh';
      const venue =
          'Sân vận động Trung tâm Thể dục Thể thao Thành phố Mới Bình Dương';

      final api = _RichScheduleApi(
        canAssign: true,
        rounds: [
          {
            'number': 1,
            'leg': 1,
            'byeTeamName': bye,
            'matches': [
              {
                'id': 'm1',
                'homeTeamName': home,
                'awayTeamName': away,
                'assignment': {
                  'venueName': venue,
                  'localDate': '2027-01-10',
                  'localTime': '19:30',
                },
              },
            ],
          },
        ],
      );

      await t.pumpWidget(MaterialApp(home: SchedulePage(api, 'league')));
      await t.pumpAndSettle();

      expect(t.takeException(), isNull);
      for (final text in [
        home,
        away,
        'Đội nghỉ: $bye',
        venue,
        '10/01/2027 · 19:30 (giờ Việt Nam)',
      ]) {
        final finder = find.text(text);
        expect(finder, findsOneWidget);
        final widget = t.widget<Text>(finder);
        expect(widget.overflow, isNot(TextOverflow.ellipsis));
        expect(widget.maxLines, isNull);
      }
    },
  );

  testWidgets('BTC thấy nút xếp sân/giờ còn HLV chỉ xem lịch', (t) async {
    final btcApi = _RichScheduleApi(
      canAssign: true,
      rounds: [
        {
          'number': 1,
          'leg': 1,
          'byeTeamName': null,
          'matches': [
            {'id': 'm1', 'homeTeamName': 'Đại Bàng', 'awayTeamName': 'Sư Tử'},
          ],
        },
      ],
    );

    await t.pumpWidget(MaterialApp(home: SchedulePage(btcApi, 'league')));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.edit_calendar), findsOneWidget);

    await t.tap(find.text('Đại Bàng'));
    await t.pumpAndSettle();
    expect(find.text('Xếp sân và giờ'), findsOneWidget);

    final hlvApi = _RichScheduleApi(
      canAssign: false,
      rounds: [
        {
          'number': 1,
          'leg': 1,
          'byeTeamName': null,
          'matches': [
            {'id': 'm1', 'homeTeamName': 'Đại Bàng', 'awayTeamName': 'Sư Tử'},
          ],
        },
      ],
    );

    await t.pumpWidget(
      MaterialApp(key: UniqueKey(), home: SchedulePage(hlvApi, 'league')),
    );
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.edit_calendar), findsNothing);

    await t.tap(find.text('Đại Bàng'));
    await t.pumpAndSettle();
    expect(find.text('Xếp sân và giờ'), findsNothing);
  });

  testWidgets(
    'BTC mở kết quả từ lịch thi đấu, tải mới khi mở, lưu 0-0 và làm mới lịch',
    (t) async {
      final api = _ScheduleWithResultApi(canEditResult: true, canAssign: true);

      await t.pumpWidget(MaterialApp(home: SchedulePage(api, 'league')));
      await t.pumpAndSettle();

      expect(api.scheduleReads, 1);
      expect(find.text('Chưa có kết quả'), findsOneWidget);
      expect(find.text('Nhập kết quả'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      expect(find.byIcon(Icons.edit_calendar), findsOneWidget);

      await t.tap(find.text('Nhập kết quả'));
      await t.pumpAndSettle();

      expect(api.resultReads, 1);
      expect(find.text('Kết quả trận đấu'), findsOneWidget);
      expect(find.text('Chưa có kết quả'), findsOneWidget);

      await t.enterText(find.byKey(const Key('homeScoreField')), '0');
      await t.enterText(find.byKey(const Key('awayScoreField')), '0');
      await t.tap(find.text('Lưu kết quả'));
      await t.pumpAndSettle();

      expect(api.resultWrites, 1);
      expect(api.scheduleReads, 2);
      expect(find.text('Lịch thi đấu'), findsOneWidget);
      expect(find.text('Tỉ số: 0 - 0'), findsOneWidget);
      expect(find.text('0'), findsNWidgets(2));
      expect(find.text('Sửa kết quả'), findsOneWidget);

      // Re-open performs fresh load and updates score to 2 - 1.
      await t.tap(find.text('Sửa kết quả'));
      await t.pumpAndSettle();

      expect(api.resultReads, 2);
      expect(find.text('Tỉ số đã lưu: 0 - 0'), findsOneWidget);

      await t.enterText(find.byKey(const Key('homeScoreField')), '2');
      await t.enterText(find.byKey(const Key('awayScoreField')), '1');
      await t.tap(find.text('Lưu kết quả'));
      await t.pumpAndSettle();

      expect(api.resultWrites, 2);
      expect(api.scheduleReads, 3);
      expect(find.text('Tỉ số: 2 - 1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
    },
  );

  testWidgets('HLV mở kết quả ở chế độ chỉ xem từ lịch thi đấu', (t) async {
    final api = _ScheduleWithResultApi(
      canEditResult: false,
      canAssign: false,
      initialResult: {'homeScore': 0, 'awayScore': 0},
    );

    await t.pumpWidget(MaterialApp(home: SchedulePage(api, 'league')));
    await t.pumpAndSettle();

    expect(find.text('Tỉ số: 0 - 0'), findsOneWidget);
    expect(find.text('Xem kết quả'), findsOneWidget);
    expect(find.text('Nhập kết quả'), findsNothing);
    expect(find.text('Sửa kết quả'), findsNothing);

    await t.tap(find.text('Xem kết quả'));
    await t.pumpAndSettle();

    expect(api.resultReads, 1);
    expect(find.text('Kết quả trận đấu'), findsOneWidget);
    expect(find.text('Tỉ số đã lưu: 0 - 0'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Lưu kết quả'), findsNothing);
  });
}

class _ScheduleWithResultApi extends LeagueApi {
  _ScheduleWithResultApi({
    required this.canEditResult,
    required this.canAssign,
    Json? initialResult,
  }) : result = initialResult,
       super('http://test');

  final bool canEditResult;
  final bool canAssign;
  Json? result;
  int scheduleReads = 0;
  int resultReads = 0;
  int resultWrites = 0;

  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (path == '/competitions/league/schedule/m1/result') {
      if (data != null) {
        resultWrites++;
        result = {
          'homeScore': data['homeScore'],
          'awayScore': data['awayScore'],
        };
      } else {
        resultReads++;
      }
      return {
        'id': 'm1',
        'homeTeamName': 'Đại Bàng',
        'awayTeamName': 'Sư Tử',
        'canEditResult': canEditResult,
        'result': result,
      };
    }

    scheduleReads++;
    return {
      'generated': true,
      'canGenerate': canAssign,
      'canAssign': canAssign,
      'canEditResult': canEditResult,
      'teamCount': 2,
      'approvedTeams': [
        {'id': 'a', 'name': 'Đại Bàng'},
        {'id': 'b', 'name': 'Sư Tử'},
      ],
      'rounds': [
        {
          'number': 1,
          'leg': 1,
          'byeTeamName': null,
          'matches': [
            {
              'id': 'm1',
              'homeTeamName': 'Đại Bàng',
              'awayTeamName': 'Sư Tử',
              'result': result,
              'assignment': {
                'venueName': 'Sân Thống Nhất',
                'localDate': '2027-01-10',
                'localTime': '19:30',
              },
            },
          ],
        },
      ],
    };
  }
}

class _RichScheduleApi extends LeagueApi {
  _RichScheduleApi({required this.canAssign, required this.rounds})
    : super('http://test');

  final bool canAssign;
  final List<Json> rounds;

  @override
  Future<dynamic> request(String path, [Json? data]) async => {
    'generated': true,
    'canGenerate': canAssign,
    'canAssign': canAssign,
    'teamCount': 3,
    'approvedTeams': [
      {'id': 'a', 'name': 'Đại Bàng'},
      {'id': 'b', 'name': 'Sư Tử'},
    ],
    'rounds': rounds,
  };
}
