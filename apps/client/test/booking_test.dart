import 'dart:convert';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/network/public_cache.dart';
import 'package:footleague_client/features/booking/booking_models.dart';
import 'package:footleague_client/features/booking/venues_pages.dart';
import 'package:footleague_client/features/booking/vietqr_card.dart';
import 'package:footleague_client/shared/back_override.dart';

Slot slot(int hour, String status, {int? price, int minute = 0}) {
  final s = DateTime.utc(2027, 3, 1, hour - 7, minute);
  return Slot(s, s.add(const Duration(hours: 1)), status, price);
}

class _Fake implements HttpClientAdapter {
  _Fake(this.reply);
  final (int, Object) Function(RequestOptions) reply;
  final calls = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    calls.add(o);
    final (status, body) = reply(o);
    return ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Widget _app(_Fake fake, Widget home) => ProviderScope(
  overrides: [apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = fake)],
  child: MaterialApp(home: home),
);

void main() {
  test('VND formatting, venue-local time and hold countdown', () {
    expect(formatVnd(1200000), '1.200.000 ₫'); expect(formatVnd(0), '0 ₫'); expect(formatVnd(950), '950 ₫');
    expect(hhmm(DateTime.utc(2027, 3, 1, 11, 30)), '18:30'); expect(ymd(DateTime.utc(2027, 3, 1, 18)), '2027-03-02'); // 18:00Z is already the next local day
    expect(addDays('2027-02-28', 1), '2027-03-01'); expect(rangeLabel('2027-03-01T11:00:00Z', '2027-03-01T12:00:00Z'), startsWith('18:00–19:00, Thứ Hai 01/03'));
    final now = DateTime.utc(2027, 3, 1, 10);
    expect(clock(holdRemaining('2027-03-01T10:09:05Z', now)), '09:05'); expect(holdRemaining('2027-03-01T09:59:00Z', now), Duration.zero); expect(holdRemaining(null, now), Duration.zero); expect(clock(const Duration(seconds: -5)), '00:00');
  });

  test('slot selection: only adjacent available slots on one pitch, capped at 4 hours; estimate is the sum of displayed prices', () {
    final slots = [slot(8, 'AVAILABLE', price: 200000), slot(9, 'AVAILABLE', price: 200000), slot(10, 'BOOKED'), slot(11, 'AVAILABLE', price: 300000), slot(12, 'AVAILABLE', price: 300000), slot(13, 'AVAILABLE', price: 300000), slot(14, 'AVAILABLE', price: 300000), slot(15, 'AVAILABLE', price: 300000), slot(17, 'AVAILABLE', price: 300000)];
    final one = selectRange(slots, 0, 0)!; expect(one.slots, 1); expect(one.estimate, 200000); expect(one.duration.inMinutes, 60);
    final two = selectRange(slots, 1, 0)!; expect(two.start, slots[0].start); expect(two.end, slots[1].end); expect(two.estimate, 400000); // order independent
    expect(selectRange(slots, 0, 3), isNull, reason: 'a booked slot in between'); expect(selectRange(slots, 2, 2), isNull, reason: 'not available');
    expect(selectRange(slots, 3, 6)!.slots, 4); expect(selectRange(slots, 3, 7), isNull, reason: 'longer than 4 hours'); expect(selectRange(slots, 7, 8), isNull, reason: 'gap between 16:00 and 17:00');
    expect(selectRange(slots, -1, 0), isNull); expect(selectRange(slots, 0, 99), isNull);
  });

  test('policy summary, actions per role/status and venue-ops entry gating', () {
    final lines = policyLines({'tiers': [{'minHoursBefore': 0, 'chargePercent': 100}, {'minHoursBefore': 48, 'chargePercent': 0}, {'minHoursBefore': 24, 'chargePercent': 50}], 'rescheduleMinHoursBefore': 12, 'maxReschedules': 1});
    expect(lines.first, 'Hủy trước ít nhất 48 giờ: phí 0%'); expect(lines[1], contains('24 giờ')); expect(lines[2], contains('100%')); expect(lines.last, contains('do sân thu/trả và ghi nhận'));
    expect(policyLines({'tiers': [], 'rescheduleMinHoursBefore': 0, 'maxReschedules': 0}), contains('Không cho đổi giờ.'));

    final future = DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String(); final past = DateTime.now().subtract(const Duration(hours: 2)).toUtc().toIso8601String();
    Set<String> act(String status, String viewer, String start) => bookingActions({'status': status, 'viewerRole': viewer, 'startsAt': start}, DateTime.now());
    expect(act('HELD', 'CUSTOMER', future), {'submit', 'cancel'}); expect(act('HELD', 'VENUE', future), isEmpty, reason: 'not sent yet');
    expect(act('REQUESTED', 'CUSTOMER', future), {'cancel', 'reschedule'}); expect(act('REQUESTED', 'VENUE', future), {'confirm', 'reject'});
    expect(act('CONFIRMED', 'CUSTOMER', future), {'cancel', 'reschedule'}); expect(act('CONFIRMED', 'VENUE', future), {'cancel', 'reschedule', 'payment'});
    expect(act('CONFIRMED', 'VENUE', past), {'complete', 'noShow', 'payment'}); expect(act('CONFIRMED', 'CUSTOMER', past), isEmpty);
    expect(act('EXPIRED', 'CUSTOMER', future), isEmpty); expect(act('REJECTED', 'VENUE', future), isEmpty); expect(act('CANCELLED', 'VENUE', future), {'payment'});

    expect(canOperateVenues([{'role': 'SPECTATOR', 'scope_type': 'SYSTEM'}]), isFalse); expect(canOperateVenues([{'role': 'TEAM_MANAGER', 'scope_type': 'TEAM'}]), isFalse);
    expect(canOperateVenues([{'role': 'VENUE_STAFF', 'scope_type': 'VENUE'}]), isTrue); expect(canOperateVenues([{'role': 'ORGANIZER', 'scope_type': 'ORGANIZATION'}]), isTrue); expect(canOperateVenues([{'role': 'ORGANIZER', 'scope_type': 'SEASON'}]), isFalse);
  });

  test('idempotency keys are RFC-4122 v4 and unique; venue availability is never served from the offline cache', () {
    final key = newIdempotencyKey(Random(1)); expect(key, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect({for (var i = 0; i < 50; i++) newIdempotencyKey()}.length, 50);
    RequestOptions get(String path, [String method = 'GET']) => RequestOptions(path: path, method: method);
    expect(PublicCache.eligible(get('public/seasons')), isTrue); expect(PublicCache.eligible(get('public/venues')), isFalse);
    expect(PublicCache.eligible(get('public/venues/abc/slots')), isFalse); expect(PublicCache.eligible(get('bookings/mine')), isFalse);
  });

  testWidgets('search forwards URL filters, shows live results and the empty state', (tester) async {
    final fake = _Fake((o) => o.queryParameters['area'] == 'khong-co' ? (200, {'venues': [], 'date': null}) : (200, {'venues': [{'id': 'v1', 'name': 'Sân Cỏ Xanh', 'area': 'Hải Châu', 'address': null, 'amenities': ['wifi'], 'pitchCount': 2, 'fromPricePerHour': 150000, 'toPricePerHour': 400000, 'availableSlots': 12}], 'date': '2027-03-01'}));
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    await tester.pumpWidget(_app(fake, const VenuesPage(query: {'area': 'Hải', 'date': '2027-03-01', 'minPrice': '100000'})));
    await tester.pumpAndSettle();
    expect(find.text('Sân Cỏ Xanh'), findsOneWidget); expect(find.textContaining('Còn 12 khung giờ trống'), findsOneWidget); expect(find.text('150.000 ₫ – 400.000 ₫/giờ'), findsOneWidget);
    expect(fake.calls.single.path, 'public/venues'); expect(fake.calls.single.queryParameters, {'area': 'Hải', 'date': '2027-03-01', 'minPrice': '100000'});
    await tester.pumpWidget(_app(fake, const VenuesPage(query: {'area': 'khong-co'}))); await tester.pumpAndSettle();
    expect(find.textContaining('Chưa có sân nào mở đặt'), findsOneWidget);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('slot grid: unavailable slots are disabled, selection shows an estimate and the policy, and the price is labelled as an estimate', (tester) async {
    String s(int h) => DateTime.utc(2027, 3, 1, h - 7).toIso8601String();
    Map<String, dynamic> slotJson(int h, String status, [int? price]) => {'startsAt': s(h), 'endsAt': s(h + 1), 'status': status, if (price != null) 'price': price};
    final fake = _Fake((o) => o.path.endsWith('/slots') ? (200, {'date': '2027-03-01', 'pitches': [{'id': 'p1', 'name': 'Sân A', 'slots': [slotJson(8, 'AVAILABLE', 200000), slotJson(9, 'AVAILABLE', 200000), slotJson(10, 'BOOKED'), slotJson(11, 'MAINTENANCE')]}]})
      : (200, {'id': 'v1', 'name': 'Sân Cỏ Xanh', 'area': 'Hải Châu', 'address': null, 'contactPhone': '0281234567', 'amenities': ['wifi'], 'holdMinutes': 10,
        'cancellationPolicy': {'version': 1, 'tiers': [{'minHoursBefore': 0, 'chargePercent': 100}], 'rescheduleMinHoursBefore': 0, 'maxReschedules': 0}, 'priceRules': [{'name': 'Giờ thường', 'pricePerHour': 200000, 'minDurationMinutes': 0}]}));
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    await tester.pumpWidget(_app(fake, const VenueDetailPage(venueId: 'v1', date: '2027-03-01'))); await tester.pumpAndSettle();
    expect(fake.calls.map((c) => c.path), containsAll(['public/venues/v1', 'public/venues/v1/slots'])); expect(fake.calls.last.queryParameters, {'date': '2027-03-01'});
    VoidCallback? cell(int i) => tester.widget<InkWell>(find.descendant(of: find.byKey(ValueKey('slot-p1-$i')), matching: find.byType(InkWell))).onTap;
    expect(cell(0), isNotNull); expect(cell(2), isNull, reason: 'booked'); expect(cell(3), isNull, reason: 'maintenance');
    expect(find.text('Đã đặt'), findsNWidgets(2), reason: 'cell + legend'); expect(find.text('Bảo trì'), findsWidgets); expect(find.text('200k'), findsNWidgets(2));
    expect(find.text('Chưa chọn khung giờ.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('slot-p1-0'))); await tester.pump(); await tester.tap(find.byKey(const ValueKey('slot-p1-1'))); await tester.pump();
    expect(find.textContaining('08:00 – 10:00'), findsOneWidget); expect(find.textContaining('Ước tính 400.000 ₫'), findsOneWidget); expect(find.textContaining('máy chủ tính'), findsWidgets);
    expect(find.text('Hủy bất kỳ lúc nào'), findsOneWidget); expect(find.text('Phí 100%'), findsOneWidget); expect(find.text('Không cho đổi giờ.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('slot-p1-2')), warnIfMissed: false); await tester.pump();
    expect(find.textContaining('08:00 – 10:00'), findsOneWidget, reason: 'tapping a booked slot does not change the selection');
    await tester.tap(find.text('Đặt khung giờ này')); await tester.pumpAndSettle();
    expect(find.text('Đăng nhập để gửi yêu cầu'), findsOneWidget); expect(find.textContaining('Chủ sân sẽ xác nhận hoặc từ chối'), findsOneWidget); expect(find.text('Thanh toán tại quầy'), findsWidgets);
    await tester.binding.setSurfaceSize(null);
  });

  test('P22.12 weekly hours: fallback, per-date lookup and grouped summary', () {
    expect(weeklyHoursSummary({'openMinute': 360, 'closeMinute': 1380}), '06:00–23:00');
    final wk = {'openMinute': 1020, 'closeMinute': 1380};
    final v = {'openMinute': 360, 'closeMinute': 1380, 'weeklyHours': [wk, wk, wk, wk, wk, {'openMinute': 360, 'closeMinute': 1380}, null]};
    expect(weeklyHoursSummary(v), 'T2–T6 17:00–23:00 · T7 06:00–23:00 · CN nghỉ');
    expect(hoursOnDate(v, '2026-12-20'), isNull); // Sunday
    expect(dayHoursLabel(hoursOnDate(v, '2026-12-21')), '17:00–23:00'); // Monday
    expect(sameHoursEveryDay(v), isFalse);
  });

  test('F2–F5 (kịch bản kiểm thử 15/12): contact rules, reschedule button, venue back target, report range label', () {
    expect(contactPhoneError(''), contains('Nhập số điện thoại'));
    expect(contactPhoneError('0911'), contains('chưa hợp lệ'));
    expect(contactPhoneError('abc 12345678'), contains('chưa hợp lệ'));
    expect(contactPhoneError('0911 000 111'), isNull);
    expect(contactPhoneError('+84 (911) 000-111'), isNull);
    expect(contactNameError(' A '), isNotNull);
    expect(contactNameError('An'), isNull);
    final future = DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String();
    Map<String, dynamic> b(Object? quote) => {'status': 'CONFIRMED', 'viewerRole': 'CUSTOMER', 'startsAt': future, 'rescheduleQuote': quote};
    expect(bookingActions(b({'allowed': true, 'remaining': 1}), DateTime.now()), contains('reschedule'));
    expect(bookingActions(b({'allowed': false, 'reason': 'RESCHEDULE_LIMIT', 'remaining': 0}), DateTime.now()), isNot(contains('reschedule')));
    expect(bookingActions(b({'allowed': false, 'reason': 'RESCHEDULE_LIMIT'}), DateTime.now()), contains('cancel'));
    expect(bookingActions(b(null), DateTime.now()), contains('reschedule'));
    String? byPath(String l) => l.startsWith('/bookings/') ? '/bookings' : null;
    expect(resolveBackTarget('/bookings/x', (route: '/bookings/x', target: '/manage/rental'), byPath), '/manage/rental');
    expect(resolveBackTarget('/bookings/y', (route: '/bookings/x', target: '/manage/rental'), byPath), '/bookings');
    expect(resolveBackTarget('/bookings/y', null, byPath), '/bookings');
    expect(reportRangeLabel('2026-12-09', '2026-12-15'), '09/12 – 15/12/2026');
    expect(reportRangeLabel('2025-12-20', '2026-01-05'), '20/12/2025 – 05/01/2026');
    expect(reportRangeLabel('2026-12-09', '2026-12-15'), isNot(contains('→')));
  });

  testWidgets('P23.05 pay card: counter first, VietQR on demand with the server amount, and no second transfer while one is being checked', (tester) async {
    var reported = 0;
    Future<void> pump(Map b, {double width = 390}) async { await tester.binding.setSurfaceSize(Size(width, 1000));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PayCard(booking: b, busy: false, onReport: () => reported++))))); await tester.pumpAndSettle(); }
    final qr = {'bankName': 'Vietcombank', 'accountNumber': '0123456789', 'accountName': 'NGUYEN VAN DAT', 'amount': 300000, 'content': 'FLABCD2345', 'payload': '00020101021238TEST'};
    await pump({'vietQr': null, 'transferReport': null, 'paymentSummary': {'outstanding': 300000}});
    expect(find.text('VietQR'), findsNothing); expect(find.textContaining('tại quầy'), findsOneWidget);
    await pump({'vietQr': qr, 'transferReport': null, 'paymentSummary': {'outstanding': 300000}});
    expect(find.text('Tôi đã chuyển khoản'), findsNothing);
    await tester.tap(find.text('VietQR')); await tester.pumpAndSettle();
    expect(find.text('0123456789'), findsOneWidget); expect(find.text('FLABCD2345'), findsOneWidget); expect(find.text('300.000 ₫'), findsNWidgets(2), reason: 'still owed + amount to transfer');
    await tester.ensureVisible(find.text('Tôi đã chuyển khoản')); await tester.tap(find.text('Tôi đã chuyển khoản')); expect(reported, 1);
    await pump({'vietQr': qr, 'transferReport': {'at': '2027-03-01T03:00:00.000Z', 'amount': 300000}, 'paymentSummary': {'outstanding': 300000}}, width: 1000);
    expect(find.text('Tôi đã chuyển khoản'), findsNothing); expect(find.textContaining('không cần chuyển lại'), findsOneWidget);
    expect(transferContent('FL-abcd-2345'), 'FLABCD2345');
    await tester.binding.setSurfaceSize(null);
  });
}
