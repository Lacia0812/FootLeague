import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../shared/ui/ui.dart';

/// One place of the draw that is filled during the show: a pair, a group or the list of byes.
typedef DrawSlot = ({String title, List<String> teams, bool pair});

/// What the show reveals, taken from a server plan (preview, saved draw) or, for a saved league, from its [fixtures].
/// Groups when there are any, otherwise the first round; later rounds follow from it.
List<DrawSlot> drawSlots(Map plan, List<Map> fixtures) {
  String name(Object? side) => side is Map ? '${side['name'] ?? ''}' : '';
  final groups = ((plan['groups'] as List?) ?? const []).cast<Map>();
  if (groups.isNotEmpty) return [for (final g in groups) (title: 'Bảng ${g['name']}', teams: [for (final t in (g['teams'] as List).cast<Map>()) name(t)], pair: false)];
  final rounds = ((plan['rounds_detail'] as List?) ?? const []).cast<Map>();
  final first = rounds.isNotEmpty ? (rounds.first['matches'] as List).cast<Map>() : [for (final f in fixtures) if (f['round'] == fixtures.first['round']) f];
  // Knockout sides that wait for another match are not teams yet.
  final pairs = [for (final m in first) (name(m['home']), name(m['away']))].where((p) => p.$1.isNotEmpty && p.$2.isNotEmpty && !'${p.$1}${p.$2}'.contains('Thắng ')).toList();
  final byes = [for (final b in ((plan['byes'] as List?) ?? const []).cast<Map>()) '${b['name']}'];
  return [for (final (i, p) in pairs.indexed) (title: 'Cặp ${i + 1}', teams: [p.$1, p.$2], pair: true), if (byes.isNotEmpty) (title: 'Miễn vòng đầu', teams: byes, pair: false)];
}

/// Order in which the balls come out: pair by pair, or one team for each group in turn.
List<(int slot, int place)> drawOrder(List<DrawSlot> slots) {
  final groups = slots.isNotEmpty && !slots.first.pair; if (!groups) return [for (final (i, s) in slots.indexed) for (var k = 0; k < s.teams.length; k++) (i, k)];
  final most = slots.fold(0, (n, s) => math.max(n, s.teams.length));
  return [for (var k = 0; k < most; k++) for (final (i, s) in slots.indexed) if (k < s.teams.length) (i, k)];
}

Future<void> showDrawShow(BuildContext context, {required String title, required List<DrawSlot> slots}) =>
  showDialog<void>(context: context, useSafeArea: false, barrierColor: Colors.black87, builder: (_) => Dialog.fullscreen(backgroundColor: AppColors.navyDeep, child: DrawShow(title: title, slots: slots)));

/// P22.36: the draw as a show. The result was fixed by the server beforehand; this only reveals it, ball by ball.
class DrawShow extends StatefulWidget {
  const DrawShow({super.key, required this.title, required this.slots});
  final String title; final List<DrawSlot> slots;
  @override
  State<DrawShow> createState() => _DrawShowState();
}

