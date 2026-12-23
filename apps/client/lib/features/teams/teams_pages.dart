import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../auth/auth_repository.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import '../../shared/ui/ui.dart';

const positionLabels = {'GK': 'Thủ môn', 'DEF': 'Hậu vệ', 'MID': 'Tiền vệ', 'FWD': 'Tiền đạo', 'FIELD': 'Cầu thủ'};
const registrationLabels = {
  'DRAFT': 'Bản nháp', 'SUBMITTED': 'Đã nộp, chờ duyệt', 'NEEDS_UPDATE': 'Cần bổ sung', 'APPROVED': 'Đã duyệt', 'REJECTED': 'Bị từ chối', 'WITHDRAWN': 'Đã rút',
};

/// Shared plumbing: restore the session, run an action, surface safe messages. Server stays authoritative for every permission.
mixin ApiPage<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = true;
  String? notice;
  AuthRepository get auth => ref.read(authRepositoryProvider);
  Future<void> run(Future<void> Function() action) async {
    if (mounted) setState(() { busy = true; notice = null; });
    try {
      await auth.restore();
      if (auth.user == null) { if (mounted) context.go('/login'); return; }
      await action();
    } on DioException catch (e) { if (mounted) setState(() { notice = apiMessage(e); }); }
    finally { if (mounted) setState(() { busy = false; }); }
  }
}

/// W05: teams I manage, plus creating a team.
class TeamsPage extends ConsumerStatefulWidget {
  const TeamsPage({super.key});
  @override
  ConsumerState<TeamsPage> createState() => _TeamsPageState();
}

class _TeamsPageState extends ConsumerState<TeamsPage> with ApiPage {
  final _name = TextEditingController(), _locality = TextEditingController();
  List<dynamic> _teams = [], _registrations = [];
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { _name.dispose(); _locality.dispose(); super.dispose(); }
  Future<void> _load() async {
    _teams = (await auth.dio.get('me/teams')).data as List;
    _registrations = (await auth.dio.get('me/registrations')).data as List;
  }
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: PageBar(title: const Text('Đội của tôi'), leading: BackButton(onPressed: () => context.go('/dashboard'))),
      body: PageBody(padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!, style: TextStyle(color: c.error)))),
        SectionHeader('Đội bạn quản lý', subtitle: _teams.isEmpty ? null : '${_teams.length} đội'),
        if (!busy && _teams.isEmpty) const Card(child: EmptyState(keeper: true, icon: Icons.shield_outlined, message: 'Bạn chưa quản lý đội nào.')),
        CardGrid(children: [
          for (final tm in _teams.cast<Map>()) Lift(child: Card(clipBehavior: Clip.antiAlias, child: Semantics(button: true, label: '${tm['name']}', child: InkWell(onTap: () => context.go('/teams/${tm['id']}'), child: CoverStrip(
            name: '${tm['name']}', title: '${tm['name']}', subtitle: tm['locality'] as String? ?? 'Hồ sơ đội', trailing: const Icon(Icons.chevron_right, color: Colors.white),
            crest: Container(padding: const EdgeInsets.all(3), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: TeamCrest(name: '${tm['name']}', size: 48))))))),
        ]),
        if (_registrations.isNotEmpty) ...[
          const SectionHeader('Hồ sơ đăng ký'),
          CardGrid(minTileWidth: 360, spacing: Space.sm, children: [
            for (final r in _registrations.cast<Map>()) Lift(child: Card(child: InkWell(onTap: () => context.go('/registrations/${r['id']}'), child: Padding(padding: const EdgeInsets.all(Space.md), child: Row(children: [
              IconTile(icon: Icons.emoji_events_outlined, color: AppColors.accentFor('${r['seasonName']}'), size: 44), const SizedBox(width: Space.md),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['seasonName']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text('${r['teamName']}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                if (r['seasonStatus'] == 'CANCELLED') Text('Mùa giải đã hủy', style: t.bodySmall?.copyWith(color: c.error, fontWeight: FontWeight.w600)),
                const SizedBox(height: Space.xs),
                StatusBadge(registrationLabels[r['status']] ?? '${r['status']}', tone: _regTone(r['status'] as String?)),
              ])),
              Icon(Icons.chevron_right, color: c.onSurfaceVariant),
            ]))))),
          ]),
        ],
        const SectionHeader('Tạo đội mới'),
        Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Tên đội', prefixIcon: Icon(Icons.shield_outlined))),
          const SizedBox(height: Space.md),
          TextField(controller: _locality, decoration: const InputDecoration(labelText: 'Địa phương', prefixIcon: Icon(Icons.place_outlined))),
          const SizedBox(height: Space.lg),
          Align(alignment: Alignment.centerLeft, child: FilledButton.icon(onPressed: busy ? null : () => run(() async {
            final team = (await auth.dio.post('teams', data: {'name': _name.text, 'locality': _locality.text})).data as Map;
            if (context.mounted) context.go('/teams/${team['id']}');
          }), icon: const Icon(Icons.add), label: const Text('Tạo đội'))),
        ]))),
      ]),
    );
  }
}

