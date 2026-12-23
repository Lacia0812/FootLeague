import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/ui/ui.dart';
import 'booking_models.dart';

const _shortDays = ['Thứ 2', 'Thứ 3', 'Thứ 4', 'Thứ 5', 'Thứ 6', 'Thứ 7', 'CN'];

bool closedBooking(Map b) => const {'CANCELLED', 'REJECTED', 'EXPIRED', 'NO_SHOW'}.contains(b['status']);
String durationLabel(int minutes) => minutes % 60 == 0 ? '${minutes ~/ 60} giờ' : minutes < 60 ? '$minutes phút' : '${minutes ~/ 60} giờ ${minutes % 60} phút';

/// White calendar leaf: weekday, day, month of the booking's venue-local date.
class DateStub extends StatelessWidget {
  const DateStub({super.key, required this.start, required this.end, this.closed = false, this.width = 72});
  final DateTime start, end; final bool closed; final double width;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final day = venueTime(start);
    return Semantics(label: rangeLabel(start.toIso8601String(), end.toIso8601String()), child: ExcludeSemantics(child: Container(width: width, clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(Radii.button)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(width: double.infinity, color: closed ? AppColors.muted : AppColors.brand, padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(_shortDays[day.weekday - 1], textAlign: TextAlign.center, style: t.labelMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w700))),
        const SizedBox(height: 4),
        Text(two(day.day), style: t.headlineMedium?.copyWith(color: AppColors.navy, fontWeight: FontWeight.w800, height: 1.1)),
        Text('Tháng ${day.month}', style: t.bodySmall?.copyWith(color: AppColors.muted)), const SizedBox(height: Space.xs),
      ]))));
  }
}

/// Coloured half of a ticket: calendar leaf, venue, hours, pitch. Used by the booking page and the booking form.
class TicketStub extends StatelessWidget {
  const TicketStub({super.key, required this.venueName, required this.pitchName, required this.start, required this.end, this.closed = false, this.status});
  final String venueName, pitchName; final DateTime start, end; final bool closed; final Widget? status;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    return TicketBackdrop(closed: closed, child: Padding(padding: EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, phone || status == null ? Space.lg : Space.xl), child: Row(children: [
      DateStub(start: start, end: end, closed: closed, width: phone ? 72 : 84), SizedBox(width: phone ? Space.md : Space.lg),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(venueName, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('${hhmm(start)} – ${hhmm(end)}', style: (phone ? t.headlineSmall : t.headlineMedium)?.copyWith(color: Colors.white, fontWeight: FontWeight.w800))),
        Text('$pitchName · ${durationLabel(end.difference(start).inMinutes)}', style: t.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: .85))),
        if (phone && status != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: status),
      ])),
      if (!phone && status != null) ...[const SizedBox(width: Space.md), status!],
    ])));
  }
}

/// One day of a day strip. [onDark] = drawn over a dark banner.
class DayTile extends StatelessWidget {
  const DayTile({super.key, required this.date, required this.selected, required this.onTap, this.onDark = false});
  final String date; final bool selected, onDark; final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final d = DateTime.parse('${date}T00:00:00Z');
    final name = date == today() ? 'Hôm nay' : _shortDays[d.weekday - 1];
    final fg = selected ? Colors.white : onDark ? Colors.white : c.onSurface; final soft = selected || onDark ? Colors.white.withValues(alpha: .85) : c.onSurfaceVariant;
    Widget line(String text, TextStyle? style) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, style: style));
    return Semantics(label: '$name ${two(d.day)}/${two(d.month)}', button: true, selected: selected, enabled: onTap != null, onTap: onTap, excludeSemantics: true, child: Material(
      color: selected ? AppColors.brand : onDark ? Colors.white.withValues(alpha: .12) : c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.button), side: BorderSide(color: selected ? AppColors.brand : onDark ? Colors.white.withValues(alpha: .28) : c.outlineVariant)),
      child: InkWell(borderRadius: BorderRadius.circular(Radii.button), onTap: onTap, child: SizedBox(width: 66, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 9), child: Column(mainAxisSize: MainAxisSize.min, children: [
        line(name, t.labelMedium?.copyWith(color: soft, fontWeight: FontWeight.w600)),
        line(two(d.day), t.titleLarge?.copyWith(color: fg, fontWeight: FontWeight.w800, height: 1.25)),
        line('Tháng ${d.month}', t.bodySmall?.copyWith(color: soft)),
      ]))))));
  }
}

