import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/network/api_client.dart';
import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import '../auth/auth_repository.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import 'booking_models.dart';

const _weekdays = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];
/// "2027-03-01" → "T2 01/03" (venue-local calendar date, no timezone math needed).
String dayChipLabel(String date) { final d = DateTime.parse('${date}T00:00:00Z'); return '${_weekdays[d.weekday - 1]} ${two(d.day)}/${two(d.month)}'; }
String minuteLabel(int m) => '${two(m ~/ 60)}:${two(m % 60)}';
/// Price presets of the search page (URL minPrice/maxPrice). The server keeps a venue when one of its active price rules falls in the range.
const pricePresets = <(String, String?, String?)>[('Mọi mức giá', null, null), ('Đến 400k/giờ', null, '400000'), ('400k – 600k/giờ', '400000', '600000'), ('Trên 600k/giờ', '600001', null)];
String compactVnd(num v) => v >= 1000000 ? '${(v / 1000000).toStringAsFixed(v % 1000000 == 0 ? 0 : 1)}tr' : v >= 1000 ? '${(v / 1000).round()}k' : '${v.round()}';

/// Colours of the slot grid; every state also has a text label (never colour alone).
({Color bg, Color fg, Color border}) slotColors(BuildContext context, String status, {bool selected = false}) {
  final c = Theme.of(context).colorScheme; final dark = Theme.of(context).brightness == Brightness.dark;
  Color tint(Color x, double a) => Color.alphaBlend(x.withValues(alpha: a), c.surface);
  // Selected = solid green with a check mark: clearly "my choice among the free (green) cells", never confused with the red "Đã đặt".
  if (selected) return (bg: AppColors.success, fg: Colors.white, border: AppColors.success);
  return switch (status) {
    'AVAILABLE' => (bg: tint(AppColors.success, dark ? .22 : .10), fg: dark ? Colors.white : AppColors.success, border: AppColors.success.withValues(alpha: .45)),
    'HELD' => (bg: tint(AppColors.amber, dark ? .25 : .18), fg: c.onSurface, border: Colors.transparent),
    'BOOKED' => (bg: tint(AppColors.brand, dark ? .25 : .12), fg: c.onSurface, border: Colors.transparent),
    'MATCH' => (bg: tint(AppColors.sky, dark ? .25 : .14), fg: c.onSurface, border: Colors.transparent),
    'MAINTENANCE' => (bg: tint(AppColors.muted, dark ? .30 : .16), fg: c.onSurface, border: Colors.transparent),
    _ => (bg: c.surfaceContainerHighest.withValues(alpha: .5), fg: c.onSurfaceVariant, border: Colors.transparent),
  };
}
/// Short text inside a grid cell.
String slotCellText(Slot s) => switch (s.status) { 'AVAILABLE' => s.price == null ? 'Trống' : compactVnd(s.price!), 'HELD' => 'Đang giữ', 'BOOKED' => 'Đã đặt', 'MATCH' => 'Trận giải', 'MAINTENANCE' => 'Bảo trì', 'PAST' => 'Đã qua', _ => 'Chưa có giá' };

Set<String> _amenitiesOf(Map<String, String> q) => (q['amenity'] ?? '').split(',').where((a) => a.isNotEmpty).toSet();

/// Filters switched on besides area and date: a label and the URL change that removes each one.
List<({String label, Map<String, String?> clear})> activeVenueFilters(Map<String, String> q) {
  final amenities = _amenitiesOf(q); final min = num.tryParse(q['minPrice'] ?? ''), max = num.tryParse(q['maxPrice'] ?? '');
  final preset = pricePresets.where((p) => p.$2 == q['minPrice'] && p.$3 == q['maxPrice']).firstOrNull;
  return [
    if (min != null || max != null) (label: preset?.$1 ?? (max == null ? 'Từ ${compactVnd(min!)}/giờ' : min == null ? 'Đến ${compactVnd(max)}/giờ' : '${compactVnd(min)} – ${compactVnd(max)}/giờ'), clear: const {'minPrice': null, 'maxPrice': null}),
    for (final a in amenities) (label: a, clear: {'amenity': ({...amenities}..remove(a)).join(',')}),
    if (q['available'] == '1') (label: 'Còn khung trống', clear: const {'available': null}),
  ];
}

/// EX-01: find a venue by area / date / price / amenities. Filters live in the URL (Back, refresh and deep links keep them).
/// Availability is read live on every load (date defaults to today); this page never shows a stored copy of the slot grid.
class VenuesPage extends ConsumerStatefulWidget {
  const VenuesPage({super.key, this.query = const {}});
  final Map<String, String> query;
  @override
  ConsumerState<VenuesPage> createState() => _VenuesPageState();
}

class _VenuesPageState extends ConsumerState<VenuesPage> {
  late final _area = TextEditingController(text: widget.query['area']);
  List<Map> _venues = [];
  final Set<String> _amenities = {};
  bool _loading = true;
  String? _error;
  String get _date => widget.query['date'] ?? today();

