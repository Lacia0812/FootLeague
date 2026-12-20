import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/ui/ui.dart';
import '../auth/organizer_request_card.dart' show organizerRequestTone;
import '../teams/teams_pages.dart' show ApiPage;
import 'admin_roles_page.dart' show AdminPageHeader;

const _requestStatusLabels = {
  'PENDING': 'Chờ duyệt',
  'APPROVED': 'Đã duyệt',
  'REJECTED': 'Từ chối',
  'CANCELLED': 'Đã hủy',
};

/// P21.U10: the admin queue of "Yêu cầu làm BTC". Approving creates the organization and grants ORGANIZER on it in one server transaction;
/// rejecting needs a reason. Each decision sends the request's version, so a request decided elsewhere answers 409 and the list reloads.
class AdminOrganizerRequestsPage extends ConsumerStatefulWidget {
  const AdminOrganizerRequestsPage({super.key});
  @override
  ConsumerState<AdminOrganizerRequestsPage> createState() => _AdminOrganizerRequestsPageState();
}

class _AdminOrganizerRequestsPageState extends ConsumerState<AdminOrganizerRequestsPage> with ApiPage {
  String _status = 'PENDING';
  List<Map> _items = [];
  String? _done;

  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  Future<void> _load() async { _items = ((await auth.dio.get('admin/organizer-requests', queryParameters: {'status': _status})).data as List).cast<Map>(); }

  void _selectStatus(String status) {
    if (busy || _status == status) return;
    setState(() => _status = status);
    run(_load);
  }

  Future<void> _decide(Map r, bool approve) async {
    final reason = await _ask(r, approve);
    if (reason == null) return;
    _done = null;
    await run(() async {
      try {
        await auth.dio.post('admin/organizer-requests/${r['id']}/${approve ? 'approve' : 'reject'}', data: {'expectedVersion': r['version'], if (reason.isNotEmpty) 'reason': reason});
        _done = approve ? 'Đã duyệt: tạo tổ chức "${r['orgName']}" và cấp quyền Ban tổ chức cho ${r['displayName']}.' : 'Đã từ chối yêu cầu của ${r['displayName']}.';
      } finally { await _load(); }
    });
    // VERSION_CONFLICT / INVALID_STATE: decided elsewhere meanwhile — say so plainly (the list was reloaded in finally).
    if (notice != null && mounted && (notice!.contains('thay đổi') || notice!.contains('Trạng thái'))) {
      setState(() => notice = 'Yêu cầu đã được xử lý ở nơi khác hoặc vừa thay đổi; danh sách đã tải lại.');
    }
  }

