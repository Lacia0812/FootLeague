import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../shared/ui/ui.dart';
import 'booking_models.dart';

/// P23.05, customer side: pay at the counter or scan the VietQR code the server built for exactly what is still owed.
/// Pressing "Tôi đã chuyển khoản" only tells the venue to check; the booking counts as paid when the venue records the money.
class PayCard extends StatefulWidget {
  const PayCard({super.key, required this.booking, required this.busy, required this.onReport});
  final Map booking; final bool busy; final VoidCallback onReport;
  @override
  State<PayCard> createState() => _PayCardState();
}

class _PayCardState extends State<PayCard> {
  bool _qr = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final b = widget.booking;
    final qr = b['vietQr'] as Map?; final report = b['transferReport'] as Map?; final owed = (b['paymentSummary']?['outstanding'] as num?) ?? 0; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    return Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const IconTile(icon: Icons.account_balance_wallet_outlined, color: AppColors.brand, size: 44), const SizedBox(width: Space.md),
        Expanded(child: Text('Thanh toán', style: (phone ? t.titleMedium : t.titleLarge)?.copyWith(fontWeight: FontWeight.w700))),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('Còn phải trả', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          Text(formatVnd(owed), style: t.titleLarge?.copyWith(color: c.primary, fontWeight: FontWeight.w800)),
        ]),
      ]),
      const SizedBox(height: Space.md),
      if (report != null) _Progress(report: report)
      else if (qr == null) const _CounterNote()
      else ...[
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: _Method(icon: Icons.storefront_outlined, color: AppColors.green, title: 'Tại quầy', subtitle: 'Trả khi đến sân', selected: !_qr, onTap: () => setState(() => _qr = false))),
          const SizedBox(width: Space.sm),
          Expanded(child: _Method(icon: Icons.qr_code_2, color: AppColors.skyDeep, title: 'VietQR', subtitle: 'Quét mã trả ngay', selected: _qr, onTap: () => setState(() => _qr = true))),
        ])),
        const SizedBox(height: Space.md),
        AnimatedSize(duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220), curve: Curves.easeOutCubic, alignment: Alignment.topCenter,
          child: _qr ? _QrPanel(qr: qr, busy: widget.busy, onReport: widget.onReport) : const _CounterNote()),
      ],
    ])));
  }
}

/// One way to pay, as a selectable tile (radio semantics; the check mark keeps the state readable without colour).
class _Method extends StatelessWidget {
  const _Method({required this.icon, required this.color, required this.title, required this.subtitle, required this.selected, required this.onTap});
  final IconData icon; final Color color; final String title, subtitle; final bool selected; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final mark = Icon(selected ? Icons.check_circle : Icons.circle_outlined, size: 20, color: selected ? c.primary : c.outline);
    final words = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)), Text(subtitle, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))]);
    return Semantics(inMutuallyExclusiveGroup: true, checked: selected, button: true, child: Material(
      color: selected ? c.primary.withValues(alpha: .07) : Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.button), side: BorderSide(color: selected ? c.primary : c.outlineVariant, width: selected ? 2 : 1)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(Space.md), child: phone
        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Row(children: [IconTile(icon: icon, color: color, size: 40), const Spacer(), mark]), const SizedBox(height: Space.sm), words])
        : Row(children: [IconTile(icon: icon, color: color, size: 40), const SizedBox(width: Space.md), Expanded(child: words), mark])))));
  }
}

class _CounterNote extends StatelessWidget {
  const _CounterNote();
  @override
  Widget build(BuildContext context) => _Panel(child: Row(children: [
    Icon(Icons.info_outline, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant), const SizedBox(width: Space.sm),
    const Expanded(child: Text('Trả tiền mặt hoặc chuyển khoản tại quầy khi đến sân. Bạn không cần làm gì thêm lúc này.'))]));
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) { final c = Theme.of(context).colorScheme; return Container(padding: const EdgeInsets.all(Space.md),
    decoration: BoxDecoration(color: c.onSurface.withValues(alpha: .04), borderRadius: BorderRadius.circular(Radii.button)), child: child); }
}

class _QrPanel extends StatelessWidget {
  const _QrPanel({required this.qr, required this.busy, required this.onReport});
  final Map qr; final bool busy; final VoidCallback onReport;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    // Brand frame around a plain white square: many bank apps cannot read an inverted or decorated code.
    final code = Container(
      padding: const EdgeInsets.fromLTRB(Space.sm, Space.sm, Space.sm, Space.sm),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(Radii.card), gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.brand, AppColors.brandDeep]),
        boxShadow: softShadow(context, hover: true)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Semantics(label: 'Mã VietQR chuyển ${formatVnd(qr['amount'] as num)}, nội dung ${qr['content']}', image: true, child: Container(
          padding: const EdgeInsets.all(24), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)), // quiet zone: at least 4 modules
          child: ExcludeSemantics(child: QrImageView(data: qr['payload'] as String, size: 212, padding: EdgeInsets.zero, backgroundColor: Colors.white, errorCorrectionLevel: QrErrorCorrectLevel.M)))),
        const SizedBox(height: Space.sm),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 240), child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.center_focus_strong, size: 16, color: Colors.white), const SizedBox(width: Space.xs),
          Flexible(child: Text('Quét bằng app ngân hàng', textAlign: TextAlign.center, style: t.labelLarge?.copyWith(color: Colors.white)))])),
      ]));
    final info = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const IconTile(icon: Icons.account_balance, color: AppColors.skyDeep, size: 40), const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${qr['accountName']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)), Text('${qr['bankName']}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))])),
        ]),
        const Divider(height: Space.lg),
        _CopyRow(label: 'Số tài khoản', value: '${qr['accountNumber']}'),
        _CopyRow(label: 'Số tiền', value: formatVnd(qr['amount'] as num), copy: '${qr['amount']}', strong: true),
        _CopyRow(label: 'Nội dung', value: '${qr['content']}'),
      ])),
      const SizedBox(height: Space.sm),
      Text('Giữ nguyên nội dung để sân tìm được khoản tiền của bạn.', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
      const SizedBox(height: Space.md),
      FilledButton.icon(onPressed: busy ? null : onReport, icon: const Icon(Icons.check), label: const Text('Tôi đã chuyển khoản')),
    ]);
    return LayoutBuilder(builder: (context, box) => box.maxWidth >= 620
      ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [code, const SizedBox(width: Space.xl), Expanded(child: info)])
      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Center(child: code), const SizedBox(height: Space.lg), info]));
  }
}

