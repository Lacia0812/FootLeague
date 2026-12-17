import 'package:flutter/material.dart';
import '../../shared/ui/ui.dart';
import 'fixtures_tab.dart' show officialGoals, officialNote;
import 'standings_page.dart' show bracketRoundName, matchStatusLabel;

/// P21.U7: knockout bracket drawn as a tree – rounds as columns, each match centred between the two matches that
/// fed it, elbow connectors between rounds, per-team scores with the winner highlighted and a champion tile.
/// Feeders are found by the winner's name (falls back to position when each round halves).
/// P22.25: on phones the rounds are listed one at a time, with a switch to the whole tree.
class KnockoutBracket extends StatefulWidget {
  const KnockoutBracket({super.key, required this.rounds, required this.onMatch});
  /// Matches grouped by round number, ascending (see bracketRounds).
  final Map<int, List<Map>> rounds;
  final void Function(Map match) onMatch;

  static const cardH = 108.0, gapY = 20.0, gapX = 32.0, headH = 46.0, champW = 190.0;

  static String? winnerName(Map m) {
    final w = m['official']?['winnerSide'];
    return w == 'HOME' ? m['home'] as String? : w == 'AWAY' ? m['away'] as String? : null;
  }

  /// Orders each round so feeders line up with the next round and returns, per match, the indices of its feeders.
  static ({List<List<Map>> cols, List<List<List<int>>> feeders}) layout(Map<int, List<Map>> rounds) {
    final cols = [for (final r in rounds.values) List<Map>.of(r)];
    for (var r = cols.length - 2; r >= 0; r--) {
      final prev = cols[r], next = cols[r + 1], used = <Map>{}, ordered = <Map>[];
      for (final m in next) {
        for (final side in const ['home', 'away']) {
          final f = prev.where((p) => !used.contains(p) && m[side] != null && winnerName(p) == m[side]).firstOrNull;
          if (f != null) { used.add(f); ordered.add(f); }
        }
      }
      if (ordered.isNotEmpty) cols[r] = [...ordered, ...prev.where((p) => !used.contains(p))];
    }
    final feeders = <List<List<int>>>[for (final c in cols) [for (final _ in c) <int>[]]];
    for (var r = 1; r < cols.length; r++) {
      final prev = cols[r - 1];
      for (var i = 0; i < cols[r].length; i++) {
        final m = cols[r][i]; final f = <int>[];
        for (final side in const ['home', 'away']) {
          final j = prev.indexWhere((p) => m[side] != null && winnerName(p) == m[side]);
          if (j >= 0) f.add(j);
        }
        if (f.isEmpty && prev.length == cols[r].length * 2) f.addAll([2 * i, 2 * i + 1]);
        feeders[r][i] = f;
      }
    }
    return (cols: cols, feeders: feeders);
  }

  @override
  State<KnockoutBracket> createState() => _KnockoutBracketState();
}

class _KnockoutBracketState extends State<KnockoutBracket> {
  static const cardH = KnockoutBracket.cardH, gapY = KnockoutBracket.gapY, gapX = KnockoutBracket.gapX, headH = KnockoutBracket.headH, champW = KnockoutBracket.champW;
  bool _tree = false; int? _round;

  String _name(int r, int count) => bracketRoundName(count - 1 - r, widget.rounds.keys.elementAt(r));

