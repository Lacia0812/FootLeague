import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/ui/ui.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import '../teams/teams_pages.dart' show ApiPage;

/// FR-02 admin console: find an account, see its active roles with readable scopes, grant a scoped role or revoke one (both with a
/// reason, written to the audit log by the server), and read the latest role changes. Every check is enforced by the API.
const grantableRoles = ['ORGANIZER', 'TEAM_MANAGER', 'REFEREE', 'VENUE_OWNER', 'VENUE_STAFF', 'ADMIN'];
List<String> scopeTypesFor(String role) => switch (role) {
  'ORGANIZER' => const ['ORGANIZATION', 'SEASON'],
  'TEAM_MANAGER' => const ['TEAM'],
  'REFEREE' => const ['MATCH'],
  'VENUE_OWNER' || 'VENUE_STAFF' => const ['VENUE'],
  _ => const ['SYSTEM'],
};

String adminMessage(DioException e) {
  final code = e.response?.data is Map ? (e.response!.data as Map)['code'] : null;
  return switch (code) {
    'ROLE_EXISTS' => 'Tài khoản đã có vai trò này trong phạm vi đã chọn.',
    'SELF_LOCK' => 'Không thể tự khóa hoặc mở khóa tài khoản của chính mình.',
    'INVALID_STATE' => 'Chỉ khóa được tài khoản đang hoạt động và chỉ mở khóa được tài khoản đang bị khóa.',
    'FORBIDDEN' => 'Không được phép: chỉ quản trị hệ thống đang hoạt động mới thao tác được, và không tự cấp/thu hồi quyền của chính mình.',
    _ => apiMessage(e),
  };
}

/// Lock durations offered by the API (`duration` on admin/users/:id/lock).
const lockDurations = [('1D', '1 ngày'), ('3D', '3 ngày'), ('7D', '7 ngày'), ('1M', '1 tháng'), ('PERMANENT', 'Vĩnh viễn')];
String lockDurationLabel(String? code) => lockDurations.firstWhere((d) => d.$1 == code, orElse: () => (code ?? '', code ?? '')).$2;

String _two(int n) => n.toString().padLeft(2, '0');
/// Badge text of an account: "Khóa đến 20/12/2026 05:40" for a timed lock, "Khóa vĩnh viễn" otherwise.
String accountBadge(String? status, Object? lockedUntil) {
  if (status != 'LOCKED') return accountStatusLabels[status] ?? '$status';
  final until = DateTime.tryParse('${lockedUntil ?? ''}')?.toLocal();
  return until == null ? 'Khóa vĩnh viễn' : 'Khóa đến ${_two(until.day)}/${_two(until.month)}/${until.year} ${_two(until.hour)}:${_two(until.minute)}';
}

/// Account filter chips (API `role` on admin/users, counts from admin/users/counts). A player is a roster profile linked to an account, not a role.
const userFilters = [('ALL', 'Tất cả'), ('SPECTATOR_ONLY', 'Khán giả'), ('ORGANIZER', 'Ban tổ chức'), ('TEAM_MANAGER', 'Quản lý đội'), ('REFEREE', 'Trọng tài'),
  ('VENUE_OWNER', 'Chủ sân'), ('VENUE_STAFF', 'Nhân viên sân'), ('ADMIN', 'Quản trị'), ('LOCKED', 'Đã khóa'), ('PLAYER', 'Có hồ sơ cầu thủ')];
/// "Cầu thủ · Đội A, Đội B" for an account linked to player profiles (null when none).
String? playerLine(Object? players) {
  final list = players is List ? players.cast<Map>() : const <Map>[];
  if (list.isEmpty) return null;
  final teams = {for (final p in list) ...((p['teams'] as List?) ?? const []).map((t) => '$t')};
  return teams.isEmpty ? 'Cầu thủ (chưa thuộc đội nào)' : 'Cầu thủ · ${teams.join(', ')}';
}

/// Title block of the admin pages, inside the centred content column (no full-width app bar: the admin header nav already
/// says where you are, and a left-pinned bar title looked detached from the centred content).
class AdminPageHeader extends StatelessWidget {
  const AdminPageHeader({super.key, required this.icon, required this.title, required this.description});
  final IconData icon; final String title, description;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Padding(padding: const EdgeInsets.only(bottom: Space.lg), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      IconTile(icon: icon, color: c.primary, size: 52),
      const SizedBox(width: Space.md),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(title, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800))),
        const SizedBox(height: 4),
        Text(description, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
      ])),
    ]));
  }
}

