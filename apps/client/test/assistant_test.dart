import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/features/assistant/assistant_controller.dart';
import 'package:footleague_client/features/assistant/assistant_entry.dart';
import 'package:footleague_client/features/assistant/assistant_models.dart';
import 'package:footleague_client/features/assistant/assistant_repository.dart';
import 'package:footleague_client/features/assistant/assistant_view.dart';
import 'package:go_router/go_router.dart';

/// P21.02: conversation UI states, clarification, errors, topic switch and narrow layout.
/// The repository is faked at the boundary; the real Dio mapping is covered by the status-probe tests below.
const _season = 'premier-league-2026-27';
const _match = '0f9c1b52-6a3e-4c1e-9a55-0d8f7e2b4c11';

Map<String, dynamic> _reply(String text, {String status = 'ANSWERED', List sources = const [], List links = const [], List clar = const [], Map? ctx, int turn = 1}) => {
  'conversationId': '5b8f3a2e-1c4d-4e6f-8a9b-0c1d2e3f4a5b', 'messageId': 'm$turn', 'status': status, 'mode': 'BASIC', 'degraded': false, 'text': text,
  'sources': sources, 'links': links, 'clarifications': clar, 'context': ctx, 'turn': turn, 'maxTurns': 10, 'generatedAt': '2026-12-12T08:00:00Z',
};

class _Repo extends AssistantRepository {
  _Repo() : super(Dio());
  final sent = <({String message, AssistantTopic? topic})>[];
  final pending = <Completer<AssistantReply>>[];
  int cleared = 0;
  /// false = the server answers even though the client already moved on (late reply).
  bool honourCancel = true;
  @override
  Future<bool?> available() async => true;
  @override
  Future<AssistantReply> send({required String message, required String clientMessageId, String? conversationId, AssistantTopic? topic, CancelToken? cancel}) {
    sent.add((message: message, topic: topic));
    final c = Completer<AssistantReply>(); pending.add(c);
    cancel?.whenCancel.then((e) { if (honourCancel && !c.isCompleted) c.completeError(e); });
    return c.future;
  }
  void answer(Map<String, dynamic> json) => pending.removeAt(0).complete(AssistantReply.fromJson(json));
  void fail(int? status) {
    final o = RequestOptions(path: 'assistant/messages');
    pending.removeAt(0).completeError(status == null ? DioException.connectionError(requestOptions: o, reason: 'offline')
      : DioException.badResponse(statusCode: status, requestOptions: o, response: Response(requestOptions: o, statusCode: status)));
  }
  @override
  Future<void> clear() async { cleared++; }
}

Widget _app(ProviderContainer container) {
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, _) => Scaffold(body: Consumer(builder: (context, ref, _) => const AssistantChat()))),
    GoRoute(path: '/seasons/:slug/standings', builder: (_, s) => Text('Trang BXH ${s.pathParameters['slug']}')),
    GoRoute(path: '/matches/:id', builder: (_, s) => const Text('Trang trận')),
  ]);
  return UncontrolledProviderScope(container: container, child: MaterialApp.router(routerConfig: router));
}

ProviderContainer _container(_Repo repo, {AssistantTopic? topic}) {
  final c = ProviderContainer(overrides: [assistantRepositoryProvider.overrideWithValue(repo)]);
  c.read(assistantProvider.notifier).open(topic);
  return c;
}

const _topic = AssistantTopic(seasonSlug: _season, label: 'Premier League 2026/27');

Future<void> _ask(WidgetTester t, String q) async {
  await t.enterText(find.byKey(const Key('assistant-input')), q);
  await t.tap(find.byTooltip('Gửi câu hỏi')); await t.pump();
}