/// Sideways strip of days with a calendar button at the end; a chosen day outside [days] comes first so it is always visible.
class DayStrip extends StatelessWidget {
  const DayStrip({super.key, required this.days, required this.selected, required this.onPick, required this.onCalendar, this.onDark = false});
  final List<String> days; final String selected; final ValueChanged<String>? onPick; final VoidCallback? onCalendar; final bool onDark;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme; final fg = onDark ? Colors.white : c.onSurface;
    return Row(children: [
      Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
        for (final d in [if (!days.contains(selected)) selected, ...days]) Padding(padding: const EdgeInsets.only(right: 8), child: DayTile(date: d, selected: d == selected, onDark: onDark, onTap: onPick == null ? null : () => onPick!(d))),
      ]))),
      const SizedBox(width: Space.xs),
      IconButton.outlined(tooltip: 'Chọn ngày khác', onPressed: onCalendar, icon: const Icon(Icons.calendar_month),
        style: IconButton.styleFrom(foregroundColor: fg, minimumSize: const Size(52, 52), side: BorderSide(color: onDark ? Colors.white.withValues(alpha: .5) : c.outlineVariant), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.button)))),
    ]);
  }
}

/// The booking as a match ticket: coloured stub (date, hours, pitch) above a perforated edge, then code / pitch / total and whatever the page adds.
class BookingTicket extends StatelessWidget {
  const BookingTicket({super.key, required this.b, required this.status, required this.children});
  final Map b; final Widget status; final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final stub = TicketStub(venueName: '${b['venueName']}', pitchName: '${b['pitchName']}', start: DateTime.parse(b['startsAt'] as String), end: DateTime.parse(b['endsAt'] as String), closed: closedBooking(b), status: status);
    Widget fact(String label, Widget value) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [Text(label, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)), value]);
    final facts = [
      fact('Mã đặt sân', Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: Text('${b['code']}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: .5))),
        IconButton(tooltip: 'Chép mã đặt sân', visualDensity: VisualDensity.compact, icon: const Icon(Icons.copy, size: 16), onPressed: () async {
          await Clipboard.setData(ClipboardData(text: '${b['code']}'));
          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã chép mã đặt sân'), duration: Duration(seconds: 2)));
        }),
      ])),
      fact('Cách trả', Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(b['acceptsVietQr'] == true ? 'Tại quầy hoặc VietQR' : 'Tại quầy', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)))),
      fact('Tổng tiền', Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(formatVnd(b['totalAmount'] as num), style: (phone ? t.titleMedium : t.titleLarge)?.copyWith(color: c.primary, fontWeight: FontWeight.w800)))),
    ];
    return Card(clipBehavior: Clip.antiAlias, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      stub,
      const _Perforation(),
      Padding(padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: phone ? Space.sm : Space.xl, runSpacing: Space.xs, children: phone ? [facts[0], facts[2], facts[1]] : facts)),
        const SizedBox(height: Space.md),
        ...children,
      ])),
    ]));
  }
}

class _Perforation extends StatelessWidget {
  const _Perforation();
  @override
  Widget build(BuildContext context) => SizedBox(height: 28, child: CustomPaint(painter: _PerforationPainter(Theme.of(context).scaffoldBackgroundColor, Theme.of(context).colorScheme.outlineVariant)));
}
class _PerforationPainter extends CustomPainter {
  const _PerforationPainter(this.page, this.line);
  final Color page, line;
  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2; final dash = Paint()..color = line..strokeWidth = 1.5;
    for (var x = 20.0; x < size.width - 20; x += 10) { canvas.drawLine(Offset(x, y), Offset(x + 5, y), dash); }
    for (final x in [0.0, size.width]) { canvas..drawCircle(Offset(x, y), 10, Paint()..color = page)..drawCircle(Offset(x, y), 10, Paint()..color = line..style = PaintingStyle.stroke); }
  }
  @override
  bool shouldRepaint(_PerforationPainter old) => old.page != page || old.line != line;
}

/// Section card with an accent icon in front of its title.
class DetailCard extends StatelessWidget {
  const DetailCard({super.key, required this.icon, required this.color, required this.title, this.note, required this.children});
  final IconData icon; final Color color; final String title; final String? note; final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [IconTile(icon: icon, color: color, size: 40), const SizedBox(width: Space.md), Expanded(child: Text(title, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)))]),
      const SizedBox(height: Space.md),
      ...children,
      if (note != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text(note!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))),
    ])));
  }
}