  @override
  Widget build(BuildContext context) {
    final l = KnockoutBracket.layout(widget.rounds); final cols = l.cols;
    final finalM = cols.isEmpty || cols.last.length != 1 ? null : cols.last.first;
    final champion = finalM == null ? null : KnockoutBracket.winnerName(finalM);
    return LayoutBuilder(builder: (context, box) {
      final phone = box.maxWidth < 700;
      if (!phone) return _treeView(context, box.maxWidth, cols, l.feeders, finalM != null, champion);
      final toggle = Padding(padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, 0), child: SegmentedButton<bool>(
        segments: const [ButtonSegment(value: false, icon: Icon(Icons.view_agenda_outlined), label: Text('Từng vòng')), ButtonSegment(value: true, icon: Icon(Icons.account_tree_outlined), label: Text('Sơ đồ'))],
        selected: {_tree}, showSelectedIcon: false, onSelectionChanged: (v) => setState(() => _tree = v.first)));
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [toggle, Expanded(child: _tree ? _treeView(context, box.maxWidth, cols, l.feeders, finalM != null, champion) : _listView(context, cols, finalM != null, champion))]);
    });
  }

  Widget _listView(BuildContext context, List<List<Map>> cols, bool hasFinal, String? champion) {
    final open = cols.indexWhere((r) => r.any((m) => m['official'] == null)); final r = _round ?? (open < 0 ? cols.length - 1 : open);
    final last = r == cols.length - 1;
    return ListView(padding: const EdgeInsets.all(Space.md), children: [
      Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [for (var i = 0; i < cols.length; i++) ChoiceChip(label: Text(_name(i, cols.length)), showCheckmark: false, selected: i == r,
        selectedColor: AppColors.brand, labelStyle: i == r ? const TextStyle(color: Colors.white, fontWeight: FontWeight.w800) : null, onSelected: (_) => setState(() => _round = i))]),
      const SizedBox(height: Space.md),
      if (last && hasFinal) Padding(padding: const EdgeInsets.only(bottom: Space.md), child: Center(child: SizedBox(width: 240, child: _Champion(name: champion)))),
      for (final m in cols[r]) Padding(padding: const EdgeInsets.only(bottom: 12), child: SizedBox(height: cardH, child: _MatchTile(m: m, round: _name(r, cols.length), isFinal: last && hasFinal, onTap: () => widget.onMatch(m)))),
    ]);
  }

  Widget _treeView(BuildContext context, double maxWidth, List<List<Map>> cols, List<List<List<int>>> feeders, bool hasFinal, String? champion) {
    final c = Theme.of(context).colorScheme; final t = Theme.of(context).textTheme; final pad = maxWidth < 700 ? Space.md : Space.lg;
    // Cards stretch to fill the page; they never get narrower than a readable club name, then the tree scrolls.
    final cardW = (((maxWidth - pad * 2 - (hasFinal ? champW : 0)) / cols.length) - gapX).clamp(216.0, 290.0);
    final ys = <List<double>>[]; // top of every card
    final n0 = cols.map((c) => c.length).reduce((a, b) => a > b ? a : b);
    const headroom = 74.0; // the champion tile is taller than a card
    final room = hasFinal && n0 * (cardH + gapY) < 250 ? headroom : 0.0;
    for (var r = 0; r < cols.length; r++) {
      final y = <double>[];
      for (var i = 0; i < cols[r].length; i++) {
        final f = r == 0 ? const <int>[] : feeders[r][i];
        if (f.isNotEmpty) { y.add(f.map((j) => ys[r - 1][j]).reduce((a, b) => a + b) / f.length); }
        else { final slot = (cardH + gapY) * n0 / cols[r].length; y.add(i * slot + (slot - cardH - gapY) / 2 + room / 2); }
      }
      ys.add(y);
    }
    final height = headH + n0 * (cardH + gapY) + room;
    final width = cols.length * (cardW + gapX) - (hasFinal ? 0 : gapX) + (hasFinal ? champW : 0);
    double x(int r) => r * (cardW + gapX);

    final lines = <_Edge>[];
    for (var r = 1; r < cols.length; r++) {
      for (var i = 0; i < cols[r].length; i++) {
        for (final j in feeders[r][i]) {
          lines.add(_Edge(Offset(x(r - 1) + cardW, headH + ys[r - 1][j] + cardH / 2), Offset(x(r), headH + ys[r][i] + cardH / 2), cols[r - 1][j]['official'] != null));
        }
      }
    }
    final midY = headH + ys.last.first + cardH / 2;
    if (hasFinal) lines.add(_Edge(Offset(x(cols.length - 1) + cardW, midY), Offset(x(cols.length), midY), champion != null));

    final canvas = SizedBox(width: width, height: height, child: Stack(clipBehavior: Clip.none, children: [
      Positioned.fill(child: CustomPaint(painter: _EdgePainter(lines, done: AppColors.brand, pending: c.outlineVariant))),
      for (var r = 0; r < cols.length; r++) ...[
        Positioned(left: x(r), top: 0, width: cardW, child: _RoundHeader(title: _name(r, cols.length), count: cols[r].length, last: r == cols.length - 1)),
        for (var i = 0; i < cols[r].length; i++) Positioned(left: x(r), top: headH + ys[r][i], width: cardW, height: cardH,
          child: _MatchTile(m: cols[r][i], round: _name(r, cols.length), isFinal: hasFinal && r == cols.length - 1, onTap: () => widget.onMatch(cols[r][i]))),
      ],
      if (hasFinal) Positioned(left: x(cols.length), top: midY - 150, height: 300, width: champW, child: Center(child: _Champion(name: champion))),
    ]));

    return Scrollbar(child: SingleChildScrollView(child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.all(pad),
      child: ConstrainedBox(constraints: BoxConstraints(minWidth: (maxWidth - pad * 2).clamp(0, double.infinity)), child: Column(children: [
        canvas,
        const SizedBox(height: Space.lg),
        Wrap(spacing: Space.md, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _legend(context, AppColors.brand, 'Đội thắng đi tiếp'), _legend(context, c.outlineVariant, 'Chưa có kết quả'),
          Text('Bấm vào trận để xem chi tiết', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
        ]),
      ])),
    )));
  }

  Widget _legend(BuildContext context, Color color, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 18, height: 3, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))), const SizedBox(width: 6),
    Text(text, style: Theme.of(context).textTheme.bodySmall),
  ]);
}

