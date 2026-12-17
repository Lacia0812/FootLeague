import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/realtime/match_feed.dart';
import 'package:footleague_client/features/social/notifications_page.dart';

Map ev(String id, int v, {String stream = 'MATCH_LIVE'}) => {'eventId': id, 'version': v, 'stream': stream};

void main() {
  test('applies in-order events, drops duplicates and stale versions', () {
    final f = MatchFeed(); f.snapshot(5);
    expect(f.onEvent(ev('a', 6)), FeedAction.apply);
    expect(f.onEvent(ev('a', 6)), FeedAction.ignore); // duplicate eventId
    expect(f.onEvent(ev('b', 6)), FeedAction.ignore); // stale version
    expect(f.onEvent(ev('c', 7)), FeedAction.apply);
    expect(f.version, 7);
  });
  test('a version gap forces a refetch, then the new snapshot resumes the stream', () {
    final f = MatchFeed(); f.snapshot(1);
    expect(f.onEvent(ev('a', 4)), FeedAction.refetch);
    expect(f.version, isNull);
    expect(f.onEvent(ev('b', 5)), FeedAction.buffered);
    final out = f.snapshot(4);
    expect(out.refetch, isFalse); expect(out.apply.map((e) => e['version']), [5]);
  });
  test('events before the snapshot are buffered and those at or below the watermark are discarded', () {
    final f = MatchFeed();
    expect(f.onEvent(ev('a', 3)), FeedAction.buffered);
    expect(f.onEvent(ev('b', 4)), FeedAction.buffered);
    expect(f.onEvent(ev('c', 6)), FeedAction.buffered);
    final out = f.snapshot(3);
    expect(out.refetch, isTrue); // 4 applies, 6 leaves a gap
    expect(out.apply.map((e) => e['version']), [4]);
  });
  test('result events always trigger a refetch once', () {
    final f = MatchFeed(); f.snapshot(9);
    expect(f.onEvent(ev('r', 1, stream: 'MATCH_RESULT')), FeedAction.refetch);
    expect(f.onEvent(ev('r', 1, stream: 'MATCH_RESULT')), FeedAction.ignore);
    expect(f.version, 9);
  });
  test('notification title is Vietnamese', () {
    expect(notificationTitle({'eventType': 'RESULT_CONFIRMED', 'payload': {'home': 'A', 'away': 'B'}}), 'Kết quả chính thức: A – B');
  });
}
