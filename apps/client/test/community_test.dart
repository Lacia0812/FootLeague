import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/community/community_models.dart';

void main() {
  test('dates, windows and Vietnam-time deadlines are rendered without timezone drift', () {
    expect(dayLabel('2027-03-01'), '01/03/2027'); expect(dayLabel('bad'), 'bad');
    expect(windowLabel({'windowStart': '2027-03-01', 'windowEnd': '2027-03-10'}), '01/03/2027 – 10/03/2027');
    expect(ymdOf(DateTime(2027, 3, 1)), '2027-03-01'); expect(ymdOf(DateTime(2027, 12, 31)), '2027-12-31');
    expect(deadlineLabel('2027-03-01T17:30:00Z'), '02/03/2027 00:30'); // 17:30Z is already the next day in UTC+7
    expect(deadlineLabel('2027-03-01T05:05:00.000Z'), '01/03/2027 12:05');
  });

  test('contacts are shown only when the server returned them; otherwise an explicit "not shared" label', () {
    expect(contactLabel(null), 'Chưa được chia sẻ');
    expect(contactLabel({'name': 'Anh Chủ Đội', 'phone': '0901234501'}), 'Anh Chủ Đội • 0901234501');
  });

  test('friendly entry is for team managers only; result bars are clamped; notices keep the required wording', () {
    expect(isTeamManager([{'role': 'SPECTATOR', 'scope_type': 'SYSTEM'}]), isFalse);
    expect(isTeamManager([{'role': 'ORGANIZER', 'scope_type': 'SEASON'}, {'role': 'TEAM_MANAGER', 'scope_type': 'TEAM'}]), isTrue);
    expect(barValue(0), 0); expect(barValue(37.5), 0.375); expect(barValue(100.4), 1); expect(barValue(-3), 0);
    expect(advisoryNotice, contains('không thay thế quyết định giải thưởng chuyên môn'));
    expect(friendlyNotice, contains('không bao giờ tính vào bảng xếp hạng'));
    expect(friendlyLevels.keys, ['CASUAL', 'INTERMEDIATE', 'ADVANCED']); expect(requestStatusLabels.keys, containsAll(['PENDING', 'ACCEPTED', 'DECLINED', 'WITHDRAWN', 'EXPIRED']));
    expect(pollStatusLabels.keys, ['OPEN', 'CLOSED', 'CANCELLED']); expect(invitationStatusLabels.keys, ['OPEN', 'MATCHED', 'CANCELLED', 'EXPIRED']);
  });
}
