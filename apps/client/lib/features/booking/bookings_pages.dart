import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import '../teams/teams_pages.dart' show ApiPage;
import 'booking_models.dart';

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
    const about = 'Thanh toán tại sân khi đến đá. Hủy/đổi giờ theo chính sách của từng sân.'; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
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
      if (!phone) Padding(padding: const EdgeInsets.only(bottom: Space.md), child: Text(about, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
      if (phone) Padding(padding: const EdgeInsets.only(bottom: Space.md), child: Text(about, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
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
      for (final b in list) Card(child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.sm),
        leading: IconTile(icon: bookingIcon(b['status']), color: AppColors.accentFor('${b['venueName']}'), size: 44),
        title: Text('${b['venueName']} · ${b['pitchName']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(rangeLabel(b['startsAt'] as String, b['endsAt'] as String)),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
            StatusBadge(bookingStatusLabels[b['status']] ?? '${b['status']}', tone: bookingTone(b['status'])),
            Text('Mã ${b['code']} · ${formatVnd(b['totalAmount'] as num)}', style: t.bodySmall),
          ]),
        ]),
        trailing: const Icon(Icons.chevron_right), onTap: () => context.go('/bookings/${b['id']}'),
      )),
    ]));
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
    _done = _b!['settlement'] != null ? 'Đã hủy. Phí ${formatVnd(_b!['settlement']['chargeAmount'] as num)} (${_b!['settlement']['chargePercent']}%) — trả tại sân / ghi nhận thủ công.' : done;
    await _load();
  });

  Future<String?> _ask(String title, {String? detail, String hint = 'Ít nhất 3 ký tự', String action = 'Xác nhận'}) =>
    askReason(context, title, detail: detail, hint: hint, action: action);

  Future<void> _cancel() async {
    final b = _b!; final q = b['cancelQuote'] as Map?; final venue = b['viewerRole'] == 'VENUE';
    final fee = venue ? 'Chủ sân hủy: khách không chịu phí.' : q == null || (q['chargeAmount'] as num) == 0 ? 'Hủy lúc này: không mất phí.'
      : 'Hủy lúc này: phí ${formatVnd(q['chargeAmount'] as num)} (${q['chargePercent']}% theo chính sách) — trả tại sân / chủ sân ghi nhận thủ công.';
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
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) => AlertDialog(scrollable: true, title: const Text('Ghi nhận tiền thu tại sân'), content: Column(mainAxisSize: MainAxisSize.min, children: [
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

  /// P22.10: confirm every waiting week (venue) or cancel every future week; each week follows its own policy charge.
  Future<void> _seriesAction(String action) async {
    String? reason;
    if (action == 'cancel') { reason = await _ask('Hủy tất cả buổi sắp tới của lịch cố định?', detail: 'Mỗi buổi tính phí riêng theo chính sách (buổi chưa xác nhận không mất phí).', action: 'Hủy cả loạt'); if (reason == null) return; }
    await run(() async {
      final r = (await auth.dio.post('bookings/series/${_b!['seriesId']}/$action', data: {'reason': ?reason})).data as Map;
      final results = (r['results'] as List).cast<Map>(); final okN = results.where((x) => x['ok'] == true).length;
      final fee = results.fold<num>(0, (s, x) => s + ((x['chargeAmount'] as num?) ?? 0));
      _done = '${action == 'confirm' ? 'Đã xác nhận' : 'Đã hủy'} $okN/${results.length} buổi${action == 'cancel' && fee > 0 ? ' · tổng phí ${formatVnd(fee)} (trả tại sân)' : ''}.';
      await _load();
    });
  }

  String _deadline(String iso) => dateTimeLabel(iso);

  @override
  Widget build(BuildContext context) {
    final b = _b; final actions = b == null ? <String>{} : bookingActions(b, DateTime.now()); final venue = b?['viewerRole'] == 'VENUE';
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    Widget card(String title, List<Widget> children) => Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)), const SizedBox(height: Space.sm), ...children])));
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final price = b == null ? const SizedBox.shrink() : Text(formatVnd(b['totalAmount'] as num), style: t.titleLarge?.copyWith(color: c.primary, fontWeight: FontWeight.w800));
    final badges = b == null ? const SizedBox.shrink() : Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
      StatusBadge(bookingStatusLabels[b['status']] ?? '${b['status']}', tone: bookingTone(b['status'])),
      StatusBadge('Mã ${b['code']}', icon: Icons.confirmation_number_outlined),
      const StatusBadge('Thanh toán tại sân', tone: BadgeTone.info, icon: Icons.payments_outlined),
    ]);
    return Scaffold(
      appBar: PageBar(maxWidth: 900, title: const Text('Lượt đặt sân'), leading: BackButton(onPressed: () => goBack(context, venue ? '/manage/rental' : '/bookings'))),
      body: PageBody(maxWidth: 900, children: [
      if (b == null && busy) const LinearProgressIndicator(),
      if (b == null && notice != null) Card(child: EmptyState(icon: Icons.search_off, message: notice!, action: OutlinedButton(onPressed: () => context.canPop() ? context.pop() : context.go(venue ? '/manage/rental' : '/bookings'), child: const Text('Quay lại')))),
      if (b != null) ...[
        Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(icon: bookingIcon(b['status']), color: AppColors.accentFor('${b['venueName']}'), size: 52), const SizedBox(width: Space.md),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${b['venueName']} · ${b['pitchName']}', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              Text(rangeLabel(b['startsAt'] as String, b['endsAt'] as String), style: t.titleSmall),
              if (phone) price else ...[const SizedBox(height: Space.xs), badges],
            ])),
            if (!phone) price,
          ]),
          if (phone) Padding(padding: const EdgeInsets.only(top: Space.sm), child: badges), // full width: the booking code must be readable
          const SizedBox(height: Space.md),
          _StatusBanner(b: b, left: _left, venue: venue, deadline: _deadline),
          if (busy) const Padding(padding: EdgeInsets.only(top: Space.sm), child: LinearProgressIndicator()),
          if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!, style: TextStyle(color: c.error)))),
          if (notice == null && _done != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_done!))),
          if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.md), child: Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            if (actions.contains('submit')) FilledButton.icon(onPressed: busy ? null : () => _command('submit', {}, 'Đã gửi yêu cầu tới chủ sân.'), icon: const Icon(Icons.send), label: const Text('Gửi yêu cầu')),
            if (actions.contains('confirm')) FilledButton.icon(onPressed: busy ? null : () => _command('confirm', {}, 'Đã xác nhận lượt đặt.'), icon: const Icon(Icons.check), label: const Text('Xác nhận')),
            if (actions.contains('reject')) OutlinedButton.icon(onPressed: busy ? null : () async { final r = await _ask('Từ chối lượt đặt ${b['code']}?', detail: 'Khách sẽ thấy lý do này.', action: 'Từ chối'); if (r != null) await _command('reject', {'reason': r}, 'Đã từ chối.'); }, icon: const Icon(Icons.block), label: const Text('Từ chối')),
            if (actions.contains('complete')) FilledButton.icon(onPressed: busy ? null : () => _command('complete', {}, 'Đã đánh dấu hoàn thành.'), icon: const Icon(Icons.task_alt), label: const Text('Hoàn thành')),
            if (actions.contains('noShow')) OutlinedButton.icon(onPressed: busy ? null : () async { if (await confirmAction(context, 'Ghi nhận khách không đến?', detail: 'Lượt đặt chuyển sang trạng thái khách không đến và áp dụng chính sách của sân.', action: 'Ghi nhận', danger: true) && mounted) await _command('no-show', {}, 'Đã ghi nhận khách không đến.'); }, icon: const Icon(Icons.person_off_outlined), label: const Text('Khách không đến')),
            if (actions.contains('payment')) OutlinedButton.icon(onPressed: busy ? null : _payment, icon: const Icon(Icons.payments_outlined), label: const Text('Ghi nhận tiền thu')),
            if (actions.contains('reschedule')) OutlinedButton.icon(onPressed: busy ? null : _reschedule, icon: const Icon(Icons.edit_calendar), label: const Text('Đổi giờ')),
            if (b['seriesId'] != null && venue && b['status'] == 'REQUESTED') OutlinedButton.icon(onPressed: busy ? null : () => _seriesAction('confirm'), icon: const Icon(Icons.done_all), label: const Text('Xác nhận cả loạt')),
            if (b['seriesId'] != null && actions.contains('cancel')) OutlinedButton.icon(onPressed: busy ? null : () => _seriesAction('cancel'), icon: const Icon(Icons.event_repeat), label: const Text('Hủy cả loạt')),
            if (actions.contains('cancel')) OutlinedButton.icon(onPressed: busy ? null : _cancel, icon: const Icon(Icons.event_busy), label: Text(b['status'] == 'HELD' ? 'Bỏ giữ chỗ' : 'Hủy lượt đặt')),
          ])),
          if (!venue && b['cancelQuote'] is Map && b['status'] == 'CONFIRMED') Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text(
            '${(b['cancelQuote']['chargeAmount'] as num) == 0 ? 'Hủy lúc này không mất phí' : 'Hủy lúc này mất ${formatVnd(b['cancelQuote']['chargeAmount'] as num)} (${b['cancelQuote']['chargePercent']}%)'}'
            '${b['rescheduleQuote'] is Map ? (b['rescheduleQuote']['allowed'] == true ? ' · còn ${b['rescheduleQuote']['remaining']} lần đổi giờ' : ' · không thể đổi giờ nữa') : ''}.',
            style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
        ]))),
        const SizedBox(height: Space.md),
        CardGrid(minTileWidth: 380, children: [
          card('Giá đã chốt', [
            for (final l in (b['lines'] as List).cast<Map>()) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Row(children: [
              Expanded(child: Text('${hhmm(DateTime.parse(l['startsAt'] as String))}–${hhmm(DateTime.parse(l['endsAt'] as String))} · ${l['ruleName']} (${formatVnd(l['unitPricePerHour'] as num)}/giờ)')),
              Text(formatVnd(l['amount'] as num)),
            ])),
            const Divider(),
            Row(children: [const Expanded(child: Text('Tổng (máy chủ tính khi giữ chỗ)')), Text(formatVnd(b['totalAmount'] as num), style: const TextStyle(fontWeight: FontWeight.w700))]),
            if (b['cancellationCharge'] != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Phí hủy ghi nhận: ${formatVnd(b['cancellationCharge'] as num)} (trả tại sân / ghi nhận thủ công)')),
          ]),
          card('Người liên hệ', [
            Text('${b['contactName']}', style: t.titleSmall),
            Text('${b['contactPhone']}${b['contactMasked'] == true ? ' (đã che theo vai trò)' : ''}'),
            if (b['note'] != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Ghi chú: ${b['note']}')),
            if (b['closeReason'] != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text('Lý do: ${b['closeReason']}')),
          ]),
          card('Chính sách áp dụng (phiên bản ${b['policy']['version']})', [for (final line in policyLines(Map<String, dynamic>.from(b['policy'] as Map))) Text('• $line')]),
          if (b['payments'] != null) card('Tiền thu tại sân (DEMO)', [
            const Text(demoNotice),
            const SizedBox(height: Space.xs),
            for (final p in (b['payments'] as List).cast<Map>()) Text('• ${paymentKindLabels[p['kind']] ?? p['kind']} ${formatVnd(p['amount'] as num)} · ${paymentMethodLabels[p['method']] ?? p['method']}${p['note'] != null ? ' — ${p['note']}' : ''}'),
            if ((b['payments'] as List).isEmpty) const Text('Chưa ghi nhận khoản nào.') else Text('Đã thu ròng ${formatVnd(b['paymentSummary']['netPaid'] as num)} · còn phải thu ${formatVnd(b['paymentSummary']['outstanding'] as num)}.'),
          ]),
        ]),
        if (b['history'] != null) ...[
          const SectionHeader('Dòng thời gian'),
          Card(child: Column(children: [
            for (final (i, h) in (b['history'] as List).cast<Map>().indexed) ...[
              if (i > 0) const Divider(height: 1),
              ListTile(
                leading: Icon(bookingIcon(h['to']), color: c.primary),
                title: Text(h['from'] == h['to'] ? 'Đổi giờ / cập nhật' : bookingStatusLabels[h['to']] ?? '${h['to']}'),
                subtitle: Text('${dateTimeLabel(h['at'] as String)} · ${h['actorRole'] == 'SYSTEM' ? 'Hệ thống' : h['actorRole'] == 'VENUE' ? 'Chủ sân' : 'Khách'}${h['reason'] != null ? ' — ${h['reason']}' : ''}'),
              ),
            ],
          ])),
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
      'CONFIRMED' => (Icons.event_available, venue ? 'Đã xác nhận. Thu tiền tại sân khi khách đến.' : 'Đã xác nhận. Đến đúng giờ và thanh toán tại sân.', AppColors.success),
      'COMPLETED' => (Icons.task_alt, 'Đã hoàn thành.', AppColors.success),
      'EXPIRED' => (Icons.timer_off_outlined, 'Đã hết hạn và khung giờ đã được trả lại.', c.onSurfaceVariant),
      'REJECTED' => (Icons.block, 'Chủ sân đã từ chối${b['closeReason'] != null ? ': ${b['closeReason']}' : '.'}', c.error),
      'CANCELLED' => (Icons.event_busy, 'Đã hủy${b['closeReason'] != null ? ': ${b['closeReason']}' : '.'}', c.onSurfaceVariant),
      'NO_SHOW' => (Icons.person_off_outlined, 'Khách không đến.', c.error),
      _ => (Icons.info_outline, '${b['status']}', c.onSurfaceVariant),
    };
    return Semantics(liveRegion: b['status'] != 'HELD' && b['status'] != 'REQUESTED', child: Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(color: color.withValues(alpha: .10), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: .35))),
      child: Row(children: [Icon(icon, color: color), const SizedBox(width: Space.sm), Expanded(child: Text(text))])));
  }
}
