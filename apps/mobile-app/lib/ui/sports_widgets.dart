import 'package:flutter/material.dart';
import 'footleague_ui.dart';

/// Shared compact sports presentation, independent of public/private API DTOs.
class FlSectionHeading extends StatelessWidget {
  const FlSectionHeading(this.title, {this.action, this.onAction, super.key});
  final String title;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        if (action != null)
          TextButton(onPressed: onAction, child: Text(action!)),
      ],
    ),
  );
}

class FlMatchCard extends StatelessWidget {
  const FlMatchCard({
    required this.home,
    required this.away,
    required this.round,
    required this.detail,
    this.competition,
    this.homeScore,
    this.awayScore,
    this.onTap,
    super.key,
  });
  final String home, away, round, detail;
  final String? competition;
  final int? homeScore, awayScore;
  final VoidCallback? onTap;
  Widget team(String name, int? score) => Row(
    children: [
      SizedBox(
        width: 28,
        height: 28,
        child: FittedBox(child: FlTeamMark(name: name)),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          name,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            height: 1.3,
          ),
        ),
      ),
      if (score != null)
        Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Text(
            '$score',
            style: const TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w800,
              color: FlPalette.deep,
            ),
          ),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (competition != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  competition!,
                  style: const TextStyle(
                    color: FlPalette.green,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 55,
                  child: Text(
                    round,
                    style: const TextStyle(
                      color: FlPalette.muted,
                      fontSize: 12,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    children: [
                      team(home, homeScore),
                      const SizedBox(height: 8),
                      team(away, awayScore),
                    ],
                  ),
                ),
                if (homeScore == null)
                  const Padding(
                    padding: EdgeInsets.only(left: 8, top: 22),
                    child: Text(
                      'VS',
                      style: TextStyle(
                        color: FlPalette.deep,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              detail,
              style: const TextStyle(fontSize: 12, color: FlPalette.muted),
            ),
          ],
        ),
      ),
    ),
  );
}

class FlScoreTable extends StatelessWidget {
  const FlScoreTable(this.rows, {super.key});
  final List<Map<String, dynamic>> rows;
  Widget line(List<Widget> cells, {bool heading = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
    decoration: BoxDecoration(
      color: heading ? FlPalette.soft : Colors.white,
      border: const Border(bottom: BorderSide(color: FlPalette.border)),
    ),
    child: DefaultTextStyle(
      style: TextStyle(
        color: FlPalette.ink,
        fontSize: 13,
        fontWeight: heading ? FontWeight.w800 : FontWeight.w600,
      ),
      child: Row(
        children: [
          SizedBox(width: 28, child: cells[0]),
          Expanded(child: cells[1]),
          for (final c in cells.skip(2))
            SizedBox(width: 35, child: Center(child: c)),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        line([
          for (final h in ['#', 'Đội', 'Trận', 'HS', 'Điểm']) Text(h),
        ], heading: true),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Chưa có dữ liệu xếp hạng.'),
          ),
        for (final r in rows)
          line([
            Text('${r['rank']}'),
            Text(r['teamName'], softWrap: true),
            Text('${r['played']}'),
            Text('${r['goalDifference']}'),
            Text(
              '${r['points']}',
              style: const TextStyle(
                color: FlPalette.green,
                fontWeight: FontWeight.w800,
              ),
            ),
          ]),
      ],
    ),
  );
}
