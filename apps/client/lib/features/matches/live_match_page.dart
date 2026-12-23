import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../content/match_videos.dart';
import '../teams/teams_pages.dart' show ApiPage;

String newClientId() {
  final r = Random.secure(); final b = List<int>.generate(16, (_) => r.nextInt(256)); b[6] = (b[6] & 0x0f) | 0x40; b[8] = (b[8] & 0x3f) | 0x80;
  String h(int s, int e) => b.sublist(s, e).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h(0, 4)}-${h(4, 6)}-${h(6, 8)}-${h(8, 10)}-${h(10, 16)}';
}

const _phaseText = {
  'NOT_STARTED': 'Chưa bắt đầu', 'FIRST_HALF': 'Hiệp 1', 'HALF_TIME': 'Nghỉ giữa hiệp', 'SECOND_HALF': 'Hiệp 2', 'EXTRA_TIME_1': 'Hiệp phụ 1', 'EXTRA_BREAK': 'Nghỉ hiệp phụ', 'EXTRA_TIME_2': 'Hiệp phụ 2', 'SHOOTOUT': 'Luân lưu', 'ENDED': 'Kết thúc',
};
const _commandText = {
  'KICK_OFF': 'Khai cuộc', 'END_FIRST_HALF': 'Hết hiệp 1', 'START_SECOND_HALF': 'Bắt đầu hiệp 2', 'END_REGULAR_TIME': 'Hết giờ chính thức', 'START_EXTRA_TIME': 'Bắt đầu hiệp phụ', 'END_EXTRA_FIRST': 'Hết hiệp phụ 1',
  'START_EXTRA_SECOND': 'Bắt đầu hiệp phụ 2', 'END_EXTRA_TIME': 'Hết hiệp phụ', 'START_SHOOTOUT': 'Bắt đầu luân lưu', 'END_SHOOTOUT': 'Kết thúc luân lưu', 'PAUSE': 'Tạm dừng', 'RESUME': 'Tiếp tục',
};
const _eventText = {'GOAL': 'Bàn thắng', 'OWN_GOAL': 'Phản lưới', 'YELLOW_CARD': 'Thẻ vàng', 'RED_CARD': 'Thẻ đỏ', 'SUBSTITUTION': 'Thay người'};
List<String> commandsFor(String phase, bool paused) => [
  ...switch (phase) {
    'NOT_STARTED' => ['KICK_OFF'], 'FIRST_HALF' => ['END_FIRST_HALF'], 'HALF_TIME' => ['START_SECOND_HALF'], 'SECOND_HALF' => ['END_REGULAR_TIME', 'START_EXTRA_TIME', 'START_SHOOTOUT'],
    'EXTRA_TIME_1' => ['END_EXTRA_FIRST'], 'EXTRA_BREAK' => ['START_EXTRA_SECOND'], 'EXTRA_TIME_2' => ['END_EXTRA_TIME', 'START_SHOOTOUT'], 'SHOOTOUT' => ['END_SHOOTOUT'], _ => <String>[],
  },
  if (['FIRST_HALF', 'SECOND_HALF', 'EXTRA_TIME_1', 'EXTRA_TIME_2'].contains(phase)) paused ? 'RESUME' : 'PAUSE',
];
String scoreText(Map? s) => s == null ? '-' : '${s['home']} – ${s['away']}';

/// W09: referee screen. The clock shown here is informational; the server decides phases and validates every event.
class LiveMatchPage extends ConsumerStatefulWidget {
  const LiveMatchPage({super.key, required this.matchId});
  final String matchId;
  @override
  ConsumerState<LiveMatchPage> createState() => _LiveMatchPageState();
}

class _LiveMatchPageState extends ConsumerState<LiveMatchPage> with ApiPage {
  Map<String, dynamic>? _d;
  String? _kicker;
  int _entry = 0;
  String _lastMinute = '1';

  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  String get _base => 'matches/${widget.matchId}';

  Future<void> _load() async {
    final d = Map<String, dynamic>.from((await auth.dio.get('$_base/live')).data as Map);
    if (d['status'] == 'FINISHED' || (d['phase'] == 'SHOOTOUT' && d['score']['shootout'] == null)) {
      d.addAll(Map<String, dynamic>.from((await auth.dio.get('$_base/report-context')).data as Map));
    }
    _d = d;
    _kicker = null;
  }

  Future<void> _post(String path, Map<String, dynamic> data, String done) => run(() async {
    await auth.dio.post('$_base/$path', data: data);
    if (path == 'events') { _entry++; _lastMinute = _time(data); }
    await _load();
    if (mounted) showDone(context, done);
  });

