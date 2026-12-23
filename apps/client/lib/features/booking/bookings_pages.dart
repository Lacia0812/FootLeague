import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import '../teams/teams_pages.dart' show ApiPage;
import 'booking_detail_widgets.dart';
import 'booking_models.dart';
import 'vietqr_card.dart';

BadgeTone bookingTone(Object? s) => switch (s) {
  'CONFIRMED' || 'COMPLETED' => BadgeTone.success, 'REQUESTED' || 'HELD' => BadgeTone.warning,
  'REJECTED' || 'NO_SHOW' => BadgeTone.danger, _ => BadgeTone.neutral };
IconData bookingIcon(Object? s) => switch (s) {
  'CONFIRMED' => Icons.event_available, 'COMPLETED' => Icons.task_alt, 'REQUESTED' => Icons.hourglass_top, 'HELD' => Icons.timer_outlined,
  'REJECTED' => Icons.block, 'NO_SHOW' => Icons.person_off_outlined, 'CANCELLED' => Icons.event_busy, _ => Icons.history };

/// EX-02/04: my bookings (customer view) in three tabs: upcoming, waiting for the venue, history.
class MyBookingsPage extends ConsumerStatefulWidget {
  const MyBookingsPage({super.key});
  @override
  ConsumerState<MyBookingsPage> createState() => _MyBookingsPageState();
}

class _MyBookingsPageState extends ConsumerState<MyBookingsPage> with ApiPage {
  List<Map> _bookings = [];
  String _tab = 'UPCOMING';
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  Future<void> _load() async { _bookings = (((await auth.dio.get('bookings/mine', queryParameters: {'limit': 100})).data as Map)['bookings'] as List).cast<Map>(); }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(); final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    const about = 'Trả tại quầy hoặc VietQR nếu sân hỗ trợ. Hủy/đổi giờ theo chính sách của từng sân.'; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final counts = {for (final k in ['UPCOMING', 'WAITING', 'HISTORY']) k: _bookings.where((b) => bookingTab(b, now) == k).length};
    final list = _bookings.where((b) => bookingTab(b, now) == _tab).toList()
      ..sort((a, b) => _tab == 'HISTORY' ? (b['startsAt'] as String).compareTo(a['startsAt'] as String) : (a['startsAt'] as String).compareTo(b['startsAt'] as String));
    return Scaffold(
      appBar: PageBar(maxWidth: 900, title: const Text('Đặt sân của tôi'), leading: BackButton(onPressed: () => goBack(context, '/dashboard')), actions: [
        IconButton(tooltip: 'Tải lại', onPressed: busy ? null : () => run(_load), icon: const Icon(Icons.refresh)),
        if (phone) IconButton(tooltip: 'Tìm sân', onPressed: () => context.go('/venues'), icon: const Icon(Icons.search))
        else FilledButton.tonalIcon(onPressed: () => context.go('/venues'), icon: const Icon(Icons.search), label: const Text('Tìm sân')),
      ]),
      body: PageBody(maxWidth: 900, children: [
      Padding(padding: const EdgeInsets.only(bottom: Space.md), child: Text(about, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
      SegmentedButton<String>(showSelectedIcon: false, segments: [
        ButtonSegment(value: 'UPCOMING', label: Text('Sắp tới (${counts['UPCOMING']})')),
        ButtonSegment(value: 'WAITING', label: Text('${phone ? 'Chờ' : 'Chờ xác nhận'} (${counts['WAITING']})')),
        ButtonSegment(value: 'HISTORY', label: Text('Lịch sử (${counts['HISTORY']})')),
      ], selected: {_tab}, onSelectionChanged: (v) => setState(() => _tab = v.first)),
      if (busy) const Padding(padding: EdgeInsets.only(top: Space.sm), child: LinearProgressIndicator()),
      if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!, style: TextStyle(color: c.error)))),
      const SizedBox(height: Space.md),
      if (!busy && list.isEmpty) Card(child: EmptyState(keeper: true, icon: Icons.event_note_outlined, message: switch (_tab) {
        'UPCOMING' => 'Chưa có lượt đặt sắp tới.', 'WAITING' => 'Không có yêu cầu nào đang chờ chủ sân.', _ => 'Chưa có lịch sử đặt sân.' },
        action: _tab == 'HISTORY' ? null : OutlinedButton(onPressed: () => context.go('/venues'), child: const Text('Đặt sân ngay')))),
      for (final b in list) _MiniTicket(b: b, now: now, onTap: () => context.go('/bookings/${b['id']}')),
    ]));
  }
}

