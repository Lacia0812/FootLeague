import '../ui/footleague_ui.dart';
import 'package:flutter/material.dart';
import 'api.dart';

class TournamentPage extends StatefulWidget {
  const TournamentPage(this.api, this.id, {super.key});
  final LeagueApi api;
  final String id;
  @override
  State<TournamentPage> createState() => _TournamentPageState();
}

class _TournamentPageState extends State<TournamentPage> {
  Json? data;
  String error = '';
  bool busy = false;
  List<String> seeds = [];
  String get path => '/competitions/${widget.id}/tournament';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final value = await widget.api.request(path) as Json;
      if (!mounted) return;
      setState(() {
        data = value;
        error = '';
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<bool> action(String suffix, Json body) async {
    if (busy) return false;
    setState(() => busy = true);
    try {
      final value = await widget.api.request('$path/$suffix', body) as Json;
      if (mounted) {
        setState(() {
          data = value;
          error = '';
        });
      }
      return true;
    } on ApiError catch (e) {
      if (mounted) {
        setState(
          () =>
              error = e.fields.isEmpty ? e.message : e.fields.values.join(' '),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String name(dynamic id) =>
      (data?['teams'] as List? ?? [])
          .cast<Json>()
          .where((t) => t['id'] == id)
          .map((t) => t['name'] as String)
          .firstOrNull ??
      'Chờ đội / Miễn đấu';
  Future<void> score(Json match, {required bool cup}) async {
    final current = match['score'] as Json?;
    final keys = [
      'home',
      'away',
      if (cup) ...['extraHome', 'extraAway', 'penaltyHome', 'penaltyAway'],
    ];
    final values = {for (final k in keys) k: current?[k]?.toString() ?? ''};
    final labels = {
      'home': name(match['home']),
      'away': name(match['away']),
      'extraHome': 'Hiệp phụ chủ nhà',
      'extraAway': 'Hiệp phụ khách',
      'penaltyHome': 'Luân lưu chủ nhà',
      'penaltyAway': 'Luân lưu khách',
    };
    String localError = '';
    bool saving = false;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Nhập / sửa tỷ số'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FlMatchHeading(name(match['home']), name(match['away'])),
                  const Text(
                    'Bàn 90 phút; hiệp phụ và luân lưu nhập riêng theo đội ở lượt này. Chỉ nhập ở lượt cuối khi tổng tỷ số hòa.',
                  ),
                  for (final k in keys)
                    TextFormField(
                      initialValue: values[k],
                      enabled: !saving,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: labels[k]),
                      onChanged: (v) => values[k] = v,
                    ),
                  if (localError.isNotEmpty)
                    Text(localError, style: const TextStyle(color: Colors.red)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialog),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final payload = <String, dynamic>{};
                      for (final k in keys) {
                        final raw = values[k]!.trim();
                        if (raw.isEmpty && k != 'home' && k != 'away') {
                          payload[k] = null;
                          continue;
                        }
                        final v = int.tryParse(raw);
                        if (v == null || v < 0 || v > 2147483647) {
                          update(
                            () => localError =
                                'Nhập số nguyên không âm, đủ tỷ số hai đội.',
                          );
                          return;
                        }
                        payload[k] = v;
                      }
                      update(() => saving = true);
                      final ok = await action(
                        'matches/${match['id']}/result',
                        payload,
                      );
                      if (!dialog.mounted) return;
                      if (ok) {
                        Navigator.pop(dialog);
                      } else {
                        update(() {
                          saving = false;
                          localError = error;
                        });
                      }
                    },
              child: const Text('Lưu tỷ số'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> decide(int index, Json group, List rows) async {
    final order = rows.map((r) => r['teamId'] as String).toList();
    String reason = '';
    String message = '';
    bool saving = false;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text('Phân xử ${group['name']}'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Sắp thứ tự bằng nút lên. Chỉ đổi các đội đồng hạng. Backend kiểm tra và lưu lý do/người/thời điểm.',
                  ),
                  for (var i = 0; i < order.length; i++)
                    ListTile(
                      title: Text('${i + 1}. ${name(order[i])}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: i == 0 || saving
                            ? null
                            : () => update(() {
                                final x = order[i - 1];
                                order[i - 1] = order[i];
                                order[i] = x;
                              }),
                      ),
                    ),
                  TextField(
                    onChanged: (v) => reason = v,
                    decoration: const InputDecoration(
                      labelText: 'Lý do theo điều lệ',
                    ),
                  ),
                  Text(message),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(dialog),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      update(() => saving = true);
                      final ok = await action('decision', {
                        'group': index,
                        'order': order,
                        'reason': reason,
                      });
                      if (!dialog.mounted) return;
                      if (ok) {
                        Navigator.pop(dialog);
                      } else {
                        update(() {
                          saving = false;
                          message = error;
                        });
                      }
                    },
              child: const Text('Lưu phân xử'),
            ),
          ],
        ),
      ),
    );
  }

