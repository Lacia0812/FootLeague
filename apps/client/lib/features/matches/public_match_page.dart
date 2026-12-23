import 'dart:async';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/back_override.dart';
import '../../core/network/public_cache.dart';
import '../../core/realtime/live_sync.dart';
import '../../core/realtime/match_feed.dart';
import '../../core/realtime/providers.dart';
import '../assistant/assistant_entry.dart';
import '../assistant/assistant_models.dart';
import '../auth/auth_repository.dart';
import '../content/match_videos.dart';
import '../prediction/match_prediction.dart';
import 'live_match_page.dart' show scoreText;
import '../../shared/ui/ui.dart';
import 'goal_celebration.dart';

const _evt = {'GOAL': 'Bàn thắng', 'OWN_GOAL': 'Phản lưới', 'YELLOW_CARD': 'Thẻ vàng', 'RED_CARD': 'Thẻ đỏ', 'SUBSTITUTION': 'Thay người'};

/// W11: public match page. Live numbers are provisional and labelled as such; the page refreshes by polling until P14 adds push.
class PublicMatchPage extends ConsumerStatefulWidget {
  const PublicMatchPage({super.key, required this.matchId});
  final String matchId;
  @override
  ConsumerState<PublicMatchPage> createState() => _PublicMatchPageState();
}

