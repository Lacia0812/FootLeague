import 'package:dio/dio.dart';
import '../../shared/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../teams/teams_pages.dart' show ApiPage;
import 'schedule_config.dart';

const _violationText = {
  'PITCH_OVERLAP': 'Sân bị trùng giờ (kể cả thời gian đệm)',
  'TEAM_OVERLAP': 'Một đội đá hai trận cùng lúc',
  'TEAM_REST': 'Chưa đủ thời gian nghỉ giữa hai trận của một đội',
  'REFEREE_OVERLAP': 'Trọng tài bị xếp hai trận cùng lúc',
  'REFEREE_TEAM_EMPTY': 'Tổ trọng tài không có thành viên khả dụng',
  'REFEREE_CONFLICT': 'Trọng tài thuộc đội có thể thi đấu trận này',
  'RESOURCE_BLOCKED': 'Tài nguyên đang bảo trì/bận',
  'DEPENDENCY_ORDER': 'Trận phải diễn ra sau các trận nguồn và đủ thời gian nghỉ',
  'OUT_OF_WINDOW': 'Ngoài thời gian của mùa giải',
  'PITCH_UNAVAILABLE': 'Sân không hoạt động',
  'LOCKED_MATCH': 'Trận đã diễn ra, không được đổi',
  'MISSING_ASSIGNMENT': 'Trận chưa được xếp giờ/sân/trọng tài',
  'DUPLICATE_ASSIGNMENT': 'Trận có nhiều hơn một phương án',
  'INVALID_INTERVAL': 'Khoảng thời gian không hợp lệ',
  'OFF_DAY': 'Không phải ngày thi đấu theo cấu hình xếp lịch',
  'OFF_SLOT': 'Giờ bắt đầu không thuộc các ca đã cấu hình',
  'DAY_CAPACITY': 'Vượt số trận tối đa trong một ngày',
  'ROUND_WEEK': 'Các trận cùng vòng phải trong cùng một tuần, vòng sau ở tuần sau',
};
String violationLabel(Map v) {
  // P22.08: name the reason of a blocked resource (e.g. "Đã có khách đặt sân (mã ABC123)") instead of a generic label.
  final why = v['code'] == 'RESOURCE_BLOCKED' && v['message'] is String && (v['message'] as String).contains(': ') ? ': ${(v['message'] as String).split(': ').skip(1).join(': ')}' : '';
  return '${_violationText[v['code']] ?? v['code']}$why${v['severity'] == 'WARNING' ? ' (cảnh báo)' : ''}';
}


const _jobStatus = {'QUEUED': 'Đang chờ', 'RUNNING': 'Đang chạy', 'OPTIMAL': 'Tối ưu (đã chứng minh theo mô hình)', 'FEASIBLE': 'Khả thi (chưa chứng minh tối ưu)', 'INFEASIBLE': 'Không có nghiệm', 'UNKNOWN': 'Chưa kết luận trong thời hạn', 'MODEL_INVALID': 'Phương án không qua kiểm tra độc lập', 'STALE': 'Dữ liệu đầu vào đã đổi', 'FAILED': 'Bộ giải không phản hồi'};
String jobStatusLabel(String s) => _jobStatus[s] ?? s;

/// W07: resources, schedule drafts, validation warnings, publication and postponement. All rules are enforced by the API.
const _versionStatus = {'DRAFT': 'Bản nháp', 'VALIDATED': 'Đã kiểm tra', 'PUBLISHED': 'Đã công bố', 'SUPERSEDED': 'Đã thay thế', 'CANCELLED': 'Đã hủy'};