  Widget matchTile(Json m, bool cup, bool manage) => Card(
    child: ListTile(
      leading: const FlTeamMark(),
      title: Text('${name(m['home'])} — ${name(m['away'])}'),
      subtitle: Text(
        'Vòng ${m['round']} · Lượt ${m['leg']} · ${m['score'] == null ? 'Chưa có kết quả' : '${m['score']['home']}–${m['score']['away']}'}'
        '${m['score']?['extraHome'] == null ? '' : ' · HP ${m['score']['extraHome']}–${m['score']['extraAway']}'}'
        '${m['score']?['penaltyHome'] == null ? '' : ' · LL ${m['score']['penaltyHome']}–${m['score']['penaltyAway']}'}',
      ),
      onTap:
          manage &&
              !busy &&
              m['home'] != '00000000-0000-0000-0000-000000000000' &&
              m['away'] != '00000000-0000-0000-0000-000000000000'
          ? () => score(m, cup: cup)
          : null,
      trailing: manage ? const Icon(Icons.edit) : null,
    ),
  );
  @override
  Widget build(BuildContext context) {
    final d = data;
    final state = d?['state'] as Json?;
    final manage = d?['canManage'] == true;
    final approved = (d?['approvedTeams'] as List? ?? []).cast<Json>();
    if (seeds.isEmpty && approved.isNotEmpty) {
      seeds = approved.map((t) => t['id'] as String).toList();
    }
    final generated = (state?['seeds'] as List? ?? []).isNotEmpty;
    final entrants = (state?['groups'] as List? ?? []).isEmpty
        ? (state?['seeds'] as List? ?? []).length
        : (state!['groups'] as List).length *
              (state['options']['qualifyPerGroup'] as int);
    final preliminary = entrants > 0 && (entrants & (entrants - 1)) != 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bảng đấu / Nhánh đấu'),
        actions: [
          IconButton(
            tooltip: 'Tải lại',
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: d == null
          ? Center(
              child: error.isEmpty
                  ? const CircularProgressIndicator()
                  : TextButton(
                      onPressed: load,
                      child: Text('$error · Thử lại'),
                    ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                FlSection(
                  title: manage ? 'Vận hành giải đấu' : 'Theo dõi giải đấu',
                  subtitle: manage
                      ? 'Sắp hạt giống, cập nhật tỷ số và xác định đội đi tiếp.'
                      : 'Xem bảng đấu, kết quả và hành trình đến ngôi vô địch.',
                  icon: Icons.account_tree_outlined,
                ),
                if (error.isNotEmpty) FlNotice(error, error: true),
                if (state?['qualificationPending'] == true)
                  const FlNotice(
                    'Chờ hoàn tất vòng bảng / BTC phân xử đồng hạng trước khi chuyển đội.',
                  ),
                if (state?['champion'] != null)
                  Card(
                    color: Colors.green.shade100,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Vô địch: ${name(state!['champion'])}',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ),
                if (!generated) ...[
                  const Text('Hạt giống / thứ tự chia bảng (từ trên xuống)'),
                  for (var i = 0; i < seeds.length; i++)
                    ListTile(
                      title: Text('${i + 1}. ${name(seeds[i])}'),
                      trailing: manage
                          ? IconButton(
                              icon: const Icon(Icons.arrow_upward),
                              onPressed: busy || i == 0
                                  ? null
                                  : () => setState(() {
                                      final x = seeds[i - 1];
                                      seeds[i - 1] = seeds[i];
                                      seeds[i] = x;
                                    }),
                            )
                          : null,
                    ),
                  if (manage)
                    FilledButton(
                      onPressed: busy
                          ? null
                          : () => action('generate', {'seeds': seeds}),
                      child: const Text('Tạo bảng / nhánh đấu'),
                    ),
                ],
                for (
                  var i = 0;
                  i < (state?['groups'] as List? ?? []).length;
                  i++
                ) ...[
                  Text(
                    state!['groups'][i]['name'],
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  for (final row in d['tables'][i])
                    Text(
                      '${row['rank']}. ${row['teamName']} · ${row['played']} trận · ${row['points']} điểm · HS ${row['goalDifference']} · BT ${row['goalsFor']}',
                    ),
                  if (state['groups'][i]['decisionReason'] != null)
                    Text('Đã phân xử: ${state['groups'][i]['decisionReason']}'),
                  if (manage)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => decide(
                              i,
                              state['groups'][i] as Json,
                              d['tables'][i] as List,
                            ),
                      child: const Text('Phân xử đồng hạng'),
                    ),
                  for (final m in state['groups'][i]['matches'])
                    matchTile(m as Json, false, manage),
                ],
                if (manage && (state?['groups'] as List? ?? []).isNotEmpty)
                  FilledButton(
                    onPressed: busy ? null : () => action('qualify', {}),
                    child: const Text('Chuyển đội vào nhánh đấu'),
                  ),
                for (final n in state?['nodes'] ?? []) ...[
                  const SizedBox(height: 16),
                  Text(
                    '${n['round'] == 1 && preliminary ? 'Sơ loại / miễn đấu · ' : ''}Nhánh R${n['round']}/${(n['position'] as int) + 1}: ${n['homeSource']} — ${n['awaySource']}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('${name(n['home'])} — ${name(n['away'])}'),
                  if (n['resolved'] == true && n['winner'] != null)
                    Text(
                      'Đi tiếp: ${name(n['winner'])}${(n['matches'] as List).isEmpty ? ' (miễn đấu)' : ''}',
                    ),
                  for (final m in n['matches'])
                    matchTile(m as Json, true, manage),
                ],
              ],
            ),
    );
  }
}