BadgeTone _regTone(String? s) => switch (s) { 'APPROVED' => BadgeTone.success, 'SUBMITTED' => BadgeTone.info, 'NEEDS_UPDATE' => BadgeTone.warning, 'REJECTED' => BadgeTone.danger, _ => BadgeTone.neutral };
BadgeTone registrationTone(String? s) => _regTone(s);

/// W05: team profile, players (private birth date visible only to this team's managers), registration entry.
class TeamPage extends ConsumerStatefulWidget {
  const TeamPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends ConsumerState<TeamPage> with ApiPage {
  final _search = TextEditingController();
  Map<String, dynamic>? _team;
  List<dynamic> _players = [];
  List<Map> _open = [], _mine = []; // giải đang mở đăng ký; hồ sơ hiện có của đội
  String? _filter; // vị trí đang lọc
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { _search.dispose(); super.dispose(); }

  static const _posColor = {'GK': Color(0xffb45309), 'DEF': AppColors.skyDeep, 'MID': AppColors.green, 'FWD': AppColors.brand, 'FIELD': AppColors.muted};
  static BadgeTone regTone(String? s) => switch (s) { 'APPROVED' => BadgeTone.success, 'NEEDS_UPDATE' => BadgeTone.warning, 'SUBMITTED' => BadgeTone.info, 'REJECTED' || 'WITHDRAWN' => BadgeTone.danger, _ => BadgeTone.neutral };

  /// P21.U5: link a player to their own account by the email they signed up with (kept private); the server links only an active account.
  Future<void> _link(Map p) async {
    final ctl = TextEditingController(text: (p['email'] ?? '') as String);
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: Text('Liên kết tài khoản – ${p['displayName']}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Nhập email cầu thủ đã dùng để đăng ký FootLeague. Sau khi liên kết, cầu thủ tự báo tham gia trận trong "Lịch của tôi".'),
        const SizedBox(height: Space.md),
        TextField(controller: ctl, autofocus: true, decoration: const InputDecoration(labelText: 'Email tài khoản của cầu thủ', prefixIcon: Icon(Icons.alternate_email))),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Liên kết'))]));
    final email = ctl.text.trim(); ctl.dispose();
    if (ok != true || email.isEmpty) return;
    await run(() async {
      final r = (await auth.dio.patch('teams/${widget.id}/players/${p['id']}', data: {'expectedVersion': p['version'], 'email': email})).data as Map;
      await _load();
      notice = r['linkedAccount'] == true ? 'Đã liên kết: ${p['displayName']} có thể tự báo tham gia trận trong "Lịch của tôi".' : 'Đã lưu email, nhưng chưa có tài khoản nào đang hoạt động dùng email này.';
    });
  }

  /// P21.U8: unlink (clears the private email too so it is not linked again on the next edit).
  Future<void> _unlink(Map p) async {
    final ok = await _confirm('Gỡ liên kết tài khoản?', '${p['displayName']} sẽ không tự báo tham gia trận được nữa. Các lần báo trước vẫn được giữ trong lịch sử. Bạn có thể liên kết lại bất cứ lúc nào.', 'Gỡ liên kết');
    if (!ok) return;
    await run(() async { await auth.dio.delete('teams/${widget.id}/players/${p['id']}/account'); await _load(); notice = 'Đã gỡ liên kết tài khoản của ${p['displayName']}.'; });
  }

  Future<void> _remove(Map p) async {
    final ok = await _confirm('Cho ${p['displayName']} rời đội?', 'Cầu thủ không còn trong danh sách đội. Hồ sơ đăng ký đã duyệt của các giải giữ nguyên.', 'Cho rời đội', danger: true);
    if (!ok) return;
    await run(() async { await auth.dio.delete('teams/${widget.id}/players/${p['id']}'); await _load(); notice = 'Đã cho ${p['displayName']} rời đội.'; });
  }

  Future<bool> _confirm(String title, String body, String action, {bool danger = false}) async => await showDialog<bool>(context: context, builder: (c) => AlertDialog(
    title: Text(title), content: Text(body),
    actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')),
      FilledButton(style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error) : null, onPressed: () => Navigator.pop(c, true), child: Text(action))])) == true;

  Future<void> _addPlayer() async {
    final name = TextEditingController(), birth = TextEditingController(), email = TextEditingController(); var pos = 'FIELD';
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: const Text('Thêm cầu thủ'),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Họ và tên', prefixIcon: Icon(Icons.person_outline))),
        const SizedBox(height: Space.md),
        TextField(controller: birth, decoration: const InputDecoration(labelText: 'Ngày sinh (YYYY-MM-DD, không công khai)', prefixIcon: Icon(Icons.cake_outlined))),
        const SizedBox(height: Space.md),
        TextField(controller: email, decoration: const InputDecoration(labelText: 'Email cầu thủ (tùy chọn, không công khai)', helperText: 'Có tài khoản với email này thì tự liên kết.', prefixIcon: Icon(Icons.alternate_email))),
        const SizedBox(height: Space.md),
        Text('Vị trí', style: Theme.of(c).textTheme.labelLarge), const SizedBox(height: Space.xs),
        Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [for (final e in positionLabels.entries) ChoiceChip(label: Text(e.value), selected: pos == e.key, onSelected: (_) => set(() => pos = e.key))]),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')), FilledButton.icon(onPressed: () => Navigator.pop(c, true), icon: const Icon(Icons.person_add_alt_1), label: const Text('Thêm cầu thủ'))])));
    final body = {'displayName': name.text.trim(), 'position': pos, if (birth.text.trim().isNotEmpty) 'birthDate': birth.text.trim(), if (email.text.trim().isNotEmpty) 'email': email.text.trim()};
    name.dispose(); birth.dispose(); email.dispose();
    if (ok != true) return;
    await run(() async { await auth.dio.post('teams/${widget.id}/players', data: body); await _load(); notice = 'Đã thêm ${body['displayName']} — đội có ${_players.length} cầu thủ.'; });
  }

  Future<void> _load() async {
    _team = Map<String, dynamic>.from((await auth.dio.get('teams/${widget.id}')).data as Map);
    _players = (await auth.dio.get('teams/${widget.id}/players')).data as List;
    _open = (((await auth.dio.get('public/seasons', queryParameters: {'status': 'REGISTRATION_OPEN', 'pageSize': '50'})).data as Map)['items'] as List).cast<Map>();
    _mine = ((await auth.dio.get('me/registrations')).data as List).cast<Map>().where((r) => r['teamId'] == widget.id).toList();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: PageBar(maxWidth: 1100, title: Text(_team?['name'] as String? ?? 'Đội'), leading: BackButton(onPressed: () => context.go('/teams'))),
      body: PageBody(maxWidth: 1100, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Card(margin: EdgeInsets.zero, color: c.secondaryContainer, child: Padding(padding: const EdgeInsets.all(Space.md), child: Row(children: [
          Icon(Icons.info_outline, color: c.onSecondaryContainer), const SizedBox(width: Space.sm), Expanded(child: Text(notice!, style: TextStyle(color: c.onSecondaryContainer))),
          IconButton(tooltip: 'Đóng', onPressed: () => setState(() => notice = null), icon: const Icon(Icons.close, size: 18)),
        ]))))),
        if (_team != null) ...[
          const SizedBox(height: Space.md), _hero(),
          const SizedBox(height: Space.lg), _seasons(),
          _roster(),
        ],
      ]),
    );
  }

  Widget _hero() {
    final t = Theme.of(context).textTheme; final ps = _players.cast<Map>();
    final linked = ps.where((p) => p['linkedAccount'] == true).length;
    int n(String k) => ps.where((p) => p['position'] == k).length;
    Widget stat(String v, String l) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(v, style: t.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)), Text(l, style: t.bodySmall?.copyWith(color: Colors.white.withValues(alpha: .85)))]);
    return Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Container(
      decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.brandDeep, AppColors.brand, AppColors.orangeDeep])),
      padding: const EdgeInsets.all(Space.xl),
      child: Wrap(spacing: Space.xl, runSpacing: Space.lg, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(padding: const EdgeInsets.all(4), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: TeamCrest(name: _team!['name'] as String, size: 72)),
          const SizedBox(width: Space.lg),
          Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('ĐỘI CỦA TÔI', style: t.labelSmall?.copyWith(color: Colors.white70, letterSpacing: 1.6, fontWeight: FontWeight.w700)),
            Text(_team!['name'] as String, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.headlineMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
            if ((_team!['locality'] as String?)?.isNotEmpty == true) Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.place_outlined, size: 16, color: Colors.white70), const SizedBox(width: 4), Text(_team!['locality'] as String, style: t.bodyMedium?.copyWith(color: Colors.white70))]),
          ])),
        ]),
        Wrap(spacing: Space.xl, runSpacing: Space.md, crossAxisAlignment: WrapCrossAlignment.center, children: [
          stat('${ps.length}', 'cầu thủ'), stat('${n('GK')}·${n('DEF')}·${n('MID')}·${n('FWD')}', 'TM·HV·TV·TĐ'), stat('$linked', 'đã liên kết'), stat('${_mine.length}', 'hồ sơ giải'),
          FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppColors.brandDeep),
            onPressed: () => context.go('/clubs/${widget.id}'), icon: const Icon(Icons.insights_outlined), label: const Text('Thống kê và trang công khai của đội')),
        ]),
      ]),
    ));
  }

  Widget _seasons() {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final regBySlug = {for (final r in _mine) r['seasonSlug']: r};
    final openNew = _open.where((s) => !regBySlug.containsKey(s['slug'])).toList();
    final tiles = <Widget>[
      for (final s in openNew) Card(margin: EdgeInsets.zero, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card), side: BorderSide(color: c.primary, width: 1.5)), child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [IconTile(icon: Icons.emoji_events_outlined, color: c.primary, size: 40), const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const StatusBadge('Đang mở đăng ký', tone: BadgeTone.success, icon: Icons.how_to_reg_outlined),
            const SizedBox(height: 4), Text(s['name'] as String, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          ]))]),
        const SizedBox(height: Space.sm),
        Text([s['competition']?['name'], s['location'], if (s['startAt'] != null) 'Khai mạc ${shortDate(s['startAt'] as String)}'].whereType<String>().join(' • '), style: t.bodySmall),
        const SizedBox(height: Space.md),
        SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: busy ? null : () => run(() async {
          final r = (await auth.dio.post('registrations', data: {'seasonSlug': s['slug'], 'teamId': widget.id})).data as Map;
          if (mounted) context.go('/registrations/${r['id']}');
        }), icon: const Icon(Icons.app_registration), label: const Text('Đăng ký'))),
      ]))),
      for (final r in _mine) Card(margin: EdgeInsets.zero, child: InkWell(onTap: () => context.go('/registrations/${r['id']}'), child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [IconTile(icon: Icons.assignment_outlined, color: AppColors.skyDeep, size: 40), const SizedBox(width: Space.md),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            StatusBadge(registrationLabels[r['status']] ?? '${r['status']}', tone: regTone(r['status'] as String?)),
            const SizedBox(height: 4), Text('${r['seasonName']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            if (r['seasonStatus'] == 'CANCELLED') Text('Mùa giải đã hủy', style: t.bodySmall?.copyWith(color: c.error, fontWeight: FontWeight.w600)),
          ]))]),
        const SizedBox(height: Space.md),
        Align(alignment: Alignment.centerRight, child: Wrap(alignment: WrapAlignment.end, spacing: Space.sm, children: [
          // P22.46: a team manager reaches the season's discipline decisions to file an appeal.
          if (r['status'] == 'APPROVED' && r['seasonStatus'] != 'CANCELLED') TextButton.icon(onPressed: () => context.go('/manage/${r['seasonId']}/results'), icon: const Icon(Icons.gavel_outlined), label: const Text('Kỷ luật và khiếu nại')),
          TextButton.icon(onPressed: () => context.go('/registrations/${r['id']}'), icon: const Icon(Icons.arrow_forward), label: Text('Mở hồ sơ (${registrationLabels[r['status']] ?? r['status']})')),
        ])),
      ])))),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Giải đấu và đăng ký', subtitle: openNew.isEmpty ? 'Hồ sơ đăng ký của đội ở các mùa giải.' : 'Có ${openNew.length} giải đang mở đăng ký — bấm "Đăng ký" để tạo hồ sơ cho đội.'),
      if (tiles.isEmpty) const Card(child: EmptyState(icon: Icons.event_busy_outlined, message: 'Hiện chưa có giải nào mở đăng ký và đội chưa có hồ sơ nào.'))
      else CardGrid(minTileWidth: 320, children: tiles),
    ]);
  }

  Widget _roster() {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final q = TeamCrest.initials(_search.text).isEmpty ? '' : _search.text.trim().toLowerCase();
    final all = _players.cast<Map>();
    final shown = all.where((p) => (_filter == null || p['position'] == _filter) && (q.isEmpty || '${p['displayName']}'.toLowerCase().contains(q))).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader('Cầu thủ (${all.length})', subtitle: 'Ngày sinh và email chỉ quản lý đội nhìn thấy.',
        action: FilledButton.tonalIcon(onPressed: busy ? null : _addPlayer, icon: const Icon(Icons.person_add_alt_1), label: const Text('Thêm cầu thủ'))),
      Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(width: 260, child: TextField(controller: _search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(isDense: true, labelText: 'Tìm cầu thủ', prefixIcon: Icon(Icons.search)))),
        ChoiceChip(label: Text('Tất cả (${all.length})'), selected: _filter == null, onSelected: (_) => setState(() => _filter = null)),
        for (final e in positionLabels.entries) if (all.any((p) => p['position'] == e.key))
          ChoiceChip(label: Text('${e.value} (${all.where((p) => p['position'] == e.key).length})'), selected: _filter == e.key, onSelected: (_) => setState(() => _filter = _filter == e.key ? null : e.key)),
      ]),
      const SizedBox(height: Space.md),
      if (all.isEmpty) Card(child: EmptyState(icon: Icons.person_add_alt, message: 'Chưa có cầu thủ. Bấm "Thêm cầu thủ" hoặc nhập từ CSV trong hồ sơ đăng ký.', action: FilledButton.icon(onPressed: _addPlayer, icon: const Icon(Icons.person_add_alt_1), label: const Text('Thêm cầu thủ'))))
      else if (shown.isEmpty) const Card(child: EmptyState(icon: Icons.search_off, message: 'Không có cầu thủ phù hợp.'))
      else CardGrid(minTileWidth: 300, spacing: Space.sm, children: [for (final p in shown) _playerTile(p, t, c)]),
      const SizedBox(height: Space.xl),
    ]);
  }

  Widget _playerTile(Map p, TextTheme t, ColorScheme c) {
    final color = _posColor[p['position']] ?? AppColors.muted; final linked = p['linkedAccount'] == true; final name = p['displayName'] as String;
    return Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.xs, Space.sm), child: Row(children: [
      CircleAvatar(radius: 22, backgroundColor: color.withValues(alpha: .14), child: Text(TeamCrest.initials(name), style: TextStyle(color: color, fontWeight: FontWeight.w800))),
      const SizedBox(width: Space.md),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(999)),
            child: Text(positionLabels[p['position']] ?? 'Cầu thủ', style: t.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700))),
          if (p['birthDate'] != null) Text('sinh ${ymdLabel(p['birthDate'])}', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          if (linked) Tooltip(message: 'Đã liên kết tài khoản — cầu thủ tự báo tham gia trận', child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.link, size: 14, color: AppColors.success), const SizedBox(width: 2), Text('Đã liên kết', style: t.labelSmall?.copyWith(color: AppColors.success, fontWeight: FontWeight.w700))])),
        ]),
      ])),
      PopupMenuButton<String>(tooltip: 'Thao tác – $name', enabled: !busy,
        onSelected: (v) => switch (v) { 'link' => _link(p), 'unlink' => _unlink(p), _ => _remove(p) },
        itemBuilder: (_) => [
          if (!linked) const PopupMenuItem(value: 'link', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.link), title: Text('Liên kết tài khoản')))
          else const PopupMenuItem(value: 'unlink', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.link_off), title: Text('Gỡ liên kết tài khoản'))),
          PopupMenuItem(value: 'remove', child: ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: Icon(Icons.person_remove_outlined, color: c.error), title: Text('Cho rời đội', style: TextStyle(color: c.error)))),
        ]),
    ])));
  }
}
