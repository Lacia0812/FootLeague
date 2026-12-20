import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../matches/referee_response.dart';
import '../assistant/assistant_entry.dart';
import 'auth_repository.dart';
import '../../core/feature_flags.dart';
import '../../core/theme/theme_mode.dart';
import '../../shared/ui/ui.dart';
import 'auth_page.dart';
import 'profile_photo.dart';
import 'organizer_request_card.dart';
import '../booking/booking_models.dart' show canOperateVenues;
import '../community/community_models.dart' show isTeamManager;

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({super.key});
  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}
class _DashboardPageState extends ConsumerState<DashboardPage> {
  bool _busy = true;
  String? _notice;
  List<dynamic> _sessions = [];
  List<dynamic> _tasks = [];
  Map _dash = const {};
  Map<String, String> _scopes = const {};
  bool _allSessions = false, _allTasks = false;
  @override
  void initState() { super.initState(); Future.microtask(_load); }
  Future<void> _load() async {
    await _run(() async {
      final auth = ref.read(authRepositoryProvider);
      await auth.restore();
      if (auth.user == null) { if (mounted) context.go('/login'); return; }
      await auth.loadUser();
      _loadScopes(auth, (auth.user!['roles'] as List?) ?? const []);
      _sessions = (await auth.dio.get('me/sessions')).data as List;
      _tasks = ((await auth.dio.get('me/matches')).data['matches'] as List).where((m) => m['task'] != 'FOLLOW').toList(); // trận theo dõi chỉ ở "Lịch của tôi"
      _dash = (await auth.dio.get('me/dashboard')).data as Map; // FR-34: counts computed by the server from current bindings
    });
  }
  Future<void> _run(Future<void> Function() action) async {
    if (mounted) setState(() { _busy = true; _notice = null; });
    try { await action(); }
    on DioException catch (error) { if (mounted) setState(() { _notice = authErrorMessage(error); }); }
    catch (_) { if (mounted) setState(() { _notice = 'Không thể mở phiên an toàn. Vui lòng thử lại.'; }); }
    finally { if (mounted) setState(() { _busy = false; }); }
  }
  /// Names of the organizations, seasons and teams the roles are for; a name that cannot be read is simply left out.
  Future<void> _loadScopes(AuthRepository auth, List roles) async {
    final names = <String, String>{};
    await Future.wait([for (final r in roles.where((r) => _scopeId(r) != null).take(8)) () async {
      try { names[_scopeId(r)!] = '${(await auth.dio.get('me/scopes/${r['scope_type']}/${_scopeId(r)}')).data['name']}'; } on DioException { /* keep the scope kind only */ }
    }()]);
    if (mounted) setState(() => _scopes = names);
  }
  static String? _scopeId(dynamic r) => switch (r['scope_type']) { 'ORGANIZATION' => r['organization_id'], 'SEASON' => r['season_id'], 'TEAM' => r['team_id'], _ => null } as String?;

