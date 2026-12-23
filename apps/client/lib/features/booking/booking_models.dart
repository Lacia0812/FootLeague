import 'dart:math';

/// EX-01..EX-05 client logic kept free of widgets so it can be unit tested. The server prices and decides everything;
/// nothing here is authoritative (estimates are labelled as such).

const bookingStatusLabels = {
  'HELD': 'Đang giữ chỗ (chưa gửi)', 'REQUESTED': 'Chờ chủ sân xác nhận', 'CONFIRMED': 'Đã xác nhận', 'COMPLETED': 'Đã hoàn thành', 'EXPIRED': 'Hết hạn giữ chỗ',
  'CANCELLED': 'Đã hủy', 'REJECTED': 'Bị từ chối', 'NO_SHOW': 'Khách không đến',
};
const slotStatusLabels = {'AVAILABLE': 'Còn trống', 'HELD': 'Đang được giữ', 'BOOKED': 'Đã đặt', 'MAINTENANCE': 'Bảo trì', 'MATCH': 'Trận đấu giải', 'PAST': 'Đã qua', 'UNPRICED': 'Chưa có giá'};
/// Labels for any stored record (older demo data may hold a deposit). New records: pay at the counter or by VietQR (owner decision 23/12/2026).
const paymentKindLabels = {'DEPOSIT': 'Đặt cọc', 'PAYMENT': 'Thu tiền', 'REFUND': 'Hoàn tiền'};
const paymentMethodLabels = {'CASH': 'Tiền mặt', 'VIETQR': 'VietQR', 'BANK_TRANSFER_MANUAL': 'Chuyển khoản khác', 'SIMULATED': 'Mô phỏng'};
const recordPaymentKinds = ['PAYMENT', 'REFUND'];
const recordPaymentMethods = ['CASH', 'VIETQR', 'BANK_TRANSFER_MANUAL'];
String payLabel(bool vietQr) => vietQr ? 'Tại quầy hoặc VietQR' : 'Thanh toán tại quầy';
/// Same rule as the server: the booking code without dashes.
String transferContent(String code) => code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
const demoNotice = 'DỮ LIỆU DEMO: khách trả tại quầy hoặc chuyển khoản VietQR; sân tự kiểm tra tài khoản và ghi nhận, hệ thống không tự đối soát.';

/// Venue-local time. The product runs in one timezone (Asia/Ho_Chi_Minh, UTC+7, no DST), like the rest of the client.
DateTime venueTime(DateTime instant) => instant.toUtc().add(const Duration(hours: 7));
String two(int n) => n.toString().padLeft(2, '0');
String hhmm(DateTime instant) { final t = venueTime(instant); return '${two(t.hour)}:${two(t.minute)}'; }
String ymd(DateTime instant) { final t = venueTime(instant); return '${t.year}-${two(t.month)}-${two(t.day)}'; }
String dateTimeLabel(String iso) { final t = DateTime.parse(iso); return '${hhmm(t)} ${two(venueTime(t).day)}/${two(venueTime(t).month)}/${venueTime(t).year}'; }
const _weekdayNames = ['Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm', 'Thứ Sáu', 'Thứ Bảy', 'Chủ nhật'];
/// "19:00–20:00, Thứ Năm 17/12"; the year only when it is not this year.
String rangeLabel(String startIso, String endIso) {
  final s = DateTime.parse(startIso); final day = venueTime(s); final year = day.year == venueTime(DateTime.now()).year ? '' : '/${day.year}';
  return '${hhmm(s)}–${hhmm(DateTime.parse(endIso))}, ${_weekdayNames[day.weekday - 1]} ${two(day.day)}/${two(day.month)}$year';
}
String today() => ymd(DateTime.now());
String addDays(String date, int days) { final d = DateTime.parse('${date}T00:00:00Z').add(Duration(days: days)); return '${d.year}-${two(d.month)}-${two(d.day)}'; }

String formatVnd(num value) {
  final digits = value.round().abs().toString(); final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) { if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.'); buffer.write(digits[i]); }
  return '${value < 0 ? '-' : ''}$buffer ₫';
}

String clock(Duration d) { final s = d.isNegative ? 0 : d.inSeconds; return '${two(s ~/ 60)}:${two(s % 60)}'; }
/// Time left on a hold; never negative. Only a display aid: the server decides expiry.
Duration holdRemaining(String? expiresAt, DateTime now) {
  if (expiresAt == null) return Duration.zero;
  final left = DateTime.parse(expiresAt).difference(now);
  return left.isNegative ? Duration.zero : left;
}