  Future<String?> _ask(Map r, bool approve) {
    final c = TextEditingController();
    return showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(approve ? 'Duyệt ${r['displayName']} làm Ban tổ chức?' : 'Từ chối yêu cầu của ${r['displayName']}?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (approve) Text('Hệ thống sẽ tạo tổ chức "${r['orgName']}" và cấp vai trò Ban tổ chức của tổ chức này.'),
        TextField(controller: c, autofocus: true, maxLength: 500, onChanged: (_) => set(() {}),
          decoration: InputDecoration(labelText: approve ? 'Ghi chú (không bắt buộc)' : 'Lý do từ chối (người xin sẽ thấy)', hintText: approve ? 'Ví dụ: đã xác minh qua điện thoại' : 'Ít nhất 5 ký tự')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
        FilledButton(
          onPressed: (approve ? c.text.trim().isEmpty || c.text.trim().length >= 5 : c.text.trim().length >= 5) ? () => Navigator.pop(ctx, c.text.trim()) : null,
          child: Text(approve ? 'Duyệt' : 'Từ chối')),
      ],
    )));
  }

  String _when(Object? v) {
    final d = DateTime.tryParse('${v ?? ''}')?.toLocal();
    if (d == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pendingCount = _items.where((r) => r['status'] == 'PENDING').length;
    final approvedCount = _items.where((r) => r['status'] == 'APPROVED').length;
    final rejectedCount = _items.where((r) => r['status'] == 'REJECTED').length;

    return Scaffold(body: PageBody(maxWidth: 960, children: [
      const AdminPageHeader(icon: Icons.how_to_reg, title: 'Yêu cầu làm BTC',
        description: 'Người dùng xin tổ chức giải. Duyệt sẽ tạo tổ chức mới và cấp vai trò Ban tổ chức cho tổ chức đó; mọi quyết định được ghi nhật ký và báo cho người xin.'),
      _RequestSummaryRow(
        pendingCount: pendingCount,
        approvedCount: approvedCount,
        rejectedCount: rejectedCount,
        activeStatus: _status,
        dark: dark,
        onSelect: _selectStatus,
      ),
      const SizedBox(height: Space.md),
      Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
        for (final s in ['PENDING', 'APPROVED', 'REJECTED', 'ALL'])
          ChoiceChip(
            label: Text(s == 'ALL' ? 'Tất cả' : _requestStatusLabels[s]!),
            selected: _status == s,
            showCheckmark: false,
            onSelected: busy ? null : (_) => _selectStatus(s),
          ),
      ]),
      if (busy) const Padding(padding: EdgeInsets.only(top: Space.sm), child: LinearProgressIndicator()),
      if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(color: c.errorContainer, borderRadius: BorderRadius.circular(Radii.field)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.error_outline, size: 20, color: c.onErrorContainer),
          const SizedBox(width: Space.sm),
          Expanded(child: Text(notice!, style: TextStyle(color: c.onErrorContainer))),
        ]),
      ))),
      if (notice == null && _done != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(
        padding: const EdgeInsets.all(Space.md),
        decoration: BoxDecoration(
          color: dark ? AppColors.green.withValues(alpha: .2) : Color.lerp(Colors.white, AppColors.green, .14),
          borderRadius: BorderRadius.circular(Radii.field),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.check_circle_outline, size: 20, color: dark ? const Color(0xff4ade80) : const Color(0xff166534)),
          const SizedBox(width: Space.sm),
          Expanded(child: Text(_done!, style: TextStyle(color: dark ? const Color(0xffdcfce7) : const Color(0xff166534)))),
        ]),
      ))),
      SectionHeader(
        '${_items.length} yêu cầu',
        subtitle: _status == 'ALL' ? 'Đang hiển thị tất cả trạng thái' : 'Đang lọc: ${_requestStatusLabels[_status]}',
      ),
      if (!busy && _items.isEmpty) const Card(child: EmptyState(keeper: true, icon: Icons.inbox_outlined, message: 'Không có yêu cầu nào.')),
      for (final r in _items) Padding(
        padding: const EdgeInsets.only(bottom: Space.md),
        child: _OrganizerRequestItemCard(
          request: r,
          busy: busy,
          submittedText: _when(r['createdAt']),
          decidedText: _when(r['decidedAt']),
          onApprove: () => _decide(r, true),
          onReject: () => _decide(r, false),
        ),
      ),
    ]));
  }
}

class _RequestSummaryRow extends StatelessWidget {
  const _RequestSummaryRow({
    required this.pendingCount,
    required this.approvedCount,
    required this.rejectedCount,
    required this.activeStatus,
    required this.dark,
    required this.onSelect,
  });

  final int pendingCount, approvedCount, rejectedCount;
  final String activeStatus;
  final bool dark;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final items = [
      ('PENDING', 'Chờ duyệt', pendingCount, Icons.hourglass_top_rounded, AppColors.amber, const Color(0xff92400e)),
      ('APPROVED', 'Đã duyệt', approvedCount, Icons.check_circle_outline_rounded, AppColors.green, const Color(0xff166534)),
      ('REJECTED', 'Từ chối', rejectedCount, Icons.cancel_outlined, AppColors.live, c.error),
    ];
    return Row(children: [
      for (final (i, item) in items.indexed) ...[
        if (i > 0) const SizedBox(width: Space.sm),
        Expanded(child: _SummaryStatCard(
          label: item.$2,
          count: item.$3,
          icon: item.$4,
          baseColor: item.$5,
          deepColor: item.$6,
          selected: activeStatus == item.$1,
          dark: dark,
          onTap: () => onSelect(item.$1),
        )),
      ],
    ]);
  }
}

class _SummaryStatCard extends StatelessWidget {
  const _SummaryStatCard({
    required this.label,
    required this.count,
    required this.icon,
    required this.baseColor,
    required this.deepColor,
    required this.selected,
    required this.dark,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData icon;
  final Color baseColor, deepColor;
  final bool selected, dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final fg = dark ? Color.lerp(baseColor, Colors.white, .5)! : deepColor;
    final tintBg = dark ? baseColor.withValues(alpha: selected ? .26 : .14) : Color.lerp(Colors.white, baseColor, selected ? .16 : .07)!;
    final border = selected ? baseColor.withValues(alpha: dark ? .75 : .65) : c.outlineVariant;
    return Material(
      color: tintBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: border, width: selected ? 1.5 : 1)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: Space.sm + 2),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Expanded(child: Text(
                '$count',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: fg, fontFeatures: const [FontFeature.tabularFigures()]),
              )),
            ]),
            const SizedBox(height: 2),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

