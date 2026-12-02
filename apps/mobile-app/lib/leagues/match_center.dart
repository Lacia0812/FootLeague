import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'api.dart';
import '../ui/footleague_ui.dart';

const reportStates = {
  'DRAFT': 'Nháp',
  'PENDING': 'Chờ BTC xác nhận',
  'CONFIRMED': 'Đã xác nhận',
};
const eventKinds = {
  'GOAL': 'Bàn thắng',
  'OWN_GOAL': 'Phản lưới',
  'ASSIST': 'Kiến tạo',
  'YELLOW': 'Thẻ vàng',
  'RED': 'Thẻ đỏ',
  'SUBSTITUTION': 'Thay người',
};
String reportTime(String raw) {
  final d = DateTime.parse(raw).toUtc().add(const Duration(hours: 7));
  String p(int n) => n.toString().padLeft(2, '0');
  return '${p(d.day)}/${p(d.month)}/${d.year} ${p(d.hour)}:${p(d.minute)} (giờ Việt Nam)';
}

String newEventId() {
  final r = Random.secure();
  final b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class MatchCenterShortcut extends StatefulWidget {
  const MatchCenterShortcut(
    this.api,
    this.league,
    this.fixture, {
    this.onReturn,
    super.key,
  });
  final VoidCallback? onReturn;
  final LeagueApi api;
  final String league, fixture;
  @override
  State<MatchCenterShortcut> createState() => _MatchCenterShortcutState();
}

class _MatchCenterShortcutState extends State<MatchCenterShortcut> {
  late final Future<dynamic> access = read();
  Future<dynamic> read() async {
    if (widget.api.token == null) return null;
    try {
      return await widget.api.request(
        '/competitions/${widget.league}/schedule/${widget.fixture}/center',
      );
    } on ApiError {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: access,
    builder: (context, s) => !s.hasData
        ? const SizedBox()
        : OutlinedButton.icon(
            icon: const Icon(Icons.assignment_outlined),
            label: const Text('Match Center · Biên bản'),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => MatchCenterPage(
                    widget.api,
                    widget.league,
                    widget.fixture,
                  ),
                ),
              );
              if (mounted) widget.onReturn?.call();
            },
          ),
  );
}

class AssignedMatches extends StatefulWidget {
  const AssignedMatches(this.api, {super.key});
  final LeagueApi api;
  @override
  State<AssignedMatches> createState() => _AssignedMatchesState();
}

class _AssignedMatchesState extends State<AssignedMatches> {
  late Future<dynamic> data = widget.api.request('/me/matches');
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: data,
    builder: (context, s) {
      if (s.hasError) {
        return Column(
          children: [
            Text(s.error.toString()),
            TextButton(
              onPressed: () => setState(() {
                data = widget.api.request('/me/matches');
              }),
              child: const Text('Thử lại phân công'),
            ),
          ],
        );
      }
      if (!s.hasData) return const LinearProgressIndicator();
      final rows = s.data as List;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Trận được phân công',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Tải lại phân công',
                icon: const Icon(Icons.refresh),
                onPressed: () => setState(() {
                  data = widget.api.request('/me/matches');
                }),
              ),
            ],
          ),
          if (rows.isEmpty) const FlNotice('Chưa có trận được phân công.'),
          for (final r in rows)
            Card(
              child: ListTile(
                title: Text('${r['homeName']} — ${r['awayName']}'),
                subtitle: Text(
                  '${r['competitionName']} · ${reportStates[r['status']] ?? r['status']}',
                ),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => MatchCenterPage(
                        widget.api,
                        r['competitionId'],
                        r['id'],
                      ),
                    ),
                  );
                  if (mounted) {
                    setState(() {
                      data = widget.api.request('/me/matches');
                    });
                  }
                },
              ),
            ),
        ],
      );
    },
  );
}

class MatchCenterPage extends StatefulWidget {
  const MatchCenterPage(this.api, this.league, this.fixture, {super.key});
  final LeagueApi api;
  final String league, fixture;
  @override
  State<MatchCenterPage> createState() => _MatchCenterPageState();
}

class _MatchCenterPageState extends State<MatchCenterPage> {
  Json? data;
  Json doc = {
    'homeLineup': <String>[],
    'awayLineup': <String>[],
    'events': <Json>[],
  };
  List<Json> referees = [];
  String? referee;
  String error = '';
  bool busy = false;
  final reason = TextEditingController();
  String get path =>
      '/competitions/${widget.league}/schedule/${widget.fixture}/center';
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  void accept(Json d) {
    data = d;
    doc =
        jsonDecode(
              jsonEncode(
                d['report']?['document'] ??
                    {'homeLineup': [], 'awayLineup': [], 'events': []},
              ),
            )
            as Json;
  }