class Slot {
  Slot(this.start, this.end, this.status, this.price);
  factory Slot.fromJson(Map<String, dynamic> json) => Slot(DateTime.parse(json['startsAt'] as String), DateTime.parse(json['endsAt'] as String), json['status'] as String, (json['price'] as num?)?.toInt());
  final DateTime start, end;
  final String status;
  final int? price;
  bool get available => status == 'AVAILABLE';
}

class SlotRange {
  const SlotRange(this.start, this.end, this.estimate, this.slots);
  final DateTime start, end;
  final int estimate, slots;
  Duration get duration => end.difference(start);
}

/// A selection is a run of adjacent AVAILABLE slots on ONE pitch no longer than [maxMinutes]. Anything else is rejected so the user
/// never sends an interval the grid already shows as taken. The estimate adds the displayed slot prices and ignores duration rules,
/// so the page labels it "ước tính": the server computes the real price.
SlotRange? selectRange(List<Slot> slots, int a, int b, {int maxMinutes = 240}) {
  if (a < 0 || b < 0 || a >= slots.length || b >= slots.length) return null;
  final lo = min(a, b), hi = max(a, b); var estimate = 0;
  for (var i = lo; i <= hi; i++) {
    if (!slots[i].available) return null;
    if (i > lo && slots[i].start != slots[i - 1].end) return null;
    estimate += slots[i].price ?? 0;
  }
  final range = SlotRange(slots[lo].start, slots[hi].end, estimate, hi - lo + 1);
  return range.duration.inMinutes > maxMinutes ? null : range;
}

/// Human summary of a published cancellation policy ({tiers:[{minHoursBefore,chargePercent}], rescheduleMinHoursBefore, maxReschedules}).
List<String> policyLines(Map<String, dynamic> policy) {
  final tiers = [...(policy['tiers'] as List? ?? const [])].cast<Map>()..sort((x, y) => (y['minHoursBefore'] as int).compareTo(x['minHoursBefore'] as int));
  final lines = <String>[];
  for (final t in tiers) {
    final h = t['minHoursBefore'] as int; final pct = t['chargePercent'] as int;
    lines.add(h == 0 ? 'Hủy sát giờ (dưới mức trên): phí $pct%' : 'Hủy trước ít nhất $h giờ: phí $pct%');
  }
  final min = policy['rescheduleMinHoursBefore'], max = policy['maxReschedules'];
  if (min != null && max != null) lines.add(max == 0 ? 'Không cho đổi giờ.' : 'Đổi giờ: trước ít nhất $min giờ, tối đa $max lần.');
  lines.add('Phí hủy và tiền hoàn do sân thu/trả và ghi nhận.');
  return lines;
}

