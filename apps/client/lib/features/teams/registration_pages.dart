import '../../shared/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'teams_pages.dart';

String _dmy(String? iso) {
  if (iso == null || iso.length < 10) return iso ?? '—';
  return '${iso.substring(8, 10)}/${iso.substring(5, 7)}/${iso.substring(0, 4)}';
}

/// Player tile for a submitted roster: big shirt number, name, position and birth date.
class _PlayerTile extends StatelessWidget {
  const _PlayerTile({required this.no, required this.name, this.position, this.birthDate});
  final Object? no; final String name; final String? position, birthDate;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final meta = [if (position != null) positionLabels[position] ?? position!, if (birthDate != null) 'Sinh ${_dmy(birthDate)}'].join(' · ');
    return Card(child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm + 2), child: Row(children: [
      Container(width: 44, height: 44, alignment: Alignment.center, decoration: BoxDecoration(color: c.primaryContainer, shape: BoxShape.circle),
        child: Text('$no', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: c.onPrimaryContainer))),
      const SizedBox(width: Space.md),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        if (meta.isNotEmpty) Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
      ])),
    ])));
  }
}

Widget _stat(BuildContext context, String value, String label) {
  final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
  return Container(padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm), decoration: BoxDecoration(color: c.surfaceContainerHighest.withValues(alpha: .6), borderRadius: BorderRadius.circular(12)), child: Column(children: [
    Text(value, style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
    Text(label, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
  ]));
}

/// W05: one registration. Managers edit the roster and submit; organizers review and decide. Buttons mirror, never replace, server rules.
class RegistrationPage extends ConsumerStatefulWidget {
  const RegistrationPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<RegistrationPage> createState() => _RegistrationPageState();
}

class _RegistrationPageState extends ConsumerState<RegistrationPage> with ApiPage {
  final _reason = TextEditingController();
  Map<String, dynamic>? _reg;
  List<dynamic> _players = [];
  final Map<String, TextEditingController> _shirts = {};
  final Set<String> _selected = {};
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { _reason.dispose(); for (final c in _shirts.values) { c.dispose(); } super.dispose(); }

  Future<void> _load() async {
    final reg = Map<String, dynamic>.from((await auth.dio.get('registrations/${widget.id}')).data as Map);
    _reg = reg;
    if (reg['viewer'] == 'manager') {
      _players = (await auth.dio.get('teams/${reg['teamId']}/players')).data as List;
      _selected.clear();
      for (final i in (reg['roster'] as List).cast<Map>()) {
        final pid = i['playerId'] as String; _selected.add(pid);
        _shirts.putIfAbsent(pid, () => TextEditingController()).text = '${i['shirtNo']}';
      }
    }
  }

  Future<void> _post(String path, Map<String, dynamic> body) => run(() async { await auth.dio.post('registrations/${widget.id}/$path', data: body); await _load(); });

  @override
  Widget build(BuildContext context) {
    final reg = _reg; final manager = reg?['viewer'] == 'manager';
    final editable = manager && ['DRAFT', 'NEEDS_UPDATE'].contains(reg?['status']);
    final version = reg?['version'];
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final reason = _reason.text.trim();
    final canDecide = !manager && reg?['status'] == 'SUBMITTED';
    final canException = !manager && ['DRAFT', 'NEEDS_UPDATE', 'SUBMITTED'].contains(reg?['status']) && reg?['exceptionGranted'] != true;
    final canWithdraw = manager && ['DRAFT', 'SUBMITTED', 'NEEDS_UPDATE'].contains(reg?['status']);
    final roster = ((reg?['roster'] as List?) ?? const []).cast<Map>().toList()
      ..sort((a, b) => ((a['shirtNo'] as num?) ?? 999).compareTo((b['shirtNo'] as num?) ?? 999));
    return Scaffold(
      appBar: PageBar(maxWidth: 1000, title: Text(reg == null ? 'Hồ sơ' : '${reg['teamName']} → ${reg['seasonName']}'), leading: BackButton(onPressed: () => context.canPop() ? context.pop() : context.go(manager ? '/teams' : reg?['seasonId'] != null ? '/manage/${reg!['seasonId']}/registrations' : '/manage'))),
      body: PageBody(maxWidth: 1000, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(padding: const EdgeInsets.all(Space.md), decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(12)), child: Text(notice!)))),
        if (reg != null) ...[
          const SizedBox(height: Space.sm),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TeamCrest(name: '${reg['teamName']}', size: 56), const SizedBox(width: Space.md),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${reg['teamName']}', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              Text('Hồ sơ đăng ký ${reg['seasonName']}', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
              const SizedBox(height: Space.sm),
              // Keyed by status/version: Flutter Web drops an updated text node from the
              // semantics DOM, so a changed status gets a fresh node instead (P20).
              Semantics(key: ValueKey('${reg['status']}-${reg['submissionVersion']}-${reg['exceptionGranted']}'), container: true, child: Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [StatusBadge(registrationLabels[reg['status']] ?? '${reg['status']}', tone: registrationTone(reg['status'] as String?)), StatusBadge('Lần nộp ${reg['submissionVersion']}', icon: Icons.upload_file), if (reg['exceptionGranted'] == true) const StatusBadge('Có ngoại lệ BTC', tone: BadgeTone.accent, icon: Icons.gpp_maybe_outlined)])),
              if (reg['reason'] != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.comment_outlined, size: 18, color: c.onSurfaceVariant), const SizedBox(width: 6), Expanded(child: Text('Lý do: ${reg['reason']}')),
              ])),
            ])),
            _stat(context, '${editable ? _selected.length : roster.length}', 'cầu thủ'),
          ]))),
          if (canDecide || canException) Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [Icon(Icons.gavel_rounded, color: c.primary), const SizedBox(width: Space.sm), Text('Quyết định của Ban tổ chức', style: t.titleMedium)]),
            const SizedBox(height: Space.md),
            TextField(controller: _reason, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Lý do (bắt buộc khi từ chối/yêu cầu bổ sung)')),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
              if (canDecide) ...[
                FilledButton.icon(onPressed: busy ? null : () => _post('decision', {'decision': 'APPROVE', 'expectedVersion': version, 'reason': reason}), icon: const Icon(Icons.check_rounded), label: const Text('Duyệt')),
                OutlinedButton(onPressed: busy || reason.length < 5 ? null : () => _post('decision', {'decision': 'NEEDS_UPDATE', 'expectedVersion': version, 'reason': reason}), child: const Text('Yêu cầu bổ sung')),
                OutlinedButton(onPressed: busy || reason.length < 5 ? null : () => _post('decision', {'decision': 'REJECT', 'expectedVersion': version, 'reason': reason}), style: OutlinedButton.styleFrom(foregroundColor: c.error), child: const Text('Từ chối')),
              ],
              if (canException) TextButton(onPressed: busy || reason.length < 5 ? null : () => _post('exception', {'reason': reason}), child: const Text('Cho phép ngoại lệ (quá hạn/vượt số đội)')),
            ]),
          ]))),
          if (reg['viewer'] == 'organizer' && (reg['identityReviews'] as List).isNotEmpty) Card(color: c.tertiaryContainer.withValues(alpha: .5), child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(Icons.person_search_outlined, color: c.tertiary), const SizedBox(width: Space.sm), Text('Nghi trùng danh tính', style: t.titleMedium)]),
            for (final v in (reg['identityReviews'] as List).cast<Map>()) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text('Đối chiếu: ${v['status']} — ${v['evidence']}')),
            const SizedBox(height: Space.sm),
            const Text('Quyết định ở danh sách "Đối chiếu danh tính" của mùa giải.'),
          ]))),
          SectionHeader('Danh sách thi đấu', subtitle: editable ? 'Nhập số áo để chọn cầu thủ (bỏ dấu tích để loại); số áo không được trùng.' : '${roster.length} cầu thủ, xếp theo số áo'),
          if (editable) ...[
            Card(child: Column(children: [for (final (i, p) in _players.cast<Map>().indexed) ...[
              if (i > 0) Divider(height: 1, color: c.outlineVariant.withValues(alpha: .5)),
              CheckboxListTile(
                value: _selected.contains(p['id']), title: Text(p['displayName'] as String, style: const TextStyle(fontWeight: FontWeight.w600)), subtitle: Text(positionLabels[p['position']] ?? 'Cầu thủ'),
                secondary: SizedBox(width: 80, child: TextField(controller: _shirts.putIfAbsent(p['id'] as String, () => TextEditingController()), keyboardType: TextInputType.number, onChanged: (v) { if (v.trim().isNotEmpty && !_selected.contains(p['id'])) setState(() { _selected.add(p['id'] as String); }); }, decoration: const InputDecoration(labelText: 'Số áo'))),
                onChanged: (v) => setState(() { v == true ? _selected.add(p['id'] as String) : _selected.remove(p['id']); }),
              ),
            ]])),
            const SizedBox(height: Space.md),
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [FilledButton(onPressed: busy ? null : () => run(() async {
              final items = [for (final id in _selected) {'playerId': id, 'shirtNo': int.tryParse(_shirts[id]?.text ?? '') ?? 0}];
              await auth.dio.put('registrations/${widget.id}/roster', data: {'items': items, 'expectedVersion': version});
              await _load(); notice = 'Đã lưu danh sách nháp.';
            }), child: const Text('Lưu danh sách')),
            OutlinedButton(key: const Key('open-import'), onPressed: busy ? null : () => context.go('/registrations/${widget.id}/import'), child: const Text('Nhập danh sách từ CSV'))]),
          ] else if (roster.isEmpty)
            const Card(child: EmptyState(icon: Icons.groups_outlined, message: 'Chưa có cầu thủ trong danh sách.'))
          else
            CardGrid(minTileWidth: 280, spacing: Space.sm, children: [
              for (final i in roster) _PlayerTile(no: i['shirtNo'], name: i['snapshot']?['displayName'] as String? ?? 'Cầu thủ', position: i['snapshot']?['position'] as String?, birthDate: i['snapshot']?['birthDate'] as String?),
            ]),
          if (manager && (editable || canWithdraw)) ...[
            const SizedBox(height: Space.lg),
            if (canWithdraw) ...[
              TextField(controller: _reason, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Lý do rút hồ sơ (nếu muốn rút)')),
              const SizedBox(height: Space.sm),
            ],
            Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
              if (editable) FilledButton(onPressed: busy ? null : () => _post('submit', {'expectedVersion': version}), child: const Text('Nộp hồ sơ')),
              if (canWithdraw) OutlinedButton(onPressed: busy || reason.length < 5 ? null : () => _post('withdraw', {'expectedVersion': version, 'reason': reason}), child: const Text('Rút hồ sơ')),
            ]),
          ],
          const SizedBox(height: Space.lg),
        ],
      ]),
    );
  }
}