const accountStatusLabels = {'ACTIVE': 'Đang hoạt động', 'LOCKED': 'Đã khóa', 'PENDING': 'Chưa xác minh email', 'ANONYMIZED': 'Đã ẩn danh'};

/// One line of the admin audit: role grants/revocations and account locks.
String adminAuditTitle(Map a) {
  final actor = a['actor'] ?? 'Hệ thống'; final target = a['targetName'] ?? '';
  return switch (a['action']) {
    'ACCOUNT_LOCKED' => '$actor khóa tài khoản${a['duration'] == null ? '' : ' (${lockDurationLabel(a['duration'] as String?).toLowerCase()})'} · $target',
    'ACCOUNT_LOCK_EXPIRED' => 'Hết thời hạn khóa, tự mở lại · $target',
    'ACCOUNT_UNLOCKED' => '$actor mở khóa tài khoản · $target',
    'SINGLE_APPROVER_ENABLED' => '$actor bật ngoại lệ duyệt một người · ${a['seasonName'] ?? ''}',
    'SEASON_SUSPENDED' => '$actor treo giải · ${a['seasonName'] ?? ''}',
    'SEASON_UNSUSPENDED' => '$actor mở lại giải · ${a['seasonName'] ?? ''}',
    'SEASON_DELETED' => '$actor xóa giải · ${a['seasonName'] ?? ''}',
    'SINGLE_APPROVER_DISABLED' => '$actor tắt ngoại lệ duyệt một người · ${a['seasonName'] ?? ''}',
    'ROLE_GRANTED' => '$actor cấp ${labelOf(roleLabels, a['role'])} (${labelOf(scopeLabels, a['scopeType'])}) · $target',
    _ => '$actor thu hồi ${labelOf(roleLabels, a['role'])} (${labelOf(scopeLabels, a['scopeType'])}) · $target',
  };
}

class AdminRolesPage extends ConsumerStatefulWidget {
  const AdminRolesPage({super.key});
  @override
  ConsumerState<AdminRolesPage> createState() => _AdminRolesPageState();
}

class _AdminRolesPageState extends ConsumerState<AdminRolesPage> with ApiPage {
  final _q = TextEditingController();
  List<Map> _users = [];
  List<Map> _audit = [];
  bool _searched = false;
  String _filter = 'ALL'; int _page = 1; Map _counts = {};

  @override
  void initState() { super.initState(); Future.microtask(() => run(() async { await _search(); await _loadAudit(); })); }
  @override
  void dispose() { _q.dispose(); super.dispose(); }

  Future<void> _loadAudit() async { _audit = ((await auth.dio.get('admin/audit')).data as List).cast<Map>(); }
  Future<void> _search() async {
    _users = ((await auth.dio.get('admin/users', queryParameters: {'q': _q.text.trim(), 'role': _filter, 'page': '$_page'})).data as List).cast<Map>();
    _counts = (await auth.dio.get('admin/users/counts')).data as Map;
    _searched = true;
  }
  void _newSearch() { _page = 1; run(_search); }
  Future<void> _refresh() async { if (_searched) await _search(); await _loadAudit(); }
  Future<void> _act(Future<void> Function() action, String done) async {
    setState(() { busy = true; notice = null; });
    try { await action(); await _refresh(); notice = done; }
    on DioException catch (e) { notice = adminMessage(e); }
    finally { if (mounted) setState(() => busy = false); }
  }

