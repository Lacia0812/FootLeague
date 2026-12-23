import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import '../teams/teams_pages.dart' show ApiPage;
import 'booking_models.dart';
import 'bookings_pages.dart' show bookingTone;
import 'venues_pages.dart' show dayChipLabel, minuteLabel;
import 'vietqr_card.dart';

const rentalTabs = {'queue': 'Chờ xác nhận', 'calendar': 'Lịch sân', 'collect': 'Thu tiền', 'report': 'Báo cáo', 'settings': 'Cài đặt'};
const _days = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];
const defaultPolicy = {'tiers': [{'minHoursBefore': 24, 'chargePercent': 0}, {'minHoursBefore': 6, 'chargePercent': 50}, {'minHoursBefore': 0, 'chargePercent': 100}], 'rescheduleMinHoursBefore': 12, 'maxReschedules': 1};

/// Venue-local ISO instant for a date + minute of day (venues run on UTC+7).
String localIso(String date, int minute) => '${date}T${minuteLabel(minute)}:00+07:00';

/// P22.04–P22.06: the rental workspace inside "Sân của tôi". The organizer owning the venue is its owner (one actor): queue, calendar,
/// collection at the venue, DEMO report and settings. Venue staff get the same screen without settings. The server re-checks every call.
class RentalPage extends ConsumerStatefulWidget {
  const RentalPage({super.key, this.venueId, this.tab});
  final String? venueId, tab;
  @override
  ConsumerState<RentalPage> createState() => _RentalPageState();
}

class _RentalPageState extends ConsumerState<RentalPage> with ApiPage {
  List<Map> _venues = [], _requests = [], _bookings = [], _occupancy = [], _collect = [], _rules = [], _staff = [], _transfers = [], _banks = [];
  String? _venueId, _done;
  late String _tab = rentalTabs.containsKey(widget.tab) ? widget.tab! : 'queue';
  String _date = today();
  bool _week = false;
  late String _from = addDays(today(), -6), _to = today();
  Map? _report, _quote;

  Map? get _venue => _venues.where((v) => v['id'] == _venueId).firstOrNull;
  bool get _owner => _venue?['role'] == 'OWNER';

  @override
  void initState() { super.initState(); Future.microtask(() => run(_loadVenues)); }

  Future<void> _loadVenues() async {
    final data = (await auth.dio.get('venue-ops/venues')).data as Map;
    _venues = (data['venues'] as List).cast<Map>(); _banks = ((data['banks'] as List?) ?? const []).cast<Map>();
    _venueId = _venues.any((v) => v['id'] == (_venueId ?? widget.venueId)) ? (_venueId ?? widget.venueId) : _venues.firstOrNull?['id'] as String?;
    await _loadTab();
  }

  Future<void> _loadTab() async {
    final id = _venueId; if (id == null) return;
    if (_tab == 'queue' || _tab == 'collect') { // P23.05: both lists come together, so the "Thu tiền" chip can show how many transfers wait
      final r = (await auth.dio.get('venue-ops/requests')).data as Map;
      List<Map> mine(String key) => ((r[key] as List?) ?? const []).cast<Map>().where((b) => b['venueId'] == id).toList();
      _requests = mine('bookings'); _transfers = mine('transfers');
    }
    switch (_tab) {
      case 'calendar':
        final r = (await auth.dio.get('venue-ops/venues/$id/calendar', queryParameters: {'date': _date, 'days': _week ? 7 : 1})).data as Map;
        _bookings = (r['bookings'] as List).cast<Map>(); _occupancy = (r['occupancy'] as List).cast<Map>();
      case 'collect':
        final r = (await auth.dio.get('venue-ops/venues/$id/calendar', queryParameters: {'date': addDays(today(), -6), 'days': 8})).data as Map;
        final now = DateTime.now();
        _collect = (r['bookings'] as List).cast<Map>().where((b) => (b['status'] == 'CONFIRMED' && DateTime.parse(b['startsAt'] as String).isBefore(now.add(const Duration(hours: 12))))
          || (b['status'] == 'COMPLETED' && ((b['paymentSummary']?['outstanding'] as num?) ?? 0) > 0)).toList()
          ..sort((a, b) => (a['startsAt'] as String).compareTo(b['startsAt'] as String));
      case 'report':
        _report = (await auth.dio.get('venue-ops/report', queryParameters: {'from': _from, 'to': _to})).data as Map;
      case 'settings':
        _rules = (((await auth.dio.get('venue-ops/venues/$id/price-rules')).data as Map)['rules'] as List).cast<Map>();
        _staff = _owner ? (((await auth.dio.get('venue-ops/venues/$id/staff')).data as Map)['staff'] as List).cast<Map>() : [];
    }
  }

  void _go(String tab) { setState(() { _tab = tab; _done = null; notice = null; }); run(_loadTab); }

  /// One action, then a fresh reload; a 409 (someone else changed it first) says so. Errors stay on screen; the server decides.
  Future<void> _act(Future<void> Function() action, String done) => run(() async {
    String? err;
    try { await action(); } on DioException catch (e) { err = e.response?.statusCode == 409 ? '${apiMessage(e)} Đã tải lại dữ liệu mới nhất.' : apiMessage(e); }
    on Exception catch (e) { err = '$e'.replaceFirst('Exception: ', ''); }
    await _loadVenues();
    if (mounted) setState(() { _done = err == null ? done : null; notice = err; });
  });

  Future<String?> _reason(String title, {String initial = '', String action = 'Xác nhận', String? detail}) =>
    askReason(context, title, initial: initial, action: action, detail: detail);