  @override
  void initState() { super.initState(); _load(); }
  @override
  void didUpdateWidget(covariant VenuesPage old) { super.didUpdateWidget(old); if (old.query.toString() != widget.query.toString()) _load(); }
  @override
  void dispose() { _area.dispose(); super.dispose(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final r = await ref.read(apiClientProvider).get('public/venues', queryParameters: {...widget.query, 'date': _date});
      if (!mounted) return;
      setState(() {
        _venues = ((r.data as Map)['venues'] as List).cast<Map>();
        for (final v in _venues) { _amenities.addAll((v['amenities'] as List).cast<String>()); }
      });
    } on DioException catch (e) {
      if (mounted) setState(() { _error = e.response?.statusCode == 422 ? 'Bộ lọc chưa hợp lệ. Hãy chọn lại ngày hoặc mức giá.' : 'Không tải được danh sách sân. Kiểm tra kết nối và thử lại.'; });
    } finally { if (mounted) setState(() { _loading = false; }); }
  }

  /// Rewrite the URL with one filter changed (null/empty removes it).
  void _set(Map<String, String?> changes) {
    final next = {...widget.query, 'area': _area.text.trim()};
    changes.forEach((k, v) { if (v == null || v.isEmpty) { next.remove(k); } else { next[k] = v; } });
    next.removeWhere((_, v) => v.isEmpty);
    if (next['available'] == '1' && next['date'] == null) next['date'] = _date;
    context.go(Uri(path: '/venues', queryParameters: next.isEmpty ? null : next).toString());
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 180)), initialDate: DateTime.parse(_date).isBefore(now) ? now : DateTime.parse(_date), helpText: 'Chọn ngày đá');
    if (picked != null) _set({'date': '${picked.year}-${two(picked.month)}-${two(picked.day)}'});
  }

  /// Price, amenities and "only with free slots": inline on wide screens, inside the bottom sheet on phones.
  Widget _options(Map<String, String> q, void Function(Map<String, String?>) set) {
    final t = Theme.of(context).textTheme;
    final selected = _amenitiesOf(q); final preset = pricePresets.indexWhere((p) => p.$2 == q['minPrice'] && p.$3 == q['maxPrice']);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text('Mức giá', style: t.labelLarge),
      const SizedBox(height: Space.xs),
      Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
        for (final (i, p) in pricePresets.indexed) ChoiceChip(label: Text(p.$1), selected: preset == i, onSelected: (_) => set({'minPrice': p.$2, 'maxPrice': p.$3})),
      ]),
      if (_amenities.isNotEmpty) ...[
        const SizedBox(height: Space.md),
        Text('Tiện ích', style: t.labelLarge),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
          for (final a in (_amenities.toList()..sort())) FilterChip(label: Text(a), selected: selected.contains(a), onSelected: (on) {
            final next = {...selected}; on ? next.add(a) : next.remove(a); set({'amenity': next.join(',')});
          }),
        ]),
      ],
      const SizedBox(height: Space.sm),
      SwitchListTile(contentPadding: EdgeInsets.zero, value: q['available'] == '1', title: const Text('Chỉ hiện sân còn khung trống trong ngày'),
        onChanged: (on) => set({'available': on ? '1' : null})),
    ]);
  }

  /// Phone filters: nothing changes until "Xem kết quả", so the list is not reloaded for every tap.
  Future<void> _openFilters() async {
    const keys = ['minPrice', 'maxPrice', 'amenity', 'available'];
    final draft = {for (final k in keys) if (widget.query[k] != null) k: widget.query[k]!};
    final apply = await showModalBottomSheet<bool>(context: context, useRootNavigator: true, useSafeArea: true, isScrollControlled: true, showDragHandle: true,
      builder: (sheet) => StatefulBuilder(builder: (sheet, update) => SingleChildScrollView(padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Semantics(header: true, child: Text('Bộ lọc', style: Theme.of(sheet).textTheme.titleLarge)), const SizedBox(height: Space.md),
        _options(draft, (changes) => update(() => changes.forEach((k, v) { if (v == null || v.isEmpty) { draft.remove(k); } else { draft[k] = v; } }))),
        const SizedBox(height: Space.md),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: draft.isEmpty ? null : () => update(draft.clear), child: const Text('Xóa lọc'))), const SizedBox(width: Space.md),
          Expanded(child: FilledButton(onPressed: () => Navigator.pop(sheet, true), child: const Text('Xem kết quả'))),
        ]),
      ]))));
    if (apply == true && mounted) _set({for (final k in keys) k: draft[k]});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final q = widget.query; final days = [for (var i = 0; i < 7; i++) addDays(today(), i)];
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final dayChips = [
      if (!days.contains(_date)) ChoiceChip(label: Text(dayChipLabel(_date)), selected: true, onSelected: (_) {}),
      for (final (i, d) in days.indexed) ChoiceChip(label: Text(i == 0 ? 'Hôm nay' : i == 1 ? 'Ngày mai' : dayChipLabel(d)), selected: _date == d, onSelected: (_) => _set({'date': d})),
    ];
    final active = activeVenueFilters(q);
    return Scaffold(
      appBar: PageBar(maxWidth: 1100, title: const Text('Đặt sân'), leading: BackButton(onPressed: () => goBack(context, ref.read(authRepositoryProvider).user == null ? '/seasons' : '/dashboard')), actions: [
        OutlinedButton.icon(onPressed: () => context.go('/bookings'), icon: const Icon(Icons.receipt_long_outlined), label: const Text('Lịch đặt của tôi')),
        if (phone) const SizedBox(width: Space.sm),
      ]),
      body: PageBody(maxWidth: 1100, children: [
      if (!phone) Padding(padding: const EdgeInsets.only(bottom: Space.md), child: Text('Tìm sân trống theo khu vực, ngày và mức giá. Thanh toán tại sân.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
      Card(child: Padding(padding: EdgeInsets.all(phone ? Space.md : Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppSearchField(controller: _area, label: 'Khu vực, tên sân hoặc địa chỉ', onSubmitted: (_) => _set({})),
        const SizedBox(height: Space.md),
        if (phone) ...[
          Row(children: [
            Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [for (final chip in dayChips) Padding(padding: const EdgeInsets.only(right: Space.xs), child: chip)]))),
            const SizedBox(width: Space.sm),
            IconButton.outlined(tooltip: 'Chọn ngày khác', onPressed: _pickDate, icon: const Icon(Icons.calendar_month)),
          ]),
          const SizedBox(height: Space.sm),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(onPressed: _openFilters, icon: const Icon(Icons.tune, size: 18), label: Text(active.isEmpty ? 'Bộ lọc' : 'Bộ lọc (${active.length})')),
            for (final f in active) InputChip(label: Text(f.label), deleteButtonTooltipMessage: 'Bỏ lọc ${f.label}', onDeleted: () => _set(f.clear)),
          ]),
        ] else ...[
          Text('Ngày', style: t.labelLarge),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [...dayChips, ActionChip(avatar: const Icon(Icons.calendar_month, size: 18), label: const Text('Chọn ngày khác'), onPressed: _pickDate)]),
          const SizedBox(height: Space.md),
          _options(q, _set),
        ],
      ]))),
      if (_loading) const Padding(padding: EdgeInsets.only(top: Space.sm), child: LinearProgressIndicator()),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: c.error)))),
      SectionHeader(_loading ? 'Đang tìm…' : '${_venues.length} sân', subtitle: 'Khung trống tính cho ${_date == today() ? 'hôm nay' : dayChipLabel(_date)}${phone ? ' · thanh toán tại sân' : ''}'),
      if (!_loading && _error == null && _venues.isEmpty) Card(child: EmptyState(keeper: true, icon: Icons.stadium_outlined, message: 'Chưa có sân nào mở đặt phù hợp bộ lọc.',
        action: OutlinedButton(onPressed: () { _area.clear(); context.go('/venues'); }, child: const Text('Xóa bộ lọc')))),
      if (_venues.isNotEmpty) CardGrid(minTileWidth: 320, children: [for (final v in _venues) _VenueCard(v: v, date: _date)]),
    ]));
  }
}