class _PublicMatchPageState extends ConsumerState<PublicMatchPage> {
  Map<String, dynamic>? _d; String? _error; bool _loading = true, _live = false; DateTime? _updated;
  final _feed = MatchFeed(); late final LiveSync _sync; StreamSubscription<Map>? _ev; StreamSubscription<bool>? _conn; Timer? _debounce, _poll;
  @override
  void initState() {
    super.initState();
    _sync = ref.read(liveSyncProvider);
    _ev = _sync.events.where((e) => e['matchId'] == widget.matchId).listen(_onEvent);
    _conn = _sync.connection.listen((up) { if (mounted) setState(() => _live = up); if (up) { _subscribe(); } else { _feed.reset(); } });
    if (_sync.isConnected) { _live = true; _subscribe(); }
    _load();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) { if (!_live) _fetch(); }); // fallback only while the socket is down
  }
  @override
  void dispose() { _sync.unsubscribe(widget.matchId); _ev?.cancel(); _conn?.cancel(); _debounce?.cancel(); _poll?.cancel(); super.dispose(); }

  Future<void> _subscribe() async {
    final r = await _sync.subscribe(widget.matchId);
    if (!mounted || r['ok'] != true) return;
    final snap = Map<String, dynamic>.from(r['snapshot'] as Map);
    setState(() { _d = snap; _error = null; _loading = false; _updated = DateTime.now(); });
    PublicCache.servedFrom.value = null; // TC-23: a fresh server snapshot (socket) replaces the cached copy, so drop the offline banner
    final out = _feed.snapshot(r['watermark'] as int);
    if (out.refetch || out.apply.isNotEmpty) _fetchSoon();
  }
  void _onEvent(Map e) {
    switch (_feed.onEvent(e)) { case FeedAction.apply || FeedAction.refetch: _fetchSoon(); case FeedAction.ignore || FeedAction.buffered: break; }
  }
  void _fetchSoon() { _debounce?.cancel(); _debounce = Timer(const Duration(milliseconds: 250), _fetch); }
  Future<void> _fetch() async {
    try {
      final r = await ref.read(authRepositoryProvider).dio.get('public/matches/${widget.matchId}/live');
      if (!mounted) return; final d = Map<String, dynamic>.from(r.data as Map);
      setState(() { _d = d; _error = null; _updated = DateTime.now(); });
      if (_live && _feed.snapshot(d['liveVersion'] as int).refetch) _fetchSoon();
    } on DioException { if (mounted && _d == null) setState(() => _error = 'Không tìm thấy trận hoặc mùa giải chưa công khai.'); }
  }
  Future<void> _load() async { setState(() { _loading = true; _error = null; }); await _fetch(); if (mounted) setState(() => _loading = false); }
  @override
  Widget build(BuildContext context) {
    final d = _d; final events = ((d?['events'] as List?) ?? const []).cast<Map>();
    return Scaffold(
      appBar: PageBar(maxWidth: 820, title: const Text('Trận đấu'), leading: BackButton(onPressed: () => goBack(context, '/seasons')), actions: [
        if (d != null) AssistantPageTopic(route: '/matches/${widget.matchId}', topic: AssistantTopic(matchId: widget.matchId, label: 'Trận ${d['homeName']} – ${d['awayName']}')),
        if (d != null) AssistantEntryButton(label: 'Tóm tắt trận đấu', icon: Icons.summarize_outlined, ask: 'Tóm tắt trận đấu này',
          topic: AssistantTopic(matchId: widget.matchId, label: 'Trận ${d['homeName']} – ${d['awayName']}')),
        IconButton(tooltip: 'Tải lại', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh))]),
      body: PageBody(maxWidth: 820, padTop: false, footer: true, children: [
        if (_loading && d == null) const LoadingList(count: 2, height: 140),
        if (_error != null) ErrorState(message: _error!, onRetry: _load),
        if (d != null) ...[
          const SizedBox(height: Space.sm),
          _header(d),
          const SizedBox(height: Space.md),
          Semantics(liveRegion: true, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(_live ? Icons.wifi_tethering : Icons.wifi_tethering_off, size: 16, color: _live ? AppColors.success : Theme.of(context).colorScheme.error), const SizedBox(width: Space.xs),
            Flexible(child: Text(_live ? 'Cập nhật trực tiếp đang bật' : 'Mất kết nối trực tiếp; tự làm mới mỗi 30 giây', style: Theme.of(context).textTheme.bodySmall)),
            if (_updated != null) Text(' · lúc ${_updated!.toLocal().toString().substring(11, 19)}', style: Theme.of(context).textTheme.bodySmall),
          ])),
          const SectionHeader('Diễn biến'),
          Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: Space.sm), child: events.isEmpty
            ? const EmptyState(icon: Icons.timeline, message: 'Chưa có sự kiện.')
            : _Timeline(d: d, events: events))),
          const SizedBox(height: Space.lg),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: MatchPredictionCard(matchId: widget.matchId, homeName: '${d['homeName']}', awayName: '${d['awayName']}'))),
          const SizedBox(height: Space.lg),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: MatchVideosSection(matchId: widget.matchId))),
        ],
      ]),
    );
  }

  Widget _header(Map d) {
    final t = Theme.of(context).textTheme; final phone = MediaQuery.sizeOf(context).width < Breakpoints.compact;
    final status = '${d['status']}'; final live = status == 'LIVE'; final score = d['score'] as Map; final extra = score['extra'] as Map?;
    final events = ((d['events'] as List?) ?? const []).cast<Map>();
    final soft = Colors.white.withValues(alpha: .75);
    // Before kick-off a 0–0 would read as a real score: show the kick-off time from the published schedule instead.
    final started = d['startedAt'] != null || status != 'SCHEDULED'; final kick = shortDate(d['scheduledAt'] as String?, time: true);
    // Scorers under the team the goal counts for; an own goal is listed for the opponent.
    Widget team(String name, String side) => Expanded(child: Reveal(duration: const Duration(milliseconds: 700), builder: (_, v) => Opacity(opacity: v, child: Transform.translate(offset: Offset((side == 'HOME' ? -60 : 60) * (1 - v), 0), child: Column(children: [
      Container(padding: const EdgeInsets.all(4), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: TeamCrest(name: name, size: phone ? 52 : 64)), const SizedBox(height: Space.sm),
      WordFitText(name, style: (phone ? t.titleSmall! : t.titleMedium!).copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
      for (final s in matchScorers(events, side)) Padding(padding: const EdgeInsets.only(top: Space.xs), child: WordFitText(s, style: t.bodySmall!.copyWith(color: soft))),
    ])))));
    // Navy scoreboard banner (portal style); text is white on the dark gradient.
    final total = matchTotal(score); final pens = score['shootout'] as Map?; final done = status == 'CONFIRMED' || status == 'FINISHED' || status == 'SUBMITTED';
    final lead = ((pens?['home'] ?? total['home']) as int) - ((pens?['away'] ?? total['away']) as int);
    return Card(child: GoalCelebration(home: total['home'] as int, away: total['away'] as int, homeName: '${d['homeName']}', awayName: '${d['awayName']}', winner: !done || lead == 0 ? null : lead > 0 ? 'HOME' : 'AWAY', child: HeroBackdrop(crowd: true, child: Padding(
      padding: EdgeInsets.fromLTRB(phone ? Space.md : Space.xl, phone ? Space.lg : Space.xl, phone ? Space.md : Space.xl, (phone ? Space.lg : Space.xl) + 34),
      child: Column(children: [
        Wrap(alignment: WrapAlignment.center, spacing: Space.sm, runSpacing: Space.sm, children: [
          if (live) LiveIndicator(minute: phaseLabels[d['phase']]) else StatusBadge(labelOf(matchStatusLabels, status), tone: StatusBadge.toneForMatch(status)),
          if (!live && d['phase'] != null && d['phase'] != 'NOT_STARTED') StatusBadge(labelOf(phaseLabels, d['phase'])),
        ]),
        SizedBox(height: phone ? Space.md : Space.lg),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          team('${d['homeName']}', 'HOME'),
          Padding(padding: EdgeInsets.symmetric(horizontal: phone ? Space.sm : Space.md, vertical: Space.sm), child: Column(children: [
            _LivePulse(on: live, child: Container(padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 18, vertical: 8),
              decoration: BoxDecoration(color: live ? AppColors.live : Colors.white.withValues(alpha: .1), borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.white.withValues(alpha: .18))),
              child: !started ? Column(children: [
                Text(kick.isEmpty ? 'VS' : kick.split(' ').last, style: (phone ? t.headlineSmall : t.headlineMedium)?.copyWith(color: Colors.white, fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
                if (kick.isNotEmpty) Text(kick.split(' ').first, style: t.bodySmall?.copyWith(color: soft)),
              ]) : Semantics(label: 'Tỷ số', child: _FlipScore(scoreText(total),  scaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: phone ? 1 : 1.2), style: (phone ? t.headlineMedium : t.displaySmall)?.copyWith(fontFeatures: const [FontFeature.tabularFigures()], color: Colors.white, fontWeight: FontWeight.w800))))),
            if (extra != null && (extra['home'] as int) + (extra['away'] as int) > 0) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text('Tính cả hiệp phụ', style: t.bodySmall?.copyWith(color: soft))),
            if (score['shootout'] != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Text('Luân lưu ${scoreText(score['shootout'] as Map)}', style: t.bodyMedium?.copyWith(color: const Color(0xffffd2b0), fontWeight: FontWeight.w700))),
          ])),
          team('${d['awayName']}', 'AWAY'),
        ]),
        if (!started && d['place'] != null) Padding(padding: const EdgeInsets.only(top: Space.lg), child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.place_outlined, size: 16, color: soft), const SizedBox(width: Space.xs), Flexible(child: Text('${d['place']}', textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: soft))),
        ])),
        if (started && status != 'CONFIRMED') Padding(padding: const EdgeInsets.only(top: Space.lg), child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.info_outline, size: 16, color: soft), const SizedBox(width: Space.xs),
          Flexible(child: Text('Tỷ số trực tiếp là tạm thời cho đến khi BTC duyệt kết quả.', textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: soft))),
        ])),
      ]),
    ))));
  }
}

