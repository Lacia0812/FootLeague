import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/result.dart';

class _MockResultApi extends LeagueApi {
  _MockResultApi({
    this.canEditResult = true,
    this.result,
    this.homeTeamName = 'Đại Bàng',
    this.awayTeamName = 'Sư Tử',
    this.failReads = 0,
    this.saveError,
  }) : super('http://test');

  final bool canEditResult;
  final String homeTeamName;
  final String awayTeamName;
  Json? result;
  int failReads;
  ApiError? saveError;
  Completer<void>? pendingSave;

  int reads = 0;
  int writes = 0;
  final List<Json> sentPayloads = [];

  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (data != null) {
      writes++;
      sentPayloads.add(Map<String, dynamic>.from(data));
      if (pendingSave != null) {
        await pendingSave!.future;
      }
      final err = saveError;
      if (err != null) {
        saveError = null;
        throw err;
      }
      result = {
        'homeScore': data['homeScore'],
        'awayScore': data['awayScore'],
      };
      return _payload();
    }

    reads++;
    if (failReads > 0) {
      failReads--;
      throw ApiError('Mất kết nối');
    }
    return _payload();
  }

  Json _payload() => {
    'id': 'm1',
    'homeTeamName': homeTeamName,
    'awayTeamName': awayTeamName,
    'canEditResult': canEditResult,
    'result': result,
  };
}

