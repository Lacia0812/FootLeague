import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/features/content/manage_content_page.dart';
import 'package:footleague_client/features/content/match_videos.dart';
import 'package:footleague_client/features/content/safe_link.dart';
import 'package:footleague_client/features/content/season_content.dart';
import 'package:footleague_client/features/social/notification_settings_page.dart';
import 'package:footleague_client/features/social/notifications_page.dart';

class _Fake implements HttpClientAdapter {
  _Fake(this.reply);
  final (int, Object) Function(RequestOptions) reply;
  final calls = <Uri>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    calls.add(o.uri);
    final (status, body) = reply(o);
    return ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Widget _app(_Fake fake, Widget home) => ProviderScope(
  overrides: [apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = fake)],
  child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: home))),
);

void main() {
  test('only clean https links may be opened', () {
    expect(isSafeExternalUrl('https://www.youtube.com/watch?v=abc'), isTrue);
    for (final bad in ['javascript:alert(1)', 'data:text/html,x', 'file:///etc/passwd', 'http://youtube.com/x', 'https://user:pw@youtube.com/x', 'https://youtube.com:8443/x', 'https://localhost/x', 'https://youtube.com/a b', '', '//youtube.com/x']) {
      expect(isSafeExternalUrl(bad), isFalse, reason: bad);
    }
    expect(isSafeExternalUrl(null), isFalse);
  });

  test('video and content errors are shown in Vietnamese', () {
    DioException err(int status, Object data) => DioException(requestOptions: RequestOptions(path: 'x'), response: Response(requestOptions: RequestOptions(path: 'x'), statusCode: status, data: data));
    expect(videoErrorMessage(err(422, {'code': 'VIDEO_SOURCE_NOT_ALLOWED'})), contains('danh sách được phép'));
    expect(videoErrorMessage(err(403, {'code': 'FORBIDDEN'})), contains('không có quyền'));
    expect(contentErrorMessage(err(409, {'code': 'CHARTER_EXISTS'})), contains('điều lệ'));
    expect(contentErrorMessage(err(409, {'code': 'VERSION_CONFLICT'})), contains('tải lại'));
  });

  test('news notifications have a readable title', () {
    expect(notificationTitle({'eventType': 'NEWS_PUBLISHED', 'payload': {'title': 'Khai mạc'}}), 'Tin mới: Khai mạc');
    expect(notificationTitle({'eventType': 'RESULT_CONFIRMED', 'payload': {'home': 'A', 'away': 'B'}}), 'Kết quả chính thức: A – B');
  });

  test('FR-30 schedule and registration notifications: readable titles and permission-checked deep links', () {
    expect(notificationTitle({'eventType': 'SCHEDULE_PUBLISHED', 'payload': {'season': 'Mùa Xuân'}}), 'Lịch thi đấu đã công bố: Mùa Xuân');
    expect(notificationTitle({'eventType': 'SCHEDULE_CHANGED', 'payload': {'season': 'Mùa Xuân', 'changedMatches': 2}}), 'Lịch thi đấu thay đổi: Mùa Xuân (2 trận)');
    expect(notificationTitle({'eventType': 'MATCH_POSTPONED', 'payload': {'home': 'A', 'away': 'B'}}), 'Trận bị hoãn: A – B');
    expect(notificationTitle({'eventType': 'REGISTRATION_DECIDED', 'payload': {'status': 'NEEDS_UPDATE', 'team': 'Đội A', 'season': 'Mùa Xuân'}}), 'Hồ sơ đăng ký cần bổ sung: Đội A – Mùa Xuân. Mở hồ sơ để bổ sung.');
    expect(notificationTitle({'eventType': 'REGISTRATION_DECIDED', 'payload': {'status': 'APPROVED', 'team': 'Đội A', 'season': 'Mùa Xuân'}}), 'Hồ sơ đăng ký được duyệt: Đội A – Mùa Xuân');
    expect(notificationRoute({'targetType': 'MATCH', 'targetId': 'm1'}), '/matches/m1');
    expect(notificationRoute({'targetType': 'SEASON', 'targetId': 's1', 'payload': {'slug': 'mua xuan'}}), '/seasons/mua%20xuan');
    expect(notificationRoute({'targetType': 'SEASON', 'targetId': 's1', 'payload': {}}), isNull);
    expect(notificationRoute({'targetType': 'REGISTRATION', 'targetId': 'r1'}), '/registrations/r1');
    expect(notificationRoute({'targetType': 'UNKNOWN', 'targetId': 'x'}), isNull);
  });

  testWidgets('season content: shows published news/charter/prizes/sponsors and an empty state when there is none', (tester) async {
    final fake = _Fake((o) => (200, {
      'news': [{'id': 'n1', 'title': 'Khai mạc giải', 'excerpt': 'Lễ khai mạc lúc 8h', 'publishedAt': '2027-03-01T01:00:00Z'}],
      'charter': {'id': 'c1', 'title': 'Điều lệ giải', 'body': 'Điều 1. Phạm vi'},
      'prizes': [{'id': 'p1', 'title': 'Giải nhất', 'body': 'Cúp'}],
      'sponsors': [{'id': 's1', 'title': 'Công ty A', 'linkUrl': 'https://a.example.org'}, {'id': 's2', 'title': 'Công ty B', 'linkUrl': 'javascript:alert(1)'}],
    }));
    await tester.pumpWidget(_app(fake, const SeasonContentSection(slug: 'mua-1')));
    await tester.pumpAndSettle();
    expect(find.text('Khai mạc giải'), findsOneWidget);
    expect(find.textContaining('Điều lệ đính kèm: Điều lệ giải'), findsOneWidget);
    expect(find.text('Giải nhất'), findsOneWidget);
    expect(find.byType(ActionChip), findsOneWidget, reason: 'only the sponsor with a safe https link is clickable');
    expect(find.text('Công ty B'), findsOneWidget);
    expect(fake.calls.single.path, endsWith('public/seasons/mua-1/content'));
  });

  testWidgets('season content: empty state when nothing is published', (tester) async {
    final empty = _Fake((o) => (200, {'news': [], 'charter': null, 'sponsors': [], 'prizes': []}));
    await tester.pumpWidget(_app(empty, const SeasonContentSection(slug: 'mua-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('content-news-empty')), findsOneWidget);
    expect(find.text('Giải thưởng'), findsNothing);
  });

  testWidgets('match videos: empty state says Chưa có video', (tester) async {
    await tester.pumpWidget(_app(_Fake((o) => (200, {'matchId': 'm', 'hasVideo': false, 'videos': []})), const MatchVideosSection(matchId: 'm1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('match-videos-empty')), findsOneWidget);
    expect(find.text('Chưa có video'), findsOneWidget);
  });

  testWidgets('match videos: links are listed and an unsafe link is never opened', (tester) async {
    await tester.pumpWidget(_app(_Fake((o) => (200, {'hasVideo': true, 'videos': [{'id': 'v1', 'kind': 'HIGHLIGHT', 'provider': 'YOUTUBE', 'label': 'Highlight hiệp 1', 'url': 'https://www.youtube.com/watch?v=abc'}]})), const MatchVideosSection(matchId: 'm2')));
    await tester.pumpAndSettle();
    expect(find.text('Highlight hiệp 1'), findsOneWidget);
    expect(find.textContaining('YouTube'), findsOneWidget);
    expect(await openSafely('javascript:alert(1)'), contains('không hợp lệ'));
  });

  testWidgets('notification settings: unsupported and denied states keep in-app notifications, toggles are disabled; granted allows real toggling', (tester) async {
    final toggled = <String, bool>{};
    Widget view(PushStatus st, {bool server = true}) => MaterialApp(home: Scaffold(body: NotificationSettingsView(status: st, serverAvailable: server, categories: const {'NEWS': true}, busy: false, onToggle: (c, v) => toggled[c] = v, onEnable: () {})));
    await tester.pumpWidget(view(PushStatus.unsupported));
    expect(find.textContaining('Push chưa khả dụng trên bản này'), findsOneWidget);
    expect(find.textContaining('Luôn bật'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('push-NEWS'))).onChanged, isNull);
    await tester.pumpWidget(view(PushStatus.denied));
    expect(find.text('Đã từ chối push; vẫn nhận thông báo trong ứng dụng.'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('push-NEWS'))).onChanged, isNull);
    await tester.pumpWidget(view(PushStatus.undetermined));
    expect(find.text('Bật push trên thiết bị này'), findsOneWidget);
    await tester.pumpWidget(view(PushStatus.granted, server: false));
    expect(find.byKey(const Key('push-server-off')), findsOneWidget);
    await tester.pumpWidget(view(PushStatus.granted));
    await tester.tap(find.byKey(const Key('push-MATCH_STARTED')));
    expect(toggled, {'MATCH_STARTED': true});
    expect(const UnsupportedPushPlatform().status(), completion(PushStatus.unsupported));
  });
}