/// Cancellation tiers as rows, cheapest first. [now] = the percent the server quotes for cancelling right now (marks that tier).
class PolicyTiers extends StatelessWidget {
  const PolicyTiers({super.key, required this.policy, this.now, this.startsAt});
  final Map policy; final int? now; final DateTime? startsAt;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final tiers = [...(policy['tiers'] as List? ?? const [])].cast<Map>()..sort((x, y) => (y['minHoursBefore'] as int).compareTo(x['minHoursBefore'] as int));
    final left = startsAt?.difference(DateTime.now()).inMinutes; final current = left == null || now == null ? null : tiers.where((x) => left >= (x['minHoursBefore'] as int) * 60).firstOrNull;
    final min = policy['rescheduleMinHoursBefore'], max = policy['maxReschedules'];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, x) in tiers.indexed) Builder(builder: (context) {
        final h = x['minHoursBefore'] as int, pct = x['chargePercent'] as int; final here = identical(x, current) && pct == now;
        final when = h > 0 ? 'Hủy trước $h giờ' : i > 0 ? 'Hủy trong ${tiers[i - 1]['minHoursBefore']} giờ cuối' : 'Hủy bất kỳ lúc nào';
        return Container(margin: const EdgeInsets.only(bottom: Space.xs), padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: here ? c.primary.withValues(alpha: .07) : c.onSurface.withValues(alpha: .04), border: Border.all(color: here ? c.primary : Colors.transparent)),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(when), if (here) Text('Đang áp dụng lúc này', style: t.bodySmall?.copyWith(color: c.primary, fontWeight: FontWeight.w700))])),
            const SizedBox(width: Space.sm),
            StatusBadge(pct == 0 ? 'Miễn phí' : 'Phí $pct%', tone: pct == 0 ? BadgeTone.success : pct >= 100 ? BadgeTone.danger : BadgeTone.warning),
          ]));
      }),
      if (min != null && max != null) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.edit_calendar, size: 18, color: c.onSurfaceVariant), const SizedBox(width: Space.sm),
        Expanded(child: Text(max == 0 ? 'Không cho đổi giờ.' : 'Đổi giờ trước ít nhất $min giờ, tối đa $max lần.'))])),
    ]);
  }
}

/// Status history on a vertical rail, oldest first; the last step is the current one.
class HistoryRail extends StatelessWidget {
  const HistoryRail({super.key, required this.history, required this.iconOf});
  final List<Map> history; final IconData Function(Object?) iconOf;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Column(children: [for (final (i, h) in history.indexed) Builder(builder: (context) {
      final last = i == history.length - 1;
      return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 36, child: Column(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(shape: BoxShape.circle, color: last ? c.primary : c.primary.withValues(alpha: .10)), child: Icon(iconOf(h['to']), size: 18, color: last ? c.onPrimary : c.primary)),
          if (!last) Expanded(child: Container(width: 2, color: c.outlineVariant)),
        ])),
        const SizedBox(width: Space.md),
        Expanded(child: Padding(padding: EdgeInsets.only(top: 6, bottom: last ? 0 : Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(h['from'] == h['to'] ? 'Đổi giờ / cập nhật' : bookingStatusLabels[h['to']] ?? '${h['to']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          Text('${dateTimeLabel(h['at'] as String)} · ${h['actorRole'] == 'SYSTEM' ? 'Hệ thống' : h['actorRole'] == 'VENUE' ? 'Chủ sân' : 'Khách'}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          if (h['reason'] != null) Text(reasonLabel(h['reason']), style: t.bodySmall),
        ]))),
      ]));
    })]);
  }
}

/// Reasons the server writes itself are English; people's own reasons pass through unchanged.
const _reasonVi = {
  'Hold created': 'Khách giữ chỗ', 'Request sent to the venue': 'Khách gửi yêu cầu cho sân', 'Confirmed by venue': 'Sân đã nhận lịch', 'Auto-confirmed (venue setting)': 'Sân bật tự động xác nhận',
  'Marked completed': 'Đã đá xong', 'Customer did not show up': 'Khách không đến', 'Hold expired': 'Hết thời gian giữ chỗ', 'Venue did not confirm in time': 'Sân không xác nhận kịp hạn',
  'Hold expired before the request was sent': 'Hết thời gian giữ chỗ trước khi gửi yêu cầu', 'Venue did not confirm before the decision deadline': 'Sân không xác nhận kịp hạn', 'Rescheduled': 'Đổi giờ',
};
String reasonLabel(Object? reason) => _reasonVi['$reason'] ?? '$reason';
