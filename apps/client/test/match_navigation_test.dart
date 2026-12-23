import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:footleague_client/app.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/realtime/live_sync.dart';
import 'package:footleague_client/core/realtime/providers.dart';
import 'package:footleague_client/features/matches/public_match_page.dart';

Map<String, dynamic> snapshot(String id) => {
  'homeName': 'Home $id', 'awayName': 'Away $id', 'status': 'LIVE',
  'phase': 'FIRST_HALF', 'liveVersion': 0, 'events': <dynamic>[],
  'score': {'regular': {'home': 0, 'away': 0}},
};

class _Http implements HttpClientAdapter {
  final lateFirst = Completer<ResponseBody>();
  final paths = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async {
    paths.add(options.path);
    if (options.path == 'public/matches/first/live') return lateFirst.future;
    final data = options.path.endsWith('/live') ? snapshot('second') : {'available': false, 'videos': []};
    return ResponseBody.fromString(jsonEncode(data), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

class _Socket extends LiveSync {
  final subscribed = <String>[];
  final left = <String>[];
  final lateFirst = Completer<Map>();
  @override
  bool get isConnected => true;
  @override
  Future<Map> subscribe(String matchId) {
    subscribed.add(matchId);
    if (matchId == 'first') return lateFirst.future;
    return Future.value({'ok': true, 'snapshot': snapshot(matchId), 'watermark': 0});
  }
  @override
  void unsubscribe(String matchId) => left.add(matchId);
}

void main() {
  testWidgets('second match route replaces state, leaves old room and ignores late HTTP/socket replies', (tester) async {
    tester.binding.platformDispatcher.defaultRouteNameTestValue = '/matches/first';
    addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
    final http = _Http(); final socket = _Socket();
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = http;
    await tester.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), liveSyncProvider.overrideWithValue(socket)], child: const FootLeagueApp()));
    await tester.pump();
    final first = tester.state(find.byType(PublicMatchPage));
    GoRouter.of(tester.element(find.byType(PublicMatchPage))).go('/matches/second');
    await tester.pumpAndSettle();
    expect(identical(first, tester.state(find.byType(PublicMatchPage))), isFalse);
    expect(socket.subscribed, ['first', 'second']);
    expect(socket.left, contains('first'));
    expect(find.textContaining('Home second'), findsOneWidget);
    http.lateFirst.complete(ResponseBody.fromString(jsonEncode(snapshot('first')), 200, headers: {Headers.contentTypeHeader: ['application/json']}));
    socket.lateFirst.complete({'ok': true, 'snapshot': snapshot('first'), 'watermark': 0});
    await tester.pumpAndSettle();
    expect(find.textContaining('Home first'), findsNothing);
    expect(find.textContaining('Home second'), findsOneWidget);
    expect(http.paths, contains('public/matches/second/videos'));
    expect(http.paths, contains('public/matches/second/prediction'));
    await tester.pumpWidget(const SizedBox());
    expect(socket.left, contains('second'));
    socket.dispose(); dio.close();
    expect(tester.takeException(), isNull);
  });

  testWidgets('before kick-off the scoreboard shows the published time and pitch, not 0 – 0', (tester) async {
    final kick = DateTime(2026, 12, 26, 15).toUtc().toIso8601String();
    Future<void> show(Map<String, dynamic> extra) async {
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Fixed({...snapshot('x'), 'phase': 'NOT_STARTED', ...extra});
      await tester.pumpWidget(ProviderScope(key: UniqueKey(), overrides: [apiClientProvider.overrideWithValue(dio), liveSyncProvider.overrideWithValue(_Socket())], child: const MaterialApp(home: PublicMatchPage(matchId: 'first'))));
      for (var i = 0; i < 6; i++) { await tester.pump(const Duration(milliseconds: 300)); }
    }
    await show({'status': 'SCHEDULED', 'startedAt': null, 'scheduledAt': kick, 'place': 'Sân 1 · Sân bóng Phú Lợi'});
    expect(find.text('15:00'), findsOneWidget); expect(find.text('26/12'), findsOneWidget); expect(find.text('Sân 1 · Sân bóng Phú Lợi'), findsOneWidget); expect(find.textContaining('Tỷ số trực tiếp là tạm thời'), findsNothing);
    await show({'status': 'SCHEDULED', 'startedAt': null, 'scheduledAt': null, 'place': null});
    expect(find.text('VS'), findsOneWidget, reason: 'no published schedule yet');
    await tester.pumpWidget(const SizedBox()); await tester.pump(const Duration(seconds: 1));
  });
}

class _Fixed implements HttpClientAdapter {
  _Fixed(this.live);
  final Map<String, dynamic> live;
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async =>
    ResponseBody.fromString(jsonEncode(options.path.endsWith('/live') ? live : {'available': false, 'videos': []}), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  @override
  void close({bool force = false}) {}
}