void main() {
  test('allow-listed routes include venue booking; unknown and nested venue paths are dropped', () {
    expect(isAllowedRoute('/venues'), isTrue);
    expect(isAllowedRoute('/venues/x'), isFalse);
    expect(isAllowedRoute('javascript:alert(1)'), isFalse);
    expect(AssistantLink.fromJson({'label': 'Đặt sân', 'route': '/venues'})?.route, '/venues');
  });
  test('P21.04d floating button stays off match operation, lineup, admin and chat screens', () {
    for (final loc in ['/matches/abc/live', '/lineups/m/t', '/admin', '/admin/audit', '/assistant']) { expect(assistantFabHidden(loc), isTrue, reason: loc); }
    for (final loc in ['/seasons', '/seasons/premier-league-2026-27', '/matches/abc', '/clubs/x', '/dashboard']) { expect(assistantFabHidden(loc), isFalse, reason: loc); }
    for (final loc in ['/admin', '/admin/audit', '/admin/organizer-requests', '/assistant']) { expect(assistantDockHidden(loc), isTrue, reason: loc); }
    for (final loc in ['/seasons', '/dashboard', '/administrators-guide']) { expect(assistantDockHidden(loc), isFalse, reason: loc); }
    expect(assistantForbiddenRoles([{'role': 'ADMIN', 'scopeType': 'SYSTEM'}]), isTrue);
    expect(assistantForbiddenRoles([{'role': 'ORGANIZER'}, {'role': 'TEAM_MANAGER'}]), isFalse);
    expect(assistantForbiddenRoles(const []), isFalse);
  });

  testWidgets('topic chip, suggestions, answer with sources and allow-listed links', (t) async {
    final repo = _Repo(); final c = _container(repo, topic: _topic); addTearDown(c.dispose);
    await t.pumpWidget(_app(c)); await t.pumpAndSettle();
    expect(find.text('Đang hỏi về: Premier League 2026/27'), findsOneWidget);
    await t.tap(find.text('Bảng xếp hạng hiện tại thế nào?')); await t.pump();
    expect(repo.sent.single.topic?.seasonSlug, _season);
    expect(find.text('Đang tra cứu…'), findsOneWidget);
    repo.answer(_reply('Arsenal dẫn đầu với 25 điểm. Xem tại https://evil.example', ctx: {'seasonSlug': _season, 'seasonName': 'Premier League 2026/27'},
      sources: [
        {'kind': 'STANDINGS', 'label': 'BXH Premier League 2026/27 (bản công bố #2)', 'route': '/seasons/$_season/standings', 'revision': 2, 'official': true, 'updatedAt': '2026-12-12T07:30:00Z'},
        {'kind': 'STANDINGS', 'label': 'Nguồn lạ', 'route': 'https://evil.example/x'},
      ],
      links: [{'label': 'Mở bảng xếp hạng', 'route': '/seasons/$_season/standings'}, {'label': 'Liên kết lạ', 'route': 'javascript:alert(1)'}]));
    await t.pumpAndSettle();
    expect(find.textContaining('Arsenal dẫn đầu'), findsOneWidget);
    expect(find.text('BXH Premier League 2026/27 (bản công bố #2)'), findsOneWidget);
    expect(find.textContaining('chính thức'), findsOneWidget);
    expect(find.text('Nguồn lạ'), findsNothing);
    expect(find.text('Liên kết lạ'), findsNothing);
    await t.tap(find.text('Mở bảng xếp hạng')); await t.pumpAndSettle();
    expect(find.text('Trang BXH $_season'), findsOneWidget);
  });

  testWidgets('clarification options resend the same question with the chosen context', (t) async {
    final repo = _Repo(); final c = _container(repo); addTearDown(c.dispose);
    await t.pumpWidget(_app(c)); await t.pumpAndSettle();
    expect(find.text('Câu hỏi chung'), findsOneWidget);
    await _ask(t, 'Bảng xếp hạng thế nào?');
    repo.answer(_reply('Bạn muốn hỏi giải nào?', status: 'CLARIFY', clar: [
      {'label': 'Premier League 2026/27', 'context': {'seasonSlug': _season}},
      {'label': 'Giải phong trào', 'context': {'seasonSlug': 'giai-phong-trao-2026'}},
    ]));
    await t.pumpAndSettle();
    await t.tap(find.text('Premier League 2026/27')); await t.pump();
    expect(repo.sent.length, 2);
    expect(repo.sent.last.message, 'Bảng xếp hạng thế nào?');
    expect(repo.sent.last.topic?.seasonSlug, _season);
    repo.answer(_reply('Arsenal dẫn đầu.', turn: 2)); await t.pumpAndSettle();
    expect(find.text('Đang hỏi về: Premier League 2026/27'), findsOneWidget);
  });

  testWidgets('rate limit, network error with retry, and stop waiting', (t) async {
    final repo = _Repo(); final c = _container(repo, topic: _topic); addTearDown(c.dispose);
    await t.pumpWidget(_app(c)); await t.pumpAndSettle();
    await _ask(t, 'Lịch thi đấu?');
    repo.fail(429); await t.pumpAndSettle();
    expect(find.text(problemText[AssistantProblem.limit]!), findsOneWidget);
    expect(find.text('Thử lại'), findsNothing);
    await _ask(t, 'Lịch thi đấu?');
    repo.fail(null); await t.pumpAndSettle();
    expect(find.text(problemText[AssistantProblem.network]!), findsOneWidget);
    await t.tap(find.text('Thử lại')); await t.pump();
    expect(repo.sent.length, 3);
    await t.tap(find.text('Dừng chờ')); await t.pumpAndSettle();
    expect(find.text(problemText[AssistantProblem.stopped]!), findsOneWidget);
    expect(find.text('Đang tra cứu…'), findsNothing);
  });

  testWidgets('switching topic drops the late answer of the old topic', (t) async {
    final repo = _Repo()..honourCancel = false; final c = _container(repo, topic: _topic); addTearDown(c.dispose);
    await t.pumpWidget(_app(c)); await t.pumpAndSettle();
    await _ask(t, 'Ai dẫn đầu?');
    c.read(assistantProvider.notifier).open(const AssistantTopic(matchId: _match, label: 'Trận Arsenal – Chelsea'));
    await t.pump();
    final late = repo.pending.removeAt(0);
    late.complete(AssistantReply.fromJson(_reply('Câu trả lời cũ về giải'))); await t.pumpAndSettle();
    expect(find.textContaining('Câu trả lời cũ'), findsNothing);
    expect(find.text('Đang hỏi về: Trận Arsenal – Chelsea'), findsOneWidget);
    expect(find.text('Tóm tắt trận đấu này'), findsOneWidget); // match suggestions
    expect(c.read(assistantProvider).sending, isFalse);
  });

  testWidgets('limit reply disables input until a new conversation is started', (t) async {
    final repo = _Repo(); final c = _container(repo, topic: _topic); addTearDown(c.dispose);
    await t.pumpWidget(_app(c)); await t.pumpAndSettle();
    await _ask(t, 'Câu thứ 11');
    repo.answer(_reply('Cuộc hội thoại đã đạt giới hạn 10 lượt.', status: 'LIMIT', turn: 11)); await t.pumpAndSettle();
    expect(find.text('Hãy bắt đầu cuộc hội thoại mới'), findsOneWidget);
    await t.tap(find.text('Bắt đầu cuộc hội thoại mới')); await t.pumpAndSettle();
    expect(c.read(assistantProvider).entries, isEmpty);
    expect(find.text('Câu hỏi của bạn'), findsOneWidget);
  });

  testWidgets('narrow phone at 130% text keeps every element on screen', (t) async {
    t.view.physicalSize = const Size(360, 640); t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final repo = _Repo(); final c = _container(repo, topic: const AssistantTopic(matchId: _match, label: 'Trận Câu lạc bộ bóng đá Học viện Hoàng Gia – Liên quân Sân Cỏ Phía Nam'));
    addTearDown(c.dispose);
    final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, _) => const AssistantPage())]);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: MaterialApp.router(routerConfig: router,
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)), child: child!))));
    await t.pumpAndSettle();
    await _ask(t, 'Tóm tắt trận đấu này');
    repo.answer(_reply('Trận đã kết thúc 2–1, kết quả chính thức (đã xác nhận).', ctx: {'matchId': _match},
      sources: [{'kind': 'MATCH', 'label': 'Trận Câu lạc bộ bóng đá Học viện Hoàng Gia – Liên quân Sân Cỏ Phía Nam', 'route': '/matches/$_match', 'official': true, 'updatedAt': '2026-12-12T07:30:00Z', 'timezone': 'Asia/Ho_Chi_Minh'}],
      links: [{'label': 'Mở trang trận', 'route': '/matches/$_match'}]));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Trợ lý FootLeague'), findsOneWidget);
    expect(find.textContaining('kết quả chính thức'), findsOneWidget);
  });

  group('availability probe (real repository over Dio)', () {
    Future<void> pumpEntry(WidgetTester t, int? status) async {
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Status(status);
      await t.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWith((ref) => dio)],
        child: const MaterialApp(home: Scaffold(body: AssistantEntryButton(label: 'Hỏi về giải này', topic: _topic)))));
      await t.pumpAndSettle();
    }
    testWidgets('AI off (404): no entry point', (t) async { await pumpEntry(t, 404); expect(find.text('Hỏi về giải này'), findsNothing); });
    testWidgets('no answer: no dead entry point', (t) async { await pumpEntry(t, null); expect(find.text('Hỏi về giải này'), findsNothing); });
    testWidgets('AI on (200): entry point shown', (t) async { await pumpEntry(t, 200); expect(find.text('Hỏi về giải này'), findsOneWidget); });
  });
}

class _Status implements HttpClientAdapter {
  _Status(this.status);
  final int? status;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    if (status == null) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    return ResponseBody.fromString(jsonEncode(status == 200 ? {'enabled': true, 'mode': 'BASIC'} : {'code': 'NOT_FOUND'}), status!, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}