  Future<void> load() async {
    try {
      final d = await widget.api.request(path) as Json;
      final refs = d['canAssign'] == true
          ? (await widget.api.request('/competitions/${widget.league}/referees')
                    as List)
                .cast<Json>()
          : <Json>[];
      if (mounted) {
        setState(() {
          accept(d);
          referees = refs;
          error = '';
        });
      }
    } on ApiError catch (e) {
      if (mounted) {
        setState(() => error = [e.message, ...e.fields.values].join(' '));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
    }
  }

  Future<void> action(String kind) async {
    if (busy || data == null) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final d =
          await widget.api.request(
                kind == 'assign'
                    ? '/competitions/${widget.league}/schedule/${widget.fixture}/referee'
                    : '$path/$kind',
                kind == 'assign'
                    ? {'refereeId': referee}
                    : {
                        'version': data!['report']['version'],
                        'document': doc,
                        'reason': reason.text,
                      },
              )
              as Json;
      if (mounted) setState(() => accept(d));
    } on ApiError catch (e) {
      if (mounted) {
        setState(() => error = [e.message, ...e.fields.values].join(' '));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error)));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget picker(
    String label,
    String? value,
    List<DropdownMenuItem<String>> items,
    ValueChanged<String?>? change,
    String id,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: DropdownButtonFormField<String>(
      key: ValueKey('$id-$value-${items.map((e) => e.value).join()}'),
      initialValue: items.any((i) => i.value == value) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: items,
      onChanged: change,
    ),
  );
  @override
  Widget build(BuildContext context) {
    final d = data;
    final report = d?['report'] as Json?;
    final edit = d?['canEdit'] == true && !busy;
    final players = (d?['players'] as List? ?? []).cast<Json>();
    final selected = [
      ...doc['homeLineup'] as List,
      ...doc['awayLineup'] as List,
    ];
    final inLineup = players.where((p) => selected.contains(p['id'])).toList();
    final events = (doc['events'] as List).cast<Json>();
    String teamFor(Json p) {
      if (d == null) return '';
      return p['teamId'] == d['homeId']
          ? d['homeName'] as String
          : d['awayName'] as String;
    }

    List<DropdownMenuItem<String>> playerItems() => [
      for (final p in inLineup)
        DropdownMenuItem(
          value: p['id'] as String,
          child: Text(
            '${p['fullName']} · ${teamFor(p)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Match Center'),
        actions: [
          IconButton(
            tooltip: 'Tải lại biên bản',
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: d == null
          ? Center(
              child: error.isEmpty
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(error),
                        TextButton(
                          onPressed: load,
                          child: const Text('Thử lại'),
                        ),
                      ],
                    ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                24 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              children: [
                FlHero(
                  title: '${d['homeName']} — ${d['awayName']}',
                  subtitle: report == null
                      ? 'Chưa phân công trọng tài'
                      : reportStates[report['status']] ?? '',
                  eyebrow: 'MATCH CENTER · LEAGUE',
                ),
                Text(
                  'Kết quả chính thức: ${d['officialResult'] == null ? 'Chưa có kết quả' : '${d['officialResult']['home']}–${d['officialResult']['away']}'}',
                ),
                if (error.isNotEmpty) FlNotice(error, error: true),
                if (d['canAssign'] == true) ...[
                  picker(
                    'Trọng tài',
                    referee,
                    [
                      for (final r in referees)
                        DropdownMenuItem(
                          value: r['id'] as String,
                          child: Text(
                            '${r['name']} · ${r['email']}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    busy ? null : (v) => setState(() => referee = v),
                    'referee',
                  ),
                  if (referees.isEmpty)
                    const FlNotice('Chưa có tài khoản trọng tài của giải.'),
                  FilledButton(
                    onPressed: busy || referee == null
                        ? null
                        : () => action('assign'),
                    child: const Text('Phân công'),
                  ),
                ],
                if (report != null) ...[
                  FlSection(
                    title: 'Biên bản: ${reportStates[report['status']]}',
                    subtitle:
                        'Tỷ số từ sự kiện: ${report['score']['home']}–${report['score']['away']}. Chỉ cập nhật kết quả sau khi BTC xác nhận.',
                  ),
                  if (report['returnReason'] != null)
                    FlNotice('Lý do trả lại: ${report['returnReason']}'),
                  for (final side in ['home', 'away'])
                    ExpansionTile(
                      key: ValueKey('$side-${report['version']}'),
                      initiallyExpanded:
                          edit && (doc['${side}Lineup'] as List).isEmpty,
                      title: Text(
                        'Danh sách thi đấu · ${d['${side}Name']} (${(doc['${side}Lineup'] as List).length})',
                      ),
                      children: [
                        for (final p in players.where(
                          (p) =>
                              p['teamId'] == d['${side}Id'] &&
                              (edit || selected.contains(p['id'])),
                        ))
                          CheckboxListTile(
                            title: Text(p['fullName']),
                            value: (doc['${side}Lineup'] as List).contains(
                              p['id'],
                            ),
                            onChanged: edit
                                ? (v) => setState(() {
                                    final ids = doc['${side}Lineup'] as List;
                                    if (v == true) {
                                      ids.add(p['id']);
                                    } else {
                                      ids.remove(p['id']);
                                    }
                                  })
                                : null,
                          ),
                      ],
                    ),
                  Text(
                    'Sự kiện trận đấu',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  for (final e in events)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          children: [
                            picker(
                              'Loại sự kiện',
                              e['type'],
                              [
                                for (final k in eventKinds.entries)
                                  DropdownMenuItem(
                                    value: k.key,
                                    child: Text(k.value),
                                  ),
                              ],
                              edit
                                  ? (v) => setState(() {
                                      e['type'] = v;
                                      e['goalEventId'] = null;
                                      e['relatedPlayerId'] = null;
                                    })
                                  : null,
                              'type-${e['id']}',
                            ),
                            TextFormField(
                              key: ValueKey(
                                'minute-${e['id']}-${report['version']}',
                              ),
                              initialValue: '${e['minute']}',
                              enabled: edit,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Phút (0–180)',
                              ),
                              onChanged: (v) =>
                                  e['minute'] = int.tryParse(v) ?? -1,
                            ),
                            picker(
                              'Cầu thủ',
                              e['playerId'],
                              playerItems(),
                              edit
                                  ? (v) => setState(() => e['playerId'] = v)
                                  : null,
                              'player-${e['id']}',
                            ),
                            if (e['type'] == 'SUBSTITUTION')
                              picker(
                                'Cầu thủ vào sân',
                                e['relatedPlayerId'],
                                playerItems(),
                                edit
                                    ? (v) => setState(
                                        () => e['relatedPlayerId'] = v,
                                      )
                                    : null,
                                'incoming-${e['id']}',
                              ),
                            if (e['type'] == 'ASSIST')
                              picker(
                                'Bàn được kiến tạo',
                                e['goalEventId'],
                                [
                                  for (final g in events.where(
                                    (g) => g['type'] == 'GOAL',
                                  ))
                                    DropdownMenuItem(
                                      value: g['id'] as String,
                                      child: Text('Bàn ở phút ${g['minute']}'),
                                    ),
                                ],
                                edit
                                    ? (v) =>
                                          setState(() => e['goalEventId'] = v)
                                    : null,
                                'goal-${e['id']}',
                              ),
                            if (edit)
                              TextButton(
                                onPressed: () => setState(() {
                                  events.removeWhere(
                                    (x) =>
                                        x['id'] == e['id'] ||
                                        x['goalEventId'] == e['id'],
                                  );
                                  doc['events'] = events;
                                }),
                                child: const Text('Xóa sự kiện'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (edit)
                    OutlinedButton(
                      onPressed: () => setState(
                        () => events.add({
                          'id': newEventId(),
                          'type': 'GOAL',
                          'minute': 0,
                          'playerId': inLineup.firstOrNull?['id'] ?? '',
                        }),
                      ),
                      child: const Text('Thêm sự kiện'),
                    ),
                  if (d['canEdit'] == true)
                    FilledButton(
                      onPressed: busy ? null : () => action('draft'),
                      child: const Text('Lưu nháp'),
                    ),
                  if (d['canSubmit'] == true)
                    FilledButton(
                      onPressed: busy ? null : () => action('submit'),
                      child: const Text('Gửi biên bản'),
                    ),
                  if (d['canConfirm'] == true)
                    FilledButton(
                      onPressed: busy ? null : () => action('confirm'),
                      child: const Text('Xác nhận'),
                    ),
                  if (d['canReturn'] == true) ...[
                    TextField(
                      controller: reason,
                      decoration: const InputDecoration(
                        labelText: 'Lý do trả lại',
                      ),
                      maxLines: 2,
                    ),
                    OutlinedButton(
                      onPressed: busy ? null : () => action('return'),
                      child: const Text('Trả lại'),
                    ),
                  ],
                ],
                if ((d['statistics'] as List? ?? []).isNotEmpty) ...[
                  const Text('Thống kê đã xác nhận'),
                  for (final s in d['statistics'])
                    Text(
                      '${s['fullName']}: ${s['goals']} bàn · ${s['ownGoals']} phản lưới · ${s['assists']} kiến tạo · ${s['yellowCards']} vàng / ${s['redCards']} đỏ',
                    ),
                ],
                const SizedBox(height: 16),
                Text(
                  'Lịch sử thao tác',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final a in d['history'])
                  Text(
                    '${a['kind']} · ${a['actorName']} · ${reportTime(a['at'])}${a['reason'] == null ? '' : ' · ${a['reason']}'}',
                  ),
              ],
            ),
    );
  }
}