  Future<void> _logout({bool all = false}) => _run(() async { await ref.read(authRepositoryProvider).logout(all: all); _sessions = []; if (mounted) context.go('/login'); });

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authRepositoryProvider); final flags = flagsOf(ref);
    return ListenableBuilder(listenable: auth, builder: (context, _) {
      final user = auth.user; final all = (user?['roles'] as List?) ?? const [];
      // Everyone is a spectator: worth a mention only when it is the one role they have.
      final others = all.where((r) => r['role'] != 'SPECTATOR').toList(); final roles = others.isEmpty ? all : others;
      return Scaffold(body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 980;
        final main = user == null ? const <Widget>[] : _main(context, all, flags); final side = user == null ? const <Widget>[] : _side(context, roles);
        return PageBody(maxWidth: _maxWidth, padTop: false, hero: _hero(context, auth, roles, box.maxWidth), children: [
          SizedBox(height: 4, child: _busy ? const LinearProgressIndicator() : null),
          if (_notice != null) user == null ? ErrorState(message: _notice!, onRetry: _load) : Padding(padding: const EdgeInsets.only(top: Space.md), child: Semantics(liveRegion: true, child: NoticeBanner(_notice!))),
          if (wide && user != null) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: main)), const SizedBox(width: Space.xl),
            SizedBox(width: 350, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: side)),
          ]) else ...[...main, ...side],
        ]);
      }));
    });
  }

  static const _maxWidth = 1120.0;
  Widget _hero(BuildContext context, AuthRepository auth, List roles, double width) {
    final t = Theme.of(context).textTheme; final user = auth.user; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact; final stacked = width < 620;
    final photo = Semantics(container: true, button: true, label: 'Đổi ảnh hồ sơ', onTap: () => showProfileEditor(context), excludeSemantics: true, child: InkWell(customBorder: const CircleBorder(), onTap: () => showProfileEditor(context),
      child: Stack(clipBehavior: Clip.none, children: [
        Container(padding: const EdgeInsets.all(4), decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: .16), border: Border.all(color: Colors.white.withValues(alpha: .35))),
          // Initials and crests have see-through corners: give them a solid disc on the dark banner.
          child: DecoratedBox(decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white), child: ProfileAvatar(auth: auth, size: 96))),
        Positioned(right: 0, bottom: 0, child: Container(width: 34, height: 34, decoration: BoxDecoration(color: AppColors.brand, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)), child: const Icon(Icons.photo_camera, size: 17, color: Colors.white))),
      ])));
    final about = Column(crossAxisAlignment: stacked ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
      Text('${user?['displayName'] ?? ''}', textAlign: stacked ? TextAlign.center : null, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.headlineMedium?.copyWith(color: Colors.white)),
      const SizedBox(height: 2),
      Text('${user?['email'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: .75))),
      const SizedBox(height: Space.md),
      Wrap(alignment: stacked ? WrapAlignment.center : WrapAlignment.start, spacing: Space.sm, runSpacing: Space.xs, children: [for (final r in {for (final role in roles) '${role['role']}'}) Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5), decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(999), border: Border.all(color: Colors.white.withValues(alpha: .25))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(_roleIcon(r), size: 16, color: const Color(0xffffb27a)), const SizedBox(width: 6), Flexible(child: Text(labelOf(roleLabels, r), style: t.labelMedium?.copyWith(color: Colors.white)))]))]),
    ]);
    final edit = FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppColors.navy), onPressed: () => showProfileEditor(context), icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Sửa hồ sơ'));
    final light = ButtonStyle(foregroundColor: WidgetStateProperty.resolveWith((s) => Colors.white.withValues(alpha: s.contains(WidgetState.disabled) ? .5 : 1)), iconColor: WidgetStateProperty.resolveWith((s) => Colors.white.withValues(alpha: s.contains(WidgetState.disabled) ? .5 : 1)), overlayColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: .12)));
    return HeroBackdrop(child: Padding(
      padding: pageSidePadding(width, maxWidth: _maxWidth).add(EdgeInsets.only(top: Space.md, bottom: stacked ? Space.xl : 36)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Theme(data: Theme.of(context).copyWith(textButtonTheme: TextButtonThemeData(style: light.merge(Theme.of(context).textButtonTheme.style)), iconButtonTheme: IconButtonThemeData(style: light.merge(Theme.of(context).iconButtonTheme.style))),
          child: Row(children: [
            Expanded(child: Semantics(header: true, child: Text('Tài khoản', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleLarge?.copyWith(color: Colors.white)))),
            const AssistantEntryButton(label: 'Việc cần xử lý', icon: Icons.checklist_rtl, ask: 'Tôi cần xử lý những việc gì?', topic: null),
            if (phone) const ThemeToggle(color: Colors.white),
            IconButton(onPressed: _busy ? null : _load, tooltip: 'Tải lại quyền hiện hành', icon: const Icon(Icons.refresh)),
            // Always at the top: Flutter Web only builds what is in view, so a logout at the bottom of a long page was unreachable.
            width < 720 ? IconButton(onPressed: _busy ? null : _logout, tooltip: 'Đăng xuất', icon: const Icon(Icons.logout)) : TextButton.icon(onPressed: _busy ? null : _logout, icon: const Icon(Icons.logout), label: const Text('Đăng xuất')),
          ])),
        if (user != null) ...[
          SizedBox(height: stacked ? Space.md : Space.xl),
          if (stacked) ...[Center(child: photo), const SizedBox(height: Space.md), about, const SizedBox(height: Space.lg), Center(child: edit)]
          else Row(children: [photo, const SizedBox(width: Space.xl), Expanded(child: about), const SizedBox(width: Space.lg), edit]),
        ],
      ]),
    ));
  }
  static IconData _roleIcon(Object? role) => switch (role) {
    'ADMIN' => Icons.admin_panel_settings_outlined, 'ORGANIZER' => Icons.emoji_events_outlined, 'TEAM_MANAGER' => Icons.shield_outlined, 'REFEREE' => Icons.sports, 'VENUE_OWNER' || 'VENUE_MANAGER' || 'VENUE_STAFF' => Icons.stadium_outlined, _ => Icons.visibility_outlined,
  };

  /// Rows of one card separated by thin lines.
  Widget _rows(List<Widget> rows) => Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, r) in rows.indexed) ...[if (i > 0) const Divider(height: 1), r]]));
  /// One quiet line instead of a tall empty box.
  Widget _blank(IconData icon, String text, {String? action, String? path}) => Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: Space.md, runSpacing: Space.sm, children: [
    Row(mainAxisSize: MainAxisSize.min, children: [IconTile(icon: icon, color: AppColors.muted, size: 42), const SizedBox(width: Space.md), Flexible(child: Text(text))]),
    if (action != null) TextButton(onPressed: () => context.go(path!), child: Text(action)),
  ])));

  /// What the account is for: things to approve, own matches and teams, shortcuts, follows.
  List<Widget> _main(BuildContext context, List roles, FeatureFlags flags) {
    final c = Theme.of(context).colorScheme;
    final admin = roles.any((r) => r['role'] == 'ADMIN'), organizer = roles.any((r) => r['role'] == 'ORGANIZER');
    final review = _dash['review'] as Map?; final teams = (_dash['teams'] as List?) ?? const []; final followed = (_dash['followed'] as List?) ?? const [];
    Widget count(IconData icon, String label, Object? n) { final waiting = n != 0; final value = '${n ?? 0}';
      return Semantics(container: true, button: true, label: '$label: $value', onTap: () => context.go('/manage'), excludeSemantics: true,
        child: KpiTile(icon: icon, label: label, value: value, color: waiting ? AppColors.orangeDeep : AppColors.muted, onTap: () => context.go('/manage'))); }
    return [
      if (review != null) ...[
        SectionHeader('Việc cần duyệt', subtitle: 'Trong ${review['seasons']} mùa giải bạn quản lý'),
        CardGrid(minTileWidth: 260, children: [count(Icons.how_to_reg_outlined, 'Đăng ký chờ duyệt', review['registrations']), count(Icons.fact_check_outlined, 'Biên bản chờ duyệt', review['reports'])]),
      ],
      if (!admin || _tasks.isNotEmpty) ...[
        const SectionHeader('Công việc của tôi'),
        if (_tasks.isEmpty) _blank(Icons.task_alt, 'Chưa có trận nào được giao cho bạn.') else _rows([
          for (final task in _allTasks ? _tasks : _tasks.take(4)) _task(context, task as Map),
          if (!_allTasks && _tasks.length > 4) TextButton(onPressed: () => setState(() => _allTasks = true), child: Text('Xem thêm ${_tasks.length - 4} trận')),
        ]),
      ],
      if (teams.isNotEmpty) ...[
        const SectionHeader('Đội tôi quản lý'),
        _rows([for (final team in teams) ListTile(leading: TeamCrest(name: '${team['name']}', size: 40), title: Text('${team['name']}'), subtitle: const Text('Hồ sơ đội'), trailing: const Icon(Icons.chevron_right), onTap: () => context.go('/teams/${team['id']}'))]),
      ],
      const SectionHeader('Lối tắt'),
      CardGrid(minTileWidth: 290, children: [
        if (admin) ...[
          ShortcutTile(icon: Icons.admin_panel_settings_outlined, title: 'Quản trị phân quyền', description: 'Tìm tài khoản, cấp và thu hồi vai trò', onTap: () => context.go('/admin')),
          ShortcutTile(icon: Icons.how_to_reg_outlined, title: 'Yêu cầu làm BTC', description: 'Duyệt người xin tổ chức giải', onTap: () => context.go('/admin/organizer-requests')),
        ],
        if (organizer) ShortcutTile(icon: Icons.dashboard_customize_outlined, title: 'Quản lý mùa giải', description: 'Điều lệ, đăng ký, lịch, duyệt kết quả', onTap: () => context.go('/manage')),
        if (!admin) ShortcutTile(icon: Icons.shield_outlined, title: 'Đội của tôi', description: 'Hồ sơ đội, cầu thủ, đăng ký mùa giải', onTap: () => context.go('/teams')),
        ShortcutTile(icon: Icons.explore_outlined, title: 'Giải đấu công khai', description: 'Khám phá và theo dõi giải', onTap: () => context.go('/seasons')),
        if (flags.booking) ...[
          if (!admin) ShortcutTile(icon: Icons.stadium_outlined, title: 'Đặt sân', description: 'Tìm sân và khung giờ trống', onTap: () => context.go('/venues')),
          if (!admin) ShortcutTile(icon: Icons.receipt_long_outlined, title: 'Lịch đặt sân của tôi', description: 'Các lượt đã đặt và trạng thái', onTap: () => context.go('/bookings')),
          if (canOperateVenues(roles)) ShortcutTile(icon: Icons.store_mall_directory_outlined, title: 'Cho thuê sân', description: 'Yêu cầu chờ duyệt, lịch sân, thu tiền', onTap: () => context.go('/manage/rental')),
        ],
        if (flags.community) ...[
          if (isTeamManager(roles)) ShortcutTile(icon: Icons.handshake_outlined, title: 'Bắt đối giao hữu', description: 'Tìm đối thủ và gửi lời mời', onTap: () => context.go('/friendly')),
          if (!admin) ShortcutTile(icon: Icons.how_to_vote_outlined, title: 'Bình chọn giải thưởng', description: 'Bầu cho cầu thủ bạn thích', onTap: () => context.go('/polls')),
        ],
      ]),
      if (!admin) Padding(padding: const EdgeInsets.only(top: Space.lg), child: OrganizerRequestCard(isOrganizer: organizer, onApproved: _load)),
      if (!admin || followed.isNotEmpty) ...[
        SectionHeader('Đang theo dõi (${followed.length})', action: followed.length > 5 ? TextButton(onPressed: () => context.go('/follows'), child: const Text('Xem tất cả')) : null),
        if (followed.isEmpty) _blank(Icons.star_outline, 'Bạn chưa theo dõi giải hoặc đội nào.', action: 'Khám phá giải đấu', path: '/seasons')
        else _rows([for (final f in followed.take(5)) ListTile(
          leading: f['competition_id'] != null ? IconTile(icon: Icons.emoji_events_outlined, color: c.primary, size: 40) : TeamCrest(name: '${f['team'] ?? ''}', size: 40),
          title: Text('${f['competition'] ?? f['team'] ?? ''}'), subtitle: Text(f['competition_id'] != null ? 'Giải đấu' : 'Đội'), trailing: const Icon(Icons.chevron_right), onTap: () => context.go('/follows'))]),
      ],
    ];
  }

  Widget _task(BuildContext context, Map task) {
    final c = Theme.of(context).colorScheme; final kind = task['task'];
    String team(String side) => task[side] == '' ? 'Chưa xác định' : '${task[side]}';
    final action = kind == 'REFEREE' ? FilledButton(onPressed: () => context.go('/matches/${task['id']}/live'), child: const Text('Mở trận'))
      : kind == 'PLAYER' ? OutlinedButton(onPressed: () => context.go('/schedule'), child: const Text('Báo tham gia'))
      : task['ownTeamId'] != null ? OutlinedButton(onPressed: () => context.go('/lineups/${task['id']}/${task['ownTeamId']}'), child: const Text('Đội hình')) : null;
    final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact; // the button goes under the text so team names keep the full width
    return ListTile(
      leading: CircleAvatar(backgroundColor: c.primaryContainer, child: Icon(kind == 'REFEREE' ? Icons.sports : kind == 'PLAYER' ? Icons.directions_run : Icons.shield_outlined, color: c.onPrimaryContainer)),
      title: Text('${team('home')} – ${team('away')}'),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${kind == 'REFEREE' ? 'Điều hành trận' : kind == 'PLAYER' ? 'Bạn thi đấu${task['availability'] == null ? ' (chưa báo tham gia)' : ''}' : 'Đội của bạn'} • ${labelOf(matchStatusLabels, task['status'])}${task['startsAt'] != null ? ' • ${shortDate(task['startsAt'] as String, time: true)}' : ''}'),
        if (kind == 'REFEREE') RefereeResponse(match: task, onChanged: _load),
        if (phone && action != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: action),
      ]),
      trailing: phone ? null : action);
  }

  /// Settings and security: appearance, notifications, roles, signed-in devices.
  List<Widget> _side(BuildContext context, List roles) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final auth = ref.read(authRepositoryProvider);
    final devices = _allSessions ? _sessions : _sessions.take(4).toList();
    return [
      const SectionHeader('Cài đặt'),
      Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Giao diện', style: t.titleSmall), const SizedBox(height: Space.sm),
          SegmentedButton<ThemeMode>(showSelectedIcon: false, style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6))),
            segments: const [ButtonSegment(value: ThemeMode.light, label: Text('Sáng', maxLines: 1)), ButtonSegment(value: ThemeMode.dark, label: Text('Tối', maxLines: 1)), ButtonSegment(value: ThemeMode.system, label: Text('Hệ thống', maxLines: 1))],
            selected: {ref.watch(themeModeProvider)}, onSelectionChanged: (v) => ref.read(themeModeProvider.notifier).set(v.first)),
        ])),
        const Divider(height: 1),
        ListTile(leading: Icon(Icons.notifications_active_outlined, color: c.primary), title: const Text('Cài đặt thông báo'), subtitle: const Text('Chọn loại muốn nhận'), trailing: const Icon(Icons.chevron_right), onTap: () => context.go('/settings/notifications')),
      ])),
      const SectionHeader('Vai trò và phạm vi'),
      _rows([for (final role in roles) ListTile(
        leading: Icon(_roleIcon(role['role']), color: c.primary), title: Text(labelOf(roleLabels, role['role'])),
        subtitle: Text([labelOf(scopeLabels, role['scope_type']), ?(role['scope_name'] as String? ?? _scopes[_scopeId(role)])].join(' · ')))]),
      const SectionHeader('Thiết bị đang đăng nhập'),
      _rows([
        for (final session in devices) ListTile(
          leading: Icon(session['platform'] == 'WEB' ? Icons.language : Icons.smartphone), title: Text('${session['deviceLabel']}', maxLines: 1, overflow: TextOverflow.ellipsis), subtitle: Text(session['platform'] == 'WEB' ? 'Trình duyệt' : 'Ứng dụng'),
          trailing: session['current'] == true ? const StatusBadge('Hiện tại', tone: BadgeTone.success) : TextButton(onPressed: _busy ? null : () async {
            if (!await confirmAction(context, 'Thu hồi thiết bị này?', detail: '${session['deviceLabel']} sẽ bị đăng xuất ngay.', action: 'Thu hồi', danger: true) || !mounted) return;
            await _run(() async {
              await auth.dio.delete('me/sessions/${session['id']}');
              _sessions = (await auth.dio.get('me/sessions')).data as List;
            });
            if (context.mounted) showDone(context, 'Đã thu hồi thiết bị.');
          }, child: const Text('Thu hồi'))),
        if (_sessions.length > devices.length) TextButton(onPressed: () => setState(() => _allSessions = true), child: Text('Xem thêm ${_sessions.length - devices.length} thiết bị')),
        TextButton.icon(style: TextButton.styleFrom(foregroundColor: c.error, minimumSize: const Size.fromHeight(52), shape: const RoundedRectangleBorder()), onPressed: _busy ? null : () async { if (await confirmAction(context, 'Đăng xuất tất cả thiết bị?', detail: 'Mọi thiết bị, kể cả thiết bị này, sẽ phải đăng nhập lại.', action: 'Đăng xuất tất cả', danger: true) && mounted) await _logout(all: true); }, icon: const Icon(Icons.devices_other), label: const Text('Đăng xuất tất cả thiết bị')),
      ]),
    ];
  }
}