void main() {
  testWidgets(
    'BTC phân biệt chưa có kết quả (null) với hòa 0-0 và lưu thành công',
    (t) async {
      final api = _MockResultApi(canEditResult: true, result: null);
      bool? poppedValue;

      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    poppedValue = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MatchResultPage(api, 'league', 'm1'),
                      ),
                    );
                  },
                  child: const Text('Mở'),
                ),
              ),
            ),
          ),
        ),
      );

      await t.tap(find.text('Mở'));
      await t.pumpAndSettle();

      expect(api.reads, 1);
      expect(find.text('Chưa có kết quả'), findsOneWidget);
      expect(find.text('Đại Bàng'), findsOneWidget);
      expect(find.text('Sư Tử'), findsOneWidget);
      expect(
        t
            .widget<TextFormField>(find.byKey(const Key('homeScoreField')))
            .controller!
            .text,
        isEmpty,
      );
      expect(
        t
            .widget<TextFormField>(find.byKey(const Key('awayScoreField')))
            .controller!
            .text,
        isEmpty,
      );

      await t.enterText(find.byKey(const Key('homeScoreField')), '0');
      await t.enterText(find.byKey(const Key('awayScoreField')), '0');
      await t.tap(find.text('Lưu kết quả'));
      await t.pumpAndSettle();

      expect(api.writes, 1);
      expect(api.sentPayloads.single, {'homeScore': 0, 'awayScore': 0});
      expect(poppedValue, isTrue);

      // Re-opening performs a fresh load and displays saved 0 - 0.
      await t.tap(find.text('Mở'));
      await t.pumpAndSettle();

      expect(api.reads, 2);
      expect(find.text('Tỉ số đã lưu: 0 - 0'), findsOneWidget);
      expect(
        t
            .widget<TextFormField>(find.byKey(const Key('homeScoreField')))
            .controller!
            .text,
        '0',
      );
      expect(
        t
            .widget<TextFormField>(find.byKey(const Key('awayScoreField')))
            .controller!
            .text,
        '0',
      );
    },
  );

  testWidgets('HLV chỉ xem được kết quả và phân biệt null với 0-0', (t) async {
    final nullApi = _MockResultApi(canEditResult: false, result: null);
    await t.pumpWidget(
      MaterialApp(home: MatchResultPage(nullApi, 'league', 'm1')),
    );
    await t.pumpAndSettle();

    expect(find.text('Chưa có kết quả'), findsOneWidget);
    expect(find.text('–'), findsNWidgets(2));
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Lưu kết quả'), findsNothing);
    expect(nullApi.writes, 0);

    final drawApi = _MockResultApi(
      canEditResult: false,
      result: {'homeScore': 0, 'awayScore': 0},
    );
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: MatchResultPage(drawApi, 'league', 'm1'),
      ),
    );
    await t.pumpAndSettle();

    expect(find.text('Tỉ số đã lưu: 0 - 0'), findsOneWidget);
    expect(find.text('0'), findsNWidgets(2));
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Lưu kết quả'), findsNothing);
    expect(drawApi.writes, 0);
  });

  testWidgets(
    'Kiểm tra bắt buộc số nguyên không âm int32 và giữ giá trị khi lỗi',
    (t) async {
      final api = _MockResultApi(canEditResult: true, result: null);
      await t.pumpWidget(
        MaterialApp(home: MatchResultPage(api, 'league', 'm1')),
      );
      await t.pumpAndSettle();

      // Empty submit shows required error for both fields.
      await t.tap(find.text('Lưu kết quả'));
      await t.pumpAndSettle();
      expect(find.text('Vui lòng nhập số bàn thắng.'), findsNWidgets(2));
      expect(api.writes, 0);

      // Negative and > int32 max inputs show field errors and retain text.
      await t.enterText(find.byKey(const Key('homeScoreField')), '-1');
      await t.enterText(find.byKey(const Key('awayScoreField')), '2147483648');
      await t.tap(find.text('Lưu kết quả'));
      await t.pumpAndSettle();

      expect(
        find.text('Nhập số bàn thắng là số nguyên từ 0 đến 2147483647.'),
        findsNWidgets(2),
      );
      expect(find.text('-1'), findsOneWidget);
      expect(find.text('2147483648'), findsOneWidget);
      expect(api.writes, 0);

      // Max int32 and 0 are valid.
      await t.enterText(find.byKey(const Key('homeScoreField')), '2147483647');
      await t.enterText(find.byKey(const Key('awayScoreField')), '0');
      await t.tap(find.text('Lưu kết quả'));
      await t.pumpAndSettle();

      expect(api.writes, 1);
      expect(api.sentPayloads.single, {'homeScore': 2147483647, 'awayScore': 0});
    },
  );

  testWidgets(
    'Thử lại khi tải lỗi, giữ input + hiện lỗi từng trường và thử lại khi lưu lỗi',
    (t) async {
      final api = _MockResultApi(
        canEditResult: true,
        result: null,
        failReads: 1,
        saveError: ApiError(
          'Kiểm tra lại các trường bên dưới.',
          fields: {
            'homeScore': 'Lỗi tỉ số chủ nhà từ máy chủ.',
            'awayScore': 'Lỗi tỉ số đội khách từ máy chủ.',
          },
        ),
      );

      await t.pumpWidget(
        MaterialApp(home: MatchResultPage(api, 'league', 'm1')),
      );
      await t.pumpAndSettle();

      expect(find.text('Mất kết nối'), findsOneWidget);
      await t.tap(find.text('Thử lại'));
      await t.pumpAndSettle();

      expect(api.reads, 2);
      expect(find.text('Đại Bàng'), findsOneWidget);

      await t.enterText(find.byKey(const Key('homeScoreField')), '3');
      await t.enterText(find.byKey(const Key('awayScoreField')), '2');
      await t.tap(find.text('Lưu kết quả'));
      await t.pumpAndSettle();

      expect(api.writes, 1);
      expect(find.text('Kiểm tra lại các trường bên dưới.'), findsOneWidget);
      expect(find.text('Lỗi tỉ số chủ nhà từ máy chủ.'), findsOneWidget);
      expect(find.text('Lỗi tỉ số đội khách từ máy chủ.'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);

      // Retry save succeeds with retained values.
      await t.tap(find.text('Lưu kết quả'));
      await t.pumpAndSettle();

      expect(api.writes, 2);
      expect(api.sentPayloads.last, {'homeScore': 3, 'awayScore': 2});
      expect(find.text('Tỉ số đã lưu: 3 - 2'), findsOneWidget);
    },
  );

  testWidgets('Chặn gửi trùng khi đang lưu kết quả', (t) async {
    final completer = Completer<void>();
    final api = _MockResultApi(canEditResult: true, result: null)
      ..pendingSave = completer;

    await t.pumpWidget(MaterialApp(home: MatchResultPage(api, 'league', 'm1')));
    await t.pumpAndSettle();

    await t.enterText(find.byKey(const Key('homeScoreField')), '1');
    await t.enterText(find.byKey(const Key('awayScoreField')), '0');
    await t.tap(find.text('Lưu kết quả'));
    await t.pump();

    expect(find.text('Đang lưu…'), findsOneWidget);
    expect(api.writes, 1);

    await t.tap(find.text('Đang lưu…'), warnIfMissed: false);
    await t.pump();
    expect(api.writes, 1);

    completer.complete();
    await t.pumpAndSettle();
    expect(find.text('Tỉ số đã lưu: 1 - 0'), findsOneWidget);
  });

  testWidgets('Hiển thị tên đội dài trên màn hình hẹp không bị tràn', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);

    const longHome =
        'Câu lạc bộ Bóng đá Sinh viên Đại học Thủ Dầu Một Bình Dương';
    const longAway =
        'Đội bóng Liên quân Khoa Công nghệ Thông tin và Kỹ thuật Phần mềm';
    final api = _MockResultApi(
      canEditResult: true,
      homeTeamName: longHome,
      awayTeamName: longAway,
      result: {'homeScore': 2, 'awayScore': 2},
    );

    await t.pumpWidget(MaterialApp(home: MatchResultPage(api, 'league', 'm1')));
    await t.pumpAndSettle();

    expect(t.takeException(), isNull);
    expect(find.text(longHome), findsOneWidget);
    expect(find.text(longAway), findsOneWidget);
  });
}
