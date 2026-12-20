import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/ui/ui.dart';
import '../admin/admin_account_detail.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import '../teams/teams_pages.dart' show ApiPage;
import 'admin_ui.dart';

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
    'EMAIL_TAKEN' => 'Email đã tồn tại.',
    'SELF_RESET' => 'Hãy đổi mật khẩu trong hồ sơ của bạn.',
    'ADMIN_TARGET' => 'Không thể đặt lại mật khẩu của quản trị viên.',
    'SYNTHETIC_TARGET' => 'Không thể đặt lại mật khẩu của tài khoản mô phỏng.',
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
    'ACCOUNT_CREATED_BY_ADMIN' => '$actor tạo tài khoản · $target',
    'PASSWORD_RESET_BY_ADMIN' => '$actor đặt lại mật khẩu · $target',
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
  void initState() { super.initState(); Future.microtask(() => run(() async { unawaited(_loadPending()); await _search(); await _loadAudit(); })); }
  @override
  void dispose() { _q.dispose(); super.dispose(); }

  int? _pending;

  Future<void> _loadPending() async {
    try {
      final response = await auth.dio.get('admin/organizer-requests', queryParameters: {'status': 'PENDING'});
      final items = response.data;
      if (mounted && items is List) setState(() => _pending = items.length);
    } on DioException {
      // The optional queue must not block account management.
    }
  }

  void _openDetail(Map u) {
    showAdminAccountDetail(context, user: u, dio: auth.dio, onChanged: () {
      if (mounted) run(_refresh);
    });
  }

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

  Future<void> _accountDialog([Map? user]) async {
    final saved = await showDialog<bool>(context: context, barrierDismissible: false,
      builder: (_) => _AccountDialog(dio: auth.dio, user: user));
    if (!mounted || saved != true) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      user == null ? 'Đã tạo tài khoản.' : 'Đã đặt lại mật khẩu.')));
    await run(_refresh);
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
    return showDialog<(String, String)>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(scrollable: true,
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

  void _selectFilter(String filter) {
    setState(() => _filter = filter);
    _newSearch();
  }

  Widget _hero() {
    final theme = Theme.of(context);
    final name = '${auth.user?['displayName'] ?? ''}'.trim();
    final locked = _counts['LOCKED'] as int?;
    final pending = _pending;
    final clear = locked == 0 && pending == 0;
    Widget pill(IconData icon, String text, VoidCallback? action) => TextButton.icon(
      style: TextButton.styleFrom(foregroundColor: Colors.white, backgroundColor: Colors.white12,
        disabledForegroundColor: Colors.white70, shape: const StadiumBorder()),
      onPressed: action, icon: Icon(icon, size: 18), label: Text(text),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: Space.md),
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [
          theme.brightness == Brightness.dark ? AppColors.navyDeep : AppColors.navy,
          Color.lerp(AppColors.navy, AppColors.brandDeep, .8)!,
        ])),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Xin chào, ${name.isEmpty ? 'Quản trị viên' : name}', style: theme.textTheme.titleSmall?.copyWith(color: Colors.white)),
        const SizedBox(height: Space.xs),
        Semantics(header: true, child: Text('Quản trị phân quyền',
          style: theme.textTheme.headlineSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w800))),
        const SizedBox(height: Space.xs),
        const Text('Quản lý tài khoản, phân quyền và theo dõi nhật ký thay đổi.', style: TextStyle(color: Colors.white)),
        if (clear || (pending ?? 0) > 0 || (locked ?? 0) > 0) const SizedBox(height: Space.sm),
        if (clear) const Text('Không có việc tồn đọng', style: TextStyle(color: Colors.white)),
        Wrap(spacing: Space.sm, children: [
          if (pending != null && pending > 0)
            pill(Icons.pending_actions, '$pending yêu cầu tổ chức chờ duyệt', () => context.go('/admin/organizer-requests')),
          if (locked != null && locked > 0)
            pill(Icons.lock_outline, '$locked tài khoản bị khóa', busy ? null : () => _selectFilter('LOCKED')),
        ]),
      ]),
    );
  }

  Widget _overview(ColorScheme scheme) {
    final chart = AdminRoleChart(total: _counts['ALL'] as int? ?? 0, roles: [
      for (final (key, label) in userFilters)
        if (!const {'ALL', 'LOCKED', 'PLAYER'}.contains(key) && (_counts[key] as int? ?? 0) > 0)
          (label: label, color: roleColor(key), count: _counts[key] as int),
    ]);
    if (MediaQuery.sizeOf(context).width < 900) {
      return Column(children: [_stats(scheme), const SizedBox(height: Space.md), chart]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(flex: 3, child: _stats(scheme)),
      const SizedBox(width: Space.md),
      Expanded(flex: 2, child: chart),
    ]);
  }

  Widget _stats(ColorScheme scheme) => LayoutBuilder(builder: (context, box) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    final columns = (box.maxWidth / 155).floor().clamp(2, 6);
    final width = (box.maxWidth - Space.sm * (columns - 1)) / columns;
    final tiles = [
      for (final (key, label) in userFilters)
        if (_counts[key] is int) SizedBox(width: compact ? 148 : width, child: AdminStatTile(compact: compact,
          icon: switch (key) {
            'ALL' => Icons.people_alt_outlined,
            'LOCKED' => Icons.lock_outline,
            'PLAYER' => Icons.sports_soccer,
            'VENUE_OWNER' => Icons.stadium_outlined,
            'VENUE_STAFF' => Icons.badge_outlined,
            _ => roleIcon(key),
          },
          color: switch (key) {
            'ALL' => scheme.primary,
            'LOCKED' => scheme.error,
            'PLAYER' => AppColors.pitch,
            _ => roleColor(key),
          },
          label: key == 'ALL' ? 'Tổng tài khoản' : label,
          value: _counts[key] as int, selected: _filter == key,
          onTap: busy ? null : () => _selectFilter(key),
        )),
    ];
    if (compact) {
      return SizedBox(height: 72, child: ListView.separated(
        scrollDirection: Axis.horizontal, itemCount: tiles.length,
        itemBuilder: (_, index) => tiles[index],
        separatorBuilder: (_, _) => const SizedBox(width: Space.sm),
      ));
    }
    return Wrap(spacing: Space.sm, runSpacing: Space.sm, children: tiles);
  });

  Widget _searchCard() => Card(child: Padding(padding: const EdgeInsets.all(Space.md),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      LayoutBuilder(builder: (context, box) {
        final search = TextField(controller: _q, onSubmitted: (_) => _newSearch(),
          decoration: const InputDecoration(labelText: 'Tìm tài khoản (email hoặc tên)', prefixIcon: Icon(Icons.search)));
        final actions = Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
          FilledButton.tonal(onPressed: busy ? null : _newSearch, child: const Text('Tìm')),
          FilledButton.icon(onPressed: busy ? null : () => _accountDialog(),
            icon: const Icon(Icons.person_add_outlined), label: const Text('Tạo tài khoản')),
        ]);
        if (box.maxWidth < 680) {
          return Column(children: [search, const SizedBox(height: Space.sm), actions]);
        }
        return Row(children: [Expanded(child: search), const SizedBox(width: Space.md), actions]);
      }),
      const SizedBox(height: Space.sm),
      Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
        for (final (key, label) in userFilters) ChoiceChip(
          label: Text(label), selected: _filter == key, showCheckmark: false,
          onSelected: busy ? null : (_) => _selectFilter(key)),
      ]),
    ])));

  Widget _account(Map u, bool self) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final roles = (u['roles'] as List).cast<Map>();
    final active = u['status'] == 'ACTIVE';
    final locked = u['status'] == 'LOCKED';
    final player = playerLine(u['players']);
    final badge = StatusBadge(active ? 'Hoạt động' : locked
        ? 'Bị ${accountBadge('LOCKED', u['lockedUntil']).toLowerCase()}' : accountBadge(u['status'] as String?, u['lockedUntil']),
      tone: active ? BadgeTone.success : locked ? BadgeTone.danger : BadgeTone.warning,
      icon: active ? Icons.check_circle_outline : locked ? Icons.lock_outline : null);
    return Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Card(child: Padding(
      padding: const EdgeInsets.all(Space.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(button: true, label: 'Xem chi tiết tài khoản ${u['displayName']}',
          child: InkWell(onTap: () => _openDetail(u), borderRadius: BorderRadius.circular(12),
          child: Row(children: [
          InitialsAvatar(name: '${u['displayName']}', color: roles.isEmpty ? scheme.primary : roleColor('${roles.first['role']}')),
          const SizedBox(width: Space.sm),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${u['displayName']}${self ? ' (bạn)' : ''}', style: t.titleMedium),
            Text('${u['email'] ?? u['username'] ?? ''}', style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            if (player != null) Row(children: [
              Icon(Icons.sports_soccer, size: 14, color: scheme.primary), const SizedBox(width: 4),
              Flexible(child: Text(player, style: t.bodySmall?.copyWith(color: scheme.primary))),
            ]),
          ])),
          if (MediaQuery.sizeOf(context).width >= 600) badge,
        ]))),
        if (MediaQuery.sizeOf(context).width < 600)
          Padding(padding: const EdgeInsets.only(top: Space.sm), child: badge),
        const SizedBox(height: Space.sm),
        if (roles.isEmpty) Text('Chưa có vai trò nào ngoài khán giả mặc định.', style: t.bodySmall)
        else Wrap(spacing: Space.sm, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final r in roles) RoleChip(role: '${r['role']}',
            scopeName: [labelOf(scopeLabels, r['scopeType']), if (r['scopeName'] != null) r['scopeName']].join(' · '),
            enabled: !busy && !self, onRevoke: r['role'] == 'SPECTATOR' ? null : () => _revoke(u, r)),
        ]),
        const Divider(height: Space.lg),
        Align(alignment: Alignment.centerRight, child: Wrap(alignment: WrapAlignment.end, spacing: Space.sm, runSpacing: Space.xs, children: [
          FilledButton.tonalIcon(onPressed: busy || self || !active ? null : () => _grant(u),
            icon: const Icon(Icons.add_moderator_outlined), label: const Text('Cấp vai trò')),
          if (!self && !roles.any((r) => r['role'] == 'ADMIN'))
            TextButton.icon(onPressed: busy ? null : () => _accountDialog(u), icon: const Icon(Icons.key), label: const Text('Đặt lại mật khẩu')),
          if (!self && locked)
            OutlinedButton.icon(onPressed: busy ? null : () => _setLocked(u, false), icon: const Icon(Icons.lock_open), label: const Text('Mở khóa tài khoản')),
          if (!self && active)
            TextButton.icon(onPressed: busy ? null : () => _setLocked(u, true), style: TextButton.styleFrom(foregroundColor: scheme.error),
              icon: const Icon(Icons.lock_outline), label: const Text('Khóa tài khoản')),
        ])),
      ]),
    )));
  }

  Widget _event(Map a, bool last) {
    final theme = Theme.of(context);
    final (icon, color) = switch (a['action']) {
      'ACCOUNT_CREATED_BY_ADMIN' => (Icons.person_add_outlined, AppColors.pitch),
      'PASSWORD_RESET_BY_ADMIN' => (Icons.key, AppColors.skyDeep),
      'ROLE_GRANTED' => (Icons.add_moderator_outlined, AppColors.pitch),
      'ROLE_REVOKED' => (Icons.remove_moderator_outlined, theme.colorScheme.error),
      'ACCOUNT_LOCKED' => (Icons.lock_outline, theme.colorScheme.error),
      'ACCOUNT_UNLOCKED' || 'ACCOUNT_LOCK_EXPIRED' => (Icons.lock_open, AppColors.pitch),
      'SINGLE_APPROVER_ENABLED' || 'SINGLE_APPROVER_DISABLED' => (Icons.person_outline, AppColors.violet),
      'SEASON_DELETED' => (Icons.delete_outline, theme.colorScheme.error),
      'SEASON_SUSPENDED' => (Icons.pause_circle_outline, AppColors.warning),
      'SEASON_UNSUSPENDED' => (Icons.play_circle_outline, AppColors.pitch),
      _ => (Icons.history, theme.colorScheme.primary),
    };
    return Stack(children: [
      if (!last) Positioned(left: 16, top: 32, bottom: 0, width: 1, child: ColoredBox(color: theme.colorScheme.outlineVariant)),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(radius: 16, backgroundColor: color, child: Icon(icon, size: 17, color: Colors.white)),
        const SizedBox(width: Space.sm),
        Expanded(child: Padding(padding: EdgeInsets.only(bottom: last ? 0 : Space.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(adminAuditTitle(a), style: theme.textTheme.titleSmall),
            Text([shortDate('${a['at']}', time: true), if (a['reason'] != null) a['reason']].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]))),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final me = auth.user?['id'];
    return Scaffold(
      body: PageBody(children: [
        _hero(),
        if (_counts.isNotEmpty) ...[_overview(scheme), const SizedBox(height: Space.md)],
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: NoticeBanner(notice!))),
        _searchCard(),
        if (_searched) SectionHeader('Tài khoản', subtitle: 'Trang $_page · ${_users.length} tài khoản${_filter == 'ALL' ? '' : ' · lọc: ${userFilters.firstWhere((f) => f.$1 == _filter).$2}'}'),
        if (_searched && !busy && _users.isEmpty) const Card(child: EmptyState(icon: Icons.person_search_outlined, message: 'Không tìm thấy tài khoản phù hợp.')),
        for (final u in _users) _account(u, u['id'] == me),
        if (_searched && (_page > 1 || _users.length == 25)) Padding(padding: const EdgeInsets.symmetric(vertical: Space.sm), child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: Space.sm, runSpacing: Space.sm, children: [
          OutlinedButton.icon(onPressed: busy || _page <= 1 ? null : () { _page--; run(_search); }, icon: const Icon(Icons.chevron_left), label: const Text('Trang trước')),
          OutlinedButton.icon(onPressed: busy || _users.length < 25 ? null : () { _page++; run(_search); }, icon: const Icon(Icons.chevron_right), label: const Text('Trang sau')),
        ])),
        const SectionHeader('Nhật ký phân quyền và tài khoản', subtitle: '30 thay đổi gần nhất'),
        if (!busy && _audit.isEmpty) const Card(child: EmptyState(icon: Icons.history, message: 'Chưa có thay đổi vai trò nào.')),
        if (_audit.isNotEmpty) Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(children: [
          for (final (i, a) in _audit.indexed) _event(a, i == _audit.length - 1),
        ]))),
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

class _AccountDialog extends StatefulWidget {
  const _AccountDialog({required this.dio, required this.user});
  final Dio dio;
  final Map? user;

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _reason = TextEditingController();
  bool _visible = false;
  bool _saving = false;
  String? _error;
  bool get _creating => widget.user == null;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _password.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _generate() {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%';
    final random = Random.secure();
    _password.text = List.generate(12, (_) => alphabet[random.nextInt(alphabet.length)]).join();
  }

  String? _validate() {
    if (_creating) {
      if (_email.text.trim().runes.length > 254 ||
          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(_email.text.trim())) {
        return 'Email không hợp lệ.';
      }
      final length = _name.text.trim().runes.length;
      if (length < 2 || length > 100) return 'Tên hiển thị cần từ 2 đến 100 ký tự.';
    }
    final size = _password.text.runes.length;
    if (size < 12 || size > 128) return 'Mật khẩu cần từ 12 đến 128 ký tự.';
    final length = _reason.text.trim().runes.length;
    if (!_creating && length < 5) return 'Lý do cần ít nhất 5 ký tự.';
    if (length > 500) return 'Lý do không được quá 500 ký tự.';
    return null;
  }

  Future<void> _save() async {
    setState(() => _error = _validate());
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      await widget.dio.post(_creating ? 'admin/users' : 'admin/users/${widget.user!['id']}/password', data: {
        if (_creating) 'email': _email.text.trim(),
        if (_creating) 'displayName': _name.text.trim(),
        'password': _password.text,
        if (_reason.text.trim().isNotEmpty) 'reason': _reason.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } on DioException catch (e) {
      if (!mounted) return;
      final data = e.response?.data;
      setState(() {
        _saving = false;
        _error = switch (data is Map ? data['code'] : null) {
          'WEAK_PASSWORD' => 'Mật khẩu chưa đủ mạnh.',
          'INVALID_INPUT' when data['fieldErrors'] is Map && (data['fieldErrors'] as Map).containsKey('password') => 'Mật khẩu cần từ 12 đến 128 ký tự.',
          'INVALID_INPUT' => 'Kiểm tra thông tin đã nhập. Không ghi mật khẩu vào các trường khác.',
          'NOT_FOUND' => 'Không tìm thấy tài khoản.',
          _ => adminMessage(e),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      title: Text(_creating ? 'Tạo tài khoản' : 'Đặt lại mật khẩu'),
      content: SizedBox(width: 420, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_creating) ...[
          TextField(controller: _email, enabled: !_saving, keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email')),
          const SizedBox(height: Space.sm),
          TextField(controller: _name, enabled: !_saving, decoration: const InputDecoration(labelText: 'Tên hiển thị')),
        ] else ...[
          Text("${widget.user!['displayName']} · ${widget.user!['email']}"),
          const Text('Tài khoản sẽ bị đăng xuất khỏi mọi thiết bị'),
        ],
        const SizedBox(height: Space.sm),
        TextField(controller: _password, enabled: !_saving, obscureText: !_visible,
          autocorrect: false, enableSuggestions: false, enableIMEPersonalizedLearning: false,
          decoration: InputDecoration(labelText: _creating ? 'Mật khẩu' : 'Mật khẩu mới',
            helperText: '12–128 ký tự',
            suffixIcon: IconButton(tooltip: _visible ? 'Ẩn mật khẩu' : 'Hiện mật khẩu',
              onPressed: () => setState(() => _visible = !_visible),
              icon: Icon(_visible ? Icons.visibility_off : Icons.visibility)))),
        Wrap(children: [
          TextButton.icon(onPressed: _saving ? null : _generate, icon: const Icon(Icons.shuffle), label: const Text('Tạo ngẫu nhiên')),
          IconButton(tooltip: 'Sao chép mật khẩu', icon: const Icon(Icons.copy),
            onPressed: _saving ? null : () async {
              if (_password.text.isEmpty) return;
              await Clipboard.setData(ClipboardData(text: _password.text));
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã sao chép mật khẩu.')));
            }),
        ]),
        TextField(controller: _reason, enabled: !_saving, maxLines: 2,
          decoration: InputDecoration(labelText: _creating ? 'Lý do (không bắt buộc)' : 'Lý do (bắt buộc)')),
        if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ])),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Hủy')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_creating ? 'Tạo' : 'Đặt lại')),
      ],
    ),
  );
}