class _Edge { const _Edge(this.a, this.b, this.done); final Offset a, b; final bool done; }

class _EdgePainter extends CustomPainter {
  _EdgePainter(this.edges, {required this.done, required this.pending});
  final List<_Edge> edges; final Color done, pending;
  @override
  void paint(Canvas canvas, Size size) {
    for (final e in edges) {
      final p = Paint()..color = e.done ? done : pending..strokeWidth = 2..style = PaintingStyle.stroke..strokeCap = StrokeCap.round;
      final mx = (e.a.dx + e.b.dx) / 2; const rad = 8.0;
      final path = Path()..moveTo(e.a.dx, e.a.dy);
      if ((e.a.dy - e.b.dy).abs() < 1) { path.lineTo(e.b.dx, e.b.dy); }
      else {
        final dir = e.b.dy > e.a.dy ? 1.0 : -1.0;
        path..lineTo(mx - rad, e.a.dy)..quadraticBezierTo(mx, e.a.dy, mx, e.a.dy + rad * dir)
          ..lineTo(mx, e.b.dy - rad * dir)..quadraticBezierTo(mx, e.b.dy, mx + rad, e.b.dy)..lineTo(e.b.dx, e.b.dy);
      }
      canvas.drawPath(path, p);
    }
  }
  @override
  bool shouldRepaint(_EdgePainter old) => old.edges != edges || old.done != done || old.pending != pending;
}

class _RoundHeader extends StatelessWidget {
  const _RoundHeader({required this.title, required this.count, required this.last});
  final String title; final int count; final bool last;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme; final t = Theme.of(context).textTheme;
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15, child: Semantics(header: true, child: Row(children: [
      Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: last ? AppColors.trophy.withValues(alpha: .18) : c.surfaceContainerHighest, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (last) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.emoji_events, size: 16, color: AppColors.trophy)),
          Text(title, style: t.labelLarge?.copyWith(fontWeight: FontWeight.w800, color: c.onSurface)),
        ])),
      const SizedBox(width: Space.sm),
      Flexible(child: Text('$count trận', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
    ])));
  }
}

class _MatchTile extends StatelessWidget {
  const _MatchTile({required this.m, required this.round, required this.onTap, this.isFinal = false});
  final Map m; final String round; final bool isFinal; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme; final t = Theme.of(context).textTheme;
    final win = m['official']?['winnerSide'] as String?; final note = officialNote(m);
    final status = m['status'] as String? ?? '';
    final when = m['startsAt'] == null ? 'Chưa xếp lịch' : shortDate(m['startsAt'] as String, time: true);
    final home = '${m['home'] ?? 'Chờ xác định'}', away = '${m['away'] ?? 'Chờ xác định'}';
    final label = '$round: $home ${officialGoals(m, 'home') ?? ''} – ${officialGoals(m, 'away') ?? ''} $away${note != null ? ', $note' : ''}${win == null ? ', ${matchStatusLabel(status)}' : ', ${win == 'HOME' ? home : away} đi tiếp'}';