  Future<String?> _askReason(String title, String hint) {
    final c = TextEditingController();
    return showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, maxLength: 500, onChanged: (_) => set(() {}), decoration: InputDecoration(labelText: 'Lý do (ghi vào nhật ký kiểm toán)', hintText: hint)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
        FilledButton(onPressed: c.text.trim().length < 5 ? null : () => Navigator.pop(ctx, c.text.trim()), child: const Text('Xác nhận')),
      ],
    )));
  }

  Future<void> _revoke(Map user, Map role) async {
    final reason = await _askReason('Thu hồi ${labelOf(roleLabels, role['role'])} của ${user['displayName']}?', 'Ví dụ: hết nhiệm kỳ');
    if (reason == null) return;
    await _act(() => auth.dio.delete('admin/roles/${role['id']}', data: {'reason': reason}), 'Đã thu hồi vai trò ${labelOf(roleLabels, role['role'])} của ${user['displayName']}.');
  }

  Future<void> _setLocked(Map user, bool lock) async {
    if (lock) {
      final picked = await _askLock(user);
      if (picked == null) return;
      await _act(() => auth.dio.post('admin/users/${user['id']}/lock', data: {'reason': picked.$2, 'duration': picked.$1}),
        'Đã khóa tài khoản ${user['displayName']} (${lockDurationLabel(picked.$1).toLowerCase()}).');
      return;
    }
    final reason = await _askReason('Mở khóa tài khoản ${user['displayName']}?', 'Ví dụ: đã xử lý xong vi phạm');
    if (reason == null) return;
    await _act(() => auth.dio.post('admin/users/${user['id']}/unlock', data: {'reason': reason}), 'Đã mở khóa tài khoản ${user['displayName']}.');
  }

  /// Lock dialog: duration (1/3/7 days, 1 month, permanent) + reason; returns (duration, reason).
  Future<(String, String)?> _askLock(Map user) {
    final c = TextEditingController(); var duration = '1D';
    return showDialog<(String, String)>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text('Khóa tài khoản ${user['displayName']}?'),
      content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Mọi phiên đăng nhập của tài khoản sẽ bị đăng xuất ngay. Khóa có thời hạn tự mở lại khi hết hạn.'),
        const SizedBox(height: Space.md),
        Text('Thời hạn khóa', style: Theme.of(ctx).textTheme.titleSmall),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
          for (final d in lockDurations) ChoiceChip(label: Text(d.$2), selected: duration == d.$1, onSelected: (_) => set(() => duration = d.$1)),
        ]),
        const SizedBox(height: Space.sm),
        TextField(controller: c, maxLength: 500, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Lý do (ghi vào nhật ký kiểm toán)', hintText: 'Ví dụ: vi phạm quy chế giải')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
        FilledButton(onPressed: c.text.trim().length < 5 ? null : () => Navigator.pop(ctx, (duration, c.text.trim())), child: const Text('Khóa')),
      ],
    )));
  }

  Future<void> _grant(Map user) async {
    final result = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _GrantDialog(user: user, dio: auth.dio));
    if (result == null) return;
    await _act(() => auth.dio.post('admin/roles', data: {'userId': user['id'], ...result}),
      'Đã cấp ${labelOf(roleLabels, result['role'])} (${labelOf(scopeLabels, result['scopeType'])}) cho ${user['displayName']}.');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final scheme = Theme.of(context).colorScheme;
    final me = auth.user?['id'];
    return Scaffold(
      body: PageBody(maxWidth: 960, children: [
        const AdminPageHeader(icon: Icons.admin_panel_settings, title: 'Quản trị phân quyền',
          description: 'Cấp hoặc thu hồi vai trò theo đúng phạm vi (tổ chức, mùa giải, đội, trận, sân), khóa tài khoản vi phạm. Mỗi thay đổi cần lý do, có hiệu lực ngay và được ghi nhật ký.'),
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!))),
        Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Row(children: [
          Expanded(child: TextField(controller: _q, decoration: const InputDecoration(labelText: 'Tìm tài khoản (email hoặc tên)', prefixIcon: Icon(Icons.search)),
            onSubmitted: (_) => _newSearch())),
          const SizedBox(width: Space.sm),
          FilledButton.icon(onPressed: busy ? null : _newSearch, icon: const Icon(Icons.search), label: const Text('Tìm')),
        ]))),
        Padding(padding: const EdgeInsets.only(top: Space.sm), child: Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
          for (final f in userFilters) FilterChip(
            label: Text('${f.$2}${_counts[f.$1] == null ? '' : ' (${_counts[f.$1]})'}'), selected: _filter == f.$1, showCheckmark: false,
            onSelected: busy ? null : (_) { setState(() => _filter = f.$1); _newSearch(); }),
        ])),
        if (_searched) SectionHeader('Tài khoản', subtitle: 'Trang $_page · ${_users.length} tài khoản${_filter == 'ALL' ? '' : ' · lọc: ${userFilters.firstWhere((f) => f.$1 == _filter).$2}'}'),
        if (_searched && !busy && _users.isEmpty) const Card(child: EmptyState(icon: Icons.person_search_outlined, message: 'Không tìm thấy tài khoản phù hợp.')),
        for (final u in _users) Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(child: Text('${u['displayName']}'.isEmpty ? '?' : '${u['displayName']}'.characters.first)),
            const SizedBox(width: Space.sm),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${u['displayName']}${u['id'] == me ? ' (bạn)' : ''}', style: t.titleSmall),
              Text('${u['email']}', style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              if (playerLine(u['players']) != null) Padding(padding: const EdgeInsets.only(top: 2), child: Row(children: [
                Icon(Icons.sports_soccer, size: 14, color: scheme.primary), const SizedBox(width: 4),
                Flexible(child: Text(playerLine(u['players'])!, style: t.bodySmall?.copyWith(color: scheme.primary))),
              ])),
            ])),
            if (u['status'] != 'ACTIVE') StatusBadge(accountBadge(u['status'] as String?, u['lockedUntil']), tone: u['status'] == 'LOCKED' ? BadgeTone.danger : BadgeTone.warning,
              icon: u['status'] == 'LOCKED' ? Icons.lock_outline : null),
            const SizedBox(width: Space.sm),
            FilledButton.tonalIcon(onPressed: busy || u['id'] == me || u['status'] != 'ACTIVE' ? null : () => _grant(u), icon: const Icon(Icons.add_moderator_outlined), label: const Text('Cấp vai trò')),
          ]),
          const SizedBox(height: Space.sm),
          if ((u['roles'] as List).isEmpty) Text('Chưa có vai trò nào ngoài khán giả mặc định.', style: t.bodySmall),
          for (final r in (u['roles'] as List).cast<Map>()) ListTile(
            dense: true, contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.verified_user_outlined),
            title: Text('${labelOf(roleLabels, r['role'])} · ${labelOf(scopeLabels, r['scopeType'])}'),
            subtitle: r['scopeName'] == null ? null : Text('${r['scopeName']}'),
            trailing: r['role'] == 'SPECTATOR' ? null : TextButton(onPressed: busy || u['id'] == me ? null : () => _revoke(u, r), child: const Text('Thu hồi')),
          ),
          if (u['id'] != me && (u['status'] == 'ACTIVE' || u['status'] == 'LOCKED')) Align(alignment: Alignment.centerRight, child: u['status'] == 'LOCKED'
            ? OutlinedButton.icon(onPressed: busy ? null : () => _setLocked(u, false), icon: const Icon(Icons.lock_open), label: const Text('Mở khóa tài khoản'))
            : TextButton.icon(onPressed: busy ? null : () => _setLocked(u, true), style: TextButton.styleFrom(foregroundColor: scheme.error), icon: const Icon(Icons.lock_outline), label: const Text('Khóa tài khoản'))),
        ]))),
        if (_searched && (_page > 1 || _users.length == 25)) Padding(padding: const EdgeInsets.symmetric(vertical: Space.sm), child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: Space.sm, runSpacing: Space.sm, children: [
          OutlinedButton.icon(onPressed: busy || _page <= 1 ? null : () { _page--; run(_search); }, icon: const Icon(Icons.chevron_left), label: const Text('Trang trước')),
          OutlinedButton.icon(onPressed: busy || _users.length < 25 ? null : () { _page++; run(_search); }, icon: const Icon(Icons.chevron_right), label: const Text('Trang sau')),
        ])),
        const SectionHeader('Nhật ký phân quyền và tài khoản', subtitle: '30 thay đổi gần nhất'),
        if (!busy && _audit.isEmpty) const Card(child: EmptyState(icon: Icons.history, message: 'Chưa có thay đổi vai trò nào.')),
        if (_audit.isNotEmpty) Card(child: Column(children: [for (final (i, a) in _audit.indexed) ...[
          if (i > 0) const Divider(height: 1),
          ListTile(
            leading: Icon(switch (a['action']) { 'ROLE_GRANTED' => Icons.add_circle_outline, 'ACCOUNT_LOCKED' => Icons.lock_outline, 'ACCOUNT_UNLOCKED' || 'ACCOUNT_LOCK_EXPIRED' => Icons.lock_open, 'SINGLE_APPROVER_ENABLED' || 'SINGLE_APPROVER_DISABLED' => Icons.person_outline, _ => Icons.remove_circle_outline },
              color: a['action'] == 'ROLE_GRANTED' || a['action'] == 'ACCOUNT_UNLOCKED' || a['action'] == 'ACCOUNT_LOCK_EXPIRED' ? Colors.green.shade700 : scheme.error),
            title: Text(adminAuditTitle(a)),
            subtitle: Text('${DateTime.tryParse('${a['at']}')?.toLocal().toString().substring(0, 16) ?? ''} — ${a['reason']}'),
          ),
        ]])),
        const SizedBox(height: Space.xl),
      ]),
    );
  }
}