class _DrawShowState extends State<DrawShow> with SingleTickerProviderStateMixin {
  late final _order = drawOrder(widget.slots);
  late final _keys = [for (final _ in widget.slots) GlobalKey()];
  /// Seconds per ball; a long draw goes faster so the whole show stays around half a minute.
  late final double _step = (32 / math.max(1, _order.length)).clamp(.85, 1.7);
  late final AnimationController _c; int _shown = -1, _burst = 0; bool _started = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: Duration(milliseconds: (_order.length * _step * 1000).round()))..addListener(_follow);
  }
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return; _started = true;
    if (!Motion.ambient || Motion.off(context)) { _c.value = 1; _shown = _order.length; } else { _c.forward(); }
  }
  @override
  void dispose() { _c.dispose(); super.dispose(); }

  double get _at => _c.value * _order.length;
  /// Balls whose team already sits in its place.
  int get _done => _c.value >= 1 ? _order.length : (_at + .22).floor().clamp(0, _order.length);
  void _follow() {
    if (_c.value >= 1 && _shown != _order.length) { _shown = _order.length; setState(() => _burst++); return; }
    final i = _at.floor().clamp(0, _order.length - 1); if (i == _shown || _c.value >= 1) return; _shown = i;
    final place = _keys[_order[i].$1].currentContext;
    if (place != null) Scrollable.ensureVisible(place, alignment: .5, duration: const Duration(milliseconds: 350), curve: Curves.easeInOut);
  }
  void _replay() { _shown = -1; _c.forward(from: 0); setState(() {}); }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final width = MediaQuery.sizeOf(context).width; final wide = width >= 860;
    final places = AnimatedBuilder(animation: _c, builder: (context, _) {
      final n = _done; final now = _c.value >= 1 ? -1 : _order[_at.floor().clamp(0, _order.length - 1)].$1;
      final filled = <int, int>{}; for (final (slot, _) in _order.take(n)) { filled[slot] = (filled[slot] ?? 0) + 1; }
      return Wrap(spacing: Space.md, runSpacing: Space.md, children: [for (final (i, s) in widget.slots.indexed) _Place(key: _keys[i], slot: s, filled: filled[i] ?? 0, active: i == now,
        width: wide ? (width < 1180 ? width - 420 - Space.xl * 2 : (width - 420 - Space.xl * 2 - Space.md) / 2).clamp(260, 460) : width - Space.lg * 2)]);
    });
    final stage = AnimatedBuilder(animation: _c, builder: (context, _) {
      final over = _c.value >= 1; final i = _at.floor().clamp(0, _order.length - 1); final p = over ? 1.0 : _at - i; final (slot, place) = _order[i]; final name = widget.slots[slot].teams[place];
      // Ball drops out of the drum, swells, opens into the crest and leaves for its place.
      final grow = Curves.easeOutBack.transform(((p - .22) / .28).clamp(0, 1)), leave = Curves.easeIn.transform(((p - .80) / .20).clamp(0, 1)); final h = wide ? 470.0 : 264.0;
      return SizedBox(height: h, child: Stack(alignment: Alignment.topCenter, children: [
        Positioned.fill(child: RepaintBoundary(child: AmbientClock(fps: 60, builder: (_, time) => CustomPaint(painter: _DrumPainter(time, _order.length - (over ? _order.length : i + 1), over ? -1 : (p / .26).clamp(0, 1), wide))))),
        if (!over && p > .22) Positioned(bottom: wide ? 8 : 0, child: Semantics(liveRegion: true, label: '$name vào ${widget.slots[slot].title}', excludeSemantics: true, child: Opacity(opacity: 1 - leave, child: Transform.translate(offset: wide ? Offset(120 * leave, 0) : Offset(0, 60 * leave), child: Transform.scale(scale: grow * (1 - .35 * leave), child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12), constraints: const BoxConstraints(maxWidth: 330),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999), boxShadow: const [BoxShadow(color: Color(0x80ffd45e), blurRadius: 30)]),
          child: Row(mainAxisSize: MainAxisSize.min, children: [TeamCrest(name: name, size: wide ? 56 : 44), const SizedBox(width: 12), Flexible(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(widget.slots[slot].title, textScaler: TextScaler.noScaling, style: t.labelMedium?.copyWith(color: AppColors.brand, fontWeight: FontWeight.w800)),
            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleLarge?.copyWith(color: AppColors.navy, fontWeight: FontWeight.w800))])), const SizedBox(width: 6)]))))))),
        if (over) Positioned(bottom: wide ? 22 : 10, child: Text('Bốc thăm xong!', style: t.headlineSmall?.copyWith(color: const Color(0xffffd45e), fontWeight: FontWeight.w800))),
      ]));
    });
    final buttons = AnimatedBuilder(animation: _c, builder: (context, _) => Wrap(spacing: Space.sm, runSpacing: Space.sm, alignment: WrapAlignment.center, children: _c.value >= 1
      ? [OutlinedButton.icon(style: heroOutlinedStyle(), onPressed: _replay, icon: const Icon(Icons.replay), label: const Text('Xem lại')), FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Xong'))]
      : [OutlinedButton.icon(style: heroOutlinedStyle(), onPressed: () => _c.value = 1, icon: const Icon(Icons.skip_next), label: const Text('Xem kết quả ngay'))]));
    final head = Padding(padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.sm, Space.sm), child: Row(children: [
      const Icon(Icons.emoji_events, color: Color(0xffffd45e)), const SizedBox(width: Space.sm),
      Expanded(child: Semantics(header: true, child: Text('Lễ bốc thăm · ${widget.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)))),
      IconButton(tooltip: 'Đóng', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close, color: Colors.white)),
    ]));
    return ConfettiBurst(burst: _burst, at: wide ? const Offset(.2, .55) : const Offset(.5, .35), power: 2.4, child: HeroBackdrop(child: SafeArea(child: Column(children: [
      head,
      if (!wide) ...[stage, Padding(padding: const EdgeInsets.symmetric(vertical: Space.sm), child: buttons)],
      Expanded(child: wide
        ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 420, child: SingleChildScrollView(child: Column(children: [const SizedBox(height: Space.md), stage, const SizedBox(height: Space.md), buttons]))),
            Expanded(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(0, Space.md, Space.xl, Space.xl), child: places)),
          ])
        : SingleChildScrollView(padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.xl), child: places)),
    ]))));
  }
}

