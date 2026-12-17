import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../teams/teams_pages.dart' show ApiPage;
import '../../shared/ui/ui.dart';
import '../admin/admin_audit_page.dart' show auditReason, auditActionLabels, auditActionIcon;

/// W16: append-only audit trail for the season (confirmations, lineup locks, schedule changes). Read-only.
class AuditPage extends ConsumerStatefulWidget {
  const AuditPage({super.key, required this.seasonId});
  final String seasonId;
  @override
  ConsumerState<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends ConsumerState<AuditPage> with ApiPage {
  List<Map> _e = [];
  @override
  void initState() { super.initState(); Future.microtask(() => run(() async { _e = ((await auth.dio.get('seasons/${widget.seasonId}/audit')).data['entries'] as List).cast<Map>(); })); }
  static String _two(int n) => n.toString().padLeft(2, '0');
  /// (day label, HH:mm:ss) in Vietnam time.
  static (String, String) _local(String iso) {
    final d = DateTime.parse(iso).toUtc().add(const Duration(hours: 7));
    return ('${_two(d.day)}/${_two(d.month)}/${d.year}', '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}');
  }
  Map<String, List<Map>> _byDay() {
    final m = <String, List<Map>>{};
    for (final e in _e) { m.putIfAbsent(_local(e['at'] as String).$1, () => []).add(e); }
    return m;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: PageBar(maxWidth: 900, title: const Text('Nhật ký kiểm toán'), leading: BackButton(onPressed: () => context.go('/manage/${widget.seasonId}'))),
      body: PageBody(maxWidth: 900, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) ErrorState(message: notice!),
        Padding(padding: const EdgeInsets.symmetric(vertical: Space.md), child: Text('Bản ghi chỉ thêm, không sửa/xóa: ai đổi gì, khi nào, vì sao.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
        if (!busy && _e.isEmpty && notice == null) const Card(child: EmptyState(icon: Icons.history, message: 'Chưa có bản ghi.')),
        for (final g in _byDay().entries) GroupCard(icon: Icons.today_outlined, title: g.key, subtitle: '${g.value.length} thao tác', children: [
          for (final e in g.value) Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm + 2), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(icon: auditActionIcon(e['action'] as String?), color: AppColors.accentFor('${e['action']}'), size: 40),
            const SizedBox(width: Space.md),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(auditActionLabels[e['action']] ?? '${e['action']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text('${e['actor'] ?? 'Hệ thống'} · ${_local(e['at'] as String).$2}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
              if (auditReason(e['reason']) case final String why) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Lý do: $why', style: t.bodyMedium)),
            ])),
            // On a phone the code would squeeze the text into a narrow column; the Vietnamese name above already says it.
            if (MediaQuery.sizeOf(context).width >= Breakpoints.compact) Text('${e['action']}', style: t.labelSmall?.copyWith(color: c.onSurfaceVariant.withValues(alpha: .7))),
          ])),
        ]),
      ]),
    );
  }
}