/// Red glow breathing around the score while the match is being played.
class _LivePulse extends StatelessWidget {
  const _LivePulse({required this.on, required this.child});
  final bool on; final Widget child;
  @override
  Widget build(BuildContext context) => !on ? child : AmbientClock(builder: (_, time) => AnimatedBuilder(animation: time, child: child, builder: (_, child) {
    final p = (math.sin(time.value * 3.4) + 1) / 2;
    return DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: [BoxShadow(color: const Color(0xffff5a5f).withValues(alpha: .25 + .45 * p), blurRadius: 12 + 20 * p, spreadRadius: 1 + 3 * p)]), child: child);
  }));
}

/// Score that rolls over like a stadium board when it changes.
class _FlipScore extends StatelessWidget {
  const _FlipScore(this.text, {required this.style, required this.scaler});
  final String text; final TextStyle? style; final TextScaler scaler;
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(duration: Motion.off(context) ? Duration.zero : const Duration(milliseconds: 520), switchInCurve: Curves.easeOutBack,
    transitionBuilder: (child, a) => ClipRect(child: FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, -.8), end: Offset.zero).animate(a), child: child))),
    child: Text(text, key: ValueKey(text), maxLines: 1, textScaler: scaler, style: style));
}

/// Goals so far: regular plus extra time (the shootout is shown apart).
Map matchTotal(Map score) {
  final r = score['regular'] as Map; final e = score['extra'] as Map?;
  return {for (final s in const ['home', 'away']) s: (r[s] as int) + ((e?[s] as int?) ?? 0)};
}

/// "45+2'" / "67'".
String eventMinute(Map e) => "${e['minute']}${(e['addedMinute'] as int? ?? 0) > 0 ? '+${e['addedMinute']}' : ''}'";

String _goalSide(Map e) => e['type'] == 'OWN_GOAL' ? (e['side'] == 'HOME' ? 'AWAY' : 'HOME') : '${e['side']}';
bool _isGoal(Map e) => e['type'] == 'GOAL' || e['type'] == 'OWN_GOAL';

/// One line per scorer of the side the goals count for: "Broja 22', 60'" (the first minute never wraps away from the name), own goals marked "(phản lưới)".
List<String> matchScorers(List<Map> events, String side) {
  final out = <String, List<String>>{};
  for (final e in events.where((e) => _isGoal(e) && _goalSide(e) == side)) {
    (out['${e['player']}'.trim() + (e['type'] == 'OWN_GOAL' ? ' (phản lưới)' : '')] ??= []).add(eventMinute(e));
  }
  return [for (final e in out.entries) '${e.key}\u00a0${e.value.join(', ')}'];
}