class _VenueCard extends StatelessWidget {
  const _VenueCard({required this.v, required this.date});
  final Map v; final String date;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final free = v['availableSlots'] as int?; final from = v['fromPricePerHour'] as num; final to = v['toPricePerHour'] as num;
    final amenities = (v['amenities'] as List).cast<String>();
    void open() => context.go(Uri(path: '/venues/${v['id']}', queryParameters: {'date': date}).toString());
    return Card(clipBehavior: Clip.antiAlias, child: InkWell(onTap: open, child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        TeamCrest(name: '${v['name']}', size: 48), const SizedBox(width: Space.md),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${v['name']}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
          Text([if (v['area'] != null) v['area'], if (v['address'] != null) v['address']].join(' · '), style: t.bodySmall?.copyWith(color: c.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
        ])),
      ]),
      const SizedBox(height: Space.md),
      Text(from == to ? '${formatVnd(from)}/giờ' : '${formatVnd(from)} – ${formatVnd(to)}/giờ', style: t.titleSmall?.copyWith(color: c.primary, fontWeight: FontWeight.w700)),
      const SizedBox(height: Space.sm),
      Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
        StatusBadge('${v['pitchCount']} sân con', icon: Icons.grid_view),
        if (v['openMinute'] is int && v['closeMinute'] is int) StatusBadge(dayHoursLabel(hoursOnDate(v, date)) == 'Nghỉ' ? 'Nghỉ ngày này' : 'Mở ${dayHoursLabel(hoursOnDate(v, date))}', icon: Icons.schedule, tone: hoursOnDate(v, date) == null ? BadgeTone.warning : BadgeTone.neutral),
        if (free != null) StatusBadge(free > 0 ? 'Còn $free khung giờ trống' : 'Hết khung trống', tone: free > 0 ? BadgeTone.success : BadgeTone.warning),
      ]),
      if (amenities.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text(amenities.take(4).join(' · '), style: t.bodySmall?.copyWith(color: c.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis)),
      const SizedBox(height: Space.md),
      Align(alignment: Alignment.centerRight, child: FilledButton.tonalIcon(onPressed: open, icon: const Icon(Icons.event_available), label: const Text('Xem lịch trống'))),
    ]))));
  }
}