/// One booking of the list as a small ticket: calendar leaf on the coloured stub, then hours, venue, code and price.
class _MiniTicket extends StatelessWidget {
  const _MiniTicket({required this.b, required this.now, required this.onTap});
  final Map b; final DateTime now; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final start = DateTime.parse(b['startsAt'] as String), end = DateTime.parse(b['endsAt'] as String); final closed = closedBooking(b);
    final days = DateTime.parse('${ymd(start)}T00:00:00Z').difference(DateTime.parse('${ymd(now)}T00:00:00Z')).inDays;
    final soon = bookingTab(b, now) != 'UPCOMING' ? null : days <= 0 ? 'Hôm nay' : days == 1 ? 'Ngày mai' : 'Còn $days ngày';
    return Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Card(clipBehavior: Clip.antiAlias, child: InkWell(onTap: onTap, child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TicketBackdrop(closed: closed, child: Padding(padding: EdgeInsets.all(phone ? Space.sm : Space.md), child: Center(widthFactor: 1, child: DateStub(start: start, end: end, closed: closed, width: 68)))),
      Expanded(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: Space.sm, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('${hhmm(start)} – ${hhmm(end)}', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: closed ? c.onSurfaceVariant : null)),
          StatusBadge(bookingStatusLabels[b['status']] ?? '${b['status']}', tone: bookingTone(b['status']), icon: bookingIcon(b['status'])),
          if (soon != null) StatusBadge(soon, tone: days <= 1 ? BadgeTone.accent : BadgeTone.neutral, icon: phone ? null : Icons.timelapse),
        ]),
        const SizedBox(height: 4),
        Text('${b['venueName']} · ${'${b['pitchName']}'.replaceAll(' ', '\u00a0')}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Wrap(spacing: Space.sm, children: [Text('Mã ${b['code']}', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)), Text(formatVnd(b['totalAmount'] as num), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: closed ? c.onSurfaceVariant : c.primary))]),
      ]))),
      if (!phone) const Padding(padding: EdgeInsets.only(right: Space.sm), child: Icon(Icons.chevron_right)),
    ])))));
  }
}

/// EX-02/04/05: one booking. Customers send the request, follow the venue's answer, see the cancel / reschedule cost the server quotes and
/// the full history; venue staff confirm, reject, complete, mark no-show and record payments taken at the venue (demo). Buttons only mirror
/// what the server will allow; every call is re-authorised there.
class BookingPage extends ConsumerStatefulWidget {
  const BookingPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<BookingPage> createState() => _BookingPageState();
}

class _BookingPageState extends ConsumerState<BookingPage> with ApiPage {
  Map<String, dynamic>? _b;
  Timer? _tick;
  Duration _left = Duration.zero;
  String? _done;

  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { _tick?.cancel(); super.dispose(); }

  Future<void> _load() async {
    _b = Map<String, dynamic>.from((await auth.dio.get('bookings/${widget.id}')).data as Map);
    // F3: venue staff come from the rental screen (queue, calendar, notification) — back goes there, not to the customer list.
    if (mounted && _b!['viewerRole'] == 'VENUE') ref.read(backOverrideProvider.notifier).state = (route: '/bookings/${widget.id}', target: '/manage/rental');
    _tick?.cancel();
    if (_b!['status'] == 'HELD' || _b!['status'] == 'REQUESTED') {
      _left = holdRemaining(_b!['expiresAt'] as String?, DateTime.now());
      _tick = Timer.periodic(const Duration(seconds: 1), (t) {
        final left = holdRemaining(_b?['expiresAt'] as String?, DateTime.now());
        if (!mounted) return;
        setState(() { _left = left; });
        if (left == Duration.zero) { t.cancel(); run(_load); } // the server decides expiry: reload the effective status
      });
    }
  }