/// Random v4 id used as Idempotency-Key so a double tap on "Giữ chỗ" can never create two holds.
String newIdempotencyKey([Random? random]) {
  final r = random ?? Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final h = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// The venue-ops entry is shown only to accounts that can operate a venue; the server still enforces every call.
bool canOperateVenues(List roles) => roles.any((r) => r is Map && (r['role'] == 'VENUE_OWNER' || r['role'] == 'VENUE_STAFF' || (r['role'] == 'ORGANIZER' && r['scope_type'] == 'ORGANIZATION')));

/// Which booking actions the UI offers for a status and viewer. Only hides buttons; the server re-checks everything.
/// HELD = the customer has not sent the request yet; REQUESTED = waiting for the venue (P22.02).
Set<String> bookingActions(Map<String, dynamic> booking, DateTime now) {
  final status = booking['status'] as String; final venue = booking['viewerRole'] == 'VENUE';
  final started = !DateTime.parse(booking['startsAt'] as String).isAfter(now);
  final out = <String>{};
  if (!venue && status == 'HELD') { out.add('submit'); out.add('cancel'); }
  if (!venue && status == 'REQUESTED') { out.add('cancel'); out.add('reschedule'); }
  if (venue && status == 'REQUESTED') { out.add('confirm'); out.add('reject'); }
  if (status == 'CONFIRMED' && !started) { out.add('cancel'); out.add('reschedule'); }
  if (venue && status == 'CONFIRMED' && started) { out.add('complete'); out.add('noShow'); }
  if (venue && const {'CONFIRMED', 'COMPLETED', 'NO_SHOW', 'CANCELLED'}.contains(status)) out.add('payment');
  // F4: the server's quote says no more reschedules (limit used or too close to kick-off) → do not offer the button.
  final rq = booking['rescheduleQuote'];
  if (rq is Map && rq['allowed'] == false) out.remove('reschedule');
  return out;
}

/// Tabs of "Đặt sân của tôi": upcoming (anything still going to happen), waiting for the venue, and history.
String bookingTab(Map b, DateTime now) {
  final s = b['status'] as String; final end = DateTime.parse(b['endsAt'] as String);
  if (s == 'REQUESTED' || s == 'HELD') return 'WAITING';
  if (s == 'CONFIRMED' && end.isAfter(now)) return 'UPCOMING';
  return 'HISTORY';
}

/// P22.12: opening hours per ISO weekday (index 0 = Monday); null = closed. Falls back to the single openMinute/closeMinute.
const weekdayNames = ['Thứ 2', 'Thứ 3', 'Thứ 4', 'Thứ 5', 'Thứ 6', 'Thứ 7', 'Chủ nhật'];
List<Map?> weeklyHoursOf(Map v) {
  final w = v['weeklyHours'];
  if (w is List && w.length == 7) return [for (final d in w) d is Map ? d : null];
  if (v['openMinute'] is int && v['closeMinute'] is int) return List.filled(7, {'openMinute': v['openMinute'], 'closeMinute': v['closeMinute']});
  return List.filled(7, null);
}
Map? hoursOnDate(Map v, String date) => weeklyHoursOf(v)[DateTime.parse('${date}T00:00:00Z').weekday - 1];
String hm(int m) => '${two(m ~/ 60)}:${two(m % 60)}';
String dayHoursLabel(Map? h) => h == null ? 'Nghỉ' : '${hm(h['openMinute'] as int)}–${hm(h['closeMinute'] as int)}';
bool sameHoursEveryDay(Map v) { final w = weeklyHoursOf(v); return w.every((d) => dayHoursLabel(d) == dayHoursLabel(w.first)); }
/// Short summary, e.g. "06:00–23:00" or "T2–T6 17:00–23:00 · T7 06:00–23:00 · CN nghỉ" (consecutive days with equal hours grouped).
String weeklyHoursSummary(Map v) {
  final w = weeklyHoursOf(v); if (sameHoursEveryDay(v)) return dayHoursLabel(w.first) == 'Nghỉ' ? 'Nghỉ' : dayHoursLabel(w.first);
  const short = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN']; final parts = <String>[];
  for (var i = 0; i < 7;) { var j = i; while (j + 1 < 7 && dayHoursLabel(w[j + 1]) == dayHoursLabel(w[i])) { j++; } parts.add('${i == j ? short[i] : '${short[i]}–${short[j]}'} ${dayHoursLabel(w[i]).toLowerCase() == 'nghỉ' ? 'nghỉ' : dayHoursLabel(w[i])}'); i = j + 1; }
  return parts.join(' · ');
}

/// F2: same rules as the server (booking.support.ts phone(); contactName 2–100) so the sheet can explain the field and stay open.
String? contactNameError(String name) => name.trim().runes.length < 2 ? 'Nhập tên người liên hệ (ít nhất 2 ký tự).' : null;
String? contactPhoneError(String phone) {
  final t = phone.trim();
  if (t.isEmpty) return 'Nhập số điện thoại để chủ sân liên hệ.';
  if (!RegExp(r'^[0-9+() .-]{8,20}$').hasMatch(t) || t.replaceAll(RegExp(r'\D'), '').length < 8) return 'Số điện thoại chưa hợp lệ (8–20 ký tự, ít nhất 8 chữ số).';
  return null;
}

/// F5: report range chip, e.g. "09/12 – 15/12/2026" (year once when both ends share it).
String reportRangeLabel(String from, String to) {
  List<String> p(String v) => v.split('-');
  final a = p(from), b = p(to);
  if (a.length != 3 || b.length != 3) return '$from – $to';
  return a[0] == b[0] ? '${a[2]}/${a[1]} – ${b[2]}/${b[1]}/${b[0]}' : '${a[2]}/${a[1]}/${a[0]} – ${b[2]}/${b[1]}/${b[0]}';
}