  Future<Map<String, String>?> _form(String title, List<(String, String, String)> fields, {String action = 'Lưu', Widget? header}) async {
    final cs = {for (final f in fields) f.$1: TextEditingController(text: f.$3)};
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: Text(title), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      ?header,
      for (final f in fields) TextField(controller: cs[f.$1], decoration: InputDecoration(labelText: f.$2)),
    ])), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Đóng')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action))]));
    final out = {for (final e in cs.entries) e.key: e.value.text.trim()}; disposeAfterRoute(cs.values);
    return ok == true ? out : null;
  }

  Future<void> _post(Map b, String path, [Map<String, dynamic> data = const {}]) => auth.dio.post('bookings/${b['id']}/$path', data: {...data, 'expectedVersion': b['version']});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final v = _venue;
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    return Scaffold(
      appBar: PageBar(maxWidth: 1200, title: const Text('Cho thuê sân'), leading: BackButton(onPressed: () => goBack(context, '/manage')), actions: [
        IconButton(tooltip: 'Tải lại', onPressed: busy ? null : () => run(_loadVenues), icon: const Icon(Icons.refresh)),
        if (_venues.any((x) => x['role'] == 'OWNER'))
          if (phone) IconButton(tooltip: 'Sân của tôi', onPressed: () => context.go('/manage/venues'), icon: const Icon(Icons.stadium_outlined))
          else OutlinedButton.icon(onPressed: () => context.go('/manage/venues'), icon: const Icon(Icons.stadium_outlined), label: const Text('Sân của tôi')),
      ]),
      body: PageBody(maxWidth: 1200, children: [
      Padding(padding: const EdgeInsets.only(bottom: Space.md), child: Text('Xác nhận yêu cầu, xem lịch sân, ghi nhận tiền thu. ${v == null ? '' : _owner ? 'Bạn là chủ sân.' : 'Bạn là nhân viên sân (không sửa giá/cài đặt).'}', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
      if (busy) const LinearProgressIndicator(),
      if (!busy && _venues.isEmpty) const Card(child: EmptyState(icon: Icons.storefront_outlined, message: 'Tài khoản này chưa quản lý sân nào. Tạo sân ở "Sân của tôi" (BTC) hoặc nhờ chủ sân thêm bạn làm nhân viên.')),
      if (v != null) ...[
        BannerCard(crest: TeamCrest(name: '${v['name']}', size: phone ? 52 : 64), title: '${v['name']}', subtitle: _owner ? 'Bạn là chủ sân' : 'Bạn là nhân viên sân',
          chips: [
            HeroChip(v['bookingEnabled'] == true ? 'Đang cho thuê' : 'Chưa cho thuê', icon: Icons.storefront_outlined),
            HeroChip(v['autoConfirm'] == true ? 'Tự động xác nhận' : 'Duyệt tay', icon: Icons.how_to_reg_outlined),
            if (v['acceptsVietQr'] == true) const HeroChip('Nhận VietQR', icon: Icons.qr_code_2),
          ],
          actions: [if (v['bookingEnabled'] == true) OutlinedButton.icon(style: heroOutlinedStyle(), onPressed: () => context.go('/venues/${v['id']}'), icon: const Icon(Icons.open_in_new), label: const Text('Trang khách xem'))],
          below: _venues.length < 2 ? null : DropdownButtonFormField<String>(initialValue: _venueId, isExpanded: true, decoration: const InputDecoration(labelText: 'Sân'),
            items: [for (final x in _venues) DropdownMenuItem(value: x['id'] as String, child: Text('${x['name']}', overflow: TextOverflow.ellipsis))],
            onChanged: busy ? null : (x) { setState(() { _venueId = x; _done = null; }); run(_loadTab); })),
        const SizedBox(height: Space.md),
        Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
          for (final e in rentalTabs.entries) if (e.key != 'settings' || _owner) ChoiceChip(showCheckmark: false, avatar: Icon(const {'queue': Icons.inbox_outlined, 'calendar': Icons.calendar_month_outlined, 'collect': Icons.payments_outlined, 'report': Icons.bar_chart, 'settings': Icons.tune}[e.key], size: 18), label: Text(e.key == 'collect' && _transfers.isNotEmpty ? '${e.value} (${_transfers.length})' : e.value), selected: _tab == e.key, onSelected: busy ? null : (_) => _go(e.key)),
        ]),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!, style: TextStyle(color: c.error)))),
        if (notice == null && _done != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_done!))),
        const SizedBox(height: Space.md),
        switch (_tab) { 'queue' => _queue(), 'calendar' => _calendar(), 'collect' => _collectTab(), 'report' => _reportTab(), _ => _settings() },
      ],
    ]));
  }

  // ---------- P22.04: queue ----------
  Widget _queue() {
    if (!busy && _requests.isEmpty) return const Card(child: EmptyState(keeper: true, icon: Icons.inbox_outlined, message: 'Không có yêu cầu nào đang chờ xác nhận.'));
    final series = {for (final b in _requests) if (b['seriesId'] != null) b['seriesId']: _requests.where((x) => x['seriesId'] == b['seriesId']).length};
    return Column(children: [
      for (final b in _requests) Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${b['pitchName']} · ${rangeLabel(b['startsAt'] as String, b['endsAt'] as String)}', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
          Text(formatVnd(b['totalAmount'] as num), style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        Text('${b['contactName']} · ${b['contactPhone']} · mã ${b['code']}${b['note'] != null ? ' · "${b['note']}"' : ''}'),
        Wrap(spacing: Space.xs, children: [
          StatusBadge('Trả lời trước ${dateTimeLabel(b['expiresAt'] as String)}', tone: BadgeTone.warning, icon: Icons.hourglass_top),
          if (b['seriesId'] != null) StatusBadge('Lịch cố định hằng tuần', tone: BadgeTone.info, icon: Icons.repeat),
        ]),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
          FilledButton.icon(onPressed: busy ? null : () => _act(() => _post(b, 'confirm'), 'Đã xác nhận ${b['code']}.'), icon: const Icon(Icons.check), label: Text('Xác nhận ${b['code']}')),
          OutlinedButton.icon(onPressed: busy ? null : () async { final r = await _reason('Từ chối ${b['code']}?', action: 'Từ chối', detail: 'Khách sẽ nhận thông báo kèm lý do.'); if (r != null) await _act(() => _post(b, 'reject', {'reason': r}), 'Đã từ chối ${b['code']}.'); }, icon: const Icon(Icons.block), label: const Text('Từ chối')),
          if (b['seriesId'] != null && (series[b['seriesId']] ?? 0) > 1) OutlinedButton.icon(onPressed: busy ? null : () => _act(() async {
            final r = (await auth.dio.post('bookings/series/${b['seriesId']}/confirm', data: {})).data as Map;
            final failed = (r['results'] as List).where((x) => x['ok'] != true).length; if (failed > 0) throw Exception('$failed buổi không xác nhận được');
          }, 'Đã xác nhận cả loạt.'), icon: const Icon(Icons.done_all), label: Text('Xác nhận cả loạt (${series[b['seriesId']]})')),
          TextButton(onPressed: () => context.go('/bookings/${b['id']}'), child: const Text('Chi tiết')),
        ]),
      ]))),
    ]);
  }

  // ---------- P22.04: calendar ----------
  Widget _calendar() {
    final v = _venue!; final pitches = (v['pitches'] as List).cast<Map>().where((p) => p['status'] == 'ACTIVE').toList();
    final dayHours = hoursOnDate(v, _date); // P22.12: the day's own hours (null = closed)
    final open = (dayHours?['openMinute'] as int?) ?? 0, close = (dayHours?['closeMinute'] as int?) ?? 0, step = v['slotMinutes'] as int;
    final live = _bookings.where((b) => !['EXPIRED', 'CANCELLED', 'REJECTED'].contains(b['status'])).toList();
    Widget nav = Wrap(spacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
      IconButton(tooltip: 'Trước', onPressed: busy ? null : () { _date = addDays(_date, _week ? -7 : -1); run(_loadTab); }, icon: const Icon(Icons.chevron_left)),
      Text(_week ? '${dayChipLabel(_date)} – ${dayChipLabel(addDays(_date, 6))}' : dayChipLabel(_date), style: const TextStyle(fontWeight: FontWeight.w700)),
      IconButton(tooltip: 'Sau', onPressed: busy ? null : () { _date = addDays(_date, _week ? 7 : 1); run(_loadTab); }, icon: const Icon(Icons.chevron_right)),
      TextButton(onPressed: busy ? null : () { _date = today(); run(_loadTab); }, child: const Text('Hôm nay')),
      SegmentedButton<bool>(showSelectedIcon: false, segments: const [ButtonSegment(value: false, label: Text('Ngày')), ButtonSegment(value: true, label: Text('Tuần'))], selected: {_week},
        onSelectionChanged: (s) { setState(() => _week = s.first); run(_loadTab); }),
      if (_owner && v['organizationId'] != null) OutlinedButton.icon(onPressed: busy ? null : () => _block(pitches), icon: const Icon(Icons.build_outlined), label: const Text('Khóa bảo trì')),
    ]);
    if (_week) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [nav, const SizedBox(height: Space.sm),
        for (var i = 0; i < 7; i++) ...() {
          final d = addDays(_date, i);
          final items = [
            for (final b in live.where((b) => ymd(DateTime.parse(b['startsAt'] as String)) == d)) (b['startsAt'] as String, ListTile(dense: true, leading: Icon(Icons.event, color: bookingTone(b['status']) == BadgeTone.success ? AppColors.success : AppColors.warning),
              title: Text('${b['pitchName']} · ${hhmm(DateTime.parse(b['startsAt'] as String))}–${hhmm(DateTime.parse(b['endsAt'] as String))} · ${b['contactName']}'),
              subtitle: Text('${bookingStatusLabels[b['status']] ?? b['status']} · ${b['code']} · ${formatVnd(b['totalAmount'] as num)}'), onTap: () => context.go('/bookings/${b['id']}'))),
            for (final o in _occupancy.where((o) => ymd(DateTime.parse(o['startsAt'] as String)) == d)) (o['startsAt'] as String, ListTile(dense: true, leading: Icon(o['kind'] == 'MATCH' ? Icons.sports_soccer : Icons.build),
              title: Text('${pitches.where((p) => p['id'] == o['pitchId']).firstOrNull?['name'] ?? ''} · ${hhmm(DateTime.parse(o['startsAt'] as String))}–${hhmm(DateTime.parse(o['endsAt'] as String))}'),
              subtitle: Text(o['kind'] == 'MATCH' ? 'Trận giải (chỉ đọc)' : 'Bảo trì'))),
          ]..sort((a, b) => a.$1.compareTo(b.$1));
          return [Text(dayChipLabel(d), style: Theme.of(context).textTheme.titleSmall), Card(child: items.isEmpty ? const ListTile(dense: true, title: Text('Trống')) : Column(children: [for (final x in items) x.$2]))];
        }(),
      ]);
    }
    final rows = [for (var m = open; m < close; m += step) m];
    Widget cell(Map p, int m) {
      final s = DateTime.parse(localIso(_date, m)); final e = s.add(Duration(minutes: step));
      bool hit(Map x) => x['pitchId'] == p['id'] && DateTime.parse(x['startsAt'] as String).isBefore(e) && DateTime.parse(x['endsAt'] as String).isAfter(s);
      final b = live.where(hit).firstOrNull; final o = _occupancy.where(hit).firstOrNull;
      final (String text, Color color, VoidCallback? tap) = b != null
        ? ('${b['contactName']}\n${bookingStatusLabels[b['status']] ?? b['status']}', b['status'] == 'REQUESTED' || b['status'] == 'HELD' ? AppColors.warning : AppColors.success, () => context.go('/bookings/${b['id']}'))
        : o != null ? (o['kind'] == 'MATCH' ? 'Trận giải' : 'Bảo trì', o['kind'] == 'MATCH' ? AppColors.accentFor('match') : Theme.of(context).colorScheme.outline, null)
        : ('', Theme.of(context).colorScheme.surfaceContainerHighest, null);
      return Semantics(label: '${p['name']} ${minuteLabel(m)}: ${text.isEmpty ? 'trống' : text.replaceAll('\n', ', ')}', button: tap != null, excludeSemantics: true, child: InkWell(onTap: tap, child: Container(
        width: 150, height: 52, margin: const EdgeInsets.all(2), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: text.isEmpty ? .35 : .22), borderRadius: BorderRadius.circular(8), border: text.isEmpty ? null : Border.all(color: color)),
        child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)))));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [nav, const SizedBox(height: Space.sm),
      Text('${dayHours == null ? 'Sân nghỉ ngày này' : 'Mở ${dayHoursLabel(dayHours)}'} · ${live.length} lượt đặt · ${_occupancy.where((o) => o['kind'] == 'MATCH').length} trận giải · ${_occupancy.where((o) => o['kind'] == 'MAINTENANCE').length} bảo trì'),
      const SizedBox(height: Space.xs),
      Card(child: SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(Space.sm), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [const SizedBox(width: 56), for (final p in pitches) SizedBox(width: 154, child: Text('${p['name']}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)))]),
        for (final m in rows) Row(children: [SizedBox(width: 56, child: Text(minuteLabel(m))), for (final p in pitches) cell(p, m)]),
      ]))),
    ]);
  }

  Future<void> _block(List<Map> pitches) async {
    String pitch = pitches.first['id'] as String;
    final f = await _form('Khóa bảo trì', [('date', 'Ngày (YYYY-MM-DD)', _date), ('from', 'Từ (HH:MM)', '06:00'), ('to', 'Đến (HH:MM)', '08:00'), ('reason', 'Lý do', 'Bảo trì mặt cỏ')], action: 'Khóa',
      header: StatefulBuilder(builder: (ctx, set) => DropdownButtonFormField<String>(initialValue: pitch, decoration: const InputDecoration(labelText: 'Sân con'),
        items: [for (final p in pitches) DropdownMenuItem(value: p['id'] as String, child: Text('${p['name']}'))], onChanged: (x) => set(() => pitch = x!))));
    if (f == null) return;
    int? mins(String s) { final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s); return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2]!); }
    final a = mins(f['from']!), b = mins(f['to']!);
    if (a == null || b == null || DateTime.tryParse(f['date']!) == null) { setState(() => notice = 'Ngày hoặc giờ chưa đúng định dạng.'); return; }
    await _act(() => auth.dio.post('organizations/${_venue!['organizationId']}/blocks', data: {'kind': 'PITCH', 'targetId': pitch, 'startsAt': localIso(f['date']!, a), 'endsAt': localIso(f['date']!, b), 'reason': f['reason'], 'hardness': 'HARD'}),
      'Đã khóa bảo trì. Bỏ khóa ở trang Lịch thi đấu → Tài nguyên.');
  }

  // ---------- P22.04: collect at the venue (DEMO) ----------
  Widget _collectTab() {
    final now = DateTime.now();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text(demoNotice),
      const SizedBox(height: Space.sm),
      if (_transfers.isNotEmpty) ...[
        const SectionHeader('Khách báo đã chuyển khoản'),
        for (final b in _transfers) Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${b['pitchName']} · ${rangeLabel(b['startsAt'] as String, b['endsAt'] as String)} · ${b['contactName']}', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: Space.sm),
          TransferClaim(booking: b, busy: busy,
            onReceived: () async { if (await confirmTransfer(context, b) && mounted) await _act(() => recordTransfer(auth.dio, b), 'Đã ghi nhận ${formatVnd(b['transferReport']['amount'] as num)} qua VietQR (${b['code']}).'); },
            onMissing: () async { final r = await _reason('Chưa thấy tiền của ${b['code']}?', detail: 'Khách sẽ thấy lý do này và có thể báo lại.', action: 'Báo khách'); if (r != null) await _act(() => auth.dio.post('bookings/${b['id']}/transfer-report/decline', data: {'reason': r}), 'Đã báo khách kiểm tra lại (${b['code']}).'); }),
          TextButton(onPressed: () => context.go('/bookings/${b['id']}'), child: const Text('Chi tiết')),
        ]))),
        const SectionHeader('Cần thu tại quầy'),
      ],
      if (!busy && _collect.isEmpty) const Card(child: EmptyState(icon: Icons.payments_outlined, message: 'Không có lượt nào cần thu hoặc chốt trong 7 ngày qua và hôm nay.')),
      for (final b in _collect.where((b) => b['transferReport'] == null)) Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${b['pitchName']} · ${rangeLabel(b['startsAt'] as String, b['endsAt'] as String)} · ${b['contactName']}', style: const TextStyle(fontWeight: FontWeight.w700)),
        Text('${bookingStatusLabels[b['status']] ?? b['status']} · tổng ${formatVnd(b['totalAmount'] as num)} · đã thu ${formatVnd((b['paymentSummary']?['netPaid'] as num?) ?? 0)} · còn ${formatVnd((b['paymentSummary']?['outstanding'] as num?) ?? 0)}'),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
          if (((b['paymentSummary']?['outstanding'] as num?) ?? 0) > 0) FilledButton.icon(onPressed: busy ? null : () => _act(() => auth.dio.post('bookings/${b['id']}/payments',
            data: {'kind': 'PAYMENT', 'amount': b['paymentSummary']['outstanding'], 'method': 'CASH', 'note': 'Thu tại quầy'}, options: Options(headers: {'Idempotency-Key': newIdempotencyKey()})), 'Đã ghi nhận thu ${formatVnd(b['paymentSummary']['outstanding'] as num)} (${b['code']}).'),
            icon: const Icon(Icons.payments_outlined), label: Text('Đã thu ${formatVnd(b['paymentSummary']['outstanding'] as num)}')),
          if (b['status'] == 'CONFIRMED' && DateTime.parse(b['startsAt'] as String).isBefore(now)) ...[
            OutlinedButton.icon(onPressed: busy ? null : () => _act(() => _post(b, 'complete'), 'Đã hoàn thành ${b['code']}.'), icon: const Icon(Icons.task_alt), label: const Text('Hoàn thành')),
            OutlinedButton.icon(onPressed: busy ? null : () => _act(() => _post(b, 'no-show'), 'Đã ghi khách không đến (${b['code']}).'), icon: const Icon(Icons.person_off_outlined), label: const Text('Khách không đến')),
          ],
          TextButton(onPressed: () => context.go('/bookings/${b['id']}'), child: const Text('Chi tiết / hoàn tiền')),
        ]),
      ]))),
    ]);
  }

  // ---------- P22.06: report (DEMO, no contacts) ----------
  Widget _reportTab() {
    final r = _report; final t = Theme.of(context).textTheme;
    void preset(int days) { _from = addDays(today(), -(days - 1)); _to = today(); run(_loadTab); }
    final venue = (r?['venues'] as List?)?.cast<Map>().where((x) => x['venueId'] == _venueId).firstOrNull;
    Widget bar(String label, num percent, String value) => Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Row(children: [
      SizedBox(width: 90, child: Text(label)), Expanded(child: LinearProgressIndicator(value: (percent / 100).clamp(0, 1).toDouble(), minHeight: 10, borderRadius: BorderRadius.circular(6))),
      SizedBox(width: 110, child: Text(value, textAlign: TextAlign.right))]));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const StatusBadge('DỮ LIỆU DEMO — không phải doanh thu thật', tone: BadgeTone.warning, icon: Icons.science_outlined),
      const SizedBox(height: Space.sm),
      Wrap(spacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ChoiceChip(label: const Text('7 ngày'), selected: _from == addDays(today(), -6) && _to == today(), onSelected: (_) => preset(7)),
        ChoiceChip(label: const Text('30 ngày'), selected: _from == addDays(today(), -29) && _to == today(), onSelected: (_) => preset(30)),
        // F5: no '→' in the label (its fallback glyph made the line taller than the chip and clipped it).
        ActionChip(avatar: const Icon(Icons.date_range, size: 18), tooltip: 'Chọn khoảng ngày', label: Text(reportRangeLabel(_from, _to)), onPressed: () async {
          final now = DateTime.now(); final p = await showDateRangePicker(context: context, firstDate: now.subtract(const Duration(days: 365)), lastDate: now.add(const Duration(days: 180)));
          if (p != null) { _from = ymd(p.start.add(const Duration(hours: 12))); _to = ymd(p.end.add(const Duration(hours: 12))); run(_loadTab); }
        }),
      ]),
      if (r != null) ...[
        const SizedBox(height: Space.sm),
        Text('Cụm sân bạn quản lý (${(r['venues'] as List).length} sân)', style: t.titleMedium),
        const SizedBox(height: Space.xs),
        CardGrid(minTileWidth: 200, children: [
          KpiTile(label: 'Lượt đặt', value: '${r['cluster']['bookings']}', icon: Icons.event_note),
          KpiTile(label: 'Lấp đầy', value: '${r['cluster']['utilisationPercent']}%', icon: Icons.donut_large),
          KpiTile(label: 'Đã thu (ghi tay)', value: formatVnd(r['cluster']['netRecordedPayments'] as num), icon: Icons.payments_outlined),
          KpiTile(label: 'Dự kiến (đã xác nhận)', value: formatVnd(r['cluster']['expectedRevenue'] as num), icon: Icons.trending_up),
          KpiTile(label: 'Phí hủy ghi nhận', value: formatVnd(r['cluster']['cancellationCharges'] as num), icon: Icons.event_busy),
          KpiTile(label: 'Không đến', value: '${r['cluster']['noShow']}', icon: Icons.person_off_outlined),
        ]),
        if (venue != null) ...[
          const SizedBox(height: Space.md),
          Text('${venue['name']}', style: t.titleMedium),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [for (final e in (venue['bookingsByStatus'] as Map).entries) StatusBadge('${bookingStatusLabels[e.key] ?? e.key}: ${e.value}', tone: bookingTone(e.key))]),
          const SizedBox(height: Space.sm),
          CardGrid(minTileWidth: 380, children: [
            Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Lấp đầy theo sân con', style: t.titleSmall), const SizedBox(height: Space.xs),
              for (final p in (venue['pitches'] as List).cast<Map>()) bar('${p['name']}', p['utilisationPercent'] as num, '${p['bookedHours']} giờ · ${p['utilisationPercent']}%'),
            ]))),
            Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Lấp đầy theo khung giờ', style: t.titleSmall), const SizedBox(height: Space.xs),
              if ((venue['hours'] as List).isEmpty) const Text('Chưa có giờ nào được đặt trong khoảng này.'),
              for (final h in (venue['hours'] as List).cast<Map>()) bar('${two(h['hour'] as int)}:00', h['utilisationPercent'] as num, '${h['bookedHours']} giờ · ${h['utilisationPercent']}%'),
            ]))),
          ]),
        ],
      ],
    ]);
  }

  // ---------- P22.05: settings (owner only) ----------
  Widget _settings() {
    final v = _venue!; final t = Theme.of(context).textTheme; final active = _rules.where((r) => r['active'] == true).toList();
    final policy = v['cancellationPolicy'] as Map?;
    final pitches = (v['pitches'] as List).cast<Map>().where((p) => p['status'] == 'ACTIVE').toList();
    Widget box(String title, List<Widget> children, {Widget? action}) => Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: Text(title, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))), ?action]), const SizedBox(height: Space.sm), ...children])));
    return CardGrid(minTileWidth: 420, children: [
      box('Cho thuê', [
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Cho thuê sân'), subtitle: Text(v['bookingEnabled'] == true ? 'Sân đang hiện ở trang Đặt sân. Tắt thì không nhận lượt mới; lượt đã xác nhận giữ nguyên.' : 'Bật để khách tìm thấy và gửi yêu cầu đặt sân.'),
          value: v['bookingEnabled'] == true, onChanged: busy ? null : (on) => on ? _enable() : _act(() => auth.dio.put('venue-ops/venues/${v['id']}/settings', data: {'bookingEnabled': false}), 'Đã tắt cho thuê.')),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Tự động xác nhận'), subtitle: const Text('Bật: yêu cầu gửi đến là có lịch ngay. Tắt: chủ sân/nhân viên duyệt tay.'),
          value: v['autoConfirm'] == true, onChanged: busy ? null : (on) => _act(() => auth.dio.put('venue-ops/venues/${v['id']}/settings', data: {'autoConfirm': on}), on ? 'Đã bật tự động xác nhận.' : 'Đã chuyển sang duyệt tay.')),
        Text('Giờ mở cửa: ${weeklyHoursSummary(v)} · ô ${v['slotMinutes']} phút'),
        for (final (i, h) in weeklyHoursOf(v).indexed) Row(children: [SizedBox(width: 90, child: Text(weekdayNames[i])), Text(dayHoursLabel(h), style: TextStyle(color: h == null ? Theme.of(context).colorScheme.error : null))]),
        Wrap(spacing: Space.xs, children: [
          TextButton.icon(onPressed: busy ? null : _weekly, icon: const Icon(Icons.calendar_view_week), label: const Text('Giờ theo từng ngày')),
          TextButton.icon(onPressed: busy ? null : _hours, icon: const Icon(Icons.schedule), label: const Text('Một giờ cho mọi ngày')),
        ]),
        const Text('Lượt đã đặt ngoài giờ mới vẫn giữ nguyên; chỉ lượt đặt mới/đổi giờ theo giờ mới.'),
      ]),
      box('Bảng giá', [
        if (active.isEmpty) const Text('Chưa có giá đang áp dụng.'),
        for (final r in active) ListTile(dense: true, contentPadding: EdgeInsets.zero,
          title: Text('${r['name']} · ${formatVnd(r['pricePerHour'] as num)}/giờ'),
          subtitle: Text('${(r['daysOfWeek'] as List).map((d) => _days[(d as int) - 1]).join(', ')} · ${minuteLabel(r['startMinute'] as int)}–${minuteLabel(r['endMinute'] as int)}${(r['minDurationMinutes'] as int) > 0 ? ' · từ ${r['minDurationMinutes']} phút' : ''} · ưu tiên ${r['priority']}'),
          trailing: TextButton(onPressed: busy ? null : () async { if (await confirmAction(context, 'Ngưng bảng giá ${r['name']}?', detail: 'Khách sẽ không đặt mới được các khung giờ dùng bảng giá này. Lượt đã đặt vẫn giữ nguyên.', action: 'Ngưng', danger: true) && mounted) await _act(() => auth.dio.delete('venue-ops/venues/${v['id']}/price-rules/${r['id']}'), 'Đã ngưng giá ${r['name']}.'); }, child: const Text('Ngưng'))),
        const Text('Giá không sửa ngược: lượt đã đặt giữ giá đã chốt. Muốn đổi giá thì thêm giá mới rồi ngưng giá cũ.'),
      ], action: TextButton.icon(onPressed: busy ? null : _addRule, icon: const Icon(Icons.add), label: const Text('Thêm giá'))),
      box('Xem trước giá (máy chủ tính)', [
        Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
          for (final p in pitches) for (final (h, d) in [(9, 60), (18, 60), (18, 120)]) ActionChip(label: Text('${p['name']} ${two(h)}:00 ${d ~/ 60}h ${dayChipLabel(addDays(today(), 1))}'),
            onPressed: busy ? null : () => run(() async { _quote = {'label': '${p['name']} ${two(h)}:00–${two(h + d ~/ 60)}:00 ${dayChipLabel(addDays(today(), 1))}',
              ...((await auth.dio.get('venue-ops/venues/${v['id']}/quote', queryParameters: {'pitchId': p['id'], 'startsAt': localIso(addDays(today(), 1), h * 60), 'endsAt': localIso(addDays(today(), 1), h * 60 + d)})).data as Map)}; })),
        ]),
        if (_quote != null) ...[
          const SizedBox(height: Space.sm),
          Text('${_quote!['label']}: ${formatVnd(_quote!['total'] as num)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final l in (_quote!['lines'] as List).cast<Map>()) Text('• ${hhmm(DateTime.parse(l['startsAt'] as String))}–${hhmm(DateTime.parse(l['endsAt'] as String))} ${l['ruleName']} (${formatVnd(l['unitPricePerHour'] as num)}/giờ) = ${formatVnd(l['amount'] as num)}'),
        ],
      ]),
      box('Nhận tiền', [
        const Text('Tại quầy: luôn bật. Nhân viên thu rồi bấm ghi nhận.'),
        const SizedBox(height: Space.xs),
        if (v['bankAccount'] is Map) ...[
          Text('VietQR: ${v['bankAccount']['bankName']} · ${v['bankAccount']['accountNumber']}', style: const TextStyle(fontWeight: FontWeight.w700)), Text('${v['bankAccount']['accountName']}'),
          const Text('Khách đã được xác nhận sẽ thấy mã QR có sẵn số tiền. Hệ thống không tự biết tiền về: sân kiểm tra tài khoản rồi bấm "Đã nhận tiền".'),
          TextButton.icon(onPressed: busy ? null : () async { if (await confirmAction(context, 'Tắt VietQR?', detail: 'Khách chỉ còn trả tại quầy. Khoản khách đã báo chuyển vẫn chờ sân kiểm tra.', action: 'Tắt', danger: true) && mounted) await _act(() => auth.dio.put('venue-ops/venues/${v['id']}/settings', data: {'bankAccount': null}), 'Đã tắt VietQR.'); }, icon: const Icon(Icons.link_off), label: const Text('Tắt VietQR')),
        ] else const Text('VietQR: chưa bật. Thêm tài khoản ngân hàng để khách quét mã chuyển khoản.'),
      ], action: TextButton.icon(onPressed: busy ? null : _bank, icon: const Icon(Icons.qr_code_2), label: Text(v['bankAccount'] is Map ? 'Đổi tài khoản' : 'Thêm tài khoản'))),
      box('Chính sách hủy / đổi giờ', [
        if (policy == null) const Text('Chưa công bố chính sách.') else ...[for (final l in policyLines(Map<String, dynamic>.from(policy))) Text('• $l'), Text('Phiên bản ${policy['version']}', style: t.bodySmall)],
        const Text('Lưu = công bố phiên bản mới; lượt đã đặt giữ chính sách lúc đặt.'),
      ], action: TextButton.icon(onPressed: busy ? null : () => _policy(policy), icon: const Icon(Icons.edit_outlined), label: const Text('Sửa'))),
      box('Nhân viên sân', [
        const Text('Nhân viên chỉ vận hành lượt đặt (xác nhận, thu tiền), không sửa giá/cài đặt/nhân viên, không có quyền giải đấu.'),
        if (_staff.isEmpty) const Text('Chưa có nhân viên.'),
        for (final s in _staff) ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('${s['name']}'), subtitle: Text('${s['email']} · ${s['role'] == 'VENUE_STAFF' ? 'Nhân viên' : 'Chủ sân (cũ)'}'),
          trailing: s['role'] == 'VENUE_STAFF' ? TextButton(onPressed: busy ? null : () async { if (await confirmAction(context, 'Gỡ nhân viên ${s['name']}?', detail: 'Người này sẽ không còn quyền quản lý lượt đặt của sân.', action: 'Gỡ', danger: true) && mounted) await _act(() => auth.dio.delete('venue-ops/venues/${v['id']}/staff/${s['id']}'), 'Đã gỡ ${s['name']}.'); }, child: const Text('Gỡ')) : null),
      ], action: TextButton.icon(onPressed: busy ? null : () async {
        final f = await _form('Thêm nhân viên', [('email', 'Email tài khoản đã đăng ký', '')], action: 'Thêm'); if (f == null) return;
        await _act(() => auth.dio.post('venue-ops/venues/${v['id']}/staff', data: {'email': f['email']}), 'Đã thêm ${f['email']}.');
      }, icon: const Icon(Icons.person_add_alt), label: const Text('Thêm'))),
    ]);
  }

  int? _hhmm(String s) { final m = RegExp(r'^(\d{1,2})(?::(\d{2}))?$').firstMatch(s.trim()); return m == null ? null : int.parse(m[1]!) * 60 + int.parse(m[2] ?? '0'); }

  Future<void> _hours() async {
    final v = _venue!;
    final f = await _form('Giờ mở cửa', [('open', 'Mở (HH:MM)', minuteLabel(v['openMinute'] as int)), ('close', 'Đóng (HH:MM, 24:00 = nửa đêm)', minuteLabel(v['closeMinute'] as int)), ('slot', 'Độ dài ô (30/60/90/120 phút)', '${v['slotMinutes']}')]);
    if (f == null) return;
    final open = _hhmm(f['open']!), close = _hhmm(f['close']!), slot = int.tryParse(f['slot']!);
    if (open == null || close == null || slot == null) { setState(() => notice = 'Giờ chưa đúng định dạng.'); return; }
    await _act(() => auth.dio.put('venue-ops/venues/${v['id']}/settings', data: {'openMinute': open, 'closeMinute': close, 'slotMinutes': slot}), 'Đã lưu giờ mở cửa.');
  }

  /// P22.12: hours per weekday; a switch per day closes it. The server checks every day fits the slot length.
  Future<void> _weekly() async {
    final v = _venue!; final days = weeklyHoursOf(v);
    final open = [for (final d in days) d != null];
    final from = [for (final d in days) TextEditingController(text: minuteLabel((d?['openMinute'] as int?) ?? (v['openMinute'] as int)))];
    final to = [for (final d in days) TextEditingController(text: minuteLabel((d?['closeMinute'] as int?) ?? (v['closeMinute'] as int)))];
    // Short visible label and narrow padding: on a phone each box is ~75 px and must still show "06:00" in full.
    InputDecoration hourField(String label, int i) => InputDecoration(label: Text(label, semanticsLabel: '$label ${weekdayNames[i]}'), contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14));
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(title: const Text('Giờ mở cửa theo ngày'), insetPadding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.lg),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        // P22.46: under 420 px the day switch sits above its two hour fields instead of squeezing them to ~68 px.
        for (var i = 0; i < 7; i++) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: MediaQuery.sizeOf(ctx).width < 420 ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(weekdayNames[i]), subtitle: open[i] ? null : const Text('Nghỉ'), value: open[i], onChanged: (x) => set(() => open[i] = x)),
          if (open[i]) Row(children: [Expanded(child: TextField(controller: from[i], decoration: hourField('Mở', i))), const SizedBox(width: Space.sm), Expanded(child: TextField(controller: to[i], decoration: hourField('Đóng', i)))]),
        ]) : Row(children: [
          SizedBox(width: 120, child: SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(weekdayNames[i]), value: open[i], onChanged: (x) => set(() => open[i] = x))),
          const SizedBox(width: Space.sm),
          if (open[i]) ...[
            Expanded(child: TextField(controller: from[i], decoration: hourField('Mở', i))), const SizedBox(width: Space.sm),
            Expanded(child: TextField(controller: to[i], decoration: hourField('Đóng', i))),
          ] else const Expanded(child: Text('Nghỉ')),
        ])),
        const SizedBox(height: Space.sm),
        Text('Giờ dạng HH:MM (24:00 = nửa đêm), khớp ô ${v['slotMinutes']} phút.'),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Đóng')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lưu'))])));
    final hours = <Map<String, int>?>[];
    for (var i = 0; i < 7; i++) {
      if (!open[i]) { hours.add(null); continue; }
      final a = _hhmm(from[i].text), b = _hhmm(to[i].text);
      if (ok == true && (a == null || b == null)) { setState(() => notice = '${weekdayNames[i]}: giờ chưa đúng định dạng.'); }
      hours.add(a == null || b == null ? null : {'openMinute': a, 'closeMinute': b});
    }
    disposeAfterRoute([...from, ...to]);
    if (ok != true || notice != null) return;
    await _act(() => auth.dio.put('venue-ops/venues/${v['id']}/settings', data: {'weeklyHours': hours}), 'Đã lưu giờ mở cửa theo ngày.');
  }

  Future<Map<String, dynamic>?> _ruleData({String name = 'Giá mặc định', String? from, String? to, String price = '300000', bool askName = true}) async {
    final days = {1, 2, 3, 4, 5, 6, 7};
    final f = await _form('Giá theo khung giờ', [if (askName) ('name', 'Tên (vd Giờ vàng)', name), ('from', 'Từ (HH:MM)', from ?? '06:00'), ('to', 'Đến (HH:MM)', to ?? '23:00'), ('price', 'Giá mỗi giờ (₫)', price), if (askName) ('priority', 'Ưu tiên (số lớn thắng khi trùng)', '0')],
      header: StatefulBuilder(builder: (ctx, set) => Wrap(spacing: 4, children: [for (var d = 1; d <= 7; d++) FilterChip(label: Text(_days[d - 1]), selected: days.contains(d), onSelected: (on) => set(() { on ? days.add(d) : days.remove(d); }))])));
    if (f == null) return null;
    final a = _hhmm(f['from']!), b = _hhmm(f['to']!), p = int.tryParse(f['price']!.replaceAll(RegExp(r'[.,\s]'), ''));
    if (a == null || b == null || p == null || days.isEmpty) { setState(() => notice = 'Giờ, giá hoặc ngày chưa hợp lệ.'); return null; }
    return {'name': askName ? f['name'] : name, 'daysOfWeek': (days.toList()..sort()), 'startMinute': a, 'endMinute': b, 'pricePerHour': p, if (askName) 'priority': int.tryParse(f['priority'] ?? '') ?? 0};
  }

  Future<void> _addRule() async {
    final d = await _ruleData(); if (d == null) return;
    await _act(() => auth.dio.post('venue-ops/venues/${_venue!['id']}/price-rules', data: d), 'Đã thêm giá ${d['name']}.');
  }

  /// First enable: opening hours + a default price (required) + the default 3-tier policy, published when switching on.
  Future<void> _enable() async {
    final v = _venue!; final hasRule = _rules.any((r) => r['active'] == true);
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Bật cho thuê sân'), content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('1. Giờ mở cửa: ${weeklyHoursSummary(v)} (đổi ở mục Cho thuê).'),
      Text(hasRule ? '2. Bảng giá: đã có ${_rules.where((r) => r['active'] == true).length} giá.' : '2. Bảng giá: chưa có — bước sau nhập giá mặc định (bắt buộc).'),
      Text(v['cancellationPolicy'] == null ? '3. Chính sách hủy: dùng mặc định (trước 24h miễn phí, 6–24h 50%, dưới 6h 100%; đổi giờ trước 12h, 1 lần).' : '3. Chính sách hủy: giữ phiên bản hiện tại.'),
      const SizedBox(height: Space.sm), const Text('Khách trả tại quầy; muốn nhận VietQR thì thêm tài khoản ngân hàng ở mục Cài đặt.'),
    ]), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Tiếp tục'))]));
    if (ok != true) return;
    Map<String, dynamic>? rule;
    if (!hasRule) { rule = await _ruleData(from: minuteLabel(v['openMinute'] as int), to: minuteLabel(v['closeMinute'] as int), askName: false); if (rule == null) return; }
    await _act(() async {
      if (rule != null) await auth.dio.post('venue-ops/venues/${v['id']}/price-rules', data: rule);
      await auth.dio.put('venue-ops/venues/${v['id']}/settings', data: {'bookingEnabled': true, if (v['cancellationPolicy'] == null) 'cancellationPolicy': defaultPolicy});
    }, 'Đã bật cho thuê. Sân hiện ở trang Đặt sân.');
  }

  /// P23.05: where VietQR transfers go. Owner only; a typo here sends customers' money elsewhere, so the form asks to compare.
  Future<void> _bank() async {
    final v = _venue!; final now = v['bankAccount'] as Map?; var bin = now?['bin'] as String?;
    final f = await _form('Tài khoản nhận VietQR', [('number', 'Số tài khoản', '${now?['accountNumber'] ?? ''}'), ('name', 'Tên chủ tài khoản', '${now?['accountName'] ?? ''}')],
      header: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('So kỹ với app ngân hàng: nhập sai là tiền của khách đi sang tài khoản khác.'),
        DropdownButtonFormField<String>(initialValue: bin, isExpanded: true, decoration: const InputDecoration(labelText: 'Ngân hàng'), items: [for (final b in _banks) DropdownMenuItem(value: b['bin'] as String, child: Text('${b['name']}'))], onChanged: (x) => bin = x),
      ]));
    if (f == null) return;
    if (bin == null || f['number']!.isEmpty || f['name']!.isEmpty) { setState(() => notice = 'Chọn ngân hàng, nhập số tài khoản và tên chủ tài khoản.'); return; }
    await _act(() => auth.dio.put('venue-ops/venues/${v['id']}/settings', data: {'bankAccount': {'bin': bin, 'accountNumber': f['number'], 'accountName': f['name']}}), 'Đã lưu tài khoản VietQR.');
  }

  Future<void> _policy(Map? current) async {
    final tiers = ((current?['tiers'] ?? defaultPolicy['tiers']) as List).cast<Map>();
    final f = await _form('Chính sách hủy / đổi giờ', [
      for (var i = 0; i < 3; i++) ...[('h$i', 'Bậc ${i + 1}: hủy trước ít nhất (giờ)${i == 2 ? ' — bậc cuối phải là 0' : ''}', '${i < tiers.length ? tiers[i]['minHoursBefore'] : 0}'), ('p$i', 'Bậc ${i + 1}: phí (%)', '${i < tiers.length ? tiers[i]['chargePercent'] : 100}')],
      ('rh', 'Đổi giờ: báo trước ít nhất (giờ)', '${current?['rescheduleMinHoursBefore'] ?? 12}'), ('rm', 'Số lần đổi giờ tối đa', '${current?['maxReschedules'] ?? 1}'),
    ], action: 'Công bố');
    if (f == null) return;
    final n = {for (final e in f.entries) e.key: int.tryParse(e.value)};
    if (n.values.any((x) => x == null)) { setState(() => notice = 'Các ô phải là số nguyên.'); return; }
    final list = <Map<String, int>>[];
    for (var i = 0; i < 3; i++) { if (!list.any((t) => t['minHoursBefore'] == n['h$i'])) list.add({'minHoursBefore': n['h$i']!, 'chargePercent': n['p$i']!}); }
    await _act(() => auth.dio.put('venue-ops/venues/${_venue!['id']}/settings', data: {'cancellationPolicy': {'tiers': list, 'rescheduleMinHoursBefore': n['rh'], 'maxReschedules': n['rm']}}), 'Đã công bố chính sách mới.');
  }
}
