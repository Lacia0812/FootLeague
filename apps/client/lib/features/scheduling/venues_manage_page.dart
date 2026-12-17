import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/back_override.dart';
import '../../core/feature_flags.dart';
import '../../shared/ui/ui.dart';
import '../teams/teams_pages.dart' show ApiPage;

/// P21.V1 "Sân của tôi": the organizer owns its venues (BTC = chủ sân). Venues are used for scheduling the
/// organization's seasons and, when the booking module is on, for rentals. A pitch with history (schedule,
/// booking, price rule, block) is never deleted, only deactivated; the server enforces this.
class VenuesManagePage extends ConsumerStatefulWidget {
  const VenuesManagePage({super.key});
  @override
  ConsumerState<VenuesManagePage> createState() => _VenuesManagePageState();
}

typedef _Field = ({String key, String label, String initial, bool required});

class _VenuesManagePageState extends ConsumerState<VenuesManagePage> with ApiPage {
  List<Map> _orgs = [], _venues = [];
  String? _org;
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }

  String get _base => 'organizations/$_org';

  Future<void> _load() async {
    final scopes = (await auth.dio.get('me/competitions')).data as Map;
    _orgs = (scopes['organizations'] as List).cast<Map>();
    _org ??= _orgs.isEmpty ? null : _orgs.first['id'] as String;
    _venues = _org == null ? [] : ((await auth.dio.get('$_base/venues')).data['venues'] as List).cast<Map>();
  }

  Future<void> _act(Future<void> Function() action, String done) => run(() async { await action(); await _load(); notice = done; });

  /// Small form dialog; every change except creating a venue asks for a reason that goes to the audit log.
  Future<Map<String, String>?> _form(String title, List<_Field> fields, {bool reason = true, String confirm = 'Lưu', bool danger = false, String? note}) async {
    final ctl = {for (final f in fields) f.key: TextEditingController(text: f.initial)};
    final why = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) {
      bool valid() => fields.every((f) => !f.required || ctl[f.key]!.text.trim().isNotEmpty) && (!reason || why.text.trim().length >= 3);
      return AlertDialog(
        title: Text(title),
        content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (note != null) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Text(note)),
          for (final f in fields) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: TextField(controller: ctl[f.key], onChanged: (_) => set(() {}), decoration: InputDecoration(labelText: f.label))),
          if (reason) TextField(controller: why, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Lý do (ghi nhật ký)', helperText: 'Tối thiểu 3 ký tự')),
        ]))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')),
          FilledButton(style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error) : null, onPressed: valid() ? () => Navigator.pop(c, true) : null, child: Text(confirm)),
        ],
      );
    }));
    final out = ok == true ? {for (final e in ctl.entries) e.key: e.value.text.trim(), if (reason) 'reason': why.text.trim()} : null;
    // Not disposed here: the dialog's closing animation still rebuilds with these controllers (GC'd with the closure).
    return out;
  }

  String? _opt(String v) => v.isEmpty ? null : v;

  Future<void> _create() async {
    final f = await _form('Thêm sân', [
      (key: 'name', label: 'Tên sân', initial: '', required: true),
      (key: 'address', label: 'Địa chỉ', initial: '', required: false),
      (key: 'area', label: 'Khu vực (phường/quận)', initial: '', required: false),
      (key: 'contactPhone', label: 'Số điện thoại liên hệ', initial: '', required: false),
      (key: 'pitches', label: 'Các sân con (cách nhau dấu phẩy)', initial: 'Sân 1', required: true),
    ], reason: false, confirm: 'Thêm sân');
    if (f == null) return;
    await _act(() => auth.dio.post('$_base/venues', data: {
      'name': f['name'], 'address': _opt(f['address']!), 'area': _opt(f['area']!), 'contactPhone': _opt(f['contactPhone']!),
      'pitches': f['pitches']!.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
    }), 'Đã thêm sân ${f['name']}.');
  }

  Future<void> _edit(Map v) async {
    final f = await _form('Sửa thông tin sân', [
      (key: 'name', label: 'Tên sân', initial: '${v['name']}', required: true),
      (key: 'address', label: 'Địa chỉ', initial: '${v['address'] ?? ''}', required: false),
      (key: 'area', label: 'Khu vực (phường/quận)', initial: '${v['area'] ?? ''}', required: false),
      (key: 'contactPhone', label: 'Số điện thoại liên hệ', initial: '${v['contactPhone'] ?? ''}', required: false),
    ]);
    if (f == null) return;
    await _act(() => auth.dio.patch('$_base/venues/${v['id']}', data: {'name': f['name'], 'address': _opt(f['address']!), 'area': _opt(f['area']!), 'contactPhone': _opt(f['contactPhone']!), 'reason': f['reason']}), 'Đã cập nhật ${f['name']}.');
  }

  Future<void> _addPitch(Map v) async {
    final f = await _form('Thêm sân con — ${v['name']}', [(key: 'name', label: 'Tên sân con', initial: '', required: true)]);
    if (f == null) return;
    await _act(() => auth.dio.post('$_base/venues/${v['id']}/pitches', data: {'name': f['name'], 'reason': f['reason']}), 'Đã thêm ${f['name']}.');
  }

  Future<void> _venueStatus(Map v, bool active) async {
    final f = await _form(active ? 'Mở lại ${v['name']}' : 'Ngưng hoạt động ${v['name']}', const [],
      note: active ? 'Mọi sân con sẽ hoạt động lại.' : 'Mọi sân con chuyển sang ngưng: không được xếp lịch thi đấu hay cho thuê. Lịch sử trận đấu, lượt đặt vẫn giữ nguyên.',
      confirm: active ? 'Mở lại' : 'Ngưng hoạt động', danger: !active);
    if (f == null) return;
    await _act(() => auth.dio.post('$_base/venues/${v['id']}/status', data: {'status': active ? 'ACTIVE' : 'INACTIVE', 'reason': f['reason']}), active ? 'Đã mở lại ${v['name']}.' : 'Đã ngưng hoạt động ${v['name']}.');
  }

  Future<void> _deleteVenue(Map v) async {
    final f = await _form('Xóa ${v['name']}', const [], note: 'Chỉ xóa được sân chưa từng dùng (chưa có lịch, lượt đặt, bảng giá, nhân viên). Sân đã dùng hãy chọn "Ngưng hoạt động".', confirm: 'Xóa sân', danger: true);
    if (f == null) return;
    await _act(() => auth.dio.delete('$_base/venues/${v['id']}', data: {'reason': f['reason']}), 'Đã xóa ${v['name']}.');
  }

  Future<void> _renamePitch(Map p) async {
    final f = await _form('Đổi tên sân con', [(key: 'name', label: 'Tên sân con', initial: '${p['name']}', required: true)]);
    if (f == null) return;
    await _act(() => auth.dio.patch('$_base/pitches/${p['id']}', data: {'name': f['name'], 'reason': f['reason']}), 'Đã đổi tên thành ${f['name']}.');
  }

  Future<void> _pitchStatus(Map p, bool active) async {
    final f = await _form(active ? 'Mở lại ${p['name']}' : 'Ngưng ${p['name']}', const [], confirm: active ? 'Mở lại' : 'Ngưng hoạt động', danger: !active);
    if (f == null) return;
    await _act(() => auth.dio.patch('$_base/pitches/${p['id']}', data: {'status': active ? 'ACTIVE' : 'INACTIVE', 'reason': f['reason']}), active ? 'Đã mở lại ${p['name']}.' : 'Đã ngưng ${p['name']}.');
  }

  Future<void> _deletePitch(Map p) async {
    final f = await _form('Xóa ${p['name']}', const [], confirm: 'Xóa sân con', danger: true);
    if (f == null) return;
    await _act(() => auth.dio.delete('$_base/pitches/${p['id']}', data: {'reason': f['reason']}), 'Đã xóa ${p['name']}.');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final booking = flagsOf(ref).booking;
    return Scaffold(
      appBar: PageBar(maxWidth: 1000, title: const Text('Sân của tôi'), leading: BackButton(onPressed: () => goBack(context, '/manage')),
        actions: [IconButton(tooltip: 'Tải lại', onPressed: busy ? null : () => run(_load), icon: const Icon(Icons.refresh))]),
      body: PageBody(maxWidth: 1000, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(padding: const EdgeInsets.all(Space.md),
          decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(12)), child: Text(notice!, key: ValueKey(notice), style: TextStyle(color: c.onSecondaryContainer))))),
        Padding(padding: const EdgeInsets.only(top: Space.md), child: Text('Sân thuộc Ban tổ chức của bạn: chỉ những sân này được dùng để xếp lịch các mùa giải của bạn${booking ? ' và cho thuê' : ''}. Sân ngưng hoạt động không được xếp lịch hay cho thuê; lịch sử vẫn được giữ.',
          style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
        if (_orgs.length > 1) Padding(padding: const EdgeInsets.only(top: Space.md), child: DropdownButtonFormField<String>(initialValue: _org, decoration: const InputDecoration(labelText: 'Ban tổ chức'),
          items: [for (final o in _orgs) DropdownMenuItem(value: o['id'] as String, child: Text('${o['name']}'))], onChanged: (v) { _org = v; run(_load); })),
        const SizedBox(height: Space.md),
        Align(alignment: Alignment.centerLeft, child: FilledButton.icon(onPressed: busy || _org == null ? null : _create, icon: const Icon(Icons.add_location_alt_outlined), label: const Text('Thêm sân'))),
        SectionHeader('Danh sách sân', subtitle: '${_venues.length} sân · ${_venues.fold<int>(0, (n, v) => n + (v['pitches'] as List).length)} sân con'),
        if (!busy && _venues.isEmpty) const Card(child: EmptyState(icon: Icons.stadium_outlined, message: 'Chưa có sân nào. Bấm "Thêm sân" để khai báo sân đầu tiên.')),
        for (final v in _venues) _venueCard(v, booking),
      ]),
    );
  }

  Widget _venueCard(Map v, bool booking) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final pitches = (v['pitches'] as List).cast<Map>();
    final active = pitches.any((p) => p['status'] == 'ACTIVE');
    final used = pitches.any((p) => p['inUse'] == true);
    final info = [if (v['address'] != null) v['address'], if (v['area'] != null) v['area'], if (v['contactPhone'] != null) 'ĐT ${v['contactPhone']}'].join(' · ');
    return Padding(padding: const EdgeInsets.only(bottom: Space.md), child: Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(container: true, child: Row(children: [
        Icon(Icons.stadium_outlined, color: c.primary), const SizedBox(width: Space.sm),
        Expanded(child: Text('${v['name']}', style: t.titleMedium)),
        StatusBadge(active ? 'Đang hoạt động' : 'Ngưng hoạt động', key: ValueKey('${v['id']}-$active'), tone: active ? BadgeTone.success : BadgeTone.neutral),
      ])),
      if (info.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.xs), child: Text(info, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
      const SizedBox(height: Space.sm),
      for (final p in pitches) Container(margin: const EdgeInsets.only(bottom: Space.xs), decoration: BoxDecoration(color: c.surfaceContainerHighest.withValues(alpha: .35), borderRadius: BorderRadius.circular(12)), child: ListTile(contentPadding: const EdgeInsets.only(left: Space.md, right: Space.xs),
        leading: IconTile(icon: Icons.grass, color: p['status'] == 'ACTIVE' ? AppColors.accentFor('pitch') : c.outline, size: 38),
        title: Text('${p['name']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Text([p['status'] == 'ACTIVE' ? 'Hoạt động' : 'Ngưng', if (p['inUse'] == true) 'đã có lịch sử sử dụng'].join(' · ')),
        trailing: Wrap(spacing: 0, children: [
          IconButton(tooltip: 'Đổi tên ${p['name']}', onPressed: busy ? null : () => _renamePitch(p), icon: const Icon(Icons.edit_outlined)),
          IconButton(tooltip: p['status'] == 'ACTIVE' ? 'Ngưng ${p['name']}' : 'Mở lại ${p['name']}', onPressed: busy ? null : () => _pitchStatus(p, p['status'] != 'ACTIVE'),
            icon: Icon(p['status'] == 'ACTIVE' ? Icons.pause_circle_outline : Icons.play_circle_outline)),
          IconButton(tooltip: p['inUse'] == true ? 'Không xóa được ${p['name']} (đã có lịch sử)' : 'Xóa ${p['name']}', onPressed: busy || p['inUse'] == true ? null : () => _deletePitch(p), icon: const Icon(Icons.delete_outline)),
        ]))),
      const SizedBox(height: Space.sm),
      Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
        OutlinedButton.icon(onPressed: busy ? null : () => _edit(v), icon: const Icon(Icons.edit_outlined), label: const Text('Sửa thông tin')),
        OutlinedButton.icon(onPressed: busy ? null : () => _addPitch(v), icon: const Icon(Icons.add), label: const Text('Thêm sân con')),
        OutlinedButton.icon(onPressed: busy ? null : () => _venueStatus(v, !active), icon: Icon(active ? Icons.pause_circle_outline : Icons.play_circle_outline), label: Text(active ? 'Ngưng hoạt động' : 'Mở lại')),
        if (!used) TextButton.icon(style: TextButton.styleFrom(foregroundColor: c.error), onPressed: busy ? null : () => _deleteVenue(v), icon: const Icon(Icons.delete_outline), label: const Text('Xóa sân')),
        if (booking) FilledButton.tonalIcon(onPressed: () => context.go('/manage/rental?venue=${v['id']}'), icon: const Icon(Icons.storefront_outlined), label: const Text('Cho thuê sân')),
      ]),
    ]))));
  }
}