  Future<void> _command(Map d, String cmd) async {
    String? first;
    if (cmd == 'START_SHOOTOUT') {
      first = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
        title: const Text('Chọn đội sút trước'),
        children: [
          for (final side in ['home', 'away']) SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, d['${side}TeamId']),
            child: Text("${side == 'home' ? 'Đội nhà' : 'Đội khách'} · ${d['${side}Name']}"),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
        ],
      ));
      if (!mounted || first == null) return;
    }
    await _post('commands', {'command': cmd, 'expectedLiveVersion': d['liveVersion'],
      'clientCommandId': newClientId(), if (first != null) 'firstTeamId': first}, 'Đã thực hiện: ${_commandText[cmd]}');
  }

  Widget _shootout(Map d, List<Map> squad) {
    final score = d['score']['shootout'] as Map?;
    if (score?['decided'] == true) return const NoticeBanner('Đã xác định đội thắng. Hãy kết thúc luân lưu.');
    final next = score?['nextTeamId'] ?? d['firstTeamId'];
    if (next == null) return const NoticeBanner('Chưa xác định được đội sút trước.', error: true);
    final home = next == d['homeTeamId'];
    final side = home ? 'HOME' : 'AWAY';
    final eligible = squad.where((p) => p['side'] == side && p['onPitch'] == true).toList();
    final kicks = ((d['kicks'] as List?) ?? []).cast<Map>().where((k) => k['side'] == side).toList();
    final used = eligible.isEmpty ? <dynamic>{} : kicks.skip(kicks.length - kicks.length % eligible.length).map((k) => k['playerId']).toSet();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader("Lượt sút: ${home ? d['homeName'] : d['awayName']}"),
      DropdownButtonFormField<String>(
        key: ValueKey(d['liveVersion']), isExpanded: true, initialValue: _kicker,
        decoration: const InputDecoration(labelText: 'Cầu thủ sút'),
        items: [for (final p in eligible) if (!used.contains(p['id']))
          DropdownMenuItem(value: p['id'] as String, child: Text("${p['name']}"))],
        onChanged: busy ? null : (v) => setState(() => _kicker = v),
      ),
      Wrap(spacing: Space.sm, children: [
        for (final o in ['SCORED', 'MISSED']) FilledButton(
          onPressed: busy || _kicker == null ? null : () => _post('shootout', {
            'clientKickId': newClientId(), 'seasonPlayerId': _kicker, 'outcome': o,
            'expectedLiveVersion': d['liveVersion'],
          }, o == 'SCORED' ? 'Đã ghi lượt sút vào.' : 'Đã ghi lượt sút hỏng.'),
          child: Text(o == 'SCORED' ? 'Vào' : 'Hỏng')),
      ]),
    ]);
  }

  Future<void> _change(Map d, Map event, bool correct) async {
    Map<String, dynamic>? changes;
    if (correct) {
      changes = await showDialog<Map<String, dynamic>>(context: context, builder: (ctx) => AlertDialog(
        scrollable: true, title: const Text('Sửa sự kiện'),
        content: SizedBox(width: 420, child: _EventForm(match: d, event: event, busy: false,
          submit: (v) => Navigator.pop(ctx, v))),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy'))],
      ));
      if (!mounted || changes == null) return;
    }
    final reason = await askReason(context, correct ? 'Lý do sửa sự kiện' : 'Hủy sự kiện?',
      detail: "${_eventText[event['type']] ?? 'Sự kiện'} · ${event['player']} · ${_time(event)}'",
      action: correct ? 'Lưu thay đổi' : 'Hủy sự kiện');
    if (reason == null || !mounted) return;
    await run(() async {
      await auth.dio.patch("$_base/events/${event['id']}", data: {
        'action': correct ? 'CORRECT' : 'VOID', 'reason': reason,
        if (changes != null) 'changes': changes, 'expectedLiveVersion': d['liveVersion'],
      });
      await _load();
      if (mounted) showDone(context, correct ? 'Đã sửa sự kiện.' : 'Đã hủy sự kiện.');
    });
  }

  Widget _report(Map d) {
    const message = Text('Trận đã kết thúc. Kiểm tra diễn biến rồi gửi biên bản để ban tổ chức duyệt kết quả.');
    final button = FilledButton(onPressed: busy ? null : () => _post('report',
      {'expectedLiveVersion': d['liveVersion'], 'notes': 'Biên bản trận đấu'}, 'Đã gửi biên bản chờ duyệt.'),
      child: const Text('Gửi biên bản'));
    return Card(child: Padding(padding: const EdgeInsets.all(Space.lg),
      child: MediaQuery.sizeOf(context).width < 600
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Space.md, children: [message, button])
        : Row(spacing: Space.md, children: [const Expanded(child: message), button])));
  }

  Widget _crest(String name) => Container(padding: const EdgeInsets.all(4), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: TeamCrest(name: name, size: 60));

  @override
  Widget build(BuildContext context) {
    final d = _d; final squad = ((d?['squad'] as List?) ?? const []).cast<Map>();
    final events = ((d?['events'] as List?) ?? const []).cast<Map>();
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final done = ['FINISHED', 'SUBMITTED', 'CONFIRMED'].contains(d?['status']);
    final commands = d == null ? const <String>[] : commandsFor(d['phase'] as String, d['paused'] == true);
    return Scaffold(
      appBar: PageBar(maxWidth: 900, actions: [IconButton(tooltip: 'Tải lại', onPressed: busy ? null : () => run(_load), icon: const Icon(Icons.refresh))], title: const Text('Điều hành trận đấu'), leading: BackButton(onPressed: () => goBack(context, '/dashboard'))),
      body: PageBody(maxWidth: 900, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) NoticeBanner(notice!, error: true),
        if (d != null) ...[
          const SizedBox(height: Space.sm),
          Card(clipBehavior: Clip.antiAlias, child: HeroBackdrop(child: Padding(padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < Breakpoints.compact ? Space.md : Space.xl, vertical: Space.xl), child: Column(children: [
          Wrap(alignment: WrapAlignment.center, spacing: Space.sm, runSpacing: Space.sm, children: [
            if (d['status'] == 'LIVE') LiveIndicator(minute: _phaseText[d['phase']]) else StatusBadge(matchStatusLabels[d['status']] ?? 'Chưa rõ trạng thái', tone: StatusBadge.toneForMatch(d['status'] as String?)),
            if (d['paused'] == true) const StatusBadge('Tạm dừng', tone: BadgeTone.warning, icon: Icons.pause),

          ]),
          const SizedBox(height: Space.lg),
          Row(children: [
            Expanded(child: Column(children: [_crest('${d['homeName']}'), const SizedBox(height: Space.sm), Text('${d['homeName']}', textAlign: TextAlign.center, style: (MediaQuery.sizeOf(context).width < Breakpoints.compact ? t.labelLarge : t.titleMedium)?.copyWith(color: Colors.white, fontWeight: FontWeight.w700))])),
            Column(children: [
              Semantics(label: 'Tỷ số tạm thời: ${scoreText(((d['score'] as Map)['regular']) as Map)}', excludeSemantics: true, child: Container(padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < Breakpoints.compact ? Space.sm : Space.lg, vertical: Space.sm), decoration: BoxDecoration(color: d['status'] == 'LIVE' ? AppColors.live : Colors.white.withValues(alpha: .12), borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.white.withValues(alpha: .2))),
                child: Text(scoreText(((d['score'] as Map)['regular']) as Map), style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: Colors.white, fontFeatures: const [FontFeature.tabularFigures()])))),
              const SizedBox(height: Space.xs),
              Text('${_phaseText[d['phase']] ?? 'Chưa xác định'}${d['paused'] == true ? ' (tạm dừng)' : ''}', textAlign: TextAlign.center, style: t.titleSmall?.copyWith(color: Colors.white)),
              if (((d['score'] as Map)['extra'] as Map)['home'] + ((d['score'] as Map)['extra'] as Map)['away'] > 0) Text('Hiệp phụ: ${scoreText((d['score'] as Map)['extra'] as Map)}', style: const TextStyle(color: Colors.white)),
              if ((d['score'] as Map)['shootout'] != null) Text('Luân lưu: ${scoreText((d['score'] as Map)['shootout'] as Map)}', style: const TextStyle(color: Colors.white)),
            ]),
            Expanded(child: Column(children: [_crest('${d['awayName']}'), const SizedBox(height: Space.sm), Text('${d['awayName']}', textAlign: TextAlign.center, style: (MediaQuery.sizeOf(context).width < Breakpoints.compact ? t.labelLarge : t.titleMedium)?.copyWith(color: Colors.white, fontWeight: FontWeight.w700))])),
          ]),
          const SizedBox(height: Space.md),
          Text('Đây là số liệu trực tiếp chưa chính thức; chỉ kết quả được BTC duyệt mới vào bảng xếp hạng.', textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: Colors.white.withValues(alpha: .75))),
          ])))),
          for (final a in (d['alerts'] as List).cast<Map>()) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Container(padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: Theme.of(context).colorScheme.errorContainer, borderRadius: BorderRadius.circular(12)),
            child: Text(_alertText(d, a), style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)))),
          if (!done && commands.isNotEmpty) ...[
            const SectionHeader('Điều khiển trận'),
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [for (final cmd in commands)
              FilledButton.tonalIcon(onPressed: busy ? null : () => _command(d, cmd),
                icon: Icon(_commandIcon(cmd)), label: Text('${_commandText[cmd]}'))]),
          ],
          if (d['status'] == 'LIVE' && d['phase'] != 'SHOOTOUT') ...[
            const SectionHeader('Ghi sự kiện'),
            Card(child: Padding(padding: const EdgeInsets.all(Space.lg),
              child: _EventForm(key: ValueKey((_entry, d['liveVersion'])), match: d, busy: busy, initialTime: _lastMinute,
                submit: (v) => _post('events', {...v, 'clientEventId': newClientId(),
                  'expectedLiveVersion': d['liveVersion']}, 'Đã ghi sự kiện.')))),
          ],
          if (d['status'] == 'LIVE' && d['phase'] == 'SHOOTOUT') _shootout(d, squad),
          if (events.isEmpty) ...[const SectionHeader('Diễn biến (0)'), const Card(child: EmptyState(icon: Icons.timeline, message: 'Chưa có sự kiện nào.'))]
          else GroupCard(icon: Icons.timeline, title: 'Diễn biến (${events.length})', children: [
            for (final e in events.reversed) Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm), child: Row(children: [
              Container(width: 62, padding: const EdgeInsets.symmetric(vertical: 4), alignment: Alignment.center, decoration: BoxDecoration(color: c.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)), child: Text("${_time(e)}'", style: t.labelLarge?.copyWith(fontWeight: FontWeight.w700))),
              const SizedBox(width: Space.md),
              SizedBox(width: 24, child: Center(child: _eventIcon('${e['type']}'))),
              const SizedBox(width: Space.sm),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${_eventText[e['type']] ?? 'Sự kiện'} – ${e['player']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text([e['side'] == 'HOME' ? '${d['homeName']}' : '${d['awayName']}', if (e['related'] != null) e['type'] == 'SUBSTITUTION' ? 'vào: ${e['related']}' : 'kiến tạo: ${e['related']}'].join(' · '), style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                if (['LIVE', 'FINISHED'].contains(d['status'])) Wrap(children: [
                  TextButton(onPressed: busy ? null : () => _change(d, e, true), child: const Text('Sửa')),
                  TextButton(onPressed: busy ? null : () => _change(d, e, false), child: const Text('Hủy sự kiện')),
                ]),
              ])),
            ])),
          ]),
          if (d['status'] == 'FINISHED') ...[
            if (d['returnReason'] != null) NoticeBanner("Ban tổ chức trả lại biên bản: ${d['returnReason']}", error: true),
            _report(d),
          ],
          const SizedBox(height: Space.lg),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: MatchVideosManager(matchId: widget.matchId))),
          const SizedBox(height: Space.lg),
        ],
      ]),
    );
  }

  static IconData _commandIcon(String c) => switch (c) {
    'KICK_OFF' || 'START_SECOND_HALF' || 'START_EXTRA_TIME' || 'START_EXTRA_SECOND' => Icons.play_arrow_rounded,
    'PAUSE' => Icons.pause_rounded, 'RESUME' => Icons.play_circle_outline,
    'START_SHOOTOUT' || 'END_SHOOTOUT' => Icons.sports_soccer, _ => Icons.stop_circle_outlined,
  };
  Widget _eventIcon(String type) => switch (type) {
    'YELLOW_CARD' => Container(width: 16, height: 22, decoration: BoxDecoration(color: Colors.amber, borderRadius: BorderRadius.circular(3))),
    'RED_CARD' => Container(width: 16, height: 22, decoration: BoxDecoration(color: Colors.red.shade600, borderRadius: BorderRadius.circular(3))),
    'SUBSTITUTION' => Icon(Icons.swap_horiz_rounded, color: Theme.of(context).colorScheme.primary),
    'OWN_GOAL' => Icon(Icons.sports_soccer, color: Theme.of(context).colorScheme.error),
    _ => const Icon(Icons.sports_soccer),
  };


}