/// Score after each goal, keyed by position in [events]. Empty when the goals do not add up to the server's score,
/// so the timeline never contradicts the official number.
Map<int, String> runningScores(List<Map> events, Map total) {
  var h = 0, a = 0; final out = <int, String>{};
  for (final (i, e) in events.indexed) {
    if (!_isGoal(e)) continue;
    _goalSide(e) == 'HOME' ? h++ : a++;
    out[i] = '$h–$a';
  }
  return h == total['home'] && a == total['away'] ? out : const {};
}

/// Match timeline, newest first, with a small heading for each period.
class _Timeline extends StatelessWidget {
  const _Timeline({required this.d, required this.events});
  final Map d; final List<Map> events;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final scores = runningScores(events, matchTotal(d['score'] as Map));
    return LayoutBuilder(builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = events.length - 1; i >= 0; i--) ...[
        if (events[i]['period'] != null && (i == events.length - 1 || events[i + 1]['period'] != events[i]['period']))
          Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.xs), child: Row(children: [
            Expanded(child: Divider(color: c.outlineVariant)),
            Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md), child: Semantics(header: true, child: Text(labelOf(phaseLabels, events[i]['period']), style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)))),
            Expanded(child: Divider(color: c.outlineVariant)),
          ])),
        FadeSlideIn(key: ValueKey('${events[i]['id'] ?? i}'), index: events.length - 1 - i, child: _EventRow(e: events[i], home: events[i]['side'] == 'HOME', team: '${events[i]['side'] == 'HOME' ? d['homeName'] : d['awayName']}', score: scores[i], narrow: box.maxWidth < 560)),
      ],
    ]));
  }
}

/// One timeline row. Wide: home events on the left, away on the right, minute in the middle. Phone: one column with the team crest.
class _EventRow extends StatelessWidget {
  const _EventRow({required this.e, required this.home, required this.team, required this.narrow, this.score});
  final Map e; final bool home, narrow; final String team; final String? score;
  static IconData _icon(String? type) => switch (type) {
    'GOAL' || 'OWN_GOAL' => Icons.sports_soccer, 'YELLOW_CARD' || 'RED_CARD' => Icons.rectangle, 'SUBSTITUTION' => Icons.swap_horiz, _ => Icons.circle_outlined,
  };
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final type = e['type'] as String?; final goal = _isGoal(e);
    final color = switch (type) { 'YELLOW_CARD' => const Color(0xffe0a100), 'RED_CARD' => AppColors.live, 'OWN_GOAL' => c.error, _ => c.primary };
    final related = (e['related'] as String?)?.trim() ?? '';
    final label = '${_evt[type] ?? type}${related.isEmpty ? '' : type == 'SUBSTITUTION' ? ' · vào: $related' : type == 'GOAL' ? ' · kiến tạo: $related' : ''}';
    final right = home && !narrow;
    final text = Column(crossAxisAlignment: right ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
      Text('${e['player']}', style: t.bodyMedium?.copyWith(fontWeight: goal ? FontWeight.w800 : FontWeight.w600), textAlign: right ? TextAlign.right : TextAlign.left),
      Text(label, textAlign: right ? TextAlign.right : TextAlign.left, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
    ]);
    final icon = Icon(_icon(type), size: 18, color: color);
    final minute = Container(width: 52, padding: const EdgeInsets.symmetric(vertical: 4), alignment: Alignment.center,
      decoration: BoxDecoration(color: c.surfaceContainerHighest, borderRadius: BorderRadius.circular(999)),
      child: Text(eventMinute(e), maxLines: 1, textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2), style: t.labelMedium));
    final tally = score == null ? null : Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), decoration: BoxDecoration(color: c.primary, borderRadius: BorderRadius.circular(8)),
      child: Text(score!, style: t.labelLarge?.copyWith(color: c.onPrimary, fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])));
    const gap = SizedBox(width: Space.sm);
    final content = Row(mainAxisAlignment: right ? MainAxisAlignment.end : MainAxisAlignment.start, children: right
      ? [if (tally != null) ...[tally, gap], Flexible(child: text), gap, icon]
      : [icon, gap, Flexible(child: text), if (tally != null) ...[gap, tally]]);
    return Semantics(label: "Phút ${e['minute']}, $label, ${e['player']}, $team${score == null ? '' : ', tỷ số $score'}", excludeSemantics: true, child: Container(
      color: goal ? c.primary.withValues(alpha: .06) : null,
      padding: EdgeInsets.symmetric(horizontal: narrow ? Space.md : Space.lg, vertical: Space.sm),
      child: narrow
        ? Row(children: [minute, gap, icon, gap, Expanded(child: text), if (tally != null) ...[gap, tally], gap, TeamCrest(name: team, size: 26)])
        : Row(children: [Expanded(child: home ? content : const SizedBox()), const SizedBox(width: Space.md), minute, const SizedBox(width: Space.md), Expanded(child: home ? const SizedBox() : content)]),
    ));
  }
}