/// EX-01/02: venue detail with the live slot grid of one day (rows = time, columns = pitches) and the hold form.
/// The price shown for a selection is an estimate; the server computes and snapshots the real price at hold time.
class VenueDetailPage extends ConsumerStatefulWidget {
  const VenueDetailPage({super.key, required this.venueId, this.date, this.reschedule, this.pitch});
  final String venueId;
  final String? date;
  /// P22.03: when set, the grid picks a new time for this booking on [pitch] instead of starting a new booking.
  final String? reschedule, pitch;
  @override
  ConsumerState<VenueDetailPage> createState() => _VenueDetailPageState();
}

class _VenueDetailPageState extends ConsumerState<VenueDetailPage> {
  Map<String, dynamic>? _venue;
  List<Map> _pitches = [];
  bool _busy = true;
  String? _notice, _pitchId;
  int? _anchor;
  SlotRange? _range;
  DateTime? _loadedAt;
  final _name = TextEditingController(), _phone = TextEditingController(), _note = TextEditingController();
  late String _date = widget.date ?? today();
  String? _idempotencyKey;
  Map? _moving; // the booking being rescheduled (P22.03)
  bool _weekly = false; int _weeks = 4; // P22.10

  @override
  void initState() { super.initState(); Future.microtask(_load); }
  @override
  void dispose() { _name.dispose(); _phone.dispose(); _note.dispose(); super.dispose(); }

  Future<void> _load({bool keepNotice = false}) async {
    setState(() { _busy = true; if (!keepNotice) _notice = null; _anchor = null; _range = null; _pitchId = null; });
    try {
      final dio = ref.read(apiClientProvider);
      final venue = (await dio.get('public/venues/${widget.venueId}')).data as Map;
      final slots = (await dio.get('public/venues/${widget.venueId}/slots', queryParameters: {'date': _date})).data as Map;
      if (widget.reschedule != null && _moving == null) {
        final auth = ref.read(authRepositoryProvider); await auth.restore();
        _moving = (await auth.dio.get('bookings/${widget.reschedule}')).data as Map;
      }
      var pitches = (slots['pitches'] as List).cast<Map>();
      if (widget.pitch != null) pitches = pitches.where((p) => p['id'] == widget.pitch).toList();
      if (mounted) setState(() { _venue = Map<String, dynamic>.from(venue); _pitches = pitches; _loadedAt = DateTime.now(); });
    } on DioException catch (e) {
      if (mounted) setState(() { _notice = e.response?.statusCode == 404 ? 'Sân này không mở đặt hoặc không tồn tại.' : apiMessage(e); });
    } finally { if (mounted) setState(() { _busy = false; }); }
  }

  void _goDate(String d) { setState(() => _date = d); _load(); }

  void _tap(String pitchId, List<Slot> slots, int i) {
    setState(() {
      _notice = null;
      if (_pitchId != pitchId || _anchor == null) { _pitchId = pitchId; _anchor = i; _range = selectRange(slots, i, i); return; }
      final range = selectRange(slots, _anchor!, i);
      if (range == null) { _anchor = i; _range = selectRange(slots, i, i); _notice = 'Chỉ chọn được các khung giờ trống liền nhau trên cùng một sân, tối đa 4 giờ.'; } else { _range = range; _anchor = null; }
    });
  }

  Future<void> _hold() async {
    final range = _range; final pitchId = _pitchId; if (range == null || pitchId == null) return;
    final auth = ref.read(authRepositoryProvider);
    setState(() { _busy = true; _notice = null; });
    try {
      await auth.restore();
      if (auth.user == null) { if (mounted) context.go('/login'); return; }
      _idempotencyKey ??= newIdempotencyKey();
      if (_weekly) { await _series(auth, range, pitchId); return; }
      final r0 = await auth.dio.post('bookings', data: {
        'venueId': widget.venueId, 'pitchId': pitchId, 'startsAt': range.start.toUtc().toIso8601String(), 'endsAt': range.end.toUtc().toIso8601String(),
        'contactName': _name.text.trim(), 'contactPhone': _phone.text.trim(), if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
      }, options: Options(headers: {'Idempotency-Key': _idempotencyKey}));
      _idempotencyKey = null;
      final held = r0.data as Map;
      // P22.02: holding is only the first step; send the request to the venue straight away. If that fails the booking stays HELD and
      // its page offers "Gửi yêu cầu" again before the hold runs out.
      try { await auth.dio.post('bookings/${held['id']}/submit', data: {'expectedVersion': held['version']}); } on DioException catch (_) {}
      if (mounted) context.go('/bookings/${held['id']}');
    } on DioException catch (e) {
      if (!mounted) return;
      if (e.response?.statusCode == 409) {
        _idempotencyKey = null;
        final empty = e.response?.data is Map && (e.response!.data as Map)['code'] == 'SERIES_EMPTY';
        setState(() => _notice = empty ? 'Không tuần nào trong loạt còn trống. Hãy chọn giờ hoặc sân khác.' : 'Khung giờ này vừa có người giữ hoặc đặt. Lịch trống đã được tải lại, hãy chọn khung khác.');
        await _load(keepNotice: true);
      } else { setState(() { _notice = apiMessage(e); }); }
    } finally { if (mounted) setState(() { _busy = false; }); }
  }