/// Cảnh báo thiếu người kèm tên đội; trước giờ bóng lăn nghĩa là đội chưa nộp/thiếu đội hình.
String _alertText(Map d, Map a) {
  final team = a['teamId'] == d['homeTeamId'] ? d['homeName'] : a['teamId'] == d['awayTeamId'] ? d['awayName'] : null;
  final name = (team as String?)?.isNotEmpty == true ? team! : 'Một đội';
  return d['phase'] == 'NOT_STARTED'
      ? '⚠ $name chưa có đủ cầu thủ trong đội hình (chưa nộp hoặc thiếu người).'
      : '⚠ $name còn dưới số cầu thủ tối thiểu trên sân; trọng tài xử lý theo luật.';
}

String _time(Map e) => "${e['minute']}${(e['addedMinute'] ?? 0) == 0 ? '' : "+${e['addedMinute']}"}";

class _EventForm extends StatefulWidget {
  const _EventForm({super.key, required this.match, required this.busy, required this.submit, this.event, this.initialTime = '1'});
  final String initialTime;
  final Map match;
  final Map? event;
  final bool busy;
  final ValueChanged<Map<String, dynamic>> submit;
  @override
  State<_EventForm> createState() => _EventFormState();
}

class _EventFormState extends State<_EventForm> {
  late String type = widget.event?['type'] as String? ?? 'GOAL';
  late String? player = widget.event?['playerId'] as String?;
  late String? related = widget.event?['relatedPlayerId'] as String?;
  late String time = widget.event == null ? widget.initialTime : _time(widget.event!);