/// After the claim: sent → venue checks → done. The code is hidden so nobody transfers twice.
class _Progress extends StatelessWidget {
  const _Progress({required this.report});
  final Map report;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    Widget step(IconData icon, String label, {required bool done, bool now = false}) => SizedBox(width: 84, child: Column(children: [
      Container(width: 40, height: 40, decoration: BoxDecoration(shape: BoxShape.circle, color: done ? c.primary : now ? c.primary.withValues(alpha: .12) : Colors.transparent, border: Border.all(color: done || now ? c.primary : c.outlineVariant, width: 2)),
        child: Icon(icon, size: 20, color: done ? c.onPrimary : now ? c.primary : c.outline)),
      const SizedBox(height: Space.xs),
      Text(label, textAlign: TextAlign.center, style: t.bodySmall?.copyWith(fontWeight: now ? FontWeight.w700 : null, color: done || now ? c.onSurface : c.onSurfaceVariant)),
    ]));
    Widget line(bool done) => Expanded(child: Padding(padding: const EdgeInsets.only(top: 19), child: Container(height: 2, color: done ? c.primary : c.outlineVariant)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        step(Icons.check, 'Bạn đã báo chuyển', done: true), line(true), step(Icons.hourglass_top, 'Sân kiểm tra', done: false, now: true), line(false), step(Icons.verified_outlined, 'Đã nhận tiền', done: false)]))),
      const SizedBox(height: Space.md),
      _Panel(child: Text('Bạn đã báo chuyển khoản ${formatVnd(report['amount'] as num)} lúc ${dateTimeLabel(report['at'] as String)}. Chờ sân kiểm tra tài khoản và xác nhận, bạn không cần chuyển lại.')),
    ]);
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({required this.label, required this.value, this.copy, this.strong = false});
  final String label, value; final String? copy; final bool strong;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Row(children: [
      SizedBox(width: 92, child: Text(label, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
      Expanded(child: Text(value, style: (strong ? t.titleMedium : t.bodyLarge)?.copyWith(fontWeight: FontWeight.w700, color: strong ? c.primary : null))),
      IconButton(tooltip: 'Chép ${label.toLowerCase()}', icon: const Icon(Icons.copy, size: 18), onPressed: () async {
        await Clipboard.setData(ClipboardData(text: copy ?? value));
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã chép ${label.toLowerCase()}'), duration: const Duration(seconds: 2)));
      }),
    ]);
  }
}

/// Venue side: a claim waiting for someone to look at the bank app.
class TransferClaim extends StatelessWidget {
  const TransferClaim({super.key, required this.booking, required this.busy, required this.onReceived, required this.onMissing});
  final Map booking; final bool busy; final VoidCallback onReceived, onMissing;
  @override
  Widget build(BuildContext context) {
    final r = booking['transferReport'] as Map;
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: .10), borderRadius: BorderRadius.circular(12), border: Border.all(color: AppColors.warning.withValues(alpha: .35))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Khách báo đã chuyển ${formatVnd(r['amount'] as num)} lúc ${dateTimeLabel(r['at'] as String)}', style: const TextStyle(fontWeight: FontWeight.w700)),
        Text('Mở app ngân hàng, tìm nội dung ${transferContent('${booking['code']}')}.'),
        const SizedBox(height: Space.sm),
        Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
          FilledButton.icon(onPressed: busy ? null : onReceived, icon: const Icon(Icons.check), label: const Text('Đã nhận tiền')),
          OutlinedButton.icon(onPressed: busy ? null : onMissing, icon: const Icon(Icons.search_off), label: const Text('Chưa thấy tiền')),
        ]),
      ]));
  }
}

Future<bool> confirmTransfer(BuildContext context, Map b) => confirmAction(context, 'Đã nhận ${formatVnd(b['transferReport']['amount'] as num)}?',
  detail: 'Chỉ xác nhận khi tài khoản của sân đã có khoản tiền này, nội dung ${transferContent('${b['code']}')}. Bản ghi thu tiền không sửa được.', action: 'Đã nhận');
Future<void> recordTransfer(Dio dio, Map b) => dio.post('bookings/${b['id']}/payments',
  data: {'kind': 'PAYMENT', 'amount': b['transferReport']['amount'], 'method': 'VIETQR'}, options: Options(headers: {'Idempotency-Key': newIdempotencyKey()}));