/// Up to two lines, a little smaller when the longest word would otherwise break in the middle ("Wolverhampton").
class _WholeWords extends StatelessWidget {
  const _WholeWords(this.text, {required this.style, required this.align});
  final String text; final TextStyle style; final TextAlign align;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final scaler = MediaQuery.textScalerOf(context); var widest = 1.0;
    for (final word in text.split(' ')) {
      final p = TextPainter(text: TextSpan(text: word, style: style), textDirection: TextDirection.ltr, textScaler: scaler)..layout();
      widest = math.max(widest, p.width + 1); p.dispose();
    }
    final k = (box.maxWidth / widest).clamp(.7, 1.0);
    return Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: align, style: style.copyWith(fontSize: style.fontSize! * k));
  });
}

class _Place extends StatelessWidget {
  const _Place({super.key, required this.slot, required this.filled, required this.active, required this.width});
  final DrawSlot slot; final int filled; final bool active; final double width;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget team(int i, {bool end = false}) {
      final on = i < filled; final name = slot.teams[i];
      final label = Flexible(child: _WholeWords(on ? name : '?', align: end ? TextAlign.right : TextAlign.left, style: t.titleSmall!.copyWith(color: on ? Colors.white : Colors.white38, fontWeight: FontWeight.w700, height: 1.2)));
      final crest = AnimatedScale(scale: on ? 1 : .6, duration: const Duration(milliseconds: 420), curve: Curves.elasticOut,
        child: on ? TeamCrest(name: name, size: 30) : Container(width: 30, height: 30, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white24, width: 2))));
      return Row(mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start, children: end ? [label, const SizedBox(width: 8), crest] : [crest, const SizedBox(width: 8), label]);
    }
    return AnimatedContainer(duration: Motion.medium, width: width, padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: active ? .16 : .08), borderRadius: BorderRadius.circular(16), border: Border.all(color: active ? const Color(0xffffd45e) : Colors.white.withValues(alpha: .16), width: active ? 2 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(slot.title, style: t.labelLarge?.copyWith(color: const Color(0xffffb27a), fontWeight: FontWeight.w800)), const SizedBox(height: Space.sm),
        if (slot.pair) ConstrainedBox(constraints: BoxConstraints(minHeight: MediaQuery.textScalerOf(context).scale(t.titleSmall?.fontSize ?? 14) * 2.5), child: Row(children: [Expanded(child: team(0, end: true)), Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text('gặp', style: t.labelMedium?.copyWith(color: Colors.white54))), Expanded(child: team(1))]))
        else for (var i = 0; i < slot.teams.length; i++) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: team(i)),
      ]));
  }
}