  Future<void> _command(String path, [Map<String, dynamic> data = const {}, String? done]) => run(() async {
    final r = await auth.dio.post('bookings/${widget.id}/$path', data: {...data, 'expectedVersion': _b!['version']});
    _b = Map<String, dynamic>.from(r.data as Map);
    _done = _b!['settlement'] != null ? 'Đã hủy. Phí ${formatVnd(_b!['settlement']['chargeAmount'] as num)} (${_b!['settlement']['chargePercent']}%) — trả tại quầy / ghi nhận thủ công.' : done;
    await _load();
  });

  Future<String?> _ask(String title, {String? detail, String hint = 'Ít nhất 3 ký tự', String action = 'Xác nhận'}) =>
    askReason(context, title, detail: detail, hint: hint, action: action);

  Future<void> _cancel() async {
    final b = _b!; final q = b['cancelQuote'] as Map?; final venue = b['viewerRole'] == 'VENUE';
    final fee = venue ? 'Chủ sân hủy: khách không chịu phí.' : q == null || (q['chargeAmount'] as num) == 0 ? 'Hủy lúc này: không mất phí.'
      : 'Hủy lúc này: phí ${formatVnd(q['chargeAmount'] as num)} (${q['chargePercent']}% theo chính sách) — trả tại quầy / chủ sân ghi nhận thủ công.';
    final r = await _ask('Hủy lượt đặt ${b['code']}?', detail: fee, action: 'Hủy lượt đặt');
    if (r != null) await _command('cancel', {'reason': r});
  }

  void _reschedule() {
    final b = _b!; final q = b['rescheduleQuote'] as Map?;
    if (q != null && q['allowed'] == false) { setState(() => notice = q['reason'] == 'RESCHEDULE_TOO_LATE' ? 'Đã quá hạn đổi giờ (cần báo trước ${q['minHoursBefore']} giờ).' : 'Đã hết số lần đổi giờ theo chính sách.'); return; }
    context.go(Uri(path: '/venues/${b['venueId']}', queryParameters: {'date': ymd(DateTime.parse(b['startsAt'] as String)), 'reschedule': widget.id, 'pitch': '${b['pitchId']}'}).toString());
  }

