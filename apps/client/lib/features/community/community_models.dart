/// EX-06 / EX-07 shared labels and pure helpers (no I/O). The server stays authoritative for every rule; these only mirror it for display.
const friendlyLevels = {'CASUAL': 'Vui là chính', 'INTERMEDIATE': 'Trung bình', 'ADVANCED': 'Khá – cao'};
const invitationStatusLabels = {'OPEN': 'Đang mở', 'MATCHED': 'Đã chốt cặp', 'CANCELLED': 'Đã hủy', 'EXPIRED': 'Hết hạn'};
const requestStatusLabels = {'PENDING': 'Chờ chủ đội', 'ACCEPTED': 'Được chấp nhận', 'DECLINED': 'Bị từ chối', 'WITHDRAWN': 'Đã rút', 'EXPIRED': 'Hết hạn'};
const pollStatusLabels = {'OPEN': 'Đang mở', 'CLOSED': 'Đã đóng', 'CANCELLED': 'Đã hủy'};
const friendlyNotice = 'Trận giao hữu được lưu riêng và không bao giờ tính vào bảng xếp hạng hay thống kê chính thức của mùa giải.';
const advisoryNotice = 'Kết quả bình chọn chỉ mang tính tham khảo, không thay thế quyết định giải thưởng chuyên môn.';

/// yyyy-mm-dd -> dd/mm/yyyy (the API sends calendar dates, never instants, for friendly windows).
String dayLabel(String ymd) {
  final p = ymd.split('-');
  return p.length == 3 ? '${p[2]}/${p[1]}/${p[0]}' : ymd;
}

String windowLabel(Map invitation) => '${dayLabel(invitation['windowStart'] as String)} – ${dayLabel(invitation['windowEnd'] as String)}';

String ymdOf(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Contact is shown only when the server returned it (after acceptance AND consent). null -> an explicit explanation, never a guess.
String contactLabel(Object? contact) => contact is Map ? '${contact['name']} • ${contact['phone']}' : 'Chưa được chia sẻ';

/// The friendly tab is for team managers; the server rejects anybody else anyway.
bool isTeamManager(List roles) => roles.any((r) => r is Map && r['role'] == 'TEAM_MANAGER');

/// Instant (ISO, UTC) -> dd/MM/yyyy HH:mm in Vietnam time (UTC+7), matching how venues and fixtures are displayed.
String deadlineLabel(String iso) {
  final t = DateTime.parse(iso).toUtc().add(const Duration(hours: 7));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}';
}

/// Percent for a result bar, clamped so a rounding artefact can never overflow the indicator.
double barValue(num percent) => (percent / 100).clamp(0, 1).toDouble();
