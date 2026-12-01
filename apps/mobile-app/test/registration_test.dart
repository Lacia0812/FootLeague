import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/registrations.dart';

class RosterApi extends LeagueApi {
  RosterApi() : super('http://test');
  int attempts = 0, reads = 0;
  bool pending = false;
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    if (path.endsWith('/submit')) {
      if (attempts++ == 0) throw ApiError('Mất kết nối');
      pending = true;
      return {};
    }
    if (data != null) {
      throw ApiError(
        'Kiểm tra lại',
        fields: {'playerCode': 'Mã cầu thủ đã được đăng ký trong giải này.'},
      );
    }
    reads++;
    return {
      'name': 'Đại Bàng',
      'registrationStatus': pending ? 'PENDING' : 'DRAFT',
      'players': [
        for (var i = 0; i < 11; i++)
          {'id': 'p$i', 'playerCode': 'A$i', 'fullName': 'Minh'},
      ],
      'canEdit': !pending,
      'canReview': false,
    };
  }
}

void main() {
  testWidgets('Gửi lỗi rồi thử lại tải trạng thái mới và khóa nút sửa', (
    tester,
  ) async {
    final api = RosterApi();
    await tester.pumpWidget(
      MaterialApp(
        home: RegistrationPage(
          api,
          '/test',
          detail: true,
          canRegister: true,
          maximum: 25,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('11/25 cầu thủ'), findsOneWidget);
    await tester.tap(find.text('Gửi duyệt'));
    await tester.pumpAndSettle();
    expect(find.text('Mất kết nối'), findsOneWidget);
    await tester.tap(find.text('Gửi duyệt'));
    await tester.pumpAndSettle();
    expect(find.text('Chờ duyệt'), findsOneWidget);
    expect(find.text('Thêm cầu thủ'), findsNothing);
    expect(api.reads, 2);
  });
  testWidgets('Lỗi trùng mã hiển thị tại trường mã và giữ họ tên', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: RegistrationForm(RosterApi(), '/test', 'player')),
    );
    await tester.enterText(find.byType(TextFormField).first, 'SV01');
    await tester.enterText(find.byType(TextFormField).last, 'Nguyễn Minh');
    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(
      field.decoration?.errorText,
      'Mã cầu thủ đã được đăng ký trong giải này.',
    );
    expect(find.text('Nguyễn Minh'), findsOneWidget);
    expect(find.text('Thử lại'), findsOneWidget);
  });
}
