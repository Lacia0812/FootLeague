import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:footleague_client/features/admin/admin_roles_page.dart';
import 'package:footleague_client/features/admin/admin_ui.dart';
import 'package:footleague_client/features/auth/auth_repository.dart';

class _SignedIn extends AuthRepository {
  _SignedIn(super.dio) {
    user = {'id': 'self', 'displayName': 'Minh'};
  }

  @override
  Future<void> restore() async {}
}

Future<void> openAdmin(WidgetTester tester, List<Map> users, void Function(RequestOptions) onPost, {
  Size size = const Size(1200, 1500),
  Map<String, int> counts = const {},
  List<Map> audit = const [],
  int pending = 0,
  void Function(RequestOptions)? onSearch,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    if (request.method == 'POST') onPost(request);
    if (request.method == 'GET' && request.path == 'admin/users') onSearch?.call(request);
    handler.resolve(Response(requestOptions: request, statusCode: 200, data: switch (request.path) {
      'admin/users' => users,
      'admin/users/counts' => counts,
      'admin/audit' => audit,
      'admin/organizer-requests' when request.queryParameters['status'] == 'PENDING' => List.filled(pending, {}),
      _ => [],
    }));
  }));
  final auth = _SignedIn(dio);
  addTearDown(auth.dispose);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, _) => const AdminRolesPage()),
    GoRoute(path: '/admin/organizer-requests', builder: (_, _) => const Scaffold(body: Text('Danh sách yêu cầu'))),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(overrides: [authRepositoryProvider.overrideWithValue(auth)],
    child: MaterialApp.router(routerConfig: router)));
  await tester.pumpAndSettle();
}

Map account(String id, {bool admin = false}) => {
  'id': id, 'email': '$id@example.invalid', 'displayName': id, 'status': 'ACTIVE',
  'roles': [if (admin) {'role': 'ADMIN', 'scopeType': 'SYSTEM'}],
};

