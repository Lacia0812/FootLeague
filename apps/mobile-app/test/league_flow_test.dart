import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/pages.dart';

class DemoApi extends LeagueApi {
  DemoApi() : super('http://demo');
  Json? league;
  bool failSave = true;
  int reads = 0;
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (path == '/auth/login') return {'accessToken': 'test'};
    if (data != null) {
      if (failSave) throw ApiError('Mất kết nối');
      league = {
        ...data,
        'id': 'test',
        'rules': {
          'matchDurationMinutes': 105,
          'slotBufferMinutes': 0,
          'minimumRestMinutes': 0,
          'pointsForWin': 3,
          'pointsForDraw': 1,
          'pointsForLoss': 0,
          'minPlayersPerTeam': 11,
          'maxPlayersPerTeam': 25,
        },
      };
      return {'id': 'test'};
    }
    if (path == '/competitions/test') return league;
    reads++;
    return [if (league != null) league];
  }
}

void main() {
  testWidgets('Giữ form khi lỗi, lưu, đọc chi tiết và tải lại danh sách', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = DemoApi();
    Widget app() => MaterialApp(home: LeagueList(api));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Đăng nhập'));
    await tester.pumpAndSettle();
    expect(
      find.text('Chưa có giải đấu.'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data)
          .join(' | '),
    );
    await tester.tap(find.text('Tạo giải'));
    await tester.pumpAndSettle();
    final save = find.text('Lưu giải');
    await tester.scrollUntilVisible(
      save,
      200,
      scrollable: find
          .descendant(
            of: find.byType(LeagueForm),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, 'Tên giải'),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(LeagueForm),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Vui lòng nhập tên giải.'), findsOneWidget);
    const name = 'Giải bóng đá sinh viên TDMU';
    for (final entry in [name, '2027-01-10', '2027-03-14'].indexed) {
      final field = find.widgetWithText(
        TextFormField,
        ['Tên giải', 'Ngày bắt đầu', 'Ngày kết thúc'][entry.$1],
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, entry.$2);
    }
    await tester.scrollUntilVisible(
      save,
      200,
      scrollable: find
          .descendant(
            of: find.byType(LeagueForm),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Mất kết nối'), findsOneWidget);
    expect(find.text(name), findsOneWidget);
    api.failSave = false;
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Chi tiết giải'), findsOneWidget);
    expect(find.text(name), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text(name), findsOneWidget);
    expect(api.reads, greaterThanOrEqualTo(3));
  });

  testWidgets('Chi tiết giải hiển thị nút nổi bật theo quyền BTC và HLV', (
    tester,
  ) async {
    Future<void> pumpDetail({
      required bool canRegister,
      required bool canReview,
    }) async {
      final api = _RoleDetailApi(
        canRegister: canRegister,
        canReview: canReview,
      );
      await tester.pumpWidget(
        MaterialApp(key: UniqueKey(), home: LeagueDetail(api, 'comp-1')),
      );
      await tester.pumpAndSettle();
    }

    await pumpDetail(canRegister: true, canReview: false);
    final regButton = find.ancestor(
      of: find.text('Hồ sơ đăng ký đội'),
      matching: find.byType(FilledButton),
    );
    final scheduleOutlined = find.ancestor(
      of: find.text('Lịch thi đấu'),
      matching: find.byType(OutlinedButton),
    );
    expect(regButton, findsOneWidget);
    expect(scheduleOutlined, findsOneWidget);
    expect(tester.getSize(regButton).height, greaterThanOrEqualTo(52));
    expect(tester.getSize(scheduleOutlined).height, greaterThanOrEqualTo(52));

    await tester.tap(find.text('Hồ sơ đăng ký đội'));
    await tester.pumpAndSettle();
    expect(find.text('Hồ sơ đăng ký'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Lịch thi đấu'));
    await tester.pumpAndSettle();
    expect(find.text('Lịch thi đấu'), findsWidgets);

    await pumpDetail(canRegister: false, canReview: true);
    expect(find.text('Hồ sơ đăng ký đội'), findsOneWidget);
    expect(find.text('Lịch thi đấu'), findsOneWidget);

    await pumpDetail(canRegister: false, canReview: false);
    expect(find.text('Hồ sơ đăng ký đội'), findsNothing);
    expect(
      find.ancestor(
        of: find.text('Lịch thi đấu'),
        matching: find.byType(FilledButton),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'Danh sách và chi tiết giải hiển thị đầy đủ tên dài ở màn hình hẹp',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      FlutterSecureStorage.setMockInitialValues({
        'session_http://demo': 'token-1',
      });
      const longName =
          'Giải Bóng đá Vô địch Sinh viên Các Trường Đại học Khu vực Đông Nam Bộ 2027';
      final api = _RoleDetailApi(
        canRegister: true,
        canReview: false,
        name: longName,
      );

      await tester.pumpWidget(MaterialApp(home: LeagueList(api)));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(longName), findsOneWidget);

      await tester.tap(find.text(longName));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(longName), findsOneWidget);
      expect(find.text('Hồ sơ đăng ký đội'), findsOneWidget);
      expect(find.text('Lịch thi đấu'), findsOneWidget);
    },
  );
}

class _RoleDetailApi extends LeagueApi {
  _RoleDetailApi({
    required this.canRegister,
    required this.canReview,
    this.name = 'Giải Mùa Xuân',
  }) : super('http://demo');

  final bool canRegister;
  final bool canReview;
  final String name;

  Json get _competition => {
    'id': 'comp-1',
    'name': name,
    'startsOn': '2027-01-10',
    'endsOn': '2027-03-14',
    'canCreate': canReview,
    'canRegister': canRegister,
    'canReview': canReview,
    'rules': {
      'matchDurationMinutes': 90,
      'slotBufferMinutes': 15,
      'minimumRestMinutes': 30,
      'pointsForWin': 3,
      'pointsForDraw': 1,
      'pointsForLoss': 0,
      'minPlayersPerTeam': 11,
      'maxPlayersPerTeam': 25,
    },
  };

  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (path == '/competitions') return [_competition];
    if (path == '/competitions/comp-1') return _competition;
    if (path == '/competitions/comp-1/teams') return [];
    if (path == '/competitions/comp-1/schedule') {
      return {
        'generated': false,
        'canGenerate': canReview,
        'canAssign': canReview,
        'teamCount': 0,
        'approvedTeams': [],
        'rounds': [],
      };
    }
    return {};
  }
}
