import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/auth/auth_page.dart';

void main() {
  test('locked account message shows the end of a timed lock, or says permanent', () {
    final until = DateTime(2026, 12, 27, 9, 5);
    expect(lockedAccountMessage(until.toUtc().toIso8601String()), contains('đến 09:05 ngày 27/12/2026'));
    expect(lockedAccountMessage(null), contains('bị khóa vĩnh viễn'));
    expect(lockedAccountMessage(null), contains('liên hệ quản trị viên'));
  });
}
