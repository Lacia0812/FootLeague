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
  String _type = 'GOAL'; String? _player, _related; int _seq = 0; /* đổi _seq → reset ô chọn sau khi ghi */ final _minute = TextEditingController(text: '1');
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { _minute.dispose(); super.dispose(); }
  String get _base => 'matches/${widget.matchId}';
  Future<void> _load() async { _d = Map<String, dynamic>.from((await auth.dio.get('$_base/live')).data as Map); }
  Future<void> _post(String path, Map<String, dynamic> data, String done) => run(() async { await auth.dio.post('$_base/$path', data: data); await _load(); notice = done; });

  @override
  Widget build(BuildContext context) {
    final d = _d; final squad = ((d?['squad'] as List?) ?? const []).cast<Map>();
    final events = ((d?['events'] as List?) ?? const []).cast<Map>();
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final done = ['FINISHED', 'SUBMITTED', 'CONFIRMED'].contains(d?['status']);
    final commands = d == null ? const <String>[] : commandsFor(d['phase'] as String, d['paused'] == true);
    return Scaffold(
      appBar: PageBar(maxWidth: 900, title: const Text('Điều hành trận đấu'), leading: BackButton(onPressed: () => goBack(context, '/dashboard'))),
      body: PageBody(maxWidth: 900, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(12)), child: Text(notice!)))),
        if (d != null) ...[
          const SizedBox(height: Space.sm),
          Card(child: Padding(padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < Breakpoints.compact ? Space.md : Space.xl, vertical: Space.xl), child: Column(children: [
          Wrap(alignment: WrapAlignment.center, spacing: Space.sm, runSpacing: Space.sm, children: [
            if (d['status'] == 'LIVE') LiveIndicator(minute: _phaseText[d['phase']]) else StatusBadge(labelOf(matchStatusLabels, d['status']), tone: StatusBadge.toneForMatch(d['status'] as String?)),
            if (d['paused'] == true) const StatusBadge('Tạm dừng', tone: BadgeTone.warning, icon: Icons.pause),
            StatusBadge('Phiên bản ${d['liveVersion']}', icon: Icons.sync),
          ]),
          const SizedBox(height: Space.lg),
          Row(children: [
            Expanded(child: Column(children: [TeamCrest(name: '${d['homeName']}', size: 60), const SizedBox(height: Space.sm), Text('${d['homeName']}', textAlign: TextAlign.center, style: (MediaQuery.sizeOf(context).width < Breakpoints.compact ? t.labelLarge : t.titleMedium)?.copyWith(fontWeight: FontWeight.w700))])),
            Column(children: [
              Semantics(label: 'Tỷ số tạm thời: ${scoreText(((d['score'] as Map)['regular']) as Map)}', excludeSemantics: true, child: Container(padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < Breakpoints.compact ? Space.sm : Space.lg, vertical: Space.sm), decoration: BoxDecoration(color: c.inverseSurface, borderRadius: BorderRadius.circular(14)),
                child: Text(scoreText(((d['score'] as Map)['regular']) as Map), style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: c.onInverseSurface, fontFeatures: const [FontFeature.tabularFigures()])))),
              const SizedBox(height: Space.xs),
              Text('${_phaseText[d['phase']] ?? d['phase']}${d['paused'] == true ? ' (tạm dừng)' : ''}', textAlign: TextAlign.center, style: t.titleSmall),
              if (((d['score'] as Map)['extra'] as Map)['home'] + ((d['score'] as Map)['extra'] as Map)['away'] > 0) Text('Hiệp phụ: ${scoreText((d['score'] as Map)['extra'] as Map)}'),
              if ((d['score'] as Map)['shootout'] != null) Text('Luân lưu: ${scoreText((d['score'] as Map)['shootout'] as Map)}'),
            ]),
            Expanded(child: Column(children: [TeamCrest(name: '${d['awayName']}', size: 60), const SizedBox(height: Space.sm), Text('${d['awayName']}', textAlign: TextAlign.center, style: (MediaQuery.sizeOf(context).width < Breakpoints.compact ? t.labelLarge : t.titleMedium)?.copyWith(fontWeight: FontWeight.w700))])),
          ]),
          const SizedBox(height: Space.md),
          Text('Đây là số liệu trực tiếp chưa chính thức; chỉ kết quả được BTC duyệt mới vào bảng xếp hạng.', textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          ]))),
          for (final a in (d['alerts'] as List).cast<Map>()) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Container(padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: Theme.of(context).colorScheme.errorContainer, borderRadius: BorderRadius.circular(12)),
            child: Text(_alertText(d, a), style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)))),
          if (!done && commands.isNotEmpty) ...[
            const SectionHeader('Điều khiển trận', subtitle: 'Máy chủ quyết định hiệp đấu; mỗi lệnh chỉ thực hiện một lần.'),
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [for (final cmd in commands)
              FilledButton.tonalIcon(onPressed: busy ? null : () => _post('commands', {'command': cmd, 'expectedLiveVersion': d['liveVersion'], 'clientCommandId': newClientId(), if (cmd == 'START_SHOOTOUT') 'firstTeamId': d['homeTeamId']}, 'Đã thực hiện: ${_commandText[cmd]}'),
                icon: Icon(_commandIcon(cmd)), label: Text('${_commandText[cmd]}'))]),
          ],
          if (d['status'] == 'LIVE') ...[
            const SectionHeader('Ghi sự kiện'),
            Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Space.md, children: [
            Row(children: [
              Expanded(child: DropdownButtonFormField<String>(initialValue: _type, isExpanded: true, items: [for (final e in _eventText.entries) DropdownMenuItem(value: e.key, child: Text(e.value))], onChanged: (v) => setState(() { _type = v!; _related = null; _seq++; }), decoration: const InputDecoration(labelText: 'Loại sự kiện'))),
              const SizedBox(width: Space.md),
              SizedBox(width: 120, child: TextField(controller: _minute, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Phút'))),
            ]),
            DropdownButtonFormField<String>(key: ValueKey('player$_seq'), initialValue: _player, isExpanded: true, items: [for (final p in squad) DropdownMenuItem(value: p['id'] as String, child: Text('${p['side'] == 'HOME' ? d['homeName'] : d['awayName']} • ${p['name']}${p['onPitch'] == true ? '' : ' (không trên sân)'}'))], onChanged: (v) => setState(() { _player = v; _related = null; _seq++; }), decoration: InputDecoration(labelText: _type == 'SUBSTITUTION' ? 'Cầu thủ ra sân' : 'Cầu thủ')),
            if (_type == 'GOAL' || _type == 'SUBSTITUTION') DropdownButtonFormField<String>(key: ValueKey('related$_seq'), initialValue: _related, isExpanded: true, items: [const DropdownMenuItem(value: '', child: Text('—')), for (final p in _relatedChoices(squad)) DropdownMenuItem(value: p['id'] as String, child: Text('${p['name']}'))], onChanged: (v) => setState(() => _related = v == '' ? null : v), decoration: InputDecoration(labelText: _type == 'GOAL' ? 'Kiến tạo (tuỳ chọn)' : 'Cầu thủ vào sân')),
            Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: busy || _player == null ? null : () => _post('events', {'clientEventId': newClientId(), 'type': _type, 'seasonPlayerId': _player, if (_related != null && (_type == 'GOAL' || _type == 'SUBSTITUTION')) 'relatedPlayerId': _related, 'minute': int.tryParse(_minute.text.trim()) ?? 0, 'expectedLiveVersion': d['liveVersion']}, 'Đã ghi sự kiện.').then((_) { if (mounted && notice == 'Đã ghi sự kiện.') setState(() { _player = null; _related = null; _seq++; }); }), child: const Text('Ghi sự kiện'))),
            ]))),
          ],
          if (d['phase'] == 'SHOOTOUT') ...[
            const Divider(), const Text('Luân lưu: chọn cầu thủ sút và kết quả (hai đội sút luân phiên).'),
            Wrap(spacing: 8, children: [
              for (final o in ['SCORED', 'MISSED']) OutlinedButton(onPressed: busy || _player == null ? null : () => _post('shootout', {'clientKickId': newClientId(), 'seasonPlayerId': _player, 'outcome': o, 'expectedLiveVersion': d['liveVersion']}, o == 'SCORED' ? 'Vào.' : 'Hỏng.'), child: Text(o == 'SCORED' ? 'Vào' : 'Hỏng')),
            ]),
          ],
          if (events.isEmpty) ...[const SectionHeader('Diễn biến (0)'), const Card(child: EmptyState(icon: Icons.timeline, message: 'Chưa có sự kiện nào.'))]
          else GroupCard(icon: Icons.timeline, title: 'Diễn biến (${events.length})', children: [
            for (final e in events.reversed) Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm), child: Row(children: [
              Container(width: 48, padding: const EdgeInsets.symmetric(vertical: 4), alignment: Alignment.center, decoration: BoxDecoration(color: c.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)), child: Text("${e['minute']}'", style: t.labelLarge?.copyWith(fontWeight: FontWeight.w700))),
              const SizedBox(width: Space.md),
              SizedBox(width: 24, child: Center(child: _eventIcon('${e['type']}'))),
              const SizedBox(width: Space.sm),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${_eventText[e['type']] ?? e['type']} – ${e['player']}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text([e['side'] == 'HOME' ? '${d['homeName']}' : '${d['awayName']}', if (e['related'] != null) e['type'] == 'SUBSTITUTION' ? 'vào: ${e['related']}' : 'kiến tạo: ${e['related']}'].join(' · '), style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
              ])),
              if (['LIVE', 'FINISHED'].contains(d['status'])) TextButton(onPressed: busy ? null : () => _voidEvent(e['id'] as String), child: const Text('Hủy')),
            ])),
          ]),
          if (d['status'] == 'FINISHED') Padding(padding: const EdgeInsets.only(top: Space.md), child: Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Row(children: [
            Icon(Icons.assignment_turned_in_outlined, color: c.primary), const SizedBox(width: Space.md),
            const Expanded(child: Text('Trận đã kết thúc. Kiểm tra diễn biến rồi gửi biên bản để BTC duyệt kết quả.')),
            FilledButton(onPressed: busy ? null : () => run(() async { await auth.dio.post('$_base/report', data: {'expectedLiveVersion': d['liveVersion'], 'notes': 'Biên bản trận đấu'}); await _load(); notice = 'Đã gửi biên bản chờ BTC duyệt.'; }), child: const Text('Gửi biên bản')),
          ])))),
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

  /// Kiến tạo: đồng đội đang trên sân; vào sân: cầu thủ dự bị cùng đội chưa vào sân.
  List<Map> _relatedChoices(List<Map> squad) {
    final me = squad.where((p) => p['id'] == _player).firstOrNull;
    return [for (final p in squad) if (p['id'] != _player && (me == null || p['side'] == me['side']) && (_type == 'SUBSTITUTION' ? p['onPitch'] != true : p['onPitch'] == true)) p];
  }
  Future<void> _voidEvent(String id) => run(() async { await auth.dio.patch('$_base/events/$id', data: {'action': 'VOID', 'reason': 'Trọng tài hủy sự kiện', 'expectedLiveVersion': _d!['liveVersion']}); await _load(); notice = 'Đã hủy sự kiện; tỷ số được dựng lại.'; });
}

/// Cảnh báo thiếu người kèm tên đội; trước giờ bóng lăn nghĩa là đội chưa nộp/thiếu đội hình.
String _alertText(Map d, Map a) {
  final team = a['teamId'] == d['homeTeamId'] ? d['homeName'] : a['teamId'] == d['awayTeamId'] ? d['awayName'] : null;
  final name = (team as String?)?.isNotEmpty == true ? team! : 'Một đội';
  return d['phase'] == 'NOT_STARTED'
      ? '⚠ $name chưa có đủ cầu thủ trong đội hình (chưa nộp hoặc thiếu người).'
      : '⚠ $name còn dưới số cầu thủ tối thiểu trên sân; trọng tài xử lý theo luật.';
}