class SchedulePage extends ConsumerStatefulWidget {
  const SchedulePage({super.key, required this.seasonId});
  final String seasonId;
  @override
  ConsumerState<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends ConsumerState<SchedulePage> with ApiPage {
  String? _org, _seasonFormat;
  List<Map> _venues = [], _crews = [], _versions = [];
  Map<String, dynamic>? _detail, _job;
  List<Map> _violations = [];
  Map? _calendar; int _matchMinutes = 105;
  /// Which matches are listed: next / done / open (no time yet) / all; null until the schedule is loaded.
  String? _show; int? _round; int _limit = _page;
  static const _page = 40;
  final _filter = TextEditingController(), _crew = TextEditingController(), _emails = TextEditingController(), _reason = TextEditingController(text: 'Công bố lịch thi đấu');

  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { for (final c in [_filter, _crew, _emails, _reason]) { c.dispose(); } super.dispose(); }

  bool _viewPublished = false, _hasBoth = false;
  String? _dynNotice;
  Future<void> _load() async {
    final season = (await auth.dio.get('seasons/${widget.seasonId}')).data as Map;
    _org = season['organizationId'] as String;
    _seasonFormat = season['format'] as String?;
    _venues = ((await auth.dio.get('organizations/$_org/venues')).data['venues'] as List).cast<Map>();
    _crews = ((await auth.dio.get('organizations/$_org/referee-teams')).data['refereeTeams'] as List).cast<Map>();
    final cal = (await auth.dio.get('seasons/${widget.seasonId}/schedule-config')).data as Map;
    _calendar = cal['config'] as Map?; _matchMinutes = (cal['matchMinutes'] as num?)?.toInt() ?? 105;
    _versions = ((await auth.dio.get('seasons/${widget.seasonId}/schedules')).data['versions'] as List).cast<Map>();
    final open = _versions.where((v) => v['status'] == 'DRAFT' || v['status'] == 'VALIDATED').toList();
    final current = _versions.where((v) => v['current'] == true).toList().firstOrNull;
    _hasBoth = open.isNotEmpty && current != null;
    // P22.46: with a draft open the organizer can still switch to the schedule in force (postpone, move, lineups).
    final show = open.isNotEmpty && !(_viewPublished && current != null) ? open.first : current;
    _detail = show == null ? null : Map<String, dynamic>.from((await auth.dio.get('seasons/${widget.seasonId}/schedules/${show['id']}')).data as Map);
    _violations = ((_detail?['violations'] as List?) ?? const []).cast<Map>();
  }

  Future<void> _optimize() => run(() async {
    final start = (await auth.dio.post('$_base/$_versionId/optimize', data: {'seed': 1, 'timeLimitSeconds': 60})).data as Map;
    notice = 'Đang tìm lịch tốt hơn (tối đa 60 giây)…';
    if (mounted) setState(() {});
    for (var i = 0; i < 200; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      _job = Map<String, dynamic>.from((await auth.dio.get('seasons/${widget.seasonId}/optimization/${start['jobId']}')).data as Map);
      if (!['QUEUED', 'RUNNING'].contains(_job!['status'])) break;
    }
    notice = _job?['usable'] == true ? 'Có phương án đề xuất. Lịch hiện tại chưa thay đổi cho đến khi bạn chấp nhận.' : 'Không có phương án dùng được; giữ nguyên lịch hiện tại.';
  });

  Future<void> _createSchedule() => run(() async {
    try {
      await auth.dio.get('seasons/${widget.seasonId}/draws/active');
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) rethrow;
      await auth.dio.post('seasons/${widget.seasonId}/draws', data: {'reason': 'Tạo lịch thi đấu'});
    }
    await auth.dio.post(_base, data: {'reason': 'Lịch đầu tiên'});
    await _load();
    final pitches = _venues.expand((v) => (v['pitches'] as List).cast<Map>()).where((p) => p['status'] == 'ACTIVE').toList();
    if (pitches.isEmpty || _crews.isEmpty) {
      notice = 'Cần có ít nhất một sân và một tổ trọng tài.';
      return;
    }
    final versionId = _versionId;
    if (versionId == null) {
      notice = 'Đã tạo bản nháp.';
      return;
    }
    final r = (await auth.dio.post('$_base/$versionId/auto', data: {})).data as Map;
    await _load();
    notice = 'Đã tạo lịch: xếp ${r['assigned']} trận, còn ${(r['unassigned'] as List).length} trận chưa xếp được. Kiểm tra rồi bấm Công bố.';
  });