  /// P22.10: same pitch and time every week; the server creates each week as its own request and reports the weeks it skipped.
  Future<void> _series(AuthRepository auth, SlotRange range, String pitchId) async {
    final r = (await auth.dio.post('bookings/series', data: {
      'venueId': widget.venueId, 'pitchId': pitchId, 'startsAt': range.start.toUtc().toIso8601String(), 'endsAt': range.end.toUtc().toIso8601String(), 'weeks': _weeks,
      'contactName': _name.text.trim(), 'contactPhone': _phone.text.trim(), if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
    }, options: Options(headers: {'Idempotency-Key': _idempotencyKey}))).data as Map;
    _idempotencyKey = null;
    if (!mounted) return;
    final created = (r['bookings'] as List).cast<Map>(); final skipped = (r['skipped'] as List).cast<Map>();
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(title: Text('Đã gửi ${created.length}/$_weeks buổi'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final b in created) Text('✓ ${rangeLabel(b['startsAt'] as String, b['endsAt'] as String)} · ${formatVnd(b['totalAmount'] as num)} · ${bookingStatusLabels[b['status']] ?? b['status']}'),
      for (final x in skipped) Text('✗ ${dayChipLabel(x['date'] as String)}: ${switch (x['code']) { 'SLOT_TAKEN' => x['conflict'] == 'MATCH' ? 'trùng trận giải' : x['conflict'] == 'MAINTENANCE' ? 'sân bảo trì' : 'đã có người đặt', 'NO_PRICE_RULE' => 'chưa có giá', 'REQUEST_LIMIT' => 'quá số yêu cầu đang chờ', 'OUTSIDE_OPENING_HOURS' => 'ngoài giờ mở cửa', _ => 'không đặt được' }}'),
      const SizedBox(height: Space.sm), const Text('Mỗi buổi là một lượt đặt riêng; hủy từng buổi hoặc cả loạt trong trang chi tiết. Thanh toán tại sân mỗi buổi.'),
    ])), actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Xem lượt đặt'))]));
    if (mounted) context.go('/bookings/${created.first['id']}');
  }

  Future<void> _moveTo() async {
    final range = _range; final b = _moving; if (range == null || b == null) return;
    final reason = TextEditingController(text: 'Khách đổi giờ');
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(scrollable: true, title: const Text('Đổi sang giờ này?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Từ ${rangeLabel(b['startsAt'] as String, b['endsAt'] as String)}'),
        Text('Sang ${hhmm(range.start)} – ${hhmm(range.end)} ${dayChipLabel(_date)} (ước tính ${formatVnd(range.estimate)})'),
        const Text('Giá được máy chủ tính lại theo bảng giá hiện hành.'),
        const SizedBox(height: Space.md),
        TextField(controller: reason, maxLength: 300, decoration: const InputDecoration(labelText: 'Lý do')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Đóng')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Đổi giờ'))]));
    final why = reason.text.trim(); disposeAfterRoute([reason]);
    if (ok != true) return;
    if (why.length < 3) { setState(() => _notice = 'Lý do cần ít nhất 3 ký tự.'); return; }
    final auth = ref.read(authRepositoryProvider);
    setState(() { _busy = true; _notice = null; });
    try {
      await auth.dio.post('bookings/${b['id']}/reschedule', data: {'startsAt': range.start.toUtc().toIso8601String(), 'endsAt': range.end.toUtc().toIso8601String(), 'reason': why, 'expectedVersion': b['version']});
      if (mounted) context.go('/bookings/${b['id']}');
    } on DioException catch (e) {
      if (!mounted) return;
      final code = (e.response?.data is Map) ? (e.response!.data as Map)['code'] : null;
      if (e.response?.statusCode == 409 && (code == 'SLOT_TAKEN' || code == 'VERSION_CONFLICT')) {
        _moving = null;
        setState(() => _notice = code == 'SLOT_TAKEN' ? 'Khung giờ mới vừa có người giữ hoặc đặt. Lịch đã được tải lại.' : 'Lượt đặt vừa thay đổi ở nơi khác. Đã tải lại, hãy chọn lại.');
        await _load(keepNotice: true);
      } else { setState(() { _notice = apiMessage(e); }); }
    } finally { if (mounted) setState(() { _busy = false; }); }
  }

  String? get _pitchName => _pitches.where((p) => p['id'] == _pitchId).map((p) => '${p['name']}').firstOrNull;

  @override
  Widget build(BuildContext context) {
    final v = _venue; final user = ref.watch(authRepositoryProvider).user;
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    if (user != null && _name.text.isEmpty) _name.text = user['displayName'] as String? ?? '';
    final days = [for (var i = 0; i < 14; i++) addDays(today(), i)];
    return Scaffold(
      appBar: PageBar(maxWidth: 1100, title: const Text('Lịch sân'), leading: BackButton(onPressed: () => goBack(context, '/venues'))),
      bottomNavigationBar: _range == null || v == null ? null : _SelectionBar(
        title: '${_pitchName ?? ''} · ${hhmm(_range!.start)} – ${hhmm(_range!.end)} · ${dayChipLabel(_date)}',
        subtitle: 'Ước tính ${formatVnd(_range!.estimate)} · giá chính thức do máy chủ tính khi giữ chỗ',
        onClear: () => setState(() { _range = null; _anchor = null; _pitchId = null; }),
        child: _moving != null
          ? FilledButton(onPressed: _busy ? null : _moveTo, child: const Text('Đổi sang giờ này'))
          : FilledButton(onPressed: _busy ? null : _openForm, child: const Text('Đặt khung giờ này'))),
      body: PageBody(maxWidth: 1100, children: [
        if (v == null && _busy) const LinearProgressIndicator(),
        if (v == null && _notice != null) Card(child: EmptyState(icon: Icons.stadium_outlined, message: _notice!, action: OutlinedButton(onPressed: () => context.go('/venues'), child: const Text('Về danh sách sân')))),
        if (v != null) ...[
          _VenueHeader(v: v),
          if (_moving != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Card(color: AppColors.warning.withValues(alpha: .10), child: ListTile(
            leading: const Icon(Icons.edit_calendar),
            title: Text('Đang đổi giờ lượt ${_moving!['code']} · ${_moving!['pitchName']}'),
            subtitle: Text('Giờ hiện tại: ${rangeLabel(_moving!['startsAt'] as String, _moving!['endsAt'] as String)}. Chọn khung trống mới trên cùng sân con (khung hiện tại hiển thị là đã đặt).'),
            trailing: TextButton(onPressed: () => context.go('/bookings/${_moving!['id']}'), child: const Text('Hủy đổi giờ')),
          ))),
          SectionHeader('Lịch trống', subtitle: 'Chọn ô trống đầu tiên rồi ô cuối cùng (cùng một sân, liền nhau). Lịch đọc trực tiếp từ máy chủ${_loadedAt == null ? '' : ' · cập nhật ${two(_loadedAt!.hour)}:${two(_loadedAt!.minute)}:${two(_loadedAt!.second)}'}.',
            action: IconButton(tooltip: 'Tải lại lịch trống', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh))),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            for (final d in days) Padding(padding: const EdgeInsets.only(right: Space.xs), child: ChoiceChip(
              label: Text(d == today() ? 'Hôm nay' : dayChipLabel(d)), selected: _date == d, onSelected: _busy ? null : (_) => _goDate(d))),
            if (!days.contains(_date)) Padding(padding: const EdgeInsets.only(right: Space.xs), child: ChoiceChip(label: Text(dayChipLabel(_date)), selected: true, onSelected: (_) {})),
            ActionChip(avatar: const Icon(Icons.calendar_month, size: 18), label: const Text('Chọn ngày'), onPressed: _busy ? null : () async {
              final now = DateTime.now();
              final picked = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 180)), initialDate: now, helpText: 'Chọn ngày đá');
              if (picked != null) _goDate('${picked.year}-${two(picked.month)}-${two(picked.day)}');
            }),
          ])),
          const SizedBox(height: Space.sm),
          const _Legend(),
          if (_busy) const Padding(padding: EdgeInsets.only(top: Space.sm), child: LinearProgressIndicator()),
          if (_notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_notice!, style: TextStyle(color: c.error)))),
          const SizedBox(height: Space.sm),
          if (!_busy && _pitches.isNotEmpty && v['weeklyHours'] is List && hoursOnDate(v, _date) == null) Card(child: EmptyState(icon: Icons.bedtime_outlined, message: 'Sân nghỉ ${dayChipLabel(_date)}. Chọn ngày khác.'))
          else if (_pitches.isEmpty && !_busy) const Card(child: EmptyState(icon: Icons.event_busy, message: 'Sân chưa có sân con nào mở đặt.'))
          else Card(child: Padding(padding: const EdgeInsets.all(Space.sm), child: _SlotGrid(pitches: _pitches, pitchId: _pitchId, range: _range, busy: _busy, onTap: _tap))),
          if (_range == null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text('Chưa chọn khung giờ.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
          const SizedBox(height: Space.lg),
          CardGrid(minTileWidth: 360, children: [
            if (!sameHoursEveryDay(v)) Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Giờ mở cửa', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: Space.sm),
              for (final (i, h) in weeklyHoursOf(v).indexed) Row(children: [Expanded(child: Text(weekdayNames[i])), Text(dayHoursLabel(h), style: TextStyle(fontWeight: FontWeight.w600, color: h == null ? c.error : null))]),
            ]))),
            Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Bảng giá', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: Space.sm),
              for (final r in (v['priceRules'] as List).cast<Map>()) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Row(children: [
                Expanded(child: Text([
                  '${r['name']}',
                  if (r['daysOfWeek'] is List) (r['daysOfWeek'] as List).map((d) => _weekdays[(d as int) - 1]).join(', '),
                  if (r['startMinute'] is int && r['endMinute'] is int) '${minuteLabel(r['startMinute'] as int)}–${minuteLabel(r['endMinute'] as int)}',
                ].join(' · ') + ((r['minDurationMinutes'] as int? ?? 0) > 0 ? ' (từ ${r['minDurationMinutes']} phút)' : ''))),
                Text('${formatVnd(r['pricePerHour'] as num)}/giờ', style: const TextStyle(fontWeight: FontWeight.w600)),
              ])),
            ]))),
            Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Chính sách hủy / đổi giờ', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: Space.sm),
              for (final line in policyLines(Map<String, dynamic>.from(v['cancellationPolicy'] as Map))) Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Text('• $line')),
            ]))),
          ]),
        ],
      ]),
    );
  }

  /// Contact details + hold, in a sheet so the grid stays in view on phones. P22.02 reworks this step (request + owner approval).
  Future<void> _openForm() async {
    final v = _venue!; final user = ref.read(authRepositoryProvider).user;
    var checked = false; // F2: show field errors after the first press, keep the sheet open until they are fixed
    await showModalBottomSheet<void>(context: context, useRootNavigator: true, useSafeArea: true, isScrollControlled: true, showDragHandle: true, // root: above the floating assistant button
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) => Padding(
      padding: EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, MediaQuery.of(ctx).viewInsets.bottom + Space.lg),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${v['name']} · ${_pitchName ?? ''}', style: Theme.of(ctx).textTheme.titleLarge),
        Text('${hhmm(_range!.start)} – ${hhmm(_range!.end)} ${dayChipLabel(_date)} (${_range!.duration.inMinutes} phút)'),
        Text('Ước tính ${formatVnd(_range!.estimate)} — giá chính thức do máy chủ tính và chốt khi giữ chỗ.'),
        const SizedBox(height: Space.sm),
        const StatusBadge('Thanh toán tại sân', tone: BadgeTone.info, icon: Icons.payments_outlined),
        const SizedBox(height: Space.sm),
        TextField(controller: _name, onChanged: (_) { if (checked) setSheet(() {}); }, decoration: InputDecoration(labelText: 'Người liên hệ', errorText: checked ? contactNameError(_name.text) : null)),
        TextField(controller: _phone, keyboardType: TextInputType.phone, onChanged: (_) { if (checked) setSheet(() {}); },
          decoration: InputDecoration(labelText: 'Số điện thoại', hintText: 'VD 0911 000 111', errorText: checked ? contactPhoneError(_phone.text) : null)),
        TextField(controller: _note, decoration: const InputDecoration(labelText: 'Ghi chú (không bắt buộc)')),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _weekly, onChanged: (on) => setSheet(() => _weekly = on),
          title: const Text('Đặt cố định hằng tuần'), subtitle: Text(_weekly ? 'Cùng sân, cùng giờ mỗi ${dayChipLabel(_date).split(' ').first} trong $_weeks tuần' : 'Lặp lại khung giờ này mỗi tuần (tối đa 12 tuần)')),
        if (_weekly) DropdownButtonFormField<int>(initialValue: _weeks, decoration: const InputDecoration(labelText: 'Số tuần'),
          items: [for (var w = 2; w <= 12; w++) DropdownMenuItem(value: w, child: Text('$w tuần'))], onChanged: (w) => setSheet(() => _weeks = w!)),
        const SizedBox(height: Space.md),
        SizedBox(width: double.infinity, child: FilledButton(onPressed: _busy ? null : () {
            if (user != null && (contactNameError(_name.text) != null || contactPhoneError(_phone.text) != null)) { setSheet(() => checked = true); return; }
            Navigator.pop(ctx); _hold(); },
          child: Text(user == null ? 'Đăng nhập để gửi yêu cầu' : _weekly ? 'Gửi yêu cầu $_weeks tuần' : 'Gửi yêu cầu đặt sân'))),
        const SizedBox(height: Space.xs),
        Text(v['autoConfirm'] == true ? 'Sân này tự động xác nhận: gửi xong là có lịch. Thanh toán tại sân khi đến đá.'
          : 'Chủ sân sẽ xác nhận hoặc từ chối; khung giờ được giữ cho bạn trong lúc chờ. Thanh toán tại sân khi đến đá.'),
      ]),
    )));
  }
}