  @override
  Widget build(BuildContext context) {
    final d = widget.match;
    final editing = widget.event != null;
    final squad = (d['squad'] as List).cast<Map>().where((p) => !editing || p['side'] == widget.event!['side']);
    final side = squad.where((p) => p['id'] == player).firstOrNull?['side'];
    final sub = type == 'SUBSTITUTION';
    final parts = RegExp(r'^(\d{1,3})(?:\+(\d{1,2}))?$').firstMatch(time.trim());
    final minute = parts == null ? null : int.parse(parts[1]!);
    final added = int.parse(parts?[2] ?? '0');
    final valid = minute != null && minute <= 200 && added <= 60;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Space.md, children: [
      DropdownButtonFormField<String>(initialValue: type, isExpanded: true,
        decoration: const InputDecoration(labelText: 'Loại sự kiện'),
        items: [for (final e in _eventText.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (v) => setState(() { type = v!; related = null; })),
      TextFormField(initialValue: time, onChanged: (v) => setState(() => time = v),
        decoration: InputDecoration(labelText: 'Phút và phút bù giờ', hintText: 'Ví dụ: 45+2',
          errorText: valid ? null : 'Nhập phút từ 0 đến 200, bù giờ tối đa 60 phút. Ví dụ: 45+2', errorMaxLines: 3)),
      DropdownButtonFormField<String>(initialValue: player, isExpanded: true,
        decoration: InputDecoration(labelText: sub ? 'Cầu thủ ra sân' : 'Cầu thủ'),
        items: [for (final p in squad) DropdownMenuItem(value: p['id'] as String,
          child: Text("${p['side'] == 'HOME' ? d['homeName'] : d['awayName']} • ${p['name']}${editing || p['onPitch'] == true ? '' : ' (không trên sân)'}", overflow: TextOverflow.ellipsis))],
        onChanged: (v) => setState(() { player = v; related = null; })),
      if (sub || type == 'GOAL') DropdownButtonFormField<String>(
        key: ValueKey('$player-$type'), initialValue: related, isExpanded: true,
        decoration: InputDecoration(labelText: sub ? 'Cầu thủ vào sân' : 'Kiến tạo (không bắt buộc)'),
        items: [
          if (!sub) const DropdownMenuItem(value: '', child: Text('Không có')),
          for (final p in squad) if (p['id'] != player && p['side'] == side && (editing || p['onPitch'] == !sub))
            DropdownMenuItem(value: p['id'] as String, child: Text("${p['name']}")),
        ], onChanged: player == null ? null : (v) => setState(() => related = v == '' ? null : v)),
      FilledButton(onPressed: widget.busy || !valid || player == null || (sub && related == null)
        ? null : () => widget.submit({'type': type, 'seasonPlayerId': player, 'relatedPlayerId': related,
          'minute': minute, 'addedMinute': added}), child: Text(editing ? 'Tiếp tục' : 'Ghi sự kiện')),
    ]);
  }
}
