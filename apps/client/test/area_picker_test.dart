import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/shared/ui/ui.dart';

void main() {
  test('area text joins and splits; accents are ignored when searching', () {
    expect(VnAreas.join('Phường Phú Lợi', 'TP. Hồ Chí Minh'), 'Phường Phú Lợi, TP. Hồ Chí Minh');
    expect(VnAreas.join('', 'Lào Cai'), 'Lào Cai');
    expect(VnAreas.split('Phường Phú Lợi, TP. Hồ Chí Minh'), ('Phường Phú Lợi', 'TP. Hồ Chí Minh'));
    expect(VnAreas.split('Lào Cai'), ('', 'Lào Cai'));
    expect(VnAreas.split(''), ('', ''));
    expect(foldVi('Đắk Lắk Phường Thủ Dầu Một'), 'dak lak phuong thu dau mot');
  });

  test('search matches the name from a word start, not the word Phường', () {
    expect(areaMatches('Phường Phú Lợi', 'phu l'), isTrue);
    expect(areaMatches('Phường Phú Lợi', 'Phường phú'), isTrue);
    expect(areaMatches('Phường Phú Lợi', 'lợi'), isTrue);
    expect(areaMatches('TP. Hồ Chí Minh', 'tp ho chi'), isTrue);
    expect(areaMatches('Phường An Lạc', 'phu l'), isFalse);
    expect(areaMatches('Phường An Lạc', 'phu'), isFalse);
  });

  testWidgets('bundled list: 34 provinces, every ward named once per province', (tester) async {
    final data = (await tester.runAsync(VnAreas.load))!;
    expect(data.length, 34);
    for (final e in data.entries) {
      expect(e.value.toSet().length, e.value.length, reason: e.key);
      expect(e.value.every((w) => RegExp(r'^(Phường|Xã|Đặc khu) [^,]+$').hasMatch(w)), isTrue, reason: e.key);
      // The API reads at most 100 characters of an area.
      expect(e.value.every((w) => VnAreas.join(w, e.key).length <= 100), isTrue);
    }
    expect(data['TP. Hồ Chí Minh'], containsAll(['Phường Thủ Dầu Một', 'Phường Phú Lợi', 'Phường Chánh Hiệp']));
  });

  for (final size in const [Size(390, 844), Size(1280, 900)]) {
    testWidgets('pick province then ward at ${size.width.toInt()}px; changing the province drops the ward', (tester) async {
      tester.view.physicalSize = size; tester.view.devicePixelRatio = 1; addTearDown(tester.view.reset);
      await tester.runAsync(VnAreas.load);
      var area = '';
      await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: StatefulBuilder(builder: (context, set) {
        final (p, w) = areaFields(context, area: area, filter: true, onChanged: (v) => set(() => area = v));
        return Column(children: [p, w]);
      }))));
      // The list was loaded in real time, so its future only completes outside the fake clock.
      Future<void> open(String field) async {
        await tester.tap(find.text(field)); await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50))); await tester.pumpAndSettle();
      }
      Future<void> pick(String field, String query, String option) async {
        await open(field);
        await tester.enterText(find.byType(TextField), query); await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, option)); await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Phường/Xã')); await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing); // no province yet
      await pick('Tỉnh/Thành phố', 'ho chi', 'TP. Hồ Chí Minh');
      expect(area, 'TP. Hồ Chí Minh');
      await pick('Phường/Xã', 'phu loi', 'Phường Phú Lợi');
      expect(area, 'Phường Phú Lợi, TP. Hồ Chí Minh');
      await pick('TP. Hồ Chí Minh', 'lao cai', 'Lào Cai');
      expect(area, 'Lào Cai');
      await open('Lào Cai');
      await tester.tap(find.text('Tất cả tỉnh, thành phố')); await tester.pumpAndSettle();
      expect(area, '');
      expect(tester.takeException(), isNull);
    });
  }
}