class _VenueHeader extends StatelessWidget {
  const _VenueHeader({required this.v});
  final Map v;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final amenities = (v['amenities'] as List).cast<String>();
    return Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TeamCrest(name: '${v['name']}', size: 56), const SizedBox(width: Space.md),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${v['name']}', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          Text([if (v['area'] != null) v['area'], if (v['address'] != null) v['address']].join(' · '), style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
            const StatusBadge('Thanh toán tại sân', tone: BadgeTone.info, icon: Icons.payments_outlined),
            if (v['openMinute'] is int && v['closeMinute'] is int) StatusBadge('Mở ${weeklyHoursSummary(v)}', icon: Icons.schedule),
            if (v['contactPhone'] != null) StatusBadge('ĐT ${v['contactPhone']}', icon: Icons.phone_outlined),
          ]),
        ])),
      ]),
      if ((v['description'] as String?)?.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: Space.md), child: Text('${v['description']}')),
      if (amenities.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [for (final a in amenities) Chip(label: Text(a), visualDensity: VisualDensity.compact)])),
    ])));
  }
}

class _Legend extends StatelessWidget {
  const _Legend();
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Wrap(spacing: Space.md, runSpacing: Space.xs, children: [
      for (final s in const ['AVAILABLE', 'HELD', 'BOOKED', 'MATCH', 'MAINTENANCE', 'PAST']) Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 14, height: 14, decoration: BoxDecoration(color: slotColors(context, s).bg, border: Border.all(color: slotColors(context, s).border == Colors.transparent ? Theme.of(context).colorScheme.outlineVariant : slotColors(context, s).border), borderRadius: BorderRadius.circular(4))),
        const SizedBox(width: 6), Text(slotStatusLabels[s]!, style: t.bodySmall),
      ]),
    ]);
  }
}