class _OrganizerRequestItemCard extends StatelessWidget {
  const _OrganizerRequestItemCard({
    required this.request,
    required this.busy,
    required this.submittedText,
    required this.decidedText,
    required this.onApprove,
    required this.onReject,
  });

  final Map request;
  final bool busy;
  final String submittedText, decidedText;
  final VoidCallback onApprove, onReject;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final status = request['status'] as String?;
    final tone = organizerRequestTone(status);
    final statusLabel = _requestStatusLabels[status] ?? (status ?? '');
    final isPending = status == 'PENDING';
    final isLocked = request['userStatus'] == 'LOCKED';
    final displayName = '${request['displayName'] ?? ''}';
    final stripeColor = switch (tone) {
      BadgeTone.warning => AppColors.amber,
      BadgeTone.success => AppColors.green,
      BadgeTone.danger => dark ? c.error : AppColors.live,
      _ => c.outlineVariant,
    };

    final badge = StatusBadge(statusLabel, tone: tone);

    return Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(height: 3.5, color: stripeColor),
      Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 420;
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _RequesterAvatar(name: displayName),
            const SizedBox(width: Space.md),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(displayName, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
              Text('${request['email'] ?? ''}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
              if (!wide) Padding(padding: const EdgeInsets.only(top: Space.xs), child: badge),
            ])),
            if (wide) ...[const SizedBox(width: Space.sm), badge],
          ]);
        }),
        const SizedBox(height: Space.md),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Space.sm + 4, vertical: Space.sm),
          decoration: BoxDecoration(color: c.surfaceContainer, borderRadius: BorderRadius.circular(12)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.emoji_events_outlined, size: 18, color: c.primary),
            const SizedBox(width: Space.sm),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Tổ chức đề xuất', style: t.labelSmall?.copyWith(color: c.onSurfaceVariant)),
              Text('${request['orgName'] ?? ''}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            ])),
          ]),
        ),
        const SizedBox(height: Space.sm),
        Container(
          padding: const EdgeInsets.only(left: Space.sm + 2, top: 4, bottom: 4),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: stripeColor.withValues(alpha: .65), width: 3))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.format_quote_rounded, size: 16, color: c.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(child: Text(
              '${request['reason'] ?? ''}',
              style: t.bodyMedium?.copyWith(fontStyle: FontStyle.italic),
            )),
          ]),
        ),
        if (submittedText.isNotEmpty) Padding(
          padding: const EdgeInsets.only(top: Space.sm),
          child: Row(children: [
            Icon(Icons.schedule_outlined, size: 15, color: c.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(child: Text('Gửi lúc $submittedText', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
          ]),
        ),
        if (!isPending && request['decidedAt'] != null) Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Text(
            '${request['decidedBy'] ?? (status == 'CANCELLED' ? 'Người xin' : '')} · $decidedText${request['decisionReason'] == null ? '' : ' — ${request['decisionReason']}'}',
            style: t.bodySmall?.copyWith(color: c.onSurfaceVariant),
          ),
        ),
        if (isLocked) Padding(
          padding: const EdgeInsets.only(top: Space.sm),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: Space.sm + 2, vertical: Space.xs + 2),
            decoration: BoxDecoration(color: c.errorContainer, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Icon(Icons.lock_outline, size: 16, color: c.onErrorContainer),
              const SizedBox(width: Space.xs + 2),
              Expanded(child: Text('Tài khoản đang bị khóa — không thể duyệt.', style: t.bodySmall?.copyWith(color: c.onErrorContainer, fontWeight: FontWeight.w600))),
            ]),
          ),
        ),
        if (isPending) ...[
          const SizedBox(height: Space.md),
          Divider(height: 1, color: c.outlineVariant.withValues(alpha: .6)),
          const SizedBox(height: Space.sm + 2),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              OutlinedButton.icon(
                onPressed: busy ? null : onReject,
                icon: Icon(Icons.block, color: busy ? null : c.error),
                label: const Text('Từ chối'),
              ),
              FilledButton.icon(
                onPressed: busy || isLocked ? null : onApprove,
                icon: const Icon(Icons.check),
                label: const Text('Duyệt'),
              ),
            ],
          ),
        ],
      ])),
    ]));
  }
}

class _RequesterAvatar extends StatelessWidget {
  const _RequesterAvatar({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hue = (name.codeUnits.fold<int>(7, (a, b) => (a * 31 + b) & 0xffff) % 360).toDouble();
    final bg = HSLColor.fromAHSL(1, hue, .45, dark ? .32 : .88).toColor();
    final fg = HSLColor.fromAHSL(1, hue, .55, dark ? .88 : .25).toColor();
    return ExcludeSemantics(child: Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(TeamCrest.initials(name), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: fg)),
    ));
  }
}
