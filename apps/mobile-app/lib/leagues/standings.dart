import '../ui/footleague_ui.dart';
import '../ui/sports_widgets.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'api.dart';

const _rowStripe = Color(0xFFFAFCFA);
const _minTableWidth = 744.0;

class StandingsPage extends StatefulWidget {
  const StandingsPage(this.api, this.competitionId, {super.key});

  final LeagueApi api;
  final String competitionId;

  @override
  State<StandingsPage> createState() => _StandingsPageState();
}

class _StandingsPageState extends State<StandingsPage> {
  String get _path => '/competitions/${widget.competitionId}/standings';
  late Future<dynamic> _data = widget.api.request(_path);

  void _reload() {
    setState(() {
      _data = widget.api.request(_path);
    });
  }

  Future<void> _refresh() async {
    _reload();
    try {
      await _data;
    } catch (_) {}
  }

  static int _asInt(Object? raw, {int fallback = 0}) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ?? fallback;
  }

  static String _formatGoalDifference(int value) =>
      value > 0 ? '+$value' : '$value';

  static String _tiebreakerLabel(Object? raw) {
    final code = raw is Map ? raw['criterionCode']?.toString() ?? '' : '$raw';
    switch (code) {
      case 'GOAL_DIFFERENCE':
        return 'Hiệu số';
      case 'GOALS_FOR':
        return 'Bàn thắng';
      case 'HEAD_TO_HEAD':
        return 'Đối đầu';
      case 'WINS':
        return 'Số trận thắng';
      case 'TEAM_NAME':
        return 'Tên đội';
      default:
        return code;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: FlPalette.canvas,
    appBar: AppBar(
      title: const Text('Bảng xếp hạng'),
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
          onPressed: _reload,
          tooltip: 'Tải lại',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<dynamic>(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: FlPalette.green),
                SizedBox(height: 12),
                Text(
                  'Đang tải bảng xếp hạng…',
                  style: TextStyle(fontSize: 15, color: FlPalette.muted),
                ),
              ],
            ),
          );
        }

        if (snapshot.hasError) {
          return _ErrorCard(
            message: snapshot.error.toString(),
            onRetry: _reload,
          );
        }

        final payload = snapshot.data is Map
            ? Map<String, dynamic>.from(snapshot.data as Map)
            : <String, dynamic>{};
        final rows = (payload['rows'] as List? ?? const [])
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        final pointsForWin = _asInt(payload['pointsForWin'], fallback: 3);
        final pointsForDraw = _asInt(payload['pointsForDraw'], fallback: 1);
        final pointsForLoss = _asInt(payload['pointsForLoss'], fallback: 0);
        final tiebreakers = (payload['tiebreakers'] as List? ?? const [])
            .map(_tiebreakerLabel)
            .where((label) => label.isNotEmpty)
            .toList();

        return RefreshIndicator(
          color: FlPalette.green,
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              _RulesSummaryCard(
                teamCount: rows.length,
                pointsForWin: pointsForWin,
                pointsForDraw: pointsForDraw,
                pointsForLoss: pointsForLoss,
                tiebreakers: tiebreakers,
              ),
              const SizedBox(height: 14),
              if (rows.isNotEmpty && MediaQuery.sizeOf(context).width >= 600)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Vuốt ngang để xem đủ điểm, hiệu số và thống kê →',
                    style: TextStyle(color: FlPalette.muted),
                  ),
                ),
              if (rows.isEmpty)
                const _EmptyStandingsCard()
              else if (MediaQuery.sizeOf(context).width < 600)
                FlScoreTable(rows)
              else
                _StandingsTableCard(
                  rows: rows,
                  asInt: _asInt,
                  formatGoalDifference: _formatGoalDifference,
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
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
              message,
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
                side: const BorderSide(color: FlPalette.green, width: 1.5),
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Thử lại'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _RulesSummaryCard extends StatelessWidget {
  const _RulesSummaryCard({
    required this.teamCount,
    required this.pointsForWin,
    required this.pointsForDraw,
    required this.pointsForLoss,
    required this.tiebreakers,
  });

  final int teamCount;
  final int pointsForWin;
  final int pointsForDraw;
  final int pointsForLoss;
  final List<String> tiebreakers;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: FlPalette.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: FlPalette.soft,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                teamCount > 0 ? '$teamCount đội' : 'Chưa có dữ liệu',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: FlPalette.deep,
                ),
              ),
            ),
            Text(
              'Thắng $pointsForWin · Hòa $pointsForDraw · Thua $pointsForLoss',
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: FlPalette.ink,
              ),
              softWrap: true,
            ),
          ],
        ),
        if (tiebreakers.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Xếp hạng ưu tiên: Điểm · ${tiebreakers.join(' · ')}',
            style: const TextStyle(
              fontSize: 13,
              color: FlPalette.muted,
              height: 1.35,
            ),
            softWrap: true,
          ),
        ],
      ],
    ),
  );
}