    Widget team(String name, String side) {
      final g = officialGoals(m, side); final won = win == side.toUpperCase(); final lost = win != null && !won; final tbd = m[side] == null;
      return SizedBox(height: 34, child: Row(children: [
        Container(width: 3, height: 22, decoration: BoxDecoration(color: won ? AppColors.brand : Colors.transparent, borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)))),
        const SizedBox(width: 9),
        tbd ? Icon(Icons.help_outline, size: 22, color: c.outlineVariant) : Opacity(opacity: lost ? .6 : 1, child: TeamCrest(name: name, size: 24)),
        const SizedBox(width: 9),
        Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(
          fontWeight: won ? FontWeight.w800 : FontWeight.w500, fontStyle: tbd ? FontStyle.italic : null, color: lost || tbd ? c.onSurfaceVariant : null))),
        Container(width: 30, height: 26, margin: const EdgeInsets.only(left: 6, right: 10), alignment: Alignment.center,
          decoration: BoxDecoration(color: won ? AppColors.brand : c.surfaceContainerHighest, borderRadius: BorderRadius.circular(7)),
          child: Text(g == null ? '–' : '$g', style: t.labelLarge?.copyWith(fontWeight: FontWeight.w800, color: won ? Colors.white : lost || g == null ? c.onSurfaceVariant : null, fontFeatures: const [FontFeature.tabularFigures()]))),
      ]));
    }

    final corner = note ?? (win == null && status != 'SCHEDULED' ? matchStatusLabel(status) : null);
    // Fixed-height tile: cap the text size so large system fonts cannot overflow it.
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15, child: Semantics(button: true, label: label, excludeSemantics: true, onTap: onTap, child: Card(
      margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: isFinal ? AppColors.trophy : c.outlineVariant, width: isFinal ? 1.5 : 1)),
      child: InkWell(onTap: onTap, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(height: 28, color: isFinal ? AppColors.trophy.withValues(alpha: .14) : c.surfaceContainer, padding: const EdgeInsets.symmetric(horizontal: 12), child: Row(children: [
          Expanded(child: Text(when, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelSmall?.copyWith(color: c.onSurfaceVariant))),
          if (corner != null) Text(corner, style: t.labelSmall?.copyWith(color: status == 'LIVE' ? AppColors.live : c.onSurface, fontWeight: FontWeight.w700)),
        ])),
        Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [team(home, 'home'), team(away, 'away')])),
      ])),
    )));
  }
}

class _Champion extends StatelessWidget {
  const _Champion({required this.name});
  /// Null until the final has an official winner.
  final String? name;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final name = this.name;
    if (name == null) {
      return Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.lg),
        decoration: BoxDecoration(color: c.surfaceContainerLow, borderRadius: BorderRadius.circular(Radii.card), border: Border.all(color: AppColors.trophy.withValues(alpha: .6))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.emoji_events_outlined, size: 40, color: AppColors.trophy), const SizedBox(height: Space.sm),
          Text('Nhà vô địch', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          Text('Chờ trận chung kết', textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
        ]));
    }
    return Semantics(label: 'Vô địch: $name', excludeSemantics: true, child: Container(
      width: double.infinity, padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xfffff4cc), Color(0xffffe08a)]),
        borderRadius: BorderRadius.circular(Radii.card), border: Border.all(color: AppColors.trophy, width: 1.5),
        boxShadow: [BoxShadow(color: AppColors.trophy.withValues(alpha: .35), blurRadius: 18, offset: const Offset(0, 6))]),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.emoji_events, size: 40, color: Color(0xffb8860b)),
        const SizedBox(height: 4),
        Text('VÔ ĐỊCH', style: t.labelMedium?.copyWith(letterSpacing: 2, fontWeight: FontWeight.w800, color: const Color(0xff7a5a00))),
        const SizedBox(height: 6),
        TeamCrest(name: name, size: 48),
        const SizedBox(height: 6),
        Text(name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: const Color(0xff3d2e00))),
      ]),
    ));
  }
}
