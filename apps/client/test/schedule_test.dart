import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/scheduling/schedule_page.dart';

void main() {
  test('violations are shown in Vietnamese and warnings are labelled', () {
    expect(violationLabel({'code': 'PITCH_OVERLAP', 'severity': 'ERROR'}), contains('Sân bị trùng'));
    expect(violationLabel({'code': 'RESOURCE_BLOCKED', 'severity': 'WARNING'}), endsWith('(cảnh báo)'));
    expect(violationLabel({'code': 'SOMETHING_NEW', 'severity': 'ERROR'}), 'SOMETHING_NEW');
  });
}
