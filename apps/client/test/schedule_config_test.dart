import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/scheduling/schedule_config.dart';

void main() {
  test('P21.S1 summary of the season calendar', () {
    expect(scheduleConfigSummary(null), contains('mặc định'));
    expect(scheduleConfigSummary({'weekdays': [0, 6], 'slots': ['15:00', '17:15'], 'maxPerDay': 4, 'weeklyRounds': true}),
      'Ngày thi đấu: T7, CN · Ca: 15:00, 17:15 · Tối đa 4 trận/ngày · Mỗi vòng một tuần');
  });

  testWidgets('P21.S1 dialog: suggested defaults, reason required, returns the config', (tester) async {
    Map<String, dynamic>? out;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () async { out = await editScheduleConfig(c, null, 105); }, child: const Text('open')))));
    await tester.tap(find.text('open')); await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Lưu cấu hình');
    expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'reason is required');
    await tester.tap(find.widgetWithText(FilterChip, 'T4')); await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Lý do (ghi nhật ký)'), 'Thêm tối thứ Tư'); await tester.pump();
    await tester.tap(save); await tester.pumpAndSettle();
    expect(out!['reason'], 'Thêm tối thứ Tư');
    expect(out!['config'], {'weekdays': [0, 3, 6], 'slots': ['15:00', '17:15', '19:30'], 'maxPerDay': 4, 'weeklyRounds': false});
  });
}
