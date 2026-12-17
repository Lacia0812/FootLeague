/// Decides what to do with each pushed event so a viewer never shows stale or duplicated data.
/// Socket.IO is only a trigger: the HTTP snapshot stays authoritative, and this class says when it must be refetched.
enum FeedAction { apply, ignore, refetch, buffered }

class SnapshotOutcome {
  const SnapshotOutcome(this.refetch, this.apply);
  final bool refetch;
  final List<Map> apply;
}

class MatchFeed {
  int? _version;
  final List<Map> _buffer = [];
  final Set<String> _seen = {};
  int? get version => _version;

  /// Events pushed before the snapshot arrives are buffered; a snapshot (watermark) then discards everything at or below it.
  SnapshotOutcome snapshot(int watermark) {
    _version = watermark;
    final pending = _buffer.where((e) => e['stream'] != 'MATCH_RESULT' && (e['version'] as int) > watermark).toList()
      ..sort((a, b) => (a['version'] as int).compareTo(b['version'] as int));
    _buffer.clear();
    final apply = <Map>[]; var next = watermark;
    for (final e in pending) {
      final v = e['version'] as int;
      if (v == next + 1) { apply.add(e); next = v; }
      else if (v > next + 1) { _version = null; return SnapshotOutcome(true, apply); }
    }
    _version = next;
    return SnapshotOutcome(false, apply);
  }

  void reset() { _version = null; _buffer.clear(); }

  FeedAction onEvent(Map e) {
    final id = e['eventId'] as String;
    if (_seen.contains(id)) return FeedAction.ignore; // duplicate delivery (at-least-once)
    _seen.add(id);
    if (e['stream'] == 'MATCH_RESULT') return FeedAction.refetch; // result stream has its own sequence; always re-read the snapshot
    final v = e['version'] as int;
    final cur = _version;
    if (cur == null) { _buffer.add(e); return FeedAction.buffered; }
    if (v <= cur) return FeedAction.ignore; // stale
    if (v == cur + 1) { _version = v; return FeedAction.apply; }
    _version = null; _buffer.add(e); return FeedAction.refetch; // gap: events were missed
  }
}
