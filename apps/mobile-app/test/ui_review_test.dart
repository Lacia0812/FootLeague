import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/registrations.dart';
import 'package:footleague_mobile/ui/footleague_ui.dart';

class ReviewApi extends LeagueApi {
  ReviewApi() : super('http://test');
  String state = 'REJECTED';
  Completer<dynamic>? response;
  bool list = false;
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (data != null) {
      throw ApiError(
        'Kiểm tra lại',
        fields: {'playerCode': 'Mã cầu thủ đã được đăng ký trong giải này.'},
      );
    }
    if (response != null) return response!.future;
    if (list) return [];
    return {
      'name':
          'Đội bóng Sinh viên Công nghệ Thông tin Đại học Thủ Dầu Một tên dài',
      'registrationStatus': state,
      'rejectionReason': state == 'REJECTED'
          ? 'Thiếu xác nhận của nhà trường.'
          : null,
      'players': [],
      'canEdit': state == 'DRAFT',
      'canReview': state == 'PENDING',
    };
  }
}

void main() {
  testWidgets(
    'narrow roster shows next step and correct actions for all states',
    (t) async {
      t.view.physicalSize = const Size(320, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final status in ['REJECTED', 'PENDING', 'APPROVED', 'DRAFT']) {
        final api = ReviewApi()..state = status;
        await t.pumpWidget(
          MaterialApp(
            key: ValueKey(status),
            theme: footLeagueTheme(),
            home: RegistrationPage(
              api,
              '/team',
              detail: true,
              canRegister: false,
              maximum: 25,
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text(statuses[status]!), findsOneWidget);
        expect(t.takeException(), isNull);
        expect(
          find.text('Duyệt hồ sơ'),
          status == 'PENDING' ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('Thêm cầu thủ'),
          status == 'DRAFT' ? findsOneWidget : findsNothing,
        );
      }
    },
  );
  testWidgets(
    'keyboard form can reach save and keeps edits after field error',
    (t) async {
      t.view.physicalSize = const Size(360, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: footLeagueTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              viewInsets: EdgeInsets.only(bottom: 280),
            ),
            child: RegistrationForm(ReviewApi(), '/team', 'player'),
          ),
        ),
      );
      await t.pumpAndSettle();
      final code = find.widgetWithText(TextFormField, 'Mã cầu thủ');
      await t.ensureVisible(code);
      await t.enterText(code, 'DUP01');
      final name = find.widgetWithText(TextFormField, 'Họ tên');
      await t.ensureVisible(name);
      await t.enterText(name, 'Nguyễn Minh');
      await t.ensureVisible(find.text('Lưu'));
      await t.tap(find.text('Lưu'));
      await t.pumpAndSettle();
      expect(find.text('Nguyễn Minh'), findsOneWidget);
      expect(
        find.text('Mã cầu thủ đã được đăng ký trong giải này.'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('roster loading error retry then empty list', (t) async {
    final api = ReviewApi()
      ..list = true
      ..response = Completer<dynamic>();
    await t.pumpWidget(
      MaterialApp(
        theme: footLeagueTheme(),
        home: RegistrationPage(api, '/teams', canRegister: true, maximum: 25),
      ),
    );
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    api.response!.completeError(ApiError('Mất kết nối'));
    await t.pumpAndSettle();
    expect(find.text('Mất kết nối'), findsOneWidget);
    api.response = null;
    await t.tap(find.text('Thử lại'));
    await t.pumpAndSettle();
    expect(find.text('Chưa có hồ sơ để hiển thị.'), findsOneWidget);
    expect(find.text('Đăng ký đội'), findsOneWidget);
  });
}