/// Glass drum with the balls still to be drawn tumbling inside. [out] is the way of the current ball down the chute, negative when done.
class _DrumPainter extends CustomPainter {
  _DrumPainter(this.time, this.left, this.out, this.wide) : super(repaint: time);
  final ValueListenable<double> time; final int left; final double out; final bool wide;
  static const _tones = [AppColors.brand, AppColors.skyDeep, AppColors.trophy, AppColors.green, AppColors.violet, AppColors.orange];

  void _ball(Canvas canvas, Offset o, double r, int i) {
    canvas.drawCircle(o, r, Paint()..shader = RadialGradient(center: const Alignment(-.4, -.5), colors: [Color.lerp(_tones[i % 6], Colors.white, .55)!, _tones[i % 6]]).createShader(Rect.fromCircle(center: o, radius: r)));
    canvas.drawCircle(o, r * .42, Paint()..color = Colors.white.withValues(alpha: .9));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final now = time.value; final r = wide ? 142.0 : 84.0; final c = Offset(size.width / 2, r + 8); final ball = r * .155; final spin = out < 0 ? 0.0 : now;
    final metal = Paint()..style = PaintingStyle.stroke..strokeCap = StrokeCap.round..color = const Color(0xffc9d2df);
    // Stand.
    metal.strokeWidth = r * .07;
    canvas..drawLine(c + Offset(-r - 10, 0), c + Offset(-r * .74, r * 1.28), metal)..drawLine(c + Offset(r + 10, 0), c + Offset(r * .74, r * 1.28), metal)..drawLine(c + Offset(-r * .95, r * 1.28), c + Offset(-r * .5, r * 1.28), metal)..drawLine(c + Offset(r * .5, r * 1.28), c + Offset(r * .95, r * 1.28), metal);
    canvas.drawCircle(c, r, Paint()..shader = RadialGradient(center: const Alignment(-.35, -.45), colors: [Colors.white.withValues(alpha: .26), Colors.white.withValues(alpha: .05)]).createShader(Rect.fromCircle(center: c, radius: r)));
    canvas.save(); canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    for (var i = 0; i < left; i++) {
      // Tossed up along the turning side and falling back: each ball on its own loop inside the glass.
      final a = now * (1.7 + (i % 5) * .23) + i * 2.399; final reach = (r - ball * 1.2) * (.45 + .5 * ((i * .618) % 1));
      final o = c + Offset(math.cos(a) * reach, math.sin(a * 1.31 + i) * reach * .72 + r * .18);
      final d = o - c; _ball(canvas, d.distance > r - ball ? c + d / d.distance * (r - ball) : o, ball, i);
    }
    canvas.restore();
    // Cage turning in front.
    final wire = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.6..color = Colors.white.withValues(alpha: .38);
    for (var i = 0; i < 5; i++) { canvas.drawOval(Rect.fromCenter(center: c, width: r * 2 * math.cos(spin * .9 + i * math.pi / 5).abs(), height: r * 2), wire); }
    canvas..drawLine(c + Offset(-r, 0), c + Offset(r, 0), wire)..drawCircle(c, r, metal..strokeWidth = 3.4);
    // Handle.
    final grip = c + Offset(r + 10, 0) + Offset(math.cos(spin * 1.8), math.sin(spin * 1.8)) * r * .22;
    canvas..drawLine(c + Offset(r + 10, 0), grip, metal..strokeWidth = 5)..drawCircle(grip, r * .06, Paint()..color = AppColors.brand);
    if (out >= 0 && out < 1) _ball(canvas, Offset.lerp(c + Offset(0, r * .9), c + Offset(0, r * 1.9), Curves.easeIn.transform(out))!, ball * (1 + out * .9), left);
  }
  @override
  bool shouldRepaint(_DrumPainter old) => old.left != left || old.out != out || old.wide != wide;
}
