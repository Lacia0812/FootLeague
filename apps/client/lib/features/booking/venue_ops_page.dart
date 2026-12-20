import 'package:flutter/material.dart';
import '../../shared/ui/states.dart';
import '../../shared/ui/labels.dart';
import '../../shared/ui/dialogs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../teams/teams_pages.dart' show ApiPage;
import 'booking_models.dart';
import '../../shared/ui/page_bar.dart';

/// EX-02/05: venue owner / staff workspace: operating calendar of one day, quick confirm / reject, and the aggregate (DEMO) report.
/// Visible only through the dashboard entry for accounts with a venue role or organization organizers; the server scopes every call.
class VenueOpsPage extends ConsumerStatefulWidget {
  const VenueOpsPage({super.key});
  @override
  ConsumerState<VenueOpsPage> createState() => _VenueOpsPageState();
}

class _VenueOpsPageState extends ConsumerState<VenueOpsPage> with ApiPage {
  List<dynamic> _venues = [], _bookings = [], _occupancy = [];
  String? _venueId;
  String _date = today();
  Map<String, dynamic>? _report;
  late String _from = addDays(today(), -6), _to = today();

  @override
  void initState() { super.initState(); Future.microtask(() => run(_loadVenues)); }

  Future<void> _loadVenues() async {
    _venues = ((await auth.dio.get('venue-ops/venues')).data as Map)['venues'] as List;
    _venueId ??= _venues.isEmpty ? null : (_venues.first as Map)['id'] as String;
    await _loadCalendar();
  }
  Future<void> _loadCalendar() async {
    if (_venueId == null) return;
    final r = (await auth.dio.get('venue-ops/venues/$_venueId/calendar', queryParameters: {'date': _date, 'days': 1})).data as Map;
    _bookings = r['bookings'] as List; _occupancy = r['occupancy'] as List;
  }
  Future<void> _loadReport() async { _report = Map<String, dynamic>.from((await auth.dio.get('venue-ops/report', queryParameters: {'from': _from, 'to': _to})).data as Map); }
  Future<void> _quick(Map b, String path, [Map<String, dynamic> data = const {}]) => run(() async {
    await auth.dio.post('bookings/${b['id']}/$path', data: {...data, 'expectedVersion': b['version']}); await _loadCalendar();
  });