/// Rows = start times, columns = pitches (all pitches of a venue share the venue's slot length and opening hours).
/// Scrolls sideways when the pitches do not fit (phones with many pitches).
class _SlotGrid extends StatelessWidget {
  const _SlotGrid({required this.pitches, required this.pitchId, required this.range, required this.busy, required this.onTap});
  final List<Map> pitches; final String? pitchId; final SlotRange? range; final bool busy;
  final void Function(String pitchId, List<Slot> slots, int i) onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final cols = [for (final p in pitches) (id: '${p['id']}', name: '${p['name']}', slots: [for (final s in (p['slots'] as List).cast<Map>()) Slot.fromJson(Map<String, dynamic>.from(s))])];
    final rows = cols.fold<int>(0, (n, col) => col.slots.length > n ? col.slots.length : n);
    const timeW = 58.0, cellH = 44.0;
    return LayoutBuilder(builder: (context, box) {
      final cellW = ((box.maxWidth - timeW) / cols.length).clamp(96.0, 220.0);
      final width = timeW + cellW * cols.length;
      Widget grid = Column(children: [
        Row(children: [
          const SizedBox(width: timeW),
          for (final col in cols) SizedBox(width: cellW, child: Padding(padding: const EdgeInsets.symmetric(vertical: Space.sm), child: Text(col.name, textAlign: TextAlign.center, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)))),
        ]),
        for (var i = 0; i < rows; i++) Row(children: [
          SizedBox(width: timeW, height: cellH, child: Align(alignment: Alignment.centerLeft, child: Text(
            hhmm(cols.firstWhere((col) => col.slots.length > i).slots[i].start), style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)))),
          for (final col in cols) SizedBox(width: cellW, height: cellH, child: i >= col.slots.length ? const SizedBox() : Padding(padding: const EdgeInsets.all(2), child: _SlotCell(
            key: ValueKey('slot-${col.id}-$i'), pitchName: col.name, slot: col.slots[i],
            selected: pitchId == col.id && range != null && !col.slots[i].start.isBefore(range!.start) && col.slots[i].end.compareTo(range!.end) <= 0,
            onTap: col.slots[i].available && !busy ? () => onTap(col.id, col.slots, i) : null))),
        ]),
      ]);
      if (width > box.maxWidth) grid = SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: width, child: grid));
      return grid;
    });
  }
}

