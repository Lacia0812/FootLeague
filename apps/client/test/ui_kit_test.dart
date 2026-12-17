import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/site_info.dart';
import 'package:footleague_client/shared/ui/ui.dart';

/// P20: shared UI kit must not overflow with long Vietnamese names at phone/desktop widths and 1.3× text.
void main() {
  final rows = [
    for (var i = 1; i <= 4; i++) {'rank': i, 'team': 'Câu lạc bộ Bóng đá Phường Hòa Khánh Bắc số $i', 'played': 6, 'won': 4, 'drawn': 1, 'lost': 1, 'goalsFor': 12, 'goalsAgainst': 5, 'goalDifference': 7, 'points': 13, 'group': 'A', 'tied': i == 2},
  ];
  Widget kit(double scale, [Brightness b = Brightness.light]) => MaterialApp(theme: buildTheme(b), home: MediaQuery.withClampedTextScaling(minScaleFactor: scale, maxScaleFactor: scale, child: Scaffold(body: PageBody(children: [
    StandingsTable(rows: rows),
    MatchCard(home: 'Đội Thanh Niên Xung Phong Quận Ngũ Hành Sơn', away: 'Liên quân Sinh viên Đại học Bách khoa', score: '2 – 1', statusLabel: 'Đang diễn ra', statusCode: 'LIVE', label: 'Vòng 12', when: '01/03 08:00', pitch: 'Sân Chi Lăng', onTap: () {}),
    SeasonCard(name: 'Mùa giải Mùa Xuân Kỷ niệm Thành lập Đoàn 2027', competition: 'Giải Bóng đá Phong trào Thanh niên Đà Nẵng', statusLabel: 'Đang mở đăng ký', statusCode: 'REGISTRATION_OPEN', format: 'Vòng bảng + loại trực tiếp', teamCount: 16, dates: '01/03/2027 – 01/05/2027', location: 'Đà Nẵng', onTap: () {}),
    const EmptyState(message: 'Chưa có trận nào được duyệt.'),
    ErrorState(message: 'Không tải được dữ liệu.', onRetry: () {}),
  ]))));

  for (final (w, h) in [(360.0, 800.0), (1280.0, 900.0)]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('ui kit renders without overflow at ${w.toInt()}px, text ×$scale', (tester) async {
        tester.view.physicalSize = Size(w, h); tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(kit(scale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Bảng A'), findsOneWidget);
        expect(find.text('2*'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('Đang trực tiếp')), findsOneWidget);
      });
    }
  }

  testWidgets('dark theme renders the kit at phone width', (tester) async {
    tester.view.physicalSize = const Size(390, 844); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(kit(1.0, Brightness.dark));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(Theme.of(tester.element(find.byType(StandingsTable))).brightness, Brightness.dark);
  });

  // P20.13 site footer: fits phone/desktop at 1.3× text, sits at the bottom of a short page, copies real contact data.
  Widget footerPage(double scale, [Brightness b = Brightness.light]) => MaterialApp(theme: buildTheme(b), home: MediaQuery.withClampedTextScaling(
    minScaleFactor: scale, maxScaleFactor: scale, child: const Scaffold(body: PageBody(footer: true, children: [Text('Nội dung ngắn')]))));
  for (final (w, scale, b) in [(360.0, 1.3, Brightness.light), (1280.0, 1.3, Brightness.light), (390.0, 1.0, Brightness.dark)]) {
    testWidgets('site footer fits at ${w.toInt()}px, text ×$scale, ${b.name}', (tester) async {
      tester.view.physicalSize = Size(w, 900); tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(footerPage(scale, b));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(SiteInfo.projectKind), findsOneWidget);
      expect(find.textContaining('mục đích học tập'), findsOneWidget);
    });
  }

  testWidgets('site footer stays at the bottom of a short page and copies the phone number', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async { calls.add(call); return null; });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(footerPage(1.0));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.byType(SiteFooter)).dy, 1000);
    expect(find.text(SiteFooter.phoneDisplay(SiteInfo.phone)), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp('Sao chép số điện thoại')));
    await tester.pump();
    expect(calls.where((c) => c.method == 'Clipboard.setData').single.arguments['text'], SiteInfo.phone);
    expect(find.text('Đã sao chép số điện thoại'), findsOneWidget);
  });

  test('crest initials handle Vietnamese names', () {
    expect(TeamCrest.initials('Đội Bóng Hòa Khánh'), 'ĐK');
    expect(TeamCrest.initials('  '), '?');
  });

  test('shortDate shows server UTC instants in the device zone', () {
    const iso = '2026-08-22T09:00:00.000Z';
    final local = DateTime.parse(iso).toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    expect(shortDate(iso, time: true), '${two(local.day)}/${two(local.month)} ${two(local.hour)}:${two(local.minute)}');
    expect(shortDate(null), '');
    expect(shortDate('không phải ngày'), '');
  });

  // Tappable tiles merge their children into one semantics button; that node itself must carry the tap action, otherwise screen readers
  // (and browsers clicking the Web semantics layer) cannot activate it.
  testWidgets('tappable tiles and cards expose a semantic tap action that runs onTap', (tester) async {
    final handle = tester.ensureSemantics(); final taps = <String>[];
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: ListView(children: [
      ShortcutTile(icon: Icons.dashboard_customize_outlined, title: 'Quản lý mùa giải', onTap: () => taps.add('tile')),
      SeasonCard(name: 'Mùa Xuân', competition: 'Giải A', statusLabel: 'Đang diễn ra', statusCode: 'ONGOING', onTap: () => taps.add('season')),
      MatchCard(home: 'Đội A', away: 'Đội B', statusLabel: 'Sắp diễn ra', onTap: () => taps.add('match')),
    ]))));
    for (final (label, tap) in [('Quản lý mùa giải', 'tile'), ('Mùa Xuân, Giải A, Đang diễn ra', 'season'), ('Đội A gặp Đội B, Sắp diễn ra', 'match')]) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue, reason: label);
      node.owner!.performAction(node.id, SemanticsAction.tap);
      await tester.pump();
      expect(taps.last, tap);
    }
    handle.dispose();
  });
}
