import '../ui/footleague_ui.dart';
import 'package:flutter/material.dart';
import 'api.dart';
import 'assignment.dart';
import 'result.dart';

String _formatViDate(Object? raw) {
  if (raw == null) return '';
  final text = raw.toString();
  final parts = text.split('-');
  if (parts.length == 3 && parts[0].length == 4) {
    return '${parts[2]}/${parts[1]}/${parts[0]}';
  }
  return text;
}

class SchedulePage extends StatefulWidget {
  const SchedulePage(this.api, this.competitionId, {super.key});
  final LeagueApi api;
  final String competitionId;
  @override
  State<SchedulePage> createState() => _SchedulePageState();
}

class _SchedulePageState extends State<SchedulePage> {
  String get path => '/competitions/${widget.competitionId}/schedule';
  late Future<dynamic> data = widget.api.request(path);
  bool busy = false;
  String error = '';
  int? selectedLeg;

  Future<void> editAssignment(Json match) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => AssignmentForm(
          widget.api,
          '$path/${match['id']}/assignment',
          match,
        ),
      ),
    );
    if (mounted && saved == true) reload();
  }

  Future<void> openResult(Json match) async {
    final id = match['id']?.toString();
    if (id == null || id.isEmpty) return;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => MatchResultPage(widget.api, widget.competitionId, id),
      ),
    );
    if (mounted && saved == true) reload();
  }

  void reload() => setState(() {
    error = '';
    data = widget.api.request(path);
  });

  Future<void> generate() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await widget.api.request(path, {});
      if (mounted) reload();
    } on ApiError catch (e) {
      if (mounted) {
        setState(
          () =>
              error = e.fields.isEmpty ? e.message : e.fields.values.join(' '),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: FlPalette.canvas,
    appBar: AppBar(
      title: const Text('Lịch thi đấu'),
      backgroundColor: Colors.white,
      foregroundColor: FlPalette.ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, color: FlPalette.border),
      ),
      actions: [
        IconButton(
          onPressed: busy ? null : reload,
          tooltip: 'Tải lại',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: data,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: FlPalette.green),
                SizedBox(height: 12),
                Text(
                  'Đang tải lịch thi đấu…',
                  style: TextStyle(fontSize: 15, color: FlPalette.muted),
                ),
              ],
            ),
          );
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: FlPalette.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: Theme.of(context).colorScheme.error,
                      size: 36,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      snapshot.error.toString(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15,
                        color: FlPalette.ink,
                        height: 1.4,
                      ),
                      softWrap: true,
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: FlPalette.soft,
                        foregroundColor: FlPalette.deep,
                        side: const BorderSide(
                          color: FlPalette.green,
                          width: 1.5,
                        ),
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: reload,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Thử lại'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        final item = snapshot.data as Json;
        final rounds = item['rounds'] as List;
        final approved = item['approvedTeams'] as List;
        final generated = item['generated'] == true;
        final canAssign = item['canAssign'] == true;
        final canEditResult = item['canEditResult'] == true;
        final total = rounds.fold<int>(
          0,
          (sum, r) => sum + (r['matches'] as List).length,
        );
        final visibleRounds = selectedLeg == null
            ? rounds
            : rounds.where((r) => r['leg'] == selectedLeg).toList();

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!generated) ...[
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: FlPalette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: FlPalette.soft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.groups_outlined,
                            color: FlPalette.green,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Đội đã duyệt: ${approved.length}',
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: FlPalette.ink,
                            ),
                            softWrap: true,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Chưa có lịch thi đấu. Cần ít nhất 2 đội đã duyệt.',
                      style: TextStyle(
                        fontSize: 14.5,
                        color: FlPalette.muted,
                        height: 1.4,
                      ),
                      softWrap: true,
                    ),
                    if (approved.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final team in approved)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: FlPalette.soft,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                team['name']?.toString() ?? '',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: FlPalette.deep,
                                ),
                                softWrap: true,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (item['canGenerate'] == true) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: FlPalette.green,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(54),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: busy ? null : generate,
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: Text(busy ? 'Đang tạo…' : 'Tạo lịch thi đấu'),
                ),
              ],
            ] else ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: FlPalette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${rounds.length} vòng · $total trận',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: FlPalette.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Lịch đã lưu cho ${item['teamCount']} đội. Đội được duyệt thêm không làm đổi lịch này.',
                      style: const TextStyle(
                        fontSize: 14,
                        color: FlPalette.muted,
                        height: 1.4,
                      ),
                      softWrap: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<int?>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return FlPalette.green;
                    }
                    return Colors.white;
                  }),
                  foregroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return Colors.white;
                    }
                    return FlPalette.ink;
                  }),
                  side: const WidgetStatePropertyAll(
                    BorderSide(color: FlPalette.border),
                  ),
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                  ),
                  textStyle: const WidgetStatePropertyAll(
                    TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                segments: const [
                  ButtonSegment<int?>(value: null, label: Text('Tất cả')),
                  ButtonSegment<int?>(value: 1, label: Text('Lượt đi')),
                  ButtonSegment<int?>(value: 2, label: Text('Lượt về')),
                ],
                selected: {selectedLeg},
                onSelectionChanged: (values) =>
                    setState(() => selectedLeg = values.first),
              ),
              const SizedBox(height: 16),
              if (visibleRounds.isEmpty)
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: FlPalette.border),
                  ),
                  child: const Text(
                    'Chưa có vòng đấu cho lượt này.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, color: FlPalette.muted),
                  ),
                )
              else
                for (final round in visibleRounds) ...[
                  _RoundGroupCard(
                    round: round as Json,
                    canAssign: canAssign,
                    canEditResult: canEditResult,
                    onEditMatch: editAssignment,
                    onOpenResult: openResult,
                  ),
                  const SizedBox(height: 14),
                ],
            ],
            if (error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  error,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                  softWrap: true,
                ),
              ),
            ],
          ],
        );
      },
    ),
  );
}