/// W05 organizer: every registration of a season with pending identity checks.
class SeasonRegistrationsPage extends ConsumerStatefulWidget {
  const SeasonRegistrationsPage({super.key, required this.seasonId});
  final String seasonId;
  @override
  ConsumerState<SeasonRegistrationsPage> createState() => _SeasonRegistrationsPageState();
}

class _SeasonRegistrationsPageState extends ConsumerState<SeasonRegistrationsPage> with ApiPage {
  List<dynamic> _rows = [], _reviews = [];
  String? _status;
  final _reason = TextEditingController();
  static const _order = ['SUBMITTED', 'NEEDS_UPDATE', 'DRAFT', 'APPROVED', 'REJECTED', 'WITHDRAWN'];
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { _reason.dispose(); super.dispose(); }
  Future<void> _load() async {
    _rows = (await auth.dio.get('seasons/${widget.seasonId}/registrations')).data as List;
    _reviews = (await auth.dio.get('seasons/${widget.seasonId}/identity-reviews')).data as List;
  }
  int _rank(Object? s) { final i = _order.indexOf('$s'); return i < 0 ? 99 : i; }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final counts = <String, int>{};
    for (final r in _rows.cast<Map>()) { counts.update('${r['status']}', (v) => v + 1, ifAbsent: () => 1); }
    final shown = _rows.cast<Map>().where((r) => _status == null || r['status'] == _status).toList()
      ..sort((a, b) { final d = _rank(a['status']) - _rank(b['status']); return d != 0 ? d : '${a['teamName']}'.compareTo('${b['teamName']}'); });
    final statuses = counts.keys.toList()..sort((a, b) => _rank(a) - _rank(b));
    return Scaffold(
      appBar: PageBar(maxWidth: 1100, title: const Text('Hồ sơ đăng ký'), leading: BackButton(onPressed: () => context.go('/manage/${widget.seasonId}'))),
      body: PageBody(maxWidth: 1100, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!))),
        SectionHeader('Hồ sơ (${_rows.length})', subtitle: (counts['SUBMITTED'] ?? 0) > 0 ? '${counts['SUBMITTED']} hồ sơ đang chờ duyệt — mở từng hồ sơ để xem danh sách và quyết định.' : 'Không có hồ sơ chờ duyệt.'),
        if (_rows.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: Space.md), child: Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
          ChoiceChip(label: Text('Tất cả (${_rows.length})'), selected: _status == null, onSelected: (_) => setState(() => _status = null)),
          for (final s in statuses) ChoiceChip(label: Text('${registrationLabels[s] ?? s} (${counts[s]})'), selected: _status == s, onSelected: (_) => setState(() => _status = _status == s ? null : s)),
        ])),
        if (!busy && _rows.isEmpty) const Card(child: EmptyState(icon: Icons.assignment_outlined, message: 'Chưa có hồ sơ nào.')),
        CardGrid(minTileWidth: 340, spacing: Space.sm, children: [
          for (final r in shown) Lift(child: Card(child: Semantics(button: true, label: '${r['teamName']}, ${registrationLabels[r['status']] ?? r['status']}', onTap: () => context.go('/registrations/${r['id']}'), excludeSemantics: true, child: InkWell(onTap: () => context.go('/registrations/${r['id']}'), child: Padding(padding: const EdgeInsets.all(Space.md), child: Row(children: [
            TeamCrest(name: r['teamName'] as String, size: 46), const SizedBox(width: Space.md),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r['teamName'] as String, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Row(children: [
                Icon(Icons.groups_outlined, size: 16, color: c.onSurfaceVariant), const SizedBox(width: 4),
                Text('${r['players']} cầu thủ', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                if ((r['pendingIdentityReviews'] as int) > 0) ...[const SizedBox(width: Space.sm), Icon(Icons.warning_amber_rounded, size: 16, color: c.tertiary), Text(' ${r['pendingIdentityReviews']} nghi trùng', style: t.bodySmall?.copyWith(color: c.tertiary))],
              ]),
              const SizedBox(height: Space.xs),
              StatusBadge(registrationLabels[r['status']] ?? '${r['status']}', tone: registrationTone(r['status'] as String?)),
            ])),
            Icon(Icons.chevron_right, color: c.onSurfaceVariant),
          ])))))),
        ]),
        if (_reviews.isNotEmpty) ...[
          const SectionHeader('Đối chiếu danh tính', subtitle: 'Hai hồ sơ cầu thủ nghi là cùng một người; nhập căn cứ rồi quyết định.'),
          TextField(controller: _reason, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Căn cứ quyết định (bắt buộc)')),
          const SizedBox(height: Space.sm),
          for (final v in _reviews.cast<Map>()) Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final p in [v['a'] as Map, v['b'] as Map]) Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(children: [
              Icon(Icons.person_outline, size: 18, color: c.onSurfaceVariant), const SizedBox(width: 6),
              Expanded(child: Text('${p['displayName']} (${p['team'] ?? '—'}, sinh ${_dmy(p['birthDate'] as String?)})')),
            ])),
            const SizedBox(height: Space.xs),
            Wrap(spacing: 8, children: [
              for (final d in const ['SAME', 'DIFFERENT']) OutlinedButton(
                onPressed: busy || _reason.text.trim().length < 5 ? null : () => run(() async { await auth.dio.post('identity-reviews/${v['id']}/decision', data: {'decision': d, 'reason': _reason.text.trim()}); await _load(); }),
                child: Text(d == 'SAME' ? 'Cùng một người' : 'Hai người khác nhau')),
            ]),
          ]))),
        ],
      ]),
    );
  }
}