  String? get _versionId => (_detail?['version'] as Map?)?['id'] as String?;
  bool get _editable => ['DRAFT', 'VALIDATED'].contains((_detail?['version'] as Map?)?['status']);
  Future<void> _act(Future<void> Function() f, String done) => run(() async { _dynNotice = null; await f(); await _load(); notice = _dynNotice ?? done; });
  String get _base => 'seasons/${widget.seasonId}/schedules';

  Future<void> _assignDialog(Map m) => _timeDialog(m, move: false);

  /// Edits a draft assignment, or (move: true) moves a published/postponed match: the API builds and publishes a new version atomically and notifies teams, referees and followers.
  Future<void> _timeDialog(Map m, {required bool move}) async {
    final pitches = _venues.expand((v) => (v['pitches'] as List).cast<Map>()).where((p) => p['status'] == 'ACTIVE').toList();
    if (pitches.isEmpty || _crews.isEmpty) { setState(() => notice = 'Cần có ít nhất một sân và một tổ trọng tài.'); return; }
    final a = m['assignment'] as Map?;
    final date = TextEditingController(text: a == null ? '' : DateTime.parse(a['startsAt'] as String).toUtc().add(const Duration(hours: 7)).toIso8601String().substring(0, 16).replaceFirst('T', ' '));
    final why = TextEditingController(text: 'Thay đổi theo quyết định của ban tổ chức');
    String pitch = (a?['pitchId'] ?? pitches.first['id']) as String; String crew = (a?['refereeTeamId'] ?? _crews.first['id']) as String;
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: Text('${m['home']} – ${m['away']}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: date, decoration: const InputDecoration(labelText: 'Giờ bắt đầu (YYYY-MM-DD HH:MM, giờ VN)')),
        DropdownButtonFormField<String>(initialValue: pitch, items: [for (final p in pitches) DropdownMenuItem(value: p['id'] as String, child: Text('${p['name']}'))], onChanged: (v) => set(() => pitch = v!), decoration: const InputDecoration(labelText: 'Sân')),
        DropdownButtonFormField<String>(initialValue: crew, items: [for (final t in _crews) DropdownMenuItem(value: t['id'] as String, child: Text('${t['name']}'))], onChanged: (v) => set(() => crew = v!), decoration: const InputDecoration(labelText: 'Tổ trọng tài')),
        if (move) TextField(controller: why, decoration: const InputDecoration(labelText: 'Lý do dời trận (gửi kèm thông báo)')),
        if (move) const Padding(padding: EdgeInsets.only(top: Space.sm), child: Text('Hệ thống kiểm tra trùng sân, đội, trọng tài và thời gian nghỉ; nếu hợp lệ sẽ công bố ngay và báo cho hai đội, trọng tài, người theo dõi.')),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(move ? 'Dời trận' : 'Lưu'))])));
    final text = date.text.trim(); final reason = why.text.trim(); date.dispose(); why.dispose();
    if (ok != true) return;
    final parsed = DateTime.tryParse('${text.replaceFirst(' ', 'T')}:00+07:00');
    if (parsed == null) { setState(() => notice = 'Giờ không hợp lệ.'); return; }
    if (move) {
      if (reason.length < 3) { setState(() => notice = 'Nhập lý do dời trận.'); return; }
      await _act(() async { await auth.dio.post('seasons/${widget.seasonId}/matches/${m['id']}/reschedule', data: {'startsAt': parsed.toUtc().toIso8601String(), 'pitchId': pitch, 'refereeTeamId': crew, 'reason': reason}); }, 'Đã dời trận và công bố lịch mới; các bên liên quan đã được thông báo.');
      return;
    }
    await _act(() async { await auth.dio.put('$_base/$_versionId/assignments/${m['id']}', data: {'startsAt': parsed.toUtc().toIso8601String(), 'pitchId': pitch, 'refereeTeamId': crew}); }, 'Đã lưu phân công.');
  }

  static const _wd = ['Chủ nhật', 'Thứ Hai', 'Thứ Ba', 'Thứ Tư', 'Thứ Năm', 'Thứ Sáu', 'Thứ Bảy'];
  static DateTime _local(String iso) => DateTime.parse(iso).toUtc().add(const Duration(hours: 7));
  static String _two(int n) => n.toString().padLeft(2, '0');

  /// Matches grouped by local day (unscheduled last), each as a readable card row.
  List<Widget> _matchGroups(List<Map> matches, bool busy) {
    final groups = <String, List<Map>>{};
    for (final m in matches) {
      final at = (m['assignment'] as Map?)?['startsAt'] as String?;
      final key = at == null ? '' : () { final d = _local(at); return '${d.year}-${_two(d.month)}-${_two(d.day)}'; }();
      groups.putIfAbsent(key, () => []).add(m);
    }
    final keys = groups.keys.toList()..sort((a, b) => a.isEmpty ? 1 : b.isEmpty ? -1 : a.compareTo(b));
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    return [for (final k in keys) ...[
      Padding(padding: const EdgeInsets.only(top: Space.md, bottom: Space.xs), child: Row(children: [
        Icon(k.isEmpty ? Icons.event_busy_outlined : Icons.event_outlined, size: 20, color: c.primary), const SizedBox(width: Space.sm),
        Text(k.isEmpty ? 'Chưa xếp lịch' : () { final d = DateTime.parse(k); return '${_wd[d.weekday % 7]}, ${_two(d.day)}/${_two(d.month)}/${d.year}'; }(), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(width: Space.sm),
        Text('· ${groups[k]!.length} trận', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
      ])),
      Card(child: Column(children: [for (final (i, m) in groups[k]!.indexed) ...[
        if (i > 0) Divider(height: 1, color: c.outlineVariant.withValues(alpha: .5)),
        _matchRow(m, busy),
      ]])),
    ]];
  }

  Widget _matchRow(Map m, bool busy) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final a = m['assignment'] as Map?; final postponed = m['status'] == 'POSTPONED';
    final time = a == null ? '--:--' : () { final d = _local(a['startsAt'] as String); return '${_two(d.hour)}:${_two(d.minute)}'; }();
    Widget info(IconData i, String text) => Row(mainAxisSize: MainAxisSize.min, children: [Icon(i, size: 16, color: c.onSurfaceVariant), const SizedBox(width: 4), Flexible(child: Text(text, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant), overflow: TextOverflow.ellipsis))]);
    final actions = !_editable && (m['status'] == 'SCHEDULED' || postponed);
    return InkWell(onTap: _editable && !busy ? () => _assignDialog(m) : null, child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.md), child: Row(children: [
      Container(width: 72, padding: const EdgeInsets.symmetric(vertical: Space.sm), decoration: BoxDecoration(color: c.primaryContainer.withValues(alpha: .45), borderRadius: BorderRadius.circular(12)), child: Column(children: [
        Text(time, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: c.onPrimaryContainer)),
        Text('Vòng ${m['round']}', style: t.labelSmall?.copyWith(color: c.onPrimaryContainer)),
      ])),
      const SizedBox(width: Space.md),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final side in const ['home', 'away']) Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(children: [
          TeamCrest(name: '${m[side]}', size: 22), const SizedBox(width: Space.sm),
          Expanded(child: Text('${m[side]}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
        ])),
        if (m['label'] != null || postponed) Wrap(spacing: Space.sm, children: [
          if (m['label'] != null) StatusBadge('${m['label']}', tone: BadgeTone.accent),
          if (postponed) const StatusBadge('Đã hoãn', tone: BadgeTone.danger),
        ]),
        const SizedBox(height: 4),
        if (a == null) Text(postponed ? 'Hoãn – chưa có lịch mới' : 'Chưa xếp giờ, sân, trọng tài', style: t.bodyMedium?.copyWith(color: c.error))
        else Wrap(spacing: Space.lg, runSpacing: 2, children: [info(Icons.stadium_outlined, '${a['pitch']}'), info(Icons.sports_outlined, '${a['refereeTeam']}')]),
        if (!_editable && a != null && m['status'] == 'SCHEDULED') Padding(padding: const EdgeInsets.only(top: 4), child: Wrap(spacing: Space.sm, runSpacing: 2, children: [
          for (final r in ((m['refereeResponses'] as List?) ?? const []).cast<Map>()) r['decision'] == 'ACCEPTED'
            ? StatusBadge('${r['referee']} đã nhận', tone: BadgeTone.success)
            : StatusBadge('${r['referee']} từ chối: ${r['reason']}', tone: BadgeTone.danger),
          if (((m['refereeResponses'] as List?) ?? const []).isEmpty) const StatusBadge('Trọng tài chưa xác nhận', tone: BadgeTone.warning),
        ])),
      ])),
      if (_editable && a != null) IconButton(tooltip: 'Gỡ phân công', icon: const Icon(Icons.event_busy_outlined), onPressed: busy ? null : () async {
        if (!await confirmAction(context, 'Gỡ phân công trận này?', detail: 'Giờ, sân và tổ trọng tài của trận bị xóa khỏi bản nháp; trận về danh sách chưa xếp. Hãy kiểm tra lại lịch trước khi công bố.', action: 'Gỡ phân công') || !mounted) return;
        await _act(() async { await auth.dio.delete('$_base/$_versionId/assignments/${m['id']}'); }, 'Đã gỡ phân công. Trận về danh sách chưa xếp.');
      }),
      if (_editable) Icon(Icons.edit_calendar_outlined, color: c.onSurfaceVariant),
      if (actions) PopupMenuButton<String>(tooltip: 'Thao tác', icon: const Icon(Icons.more_vert), onSelected: (v) {
        if (v == 'home') context.go('/lineups/${m['id']}/${m['homeTeamId']}');
        if (v == 'away') context.go('/lineups/${m['id']}/${m['awayTeamId']}');
        if (v == 'move') _timeDialog(m, move: true);
        if (v == 'postpone') { () async {
          final reason = await askReason(context, 'Hoãn trận ${m['home'] ?? ''} – ${m['away'] ?? ''}?', detail: 'Trận chuyển sang "Đã hoãn – chưa có lịch mới". Hai đội, trọng tài và người theo dõi nhận thông báo kèm lý do này.', action: 'Hoãn trận');
          if (reason != null && mounted) await _act(() async { await auth.dio.post('seasons/${widget.seasonId}/matches/${m['id']}/postpone', data: {'reason': reason}); }, 'Đã hoãn trận.');
        }(); }
      }, itemBuilder: (_) => [
        if (m['homeTeamId'] != null) PopupMenuItem(value: 'home', child: Text('Đội hình ${m['home']}')),
        if (m['awayTeamId'] != null) PopupMenuItem(value: 'away', child: Text('Đội hình ${m['away']}')),
        PopupMenuItem(value: 'move', enabled: !busy, child: Text(postponed ? 'Xếp lịch mới' : 'Dời trận')),
        if (!postponed) PopupMenuItem(value: 'postpone', enabled: !busy, child: Text('Hoãn', style: TextStyle(color: c.error))),
      ]),
    ])));
  }

  static String _kind(Map m) => ['LIVE', 'FINISHED', 'SUBMITTED', 'CONFIRMED', 'ABANDONED', 'SUSPENDED', 'CANCELLED'].contains(m['status']) ? 'done' : m['assignment'] == null || m['status'] == 'POSTPONED' ? 'open' : 'next';

  Widget _filters(List<Map> all, String show) {
    final count = {for (final k in const ['next', 'open', 'done']) k: all.where((m) => _kind(m) == k).length};
    final rounds = {for (final m in all) if (m['round'] is int) m['round'] as int}.toList()..sort();
    void pick(VoidCallback f) => setState(() { f(); _limit = _page; });
    final round = DropdownButtonFormField<int?>(key: ValueKey('round-$_round'), initialValue: _round, isExpanded: true, menuMaxHeight: 420,
      decoration: const InputDecoration(labelText: 'Vòng', prefixIcon: Icon(Icons.format_list_numbered), contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
      items: [const DropdownMenuItem(value: null, child: Text('Tất cả vòng')), for (final r in rounds) DropdownMenuItem(value: r, child: Text('Vòng $r'))], onChanged: (v) => pick(() => _round = v));
    final search = AppSearchField(controller: _filter, label: 'Tìm đội hoặc sân', onSubmitted: (_) => pick(() {}), onChanged: (_) => pick(() {}));
    return Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: LayoutBuilder(builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
        for (final (k, label) in const [('next', 'Sắp đá'), ('open', 'Chưa xếp giờ'), ('done', 'Đã đá')]) if (count[k]! > 0) ChoiceChip(label: Text('$label (${count[k]})'), selected: show == k, onSelected: (_) => pick(() => _show = k)),
        ChoiceChip(label: Text('Tất cả (${all.length})'), selected: show == 'all', onSelected: (_) => pick(() => _show = 'all')),
      ]),
      const SizedBox(height: Space.md),
      if (box.maxWidth >= 560) Row(children: [SizedBox(width: 220, child: round), const SizedBox(width: Space.md), Expanded(child: search)]) else ...[round, const SizedBox(height: Space.sm), search],
    ])));
  }

  @override
  Widget build(BuildContext context) {
    final all = ((_detail?['matches'] as List?) ?? const []).cast<Map>();
    final show = _show ?? (!_editable && all.any((m) => _kind(m) == 'next') ? 'next' : 'all');
    final matches = all.where((m) {
      if (show != 'all' && _kind(m) != show || _round != null && m['round'] != _round) return false;
      final q = _filter.text.trim().toLowerCase(); if (q.isEmpty) return true;
      return '${m['home']} ${m['away']} ${m['round']} ${m['label'] ?? ''} ${(m['assignment'] as Map?)?['pitch'] ?? ''}'.toLowerCase().contains(q);
    }).toList()..sort((a, b) => ((a['assignment'] as Map?)?['startsAt'] ?? '~').toString().compareTo(((b['assignment'] as Map?)?['startsAt'] ?? '~').toString()));
    final version = _detail?['version'] as Map?;
    return Scaffold(
      appBar: PageBar(maxWidth: 1000, title: const Text('Lịch thi đấu'), leading: BackButton(onPressed: () => context.go('/manage/${widget.seasonId}'))),
      body: PageBody(maxWidth: 1000, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(12)), child: Text(notice!)))),
        const SizedBox(height: Space.sm),
        Builder(builder: (context) {
          final edit = OutlinedButton(onPressed: busy ? null : () async {
            final r = await editScheduleConfig(context, _calendar, _matchMinutes);
            if (r == null) return;
            await _act(() async { await auth.dio.put('seasons/${widget.seasonId}/schedule-config', data: r); }, r['config'] == null ? 'Đã về cấu hình mặc định.' : 'Đã lưu cấu hình xếp lịch. Bấm "Xếp tự động" hoặc "Tối ưu" để áp dụng cho bản nháp.');
          },child: Text(_calendar == null ? 'Thiết lập' : 'Sửa cấu hình'));
          final info = Expanded(child: Semantics(container: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Cấu hình xếp lịch', style: Theme.of(context).textTheme.titleSmall),
            Text(scheduleConfigSummary(_calendar), key: ValueKey('cal-${_calendar.hashCode}')),
          ])));
          final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact; // the button goes under the text so the summary keeps the full width
          return Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [IconTile(icon: Icons.event_note_outlined, color: AppColors.brand, size: 40), const SizedBox(width: Space.md), info, if (!phone) ...[const SizedBox(width: Space.md), edit]]),
            if (phone) Padding(padding: const EdgeInsets.only(top: Space.md), child: edit),
          ])));
        }),
        const SizedBox(height: Space.sm),
        Card(child: ExpansionTile(shape: const Border(), leading: const Icon(Icons.stadium_outlined), childrenPadding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg), expandedCrossAxisAlignment: CrossAxisAlignment.start, title: Text('Sân (${_venues.fold<int>(0, (n, v) => n + (v['pitches'] as List).length)}) và tổ trọng tài (${_crews.length})'), children: [
          for (final v in _venues) Text('${v['name']}: ${(v['pitches'] as List).cast<Map>().map((p) => p['status'] == 'ACTIVE' ? p['name'] : '${p['name']} (ngưng)').join(', ')}'),
          for (final t in _crews) Text('${t['name']}: ${(t['members'] as List).length} trọng tài'),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => context.go('/manage/venues'), icon: const Icon(Icons.stadium_outlined), label: const Text('Quản lý sân (Sân của tôi)'))),
          TextField(controller: _crew, decoration: const InputDecoration(labelText: 'Tên tổ trọng tài')),
          TextField(controller: _emails, decoration: const InputDecoration(labelText: 'Email trọng tài (cách nhau dấu phẩy)')),
          const SizedBox(height: Space.sm),
          Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: busy || _org == null ? null : () => _act(() async { await auth.dio.post('organizations/$_org/referee-teams', data: {'name': _crew.text.trim(), 'refereeEmails': _emails.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()}); }, 'Đã thêm tổ trọng tài.'), child: const Text('Thêm tổ trọng tài'))),
        ])),
        const SizedBox(height: Space.md),
        if (_hasBoth) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: SegmentedButton<bool>(
          segments: const [ButtonSegment(value: false, icon: Icon(Icons.edit_calendar_outlined), label: Text('Bản nháp')), ButtonSegment(value: true, icon: Icon(Icons.event_available_outlined), label: Text('Lịch đang áp dụng'))],
          selected: {_viewPublished}, onSelectionChanged: busy ? null : (v) { _viewPublished = v.first; run(_load); })),
        Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [Expanded(child: Text(version == null ? 'Chưa có lịch.' : 'Phiên bản ${version['versionNo']}${_editable ? ' (bản nháp)' : version['current'] == true || version['status'] == 'PUBLISHED' ? ' (đang áp dụng)' : ''}', style: Theme.of(context).textTheme.titleLarge)),
          if (version != null) StatusBadge(labelOf(_versionStatus, version['status']), tone: version['status'] == 'PUBLISHED' ? BadgeTone.success : version['status'] == 'VALIDATED' ? BadgeTone.info : BadgeTone.warning)]),
        const SizedBox(height: Space.md),
        Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
          if (_versions.every((v) => v['status'] != 'DRAFT' && v['status'] != 'VALIDATED'))
            _versions.isEmpty
              ? FilledButton.icon(onPressed: busy ? null : _createSchedule, icon: const Icon(Icons.calendar_month_outlined), label: const Text('Tạo lịch thi đấu'))
              : FilledButton(onPressed: busy ? null : () => _act(() async { await auth.dio.post(_base, data: {'reason': 'Đổi lịch'}); }, 'Đã tạo bản nháp.'), child: const Text('Tạo bản nháp để đổi lịch')),
          if (_editable) OutlinedButton(onPressed: busy ? null : () => _act(() async { final r = (await auth.dio.post('$_base/$_versionId/auto', data: {})).data as Map; _dynNotice = 'Đã xếp ${r['assigned']} trận, còn ${(r['unassigned'] as List).length} trận chưa xếp được${(r['unassigned'] as List).isEmpty ? '' : ' (hiện ở đầu danh sách với dòng "Chưa xếp giờ, sân, trọng tài")'}.'; }, 'Đã xếp tự động.'), child: const Text('Xếp tự động (cơ bản)')),
          if (_editable) FilledButton.tonalIcon(onPressed: busy ? null : _optimize, icon: const Icon(Icons.auto_awesome), label: const Text('Tối ưu lịch')),
          if (_editable) OutlinedButton(onPressed: busy ? null : () => _act(() async { await auth.dio.post('$_base/$_versionId/validate'); }, 'Đã kiểm tra lịch.'), child: const Text('Kiểm tra')),
          if (_editable) FilledButton(onPressed: busy ? null : () async {
            if (!await confirmAction(context, 'Công bố lịch?', detail: 'Lịch này thay lịch đang áp dụng. Hai đội, trọng tài và người theo dõi sẽ nhận thông báo.', action: 'Công bố') || !mounted) return;
            await _act(() async { await auth.dio.post('$_base/$_versionId/publish', data: {'reason': _reason.text.trim()}); _viewPublished = false; }, 'Đã công bố lịch.');
          }, child: const Text('Công bố')),
          if (_editable) TextButton(onPressed: busy ? null : () async {
            if (!await confirmAction(context, 'Hủy bản nháp?', detail: 'Mọi phân công trong bản nháp sẽ mất. Lịch đang áp dụng giữ nguyên.', action: 'Hủy bản nháp', danger: true) || !mounted) return;
            await _act(() async { await auth.dio.delete('$_base/$_versionId'); _viewPublished = false; }, 'Đã hủy bản nháp.');
          }, child: const Text('Hủy bản nháp')),
        ]),
        if (_editable) ...[const SizedBox(height: Space.md), TextField(controller: _reason, decoration: const InputDecoration(labelText: 'Lý do công bố/đổi lịch (ghi nhật ký)'))],
        if (_versions.every((v) => v['status'] != 'PUBLISHED')) Padding(
          padding: const EdgeInsets.only(top: Space.xs),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => context.go('/manage/${widget.seasonId}/draws'),
              child: Text(_seasonFormat == 'LEAGUE' ? 'Xem cặp đấu (nâng cao)' : 'Tùy chỉnh chia bảng, hạt giống (nâng cao)'),
            ),
          ),
        ),
        ]))),
        if (_job != null) Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Tối ưu lịch: ${jobStatusLabel(_job!['status'] as String)}', style: Theme.of(context).textTheme.titleSmall),
          if (_job!['candidate'] != null) ...[
            Text('Điểm trừ của phương án: ${((_job!['candidate'] as Map)['soft'] as Map)['total']}, của cách xếp cơ bản: ${((_job!['baseline'] as Map)['soft'] as Map)['total']}. Càng thấp càng tốt.'),
            Text('Số lỗi trùng lịch khi kiểm tra lại: ${(_job!['candidate'] as Map)['hardViolations']}'),
            ExpansionTile(tilePadding: EdgeInsets.zero, shape: const Border(), expandedCrossAxisAlignment: CrossAxisAlignment.start, title: Text('Chi tiết kỹ thuật', style: Theme.of(context).textTheme.bodyMedium), children: [
              Text('Bộ giải OR-Tools CP-SAT, mô hình ${_job!['modelVersion']}, seed ${_job!['seed']}. Cận dưới ${(_job!['candidate'] as Map)['bestBound']}, chạy trong ${(_job!['candidate'] as Map)['runtimeMs']} ms.'),
            ]),
          ],
          Text(_job!['usable'] == true ? 'Chỉ là đề xuất: lịch hiện tại giữ nguyên cho đến khi bạn chấp nhận phương án.' : 'Không có phương án dùng được; lịch hiện tại giữ nguyên.'),
          if (_job!['usable'] == true) FilledButton(onPressed: busy ? null : () => _act(() async { await auth.dio.post('seasons/${widget.seasonId}/optimization/${_job!['jobId']}/accept', data: {'reason': 'BTC chấp nhận phương án tối ưu'}).catchError((Object e) { if (e is DioException && (e.response?.data as Map?)?['code'] == 'STALE_OPTIMIZATION') _job = null; throw e; }); _job = null; }, 'Đã đưa phương án vào bản nháp. Hãy bấm Kiểm tra rồi Công bố.'), child: const Text('Chấp nhận phương án')),
        ]))),
        if (_violations.isNotEmpty) ...[
          const SizedBox(height: 8), Text('Cảnh báo/vi phạm (${_violations.length})', style: Theme.of(context).textTheme.titleSmall),
          for (final v in _violations.take(30)) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.warning_amber, size: 18, color: Theme.of(context).colorScheme.tertiary), const SizedBox(width: Space.sm), Expanded(child: Text(violationLabel(v)))])),
        ],
        SectionHeader('Trận đấu', subtitle: '${matches.length} trận${_editable ? ' · chạm một trận để phân công giờ, sân, trọng tài' : ''}'),
        _filters(all, show),
        if (matches.isEmpty && all.isNotEmpty) const EmptyState(icon: Icons.search_off, message: 'Không có trận nào khớp bộ lọc.'),
        ..._matchGroups(matches.take(_limit).toList(), busy),
        if (matches.length > _limit) Padding(padding: const EdgeInsets.only(top: Space.md), child: Center(child: OutlinedButton.icon(onPressed: () => setState(() => _limit += _page), icon: const Icon(Icons.expand_more), label: Text('Xem thêm (còn ${matches.length - _limit} trận)')))),
      ]),
    );
  }
}