class _RoundGroupCard extends StatelessWidget {
  const _RoundGroupCard({
    required this.round,
    required this.canAssign,
    required this.canEditResult,
    required this.onEditMatch,
    required this.onOpenResult,
  });

  final Json round;
  final bool canAssign;
  final bool canEditResult;
  final Future<void> Function(Json match) onEditMatch;
  final Future<void> Function(Json match) onOpenResult;

  @override
  Widget build(BuildContext context) {
    final matches = round['matches'] as List;
    final legLabel = round['leg'] == 1 ? 'Lượt đi' : 'Lượt về';
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: FlPalette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: FlPalette.soft,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: FlPalette.green,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$legLabel · Vòng ${round['number']}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: FlPalette.deep,
                    ),
                    softWrap: true,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${matches.length} trận',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: FlPalette.deep,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < matches.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: FlPalette.border),
            () {
              final match = matches[i] as Json;
              final matchId = match['id']?.toString();
              return _MatchRow(
                match: match,
                canAssign: canAssign,
                canEditResult: canEditResult && match['requiresReport'] != true,
                onTap: canAssign ? () => onEditMatch(match) : null,
                onOpenResult: matchId != null && matchId.isNotEmpty
                    ? () => onOpenResult(match)
                    : null,
              );
            }(),
          ],
          if (round['byeTeamName'] != null)
            Container(
              decoration: const BoxDecoration(
                color: FlPalette.canvas,
                border: Border(top: BorderSide(color: FlPalette.border)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.pause_circle_outline,
                      size: 16,
                      color: FlPalette.muted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Đội nghỉ: ${round['byeTeamName']}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: FlPalette.muted,
                        height: 1.35,
                      ),
                      softWrap: true,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _MatchRow extends StatelessWidget {
  const _MatchRow({
    required this.match,
    required this.canAssign,
    required this.canEditResult,
    required this.onTap,
    required this.onOpenResult,
  });

  final Json match;
  final bool canAssign;
  final bool canEditResult;
  final VoidCallback? onTap;
  final VoidCallback? onOpenResult;

  @override
  Widget build(BuildContext context) {
    final assignment = match['assignment'] as Json?;
    final result = match['result'] as Json?;
    final hasResult = result != null;
    final actionLabel = canEditResult
        ? (hasResult ? 'Sửa kết quả' : 'Nhập kết quả')
        : 'Xem kết quả';
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _TeamSideTag(label: 'Chủ nhà', isHome: true),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      match['homeTeamName']?.toString() ?? '',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: FlPalette.ink,
                        height: 1.35,
                      ),
                      softWrap: true,
                    ),
                  ),
                  if (hasResult) ...[
                    const SizedBox(width: 8),
                    _ScoreBadge(score: '${result['homeScore']}'),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _TeamSideTag(label: 'Đội khách', isHome: false),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      match['awayTeamName']?.toString() ?? '',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: FlPalette.ink,
                        height: 1.35,
                      ),
                      softWrap: true,
                    ),
                  ),
                  if (hasResult) ...[
                    const SizedBox(width: 8),
                    _ScoreBadge(score: '${result['awayScore']}'),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: FlPalette.canvas,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: assignment == null
                    ? Row(
                        children: [
                          const Icon(
                            Icons.schedule_outlined,
                            size: 16,
                            color: FlPalette.muted,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Chưa xếp sân/giờ',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: FlPalette.muted,
                              ),
                              softWrap: true,
                            ),
                          ),
                          if (canAssign) ...[
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.edit_calendar,
                              size: 18,
                              color: FlPalette.green,
                            ),
                          ],
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(
                                  Icons.location_on_outlined,
                                  size: 16,
                                  color: FlPalette.green,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  assignment['venueName']?.toString() ?? '',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: FlPalette.ink,
                                    height: 1.35,
                                  ),
                                  softWrap: true,
                                ),
                              ),
                              if (canAssign) ...[
                                const SizedBox(width: 8),
                                const Icon(
                                  Icons.edit_calendar,
                                  size: 18,
                                  color: FlPalette.green,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(
                                  Icons.access_time_outlined,
                                  size: 16,
                                  color: FlPalette.muted,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${_formatViDate(assignment['localDate'])} · ${assignment['localTime'] ?? ''} (giờ Việt Nam)',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: FlPalette.muted,
                                    height: 1.35,
                                  ),
                                  softWrap: true,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          hasResult
                              ? Icons.check_circle_outline
                              : Icons.scoreboard_outlined,
                          size: 16,
                          color: hasResult ? FlPalette.green : FlPalette.muted,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            hasResult
                                ? 'Tỉ số: ${result['homeScore']} - ${result['awayScore']}'
                                : 'Chưa có kết quả',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: hasResult
                                  ? FlPalette.deep
                                  : FlPalette.muted,
                            ),
                            softWrap: true,
                          ),
                        ),
                      ],
                    ),
                    if (onOpenResult != null)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: FlPalette.soft,
                          foregroundColor: FlPalette.deep,
                          side: const BorderSide(color: FlPalette.green),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: onOpenResult,
                        icon: Icon(
                          canEditResult
                              ? Icons.edit_outlined
                              : Icons.visibility_outlined,
                          size: 16,
                        ),
                        label: Text(actionLabel),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.score});

  final String score;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 34),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: FlPalette.soft,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: FlPalette.border),
    ),
    child: Text(
      score,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: FlPalette.deep,
      ),
    ),
  );
}

class _TeamSideTag extends StatelessWidget {
  const _TeamSideTag({required this.label, required this.isHome});

  final String label;
  final bool isHome;

  @override
  Widget build(BuildContext context) => Container(
    width: 72,
    padding: const EdgeInsets.symmetric(vertical: 4),
    decoration: BoxDecoration(
      color: isHome ? FlPalette.soft : const Color(0xFFEEF2EE),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: isHome ? FlPalette.deep : FlPalette.muted,
      ),
    ),
  );
}