  @override
  Widget build(BuildContext context) {
    final venue = _venues.cast<Map>().where((v) => v['id'] == _venueId).firstOrNull;
    return Scaffold(
      appBar: PageBar(maxWidth: 852, title: const Text('Vận hành sân'), leading: BackButton(onPressed: () => context.go('/dashboard'))),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: ListView(padding: const EdgeInsets.all(24), children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Semantics(liveRegion: true, child: NoticeBanner(notice!)),
        if (!busy && _venues.isEmpty) const Text('Tài khoản này chưa được gán sân nào để vận hành.'),
        if (_venues.isNotEmpty) ...[
          // P22.46: venue picker on its own line, date navigation below, so neither is squeezed on a 360 px phone.
          DropdownButton<String>(isExpanded: true, value: _venueId, items: [for (final v in _venues.cast<Map>()) DropdownMenuItem(value: v['id'] as String, child: Text('${v['name']} (${v['role'] == 'OWNER' ? 'Chủ sân' : 'Nhân viên'})'))],
              onChanged: busy ? null : (v) => run(() async { _venueId = v; await _loadCalendar(); })),
          Row(children: [
            IconButton(tooltip: 'Ngày trước', onPressed: busy ? null : () => run(() async { _date = addDays(_date, -1); await _loadCalendar(); }), icon: const Icon(Icons.chevron_left)),
            Expanded(child: Text(ymdLabel(_date), textAlign: TextAlign.center)), IconButton(tooltip: 'Ngày sau', onPressed: busy ? null : () => run(() async { _date = addDays(_date, 1); await _loadCalendar(); }), icon: const Icon(Icons.chevron_right)),
            IconButton(tooltip: 'Tải lại', onPressed: busy ? null : () => run(_loadCalendar), icon: const Icon(Icons.refresh)),
          ]),
          if (venue != null) Text(venue['bookingEnabled'] == true ? 'Đang mở đặt sân • chính sách phiên bản ${venue['cancellationPolicy']?['version'] ?? '-'}' : 'Chưa mở đặt sân. Vào Cho thuê sân → chọn sân để thêm bảng giá, công bố chính sách hủy/đổi rồi bật Mở đặt sân.'),
          const SizedBox(height: 8),
          Text('Lịch trong ngày', style: Theme.of(context).textTheme.titleLarge),
          if (_bookings.isEmpty && _occupancy.isEmpty && !busy) const Text('Không có đặt sân, trận hay bảo trì trong ngày.'),
          for (final o in _occupancy.cast<Map>()) ListTile(dense: true, leading: Icon(o['kind'] == 'MATCH' ? Icons.sports_soccer : Icons.build), title: Text(o['kind'] == 'MATCH' ? 'Trận đấu giải' : 'Bảo trì'), subtitle: Text(rangeLabel(o['startsAt'] as String, o['endsAt'] as String))),
          for (final b in _bookings.cast<Map>()) Card(child: ListTile(
            title: Text('${b['pitchName']} • ${rangeLabel(b['startsAt'] as String, b['endsAt'] as String)}'),
            subtitle: Text('${bookingStatusLabels[b['status']] ?? b['status']} • ${b['contactName']} ${b['contactPhone']} • ${formatVnd(b['totalAmount'] as num)} • ${b['code']}'),
            isThreeLine: false, onTap: () => context.go('/bookings/${b['id']}'),
            trailing: b['status'] == 'HELD' ? Wrap(spacing: 4, children: [
              IconButton(tooltip: 'Xác nhận', onPressed: busy ? null : () => _quick(b, 'confirm'), icon: const Icon(Icons.check_circle_outline)),
              IconButton(tooltip: 'Từ chối', onPressed: busy ? null : () async { final reason = await askReason(context, 'Từ chối yêu cầu đặt sân?', detail: 'Khách sẽ nhận thông báo kèm lý do này.', action: 'Từ chối'); if (reason != null && mounted) await _quick(b, 'reject', {'reason': reason}); }, icon: const Icon(Icons.cancel_outlined)),
            ]) : const Icon(Icons.chevron_right),
          )),
          const Divider(height: 32),
          Text('Báo cáo tổng hợp cụm sân (DỮ LIỆU DEMO)', style: Theme.of(context).textTheme.titleLarge),
          const Text(demoNotice),
          Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
            SizedBox(width: 160, child: TextFormField(initialValue: _from, decoration: const InputDecoration(labelText: 'Từ ngày'), onChanged: (v) => _from = v.trim())),
            SizedBox(width: 160, child: TextFormField(initialValue: _to, decoration: const InputDecoration(labelText: 'Đến ngày'), onChanged: (v) => _to = v.trim())),
            FilledButton(onPressed: busy ? null : () => run(_loadReport), child: const Text('Xem báo cáo')),
          ]),
          if (_report != null) ...[
            const SizedBox(height: 8), _ReportTable(_report!),
          ],
        ],
      ]))),
    );
  }
}

class _ReportTable extends StatelessWidget {
  const _ReportTable(this.report);
  final Map<String, dynamic> report;
  @override
  Widget build(BuildContext context) {
    final c = report['cluster'] as Map;
    final rows = <(String, String)>[
      ('Số lượt đặt', '${c['bookings']}'), ('Đã xác nhận / hoàn thành', '${c['confirmed']} / ${c['completed']}'), ('Hủy / không đến', '${c['cancelled']} / ${c['noShow']}'),
      ('Giờ đã đặt / sức chứa', '${c['bookedHours']} / ${c['capacityHours']} giờ'), ('Tỷ lệ lấp đầy', '${c['utilisationPercent']}%'),
      ('Doanh thu mô phỏng (đã hoàn thành)', formatVnd(c['simulatedRevenue'] as num)), ('Doanh thu dự kiến (đã xác nhận)', formatVnd(c['expectedRevenue'] as num)),
      ('Phí hủy ghi nhận', formatVnd(c['cancellationCharges'] as num)), ('Thu ròng đã ghi nhận tay', formatVnd(c['netRecordedPayments'] as num)),
    ];
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Báo cáo ${ymdLabel(report['range']['from'])} → ${ymdLabel(report['range']['to'])} (${report['range']['days']} ngày, số liệu mô phỏng)', style: Theme.of(context).textTheme.titleSmall),
      for (final r in rows) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: Text(r.$1)), const SizedBox(width: 12), Text(r.$2, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600))])),
    ])));
  }
}