  Future<void> _payment() async {
    var kind = 'PAYMENT', method = 'CASH'; final b = _b!;
    final amount = TextEditingController(text: '${(b['paymentSummary']?['outstanding'] as num?) ?? b['totalAmount']}'), note = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(scrollable: true, title: const Text('Ghi nhận tiền'), content: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text(demoNotice),
      DropdownButtonFormField<String>(initialValue: kind, decoration: const InputDecoration(labelText: 'Loại'), items: [for (final k in recordPaymentKinds) DropdownMenuItem(value: k, child: Text(paymentKindLabels[k]!))], onChanged: (v) => setLocal(() { kind = v!; })),
      DropdownButtonFormField<String>(initialValue: method, decoration: const InputDecoration(labelText: 'Hình thức'), items: [for (final m in recordPaymentMethods) DropdownMenuItem(value: m, child: Text(paymentMethodLabels[m]!))], onChanged: (v) => setLocal(() { method = v!; })),
      TextField(controller: amount, keyboardType: TextInputType.number, onChanged: (_) => setLocal(() {}), decoration: InputDecoration(labelText: 'Số tiền (₫)', errorText: (int.tryParse(amount.text.trim()) ?? 0) > 0 ? null : 'Nhập số tiền là số nguyên dương, ví dụ 300000')), TextField(controller: note, decoration: const InputDecoration(labelText: 'Ghi chú')),
    ]), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')), FilledButton(onPressed: (int.tryParse(amount.text.trim()) ?? 0) > 0 ? () => Navigator.pop(ctx, true) : null, child: const Text('Ghi nhận'))])));
    final value = int.tryParse(amount.text.trim()); final text = note.text.trim(); amount.dispose(); note.dispose();
    if (ok != true || value == null) return;
    await run(() async {
      final r = await auth.dio.post('bookings/${widget.id}/payments', data: {'kind': kind, 'amount': value, 'method': method, if (text.isNotEmpty) 'note': text}, options: Options(headers: {'Idempotency-Key': newIdempotencyKey()}));
      _b = Map<String, dynamic>.from(r.data as Map); _done = 'Đã ghi nhận ${paymentKindLabels[kind]} ${formatVnd(value)}.';
    });
  }

  // ---------- P23.05: VietQR ----------
  Future<void> _reportTransfer() async {
    final amount = formatVnd(_b!['vietQr']['amount'] as num);
    if (!await confirmAction(context, 'Bạn đã chuyển $amount?', detail: 'Sân sẽ kiểm tra tài khoản rồi xác nhận. Chỉ bấm khi app ngân hàng đã báo chuyển thành công.', action: 'Đã chuyển') || !mounted) return;
    await run(() async { _b = Map<String, dynamic>.from((await auth.dio.post('bookings/${widget.id}/transfer-report')).data as Map); _done = 'Đã báo cho sân.'; });
  }
  Future<void> _transferReceived() async {
    final amount = _b!['transferReport']['amount'] as num;
    if (!await confirmTransfer(context, _b!) || !mounted) return;
    await run(() async { await recordTransfer(auth.dio, _b!); _done = 'Đã ghi nhận ${formatVnd(amount)} qua VietQR.'; await _load(); });
  }
  Future<void> _transferMissing() async {
    final r = await _ask('Chưa thấy tiền của ${_b!['code']}?', detail: 'Khách sẽ thấy lý do này và có thể báo lại.', action: 'Báo khách');
    if (r != null) await run(() async { _b = Map<String, dynamic>.from((await auth.dio.post('bookings/${widget.id}/transfer-report/decline', data: {'reason': r})).data as Map); _done = 'Đã báo khách kiểm tra lại.'; });
  }

  /// P22.10: confirm every waiting week (venue) or cancel every future week; each week follows its own policy charge.
  Future<void> _seriesAction(String action) async {
    String? reason;
    if (action == 'cancel') { reason = await _ask('Hủy tất cả buổi sắp tới của lịch cố định?', detail: 'Mỗi buổi tính phí riêng theo chính sách (buổi chưa xác nhận không mất phí).', action: 'Hủy cả loạt'); if (reason == null) return; }
    await run(() async {
      final r = (await auth.dio.post('bookings/series/${_b!['seriesId']}/$action', data: {'reason': ?reason})).data as Map;
      final results = (r['results'] as List).cast<Map>(); final okN = results.where((x) => x['ok'] == true).length;
      final fee = results.fold<num>(0, (s, x) => s + ((x['chargeAmount'] as num?) ?? 0));
      _done = '${action == 'confirm' ? 'Đã xác nhận' : 'Đã hủy'} $okN/${results.length} buổi${action == 'cancel' && fee > 0 ? ' · tổng phí ${formatVnd(fee)} (trả tại quầy)' : ''}.';
      await _load();
    });
  }

  String _deadline(String iso) => dateTimeLabel(iso);

  @override
  Widget build(BuildContext context) {
    final b = _b; final actions = b == null ? <String>{} : bookingActions(b, DateTime.now()); final venue = b?['viewerRole'] == 'VENUE';
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: PageBar(maxWidth: 900, title: const Text('Lượt đặt sân'), leading: BackButton(onPressed: () => goBack(context, venue ? '/manage/rental' : '/bookings'))),
      body: PageBody(maxWidth: 900, children: [
      if (b == null && busy) const LinearProgressIndicator(),
      if (b == null && notice != null) Card(child: EmptyState(icon: Icons.search_off, message: notice!, action: OutlinedButton(onPressed: () => context.canPop() ? context.pop() : context.go(venue ? '/manage/rental' : '/bookings'), child: const Text('Quay lại')))),
      if (b != null) ...[
        BookingTicket(b: b, status: StatusBadge(bookingStatusLabels[b['status']] ?? '${b['status']}', tone: bookingTone(b['status']), icon: bookingIcon(b['status']), brightness: Brightness.light), children: [
          _StatusBanner(b: b, left: _left, venue: venue, deadline: _deadline),
          if (busy) const Padding(padding: EdgeInsets.only(top: Space.sm), child: LinearProgressIndicator()),
          if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!, style: TextStyle(color: c.error)))),
          if (notice == null && _done != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_done!))),
          if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.md), child: Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (actions.contains('submit')) FilledButton.icon(onPressed: busy ? null : () => _command('submit', {}, 'Đã gửi yêu cầu tới chủ sân.'), icon: const Icon(Icons.send), label: const Text('Gửi yêu cầu')),
            if (actions.contains('confirm')) FilledButton.icon(onPressed: busy ? null : () => _command('confirm', {}, 'Đã xác nhận lượt đặt.'), icon: const Icon(Icons.check), label: const Text('Xác nhận')),
            if (actions.contains('reject')) OutlinedButton.icon(onPressed: busy ? null : () async { final r = await _ask('Từ chối lượt đặt ${b['code']}?', detail: 'Khách sẽ thấy lý do này.', action: 'Từ chối'); if (r != null) await _command('reject', {'reason': r}, 'Đã từ chối.'); }, icon: const Icon(Icons.block), label: const Text('Từ chối')),
            if (actions.contains('complete')) FilledButton.icon(onPressed: busy ? null : () => _command('complete', {}, 'Đã đánh dấu hoàn thành.'), icon: const Icon(Icons.task_alt), label: const Text('Hoàn thành')),
            if (actions.contains('noShow')) OutlinedButton.icon(onPressed: busy ? null : () async { if (await confirmAction(context, 'Ghi nhận khách không đến?', detail: 'Lượt đặt chuyển sang trạng thái khách không đến và áp dụng chính sách của sân.', action: 'Ghi nhận', danger: true) && mounted) await _command('no-show', {}, 'Đã ghi nhận khách không đến.'); }, icon: const Icon(Icons.person_off_outlined), label: const Text('Khách không đến')),
            if (actions.contains('payment')) OutlinedButton.icon(onPressed: busy ? null : _payment, icon: const Icon(Icons.payments_outlined), label: const Text('Ghi nhận tiền thu')),
            if (actions.contains('reschedule')) OutlinedButton.icon(onPressed: busy ? null : _reschedule, icon: const Icon(Icons.edit_calendar), label: const Text('Đổi giờ')),
            if (b['seriesId'] != null && venue && b['status'] == 'REQUESTED') OutlinedButton.icon(onPressed: busy ? null : () => _seriesAction('confirm'), icon: const Icon(Icons.done_all), label: const Text('Xác nhận cả loạt')),
            if (b['seriesId'] != null && actions.contains('cancel')) TextButton.icon(style: TextButton.styleFrom(foregroundColor: c.error), onPressed: busy ? null : () => _seriesAction('cancel'), icon: const Icon(Icons.event_repeat), label: const Text('Hủy cả loạt')),
            if (actions.contains('cancel')) TextButton.icon(style: TextButton.styleFrom(foregroundColor: c.error), onPressed: busy ? null : _cancel, icon: const Icon(Icons.event_busy), label: Text(b['status'] == 'HELD' ? 'Bỏ giữ chỗ' : 'Hủy lượt đặt')),
          ])),
          if (!venue && b['cancelQuote'] is Map && b['status'] == 'CONFIRMED') Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text(
            '${(b['cancelQuote']['chargeAmount'] as num) == 0 ? 'Hủy lúc này không mất phí' : 'Hủy lúc này mất ${formatVnd(b['cancelQuote']['chargeAmount'] as num)} (${b['cancelQuote']['chargePercent']}%)'}'
            '${b['rescheduleQuote'] is Map ? (b['rescheduleQuote']['allowed'] == true ? ' · còn ${b['rescheduleQuote']['remaining']} lần đổi giờ' : ' · không thể đổi giờ nữa') : ''}.',
            style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
        ]),
        if (!venue && const {'CONFIRMED', 'COMPLETED', 'NO_SHOW'}.contains(b['status']) && (((b['paymentSummary']?['outstanding'] as num?) ?? 0) > 0 || b['transferReport'] != null)) Padding(
          padding: const EdgeInsets.only(top: Space.md), child: PayCard(booking: b, busy: busy, onReport: _reportTransfer)),
        if (venue && b['transferReport'] != null) Padding(padding: const EdgeInsets.only(top: Space.md), child: TransferClaim(booking: b, busy: busy, onReceived: _transferReceived, onMissing: _transferMissing)),
        const SizedBox(height: Space.md),
        CardGrid(minTileWidth: 380, children: [
          DetailCard(icon: Icons.receipt_long_outlined, color: AppColors.orangeDeep, title: 'Giá đã chốt', note: 'Giá do máy chủ tính và giữ nguyên từ lúc đặt.', children: [
            for (final l in (b['lines'] as List).cast<Map>()) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${hhmm(DateTime.parse(l['startsAt'] as String))}–${hhmm(DateTime.parse(l['endsAt'] as String))} · ${l['ruleName']}'),
                Text('${formatVnd(l['unitPricePerHour'] as num)}/giờ', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
              ])),
              const SizedBox(width: Space.md),
              Text(formatVnd(l['amount'] as num)),
            ])),
            const Divider(height: Space.lg),
            Row(children: [Expanded(child: Text('Tổng cộng', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700))), Text(formatVnd(b['totalAmount'] as num), style: t.titleMedium?.copyWith(color: c.primary, fontWeight: FontWeight.w800))]),
            if (b['cancellationCharge'] != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Phí hủy ghi nhận: ${formatVnd(b['cancellationCharge'] as num)} (trả tại quầy / ghi nhận thủ công)')),
          ]),
          DetailCard(icon: Icons.person_outline, color: AppColors.skyDeep, title: venue ? 'Khách đặt' : 'Người liên hệ', children: [
            for (final (icon, text) in [
              (Icons.badge_outlined, '${b['contactName']}'), (Icons.phone_outlined, '${b['contactPhone']}${b['contactMasked'] == true ? ' (đã che theo vai trò)' : ''}'),
              if (b['note'] != null) (Icons.sticky_note_2_outlined, '${b['note']}'), if (b['closeReason'] != null) (Icons.info_outline, 'Lý do: ${reasonLabel(b['closeReason'])}'),
            ]) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Row(children: [Icon(icon, size: 20, color: c.onSurfaceVariant), const SizedBox(width: Space.sm), Expanded(child: Text(text, style: t.bodyLarge))])),
          ]),
          DetailCard(icon: Icons.event_repeat, color: AppColors.violet, title: 'Hủy và đổi giờ', note: 'Chính sách phiên bản ${b['policy']['version']}, giữ nguyên từ lúc đặt. Phí hủy và tiền hoàn do sân thu/trả và ghi nhận.', children: [
            PolicyTiers(policy: b['policy'] as Map, startsAt: DateTime.parse(b['startsAt'] as String), now: !venue && b['status'] == 'CONFIRMED' && b['cancelQuote'] is Map ? b['cancelQuote']['chargePercent'] as int : null),
          ]),
          if (b['payments'] != null) DetailCard(icon: Icons.payments_outlined, color: AppColors.green, title: 'Tiền đã ghi nhận (DEMO)', note: demoNotice, children: [
            if ((b['payments'] as List).isEmpty) Text('Chưa ghi nhận khoản nào.', style: TextStyle(color: c.onSurfaceVariant)),
            for (final p in (b['payments'] as List).cast<Map>()) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${paymentKindLabels[p['kind']] ?? p['kind']} · ${paymentMethodLabels[p['method']] ?? p['method']}'),
                Text('${dateTimeLabel(p['at'] as String)}${p['note'] != null ? ' · ${p['note']}' : ''}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
              ])),
              const SizedBox(width: Space.md),
              Text('${p['kind'] == 'REFUND' ? '−' : '+'}${formatVnd(p['amount'] as num)}', style: TextStyle(fontWeight: FontWeight.w700, color: p['kind'] == 'REFUND' ? c.error : null)),
            ])),
            if ((b['payments'] as List).isNotEmpty) ...[const Divider(height: Space.lg), Text('Đã thu ${formatVnd(b['paymentSummary']['netPaid'] as num)} · còn phải thu ${formatVnd(b['paymentSummary']['outstanding'] as num)}', style: const TextStyle(fontWeight: FontWeight.w700))],
            if (((b['paymentSummary']['refundDue'] as num?) ?? 0) > 0) Text('Sân cần hoàn cho khách ${formatVnd(b['paymentSummary']['refundDue'] as num)}.', style: TextStyle(color: c.error, fontWeight: FontWeight.w700)),
          ]),
        ]),
        if (b['history'] != null) ...[
          const SectionHeader('Dòng thời gian'),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: HistoryRail(history: (b['history'] as List).cast<Map>(), iconOf: bookingIcon))),
        ],
      ],
    ]));
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.b, required this.left, required this.venue, required this.deadline});
  final Map b; final Duration left; final bool venue; final String Function(String) deadline;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final (IconData icon, String text, Color color) = switch (b['status']) {
      'HELD' => (Icons.timer_outlined, venue ? 'Khách đang điền thông tin (giữ chỗ còn ${clock(left)}).' : 'Đang giữ chỗ cho bạn ${clock(left)} nữa. Bấm "Gửi yêu cầu" để chuyển cho chủ sân.', AppColors.warning),
      'REQUESTED' => (Icons.hourglass_top, venue ? 'Khách đã gửi yêu cầu. Hãy xác nhận hoặc từ chối trước ${deadline('${b['expiresAt']}')}, quá hạn khung giờ sẽ được trả lại.'
        : 'Đã gửi. Chờ chủ sân xác nhận trước ${deadline('${b['expiresAt']}')}; quá hạn yêu cầu tự hủy và không mất phí.', AppColors.warning),
      'CONFIRMED' => (Icons.event_available, switch ((b['paymentSummary']?['outstanding'] as num?) ?? 1) { 0 => venue ? 'Đã xác nhận. Khách đã trả đủ tiền.' : 'Đã xác nhận và đã trả đủ tiền. Hẹn gặp bạn tại sân.',
        _ => venue ? 'Đã xác nhận. Khách chưa trả đủ tiền.' : 'Đã xác nhận. Đến đúng giờ nhé.' }, AppColors.success),
      'COMPLETED' => (Icons.task_alt, 'Đã hoàn thành.', AppColors.success),
      'EXPIRED' => (Icons.timer_off_outlined, 'Đã hết hạn và khung giờ đã được trả lại.', c.onSurfaceVariant),
      'REJECTED' => (Icons.block, 'Chủ sân đã từ chối${b['closeReason'] != null ? ': ${reasonLabel(b['closeReason'])}' : '.'}', c.error),
      'CANCELLED' => (Icons.event_busy, 'Đã hủy${b['closeReason'] != null ? ': ${reasonLabel(b['closeReason'])}' : '.'}', c.onSurfaceVariant),
      'NO_SHOW' => (Icons.person_off_outlined, 'Khách không đến.', c.error),
      _ => (Icons.info_outline, '${b['status']}', c.onSurfaceVariant),
    };
    return Semantics(liveRegion: b['status'] != 'HELD' && b['status'] != 'REQUESTED', child: Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: .35))),
      child: Row(children: [Icon(icon, color: color), const SizedBox(width: Space.sm), Expanded(child: Text(text))])));
  }
}