/// Grant: role → allowed scope type → pick the scope by name (server search) → reason.
class _GrantDialog extends StatefulWidget {
  const _GrantDialog({required this.user, required this.dio});
  final Map user;
  final Dio dio;
  @override
  State<_GrantDialog> createState() => _GrantDialogState();
}

class _GrantDialogState extends State<_GrantDialog> {
  String _role = 'ORGANIZER';
  String _type = 'ORGANIZATION';
  final _q = TextEditingController(), _reason = TextEditingController();
  List<Map> _scopes = [];
  Map? _picked;
  String? _error;
  bool _loading = false;

  @override
  void initState() { super.initState(); _find(); }
  @override
  void dispose() { _q.dispose(); _reason.dispose(); super.dispose(); }

  Future<void> _find() async {
    if (_type == 'SYSTEM') { setState(() { _scopes = []; _picked = null; }); return; }
    setState(() { _loading = true; _error = null; });
    try { _scopes = ((await widget.dio.get('admin/scopes', queryParameters: {'type': _type, 'q': _q.text.trim()})).data as List).cast<Map>(); _picked = null; }
    on DioException catch (e) { _error = adminMessage(e); }
    finally { if (mounted) setState(() => _loading = false); }
  }

  bool get _ready => _reason.text.trim().length >= 5 && (_type == 'SYSTEM' || _picked != null);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Cấp vai trò cho ${widget.user['displayName']}'),
    content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(initialValue: _role, decoration: const InputDecoration(labelText: 'Vai trò'),
        items: [for (final r in grantableRoles) DropdownMenuItem(value: r, child: Text(labelOf(roleLabels, r)))],
        onChanged: (v) { setState(() { _role = v!; _type = scopeTypesFor(_role).first; }); _find(); }),
      const SizedBox(height: Space.sm),
      DropdownButtonFormField<String>(key: ValueKey(_role), initialValue: _type, decoration: const InputDecoration(labelText: 'Phạm vi'),
        items: [for (final s in scopeTypesFor(_role)) DropdownMenuItem(value: s, child: Text(labelOf(scopeLabels, s)))],
        onChanged: (v) { setState(() => _type = v!); _find(); }),
      if (_type != 'SYSTEM') ...[
        const SizedBox(height: Space.sm),
        TextField(controller: _q, decoration: InputDecoration(labelText: 'Tìm ${labelOf(scopeLabels, _type).toLowerCase()} theo tên', suffixIcon: IconButton(onPressed: _find, icon: const Icon(Icons.search), tooltip: 'Tìm')),
          onSubmitted: (_) => _find()),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ConstrainedBox(constraints: const BoxConstraints(maxHeight: 220), child: ListView(shrinkWrap: true, children: [
          for (final s in _scopes) ListTile(dense: true, title: Text('${s['name']}'), selected: _picked?['id'] == s['id'],
            leading: Icon(_picked?['id'] == s['id'] ? Icons.radio_button_checked : Icons.radio_button_unchecked), onTap: () => setState(() => _picked = s)),
          if (!_loading && _scopes.isEmpty) const Padding(padding: EdgeInsets.all(Space.sm), child: Text('Không có kết quả.')),
        ])),
      ] else const Padding(padding: EdgeInsets.only(top: Space.sm), child: Text('Vai trò toàn hệ thống: không cần chọn phạm vi.')),
      const SizedBox(height: Space.sm),
      TextField(controller: _reason, maxLength: 500, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Lý do (ít nhất 5 ký tự, ghi vào nhật ký kiểm toán)')),
    ]))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Hủy')),
      FilledButton(onPressed: !_ready ? null : () => Navigator.pop(context, {'role': _role, 'scopeType': _type, if (_type != 'SYSTEM') 'scopeId': _picked!['id'], 'reason': _reason.text.trim()}),
        child: const Text('Cấp vai trò')),
    ],
  );
}