class _EmptyStandingsCard extends StatelessWidget {
  const _EmptyStandingsCard();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: FlPalette.border),
    ),
    child: const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 28,
          backgroundColor: FlPalette.soft,
          child: Icon(
            Icons.leaderboard_outlined,
            color: FlPalette.green,
            size: 28,
          ),
        ),
        SizedBox(height: 14),
        Text(
          'Chưa có bảng xếp hạng.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: FlPalette.ink,
          ),
        ),
        SizedBox(height: 6),
        Text(
          'Bảng xếp hạng sẽ hiển thị khi có kết quả thi đấu hoặc đội tham gia.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: FlPalette.muted, height: 1.4),
        ),
      ],
    ),
  );
}

class _StandingsTableCard extends StatelessWidget {
  const _StandingsTableCard({
    required this.rows,
    required this.asInt,
    required this.formatGoalDifference,
  });

  final List<Map<String, dynamic>> rows;
  final int Function(Object? raw, {int fallback}) asInt;
  final String Function(int value) formatGoalDifference;

  static const _headerStyle = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w700,
    color: FlPalette.deep,
  );

  static const _cellStyle = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: FlPalette.ink,
  );

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: FlPalette.border),
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tableWidth = math.max(constraints.maxWidth, _minTableWidth);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    color: FlPalette.soft,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    child: const Row(
                      children: [
                        SizedBox(
                          width: 56,
                          child: Text(
                            'Hạng',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Text('Đội', style: _headerStyle),
                          ),
                        ),
                        SizedBox(
                          width: 52,
                          child: Text(
                            'Trận',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                        SizedBox(
                          width: 58,
                          child: Text(
                            'Thắng',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                        SizedBox(
                          width: 48,
                          child: Text(
                            'Hòa',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                        SizedBox(
                          width: 52,
                          child: Text(
                            'Thua',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                        SizedBox(
                          width: 78,
                          child: Text(
                            'Bàn thắng',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                        SizedBox(
                          width: 72,
                          child: Text(
                            'Bàn thua',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                        SizedBox(
                          width: 66,
                          child: Text(
                            'Hiệu số',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                        SizedBox(
                          width: 58,
                          child: Text(
                            'Điểm',
                            textAlign: TextAlign.center,
                            style: _headerStyle,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (var index = 0; index < rows.length; index++) ...[
                    const Divider(height: 1, color: FlPalette.border),
                    _buildDataRow(rows[index], index),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    ),
  );

  Widget _buildDataRow(Map<String, dynamic> row, int index) {
    final rank = asInt(row['rank'], fallback: index + 1);
    final teamName = row['teamName']?.toString() ?? '';
    final played = asInt(row['played']);
    final won = asInt(row['won']);
    final drawn = asInt(row['drawn']);
    final lost = asInt(row['lost']);
    final goalsFor = asInt(row['goalsFor']);
    final goalsAgainst = asInt(row['goalsAgainst']);
    final goalDifference = asInt(row['goalDifference']);
    final points = asInt(row['points']);
    final isTopRank = rank == 1;

    return Container(
      color: index.isOdd ? _rowStripe : Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 56,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: isTopRank ? FlPalette.soft : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: isTopRank ? FlPalette.deep : FlPalette.ink,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                teamName,
                softWrap: true,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: FlPalette.ink,
                  height: 1.35,
                ),
              ),
            ),
          ),
          _StatCell(width: 52, text: '$played', style: _cellStyle),
          _StatCell(width: 58, text: '$won', style: _cellStyle),
          _StatCell(width: 48, text: '$drawn', style: _cellStyle),
          _StatCell(width: 52, text: '$lost', style: _cellStyle),
          _StatCell(width: 78, text: '$goalsFor', style: _cellStyle),
          _StatCell(width: 72, text: '$goalsAgainst', style: _cellStyle),
          _StatCell(
            width: 66,
            text: formatGoalDifference(goalDifference),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: goalDifference > 0
                  ? FlPalette.green
                  : goalDifference < 0
                  ? FlPalette.muted
                  : FlPalette.ink,
            ),
          ),
          _StatCell(
            width: 58,
            text: '$points',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: FlPalette.deep,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({
    required this.width,
    required this.text,
    required this.style,
  });

  final double width;
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Text(text, textAlign: TextAlign.center, style: style),
  );
}
