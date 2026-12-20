/// Vietnamese labels for server enums, so raw codes (DRAFT, NOT_STARTED, POINTS…) never reach the screen.
const matchStatusLabels = {
  'DRAFT': 'Chưa công bố', 'SCHEDULED': 'Đã xếp lịch', 'LIVE': 'Đang diễn ra', 'FINISHED': 'Đã kết thúc (chờ duyệt)', 'SUBMITTED': 'Chờ duyệt',
  'CONFIRMED': 'Chính thức', 'POSTPONED': 'Hoãn', 'SUSPENDED': 'Tạm dừng', 'ABANDONED': 'Bỏ dở', 'CANCELLED': 'Đã hủy',
};
const phaseLabels = {
  'NOT_STARTED': 'Chưa bắt đầu', 'FIRST_HALF': 'Hiệp 1', 'HALF_TIME': 'Nghỉ giữa hiệp', 'SECOND_HALF': 'Hiệp 2', 'EXTRA_TIME_1': 'Hiệp phụ 1',
  'EXTRA_BREAK': 'Nghỉ hiệp phụ', 'EXTRA_TIME_2': 'Hiệp phụ 2', 'SHOOTOUT': 'Luân lưu', 'ENDED': 'Kết thúc',
};
const rankingLabels = {
  'POINTS': 'Điểm', 'GOAL_DIFFERENCE': 'Hiệu số', 'GOALS_FOR': 'Bàn thắng', 'GOALS_AGAINST': 'Bàn thua', 'HEAD_TO_HEAD_POINTS': 'Điểm đối đầu',
  'HEAD_TO_HEAD_GOAL_DIFFERENCE': 'Hiệu số đối đầu', 'HEAD_TO_HEAD_GOALS_FOR': 'Bàn thắng đối đầu', 'WINS': 'Số trận thắng', 'FAIR_PLAY': 'Điểm fair-play', 'DRAW_LOT': 'Bốc thăm',
};
const roleLabels = {
  'SPECTATOR': 'Khán giả', 'ORGANIZER': 'Ban tổ chức', 'TEAM_MANAGER': 'Quản lý đội', 'REFEREE': 'Trọng tài', 'SYSTEM_ADMIN': 'Quản trị hệ thống',
  'ADMIN': 'Quản trị', 'VENUE_MANAGER': 'Quản lý sân', 'VENUE_OWNER': 'Chủ sân', 'VENUE_STAFF': 'Nhân viên sân',
};
const scopeLabels = {'SYSTEM': 'Toàn hệ thống', 'ORGANIZATION': 'Tổ chức', 'COMPETITION': 'Giải đấu', 'SEASON': 'Mùa giải', 'TEAM': 'Đội', 'MATCH': 'Trận đấu', 'VENUE': 'Sân', 'REFEREE_TEAM': 'Tổ trọng tài'};

String labelOf(Map<String, String> map, Object? code) => code == null ? '' : map['$code'] ?? '$code';

/// "2027-03-01T08:00:00+07:00" → "01/03/2027"; with time → "01/03 08:00". Shows the wall-clock written by the server.
String shortDate(String? iso, {bool time = false}) {
  // Server instants are UTC ("…Z"): show them in the device zone, never the raw UTC digits.
  final d = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return time ? '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}' : '${two(d.day)}/${two(d.month)}/${d.year}';
}

/// Calendar day in the device zone: "01/03/2027". Used for season dates (server sends UTC instants).
String dayLabel(Object? iso) {
  final d = iso == null ? null : DateTime.tryParse('$iso')?.toLocal();
  if (d == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}';
}
String dayRange(Object? from, Object? to) => [dayLabel(from), dayLabel(to)].where((s) => s.isNotEmpty).join(' – ');

/// SRS 3.2: shown on every result confirmed under the admin's one-person approval exception.
const singleApproverLabel = 'Được duyệt theo cơ chế một người';

/// Date-only value "2000-03-15" → "15/03/2000" without any time-zone shift (birth dates are calendar days).
String ymdLabel(Object? ymd) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch('${ymd ?? ''}');
  return m == null ? '${ymd ?? ''}' : '${m[3]}/${m[2]}/${m[1]}';
}