class _SlotCell extends StatelessWidget {
  const _SlotCell({super.key, required this.pitchName, required this.slot, required this.selected, required this.onTap});
  final String pitchName; final Slot slot; final bool selected; final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final k = slotColors(context, slot.status, selected: selected);
    final label = '$pitchName ${hhmm(slot.start)}–${hhmm(slot.end)}: ${selected ? 'đã chọn' : slotStatusLabels[slot.status] ?? slot.status}${slot.price != null ? ', ${formatVnd(slot.price!)}' : ''}';
    return Semantics(label: label, button: slot.available, selected: selected, enabled: onTap != null, excludeSemantics: true, child: Material(
      color: k.bg, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: k.border)),
      child: InkWell(borderRadius: BorderRadius.circular(8), onTap: onTap, child: Center(child: Text(selected ? '✓ ${slotCellText(slot)}' : slotCellText(slot),
        style: TextStyle(color: k.fg, fontWeight: slot.available || selected ? FontWeight.w700 : FontWeight.w400, fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis)))));
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.title, required this.subtitle, required this.onClear, required this.child});
  final String title, subtitle; final VoidCallback onClear; final Widget child;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final info = Row(children: [
      IconButton(tooltip: 'Bỏ chọn', onPressed: onClear, icon: const Icon(Icons.close)),
      Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
        Text(subtitle, style: t.bodySmall, maxLines: 2, overflow: TextOverflow.ellipsis),
      ])),
      if (!phone) ...[const SizedBox(width: Space.sm), child],
    ]);
    // Right: room for the floating assistant button. Phone: button on its own row, so the chosen time and price are not cut.
    return Material(elevation: 8, child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, 88, Space.sm),
      child: !phone ? info : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [info, const SizedBox(height: Space.xs), child]))));
  }
}