void main() {
  testWidgets('admin overview links pending requests and filters locked accounts', (tester) async {
    final searches = <String>[];
    await openAdmin(tester, [], (_) => fail('Unexpected POST'), pending: 3,
      counts: {'ALL': 10, 'ADMIN': 2, 'ORGANIZER': 8, 'LOCKED': 1, 'PLAYER': 7, 'REFEREE': 0},
      onSearch: (request) => searches.add(request.queryParameters['role']));
    expect(find.text('Xin chào, Minh'), findsOneWidget);
    final chart = find.byType(AdminRoleChart);
    for (final text in ['Quản trị', '2', '20%', 'Ban tổ chức', '8', '80%', '10']) {
      expect(find.descendant(of: chart, matching: find.text(text)), findsOneWidget);
    }
    for (final text in ['Đã khóa', 'Có hồ sơ cầu thủ', 'Trọng tài']) {
      expect(find.descendant(of: chart, matching: find.text(text)), findsNothing);
    }
    await tester.tap(find.text('1 tài khoản bị khóa'));
    await tester.pumpAndSettle();
    expect(searches, ['ALL', 'LOCKED']);
    await tester.tap(find.text('3 yêu cầu tổ chức chờ duyệt'));
    await tester.pumpAndSettle();
    expect(find.text('Danh sách yêu cầu'), findsOneWidget);
  });

  testWidgets('empty queues show the clear state', (tester) async {
    await openAdmin(tester, [], (_) {}, counts: {'ALL': 0, 'LOCKED': 0});
    expect(find.text('Không có việc tồn đọng'), findsOneWidget);
  });

  testWidgets('stats show server counts and select the role filter on a 360px phone', (tester) async {
    final searches = <Map<String, dynamic>>[];
    await openAdmin(tester, [
      {...account('player'), 'displayName': 'Nguyễn Văn Đạt', 'status': 'LOCKED',
        'lockedUntil': '2026-12-28T10:00:00Z',
        'roles': [{'role': 'ORGANIZER', 'scopeType': 'SEASON', 'scopeName': 'Giải bóng đá phong trào mùa đông'}]},
    ], (_) => fail('Unexpected POST'), size: const Size(360, 800),
      counts: {'ALL': 42, 'ORGANIZER': 13, 'LOCKED': 2},
      audit: [{'action': 'ROLE_GRANTED', 'role': 'ORGANIZER', 'scopeType': 'SEASON', 'reason': 'Duyệt đăng ký', 'at': '2026-12-18T08:00:00Z'}],
      onSearch: (request) => searches.add(request.queryParameters));
    expect(find.byWidgetPredicate((w) => w is ListView && w.scrollDirection == Axis.horizontal), findsOneWidget);
    final total = find.widgetWithText(AdminStatTile, 'Tổng tài khoản');
    final role = find.widgetWithText(AdminStatTile, 'Ban tổ chức');
    expect(tester.getTopLeft(total).dy, tester.getTopLeft(role).dy);
    expect(find.descendant(of: total, matching: find.text('42')), findsOneWidget);
    expect(find.descendant(of: role, matching: find.text('13')), findsOneWidget);
    expect(find.widgetWithText(AdminStatTile, '2'), findsOneWidget);
    await tester.tap(role);
    await tester.pumpAndSettle();
    expect(searches.map((q) => q['role']), ['ALL', 'ORGANIZER']);
    expect(searches.last['page'], '1');
    final organizer = find.widgetWithText(ChoiceChip, 'Ban tổ chức');
    await tester.scrollUntilVisible(organizer, 260, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(organizer).selected, isTrue);
    await tester.scrollUntilVisible(find.textContaining('Duyệt đăng ký'), 260, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('ĐN'), findsOneWidget);
    expect(find.textContaining('Bị khóa đến'), findsOneWidget);
    expect(find.byTooltip('Thu hồi'), findsOneWidget);
    expect(find.text('Mở khóa tài khoản'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('create validates input and posts generated password with account details', (tester) async {
    var posts = 0;
    await openAdmin(tester, [], (request) {
      posts++;
      expect(request.path, 'admin/users');
      final body = request.data as Map;
      expect(body.length, 4);
      expect(body['email'], 'test@example.invalid');
      expect(body['displayName'], 'Thử nghiệm');
      expect(body['reason'], 'Tạo theo yêu cầu');
      expect(body['password'] == tester.widget<TextField>(find.widgetWithText(TextField, 'Mật khẩu')).controller!.text, isTrue);
    });
    await tester.tap(find.text('Tạo tài khoản'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tạo'));
    await tester.pumpAndSettle();
    expect(find.text('Email không hợp lệ.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'test@example.invalid');
    await tester.enterText(find.widgetWithText(TextField, 'Tên hiển thị'), 'Thử nghiệm');
    final password = find.widgetWithText(TextField, 'Mật khẩu');
    expect(tester.widget<TextField>(password).obscureText, isTrue);
    await tester.enterText(password, 'short');
    await tester.tap(find.text('Tạo'));
    await tester.pumpAndSettle();
    expect(find.text('Mật khẩu cần từ 12 đến 128 ký tự.'), findsOneWidget);
    expect(posts, 0);
    await tester.tap(find.text('Tạo ngẫu nhiên'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(password).controller!.text.length, 12);
    await tester.enterText(find.widgetWithText(TextField, 'Lý do (không bắt buộc)'), 'Tạo theo yêu cầu');
    await tester.tap(find.text('Tạo'));
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(find.text('Đã tạo tài khoản.'), findsOneWidget);
  });

  testWidgets('reset excludes self and admins and requires a reason for other users', (tester) async {
    var posts = 0;
    await openAdmin(tester, [account('self'), account('admin', admin: true), account('player')], (request) {
      posts++;
      expect(request.path, 'admin/users/player/password');
      expect((request.data as Map).keys, unorderedEquals(['password', 'reason']));
      expect(request.data['reason'], 'Theo yêu cầu');
    });
    expect(find.text('Đặt lại mật khẩu'), findsOneWidget);
    await tester.tap(find.text('Đặt lại mật khẩu'));
    await tester.pumpAndSettle();
    expect(find.text('Tài khoản sẽ bị đăng xuất khỏi mọi thiết bị'), findsOneWidget);
    await tester.tap(find.text('Tạo ngẫu nhiên'));
    await tester.tap(find.text('Đặt lại'));
    await tester.pumpAndSettle();
    expect(find.text('Lý do cần ít nhất 5 ký tự.'), findsOneWidget);
    expect(posts, 0);
    await tester.enterText(find.widgetWithText(TextField, 'Lý do (bắt buộc)'), 'Theo yêu cầu');
    await tester.tap(find.text('Đặt lại'));
    await tester.pumpAndSettle();
    expect(posts, 1);
  });
}
