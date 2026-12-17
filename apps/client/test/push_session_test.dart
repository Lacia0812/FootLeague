import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/push/push_platform.dart';
import 'package:footleague_client/core/push/push_session.dart';
import 'package:footleague_client/features/auth/auth_repository.dart';
import 'package:footleague_client/features/social/notifications_page.dart';

class _Platform implements PushPlatform {
  PushStatus now = PushStatus.granted; int forgotten = 0;
  final changes = StreamController<String>.broadcast(), taps = StreamController<PushNote>.broadcast();
  @override
  Future<PushStatus> status() async => now;
  @override
  Future<PushStatus> enable() async => now;
  @override
  Future<String?> token() async => 'synthetic-device-token-1';
  @override
  Future<void> forget() async { forgotten++; }
  @override
  Stream<String> get tokenChanges => changes.stream;
  @override
  Stream<PushNote> get foreground => const Stream.empty();
  @override
  Stream<PushNote> get opened => taps.stream;
}

class _Http implements HttpClientAdapter {
  final calls = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    calls.add('${o.method} ${o.path}');
    return ResponseBody.fromString(jsonEncode({'id': 'd1'}), 200, headers: {'content-type': ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

class _Auth extends AuthRepository {
  _Auth(super.dio);
  bool known = true;
  @override
  bool get signedOut => known && user == null;
  void become(String? id) { user = id == null ? null : {'id': id}; notifyListeners(); }
}

void main() {
  late _Http http; late _Auth auth; late _Platform platform; late PushSession session; late List<PushNote> opened;
  setUp(() {
    http = _Http(); auth = _Auth(Dio(BaseOptions(baseUrl: 'http://x/'))..httpClientAdapter = http); platform = _Platform(); opened = [];
    session = PushSession(auth, platform);
  });
  void start() => session.start(onOpened: opened.add, onForeground: (_) {});
  const put = 'PUT me/push-devices';

  test('registers on every sign-in and token rotation, drops the token on sign-out', () async {
    auth.user = {'id': 'u1'}; start(); await session.idle;
    expect(http.calls, [put]);
    auth.become('u1'); await session.idle; expect(http.calls, [put], reason: 'a profile reload is not a new sign-in');
    auth.become(null); await session.idle; expect(platform.forgotten, 1);
    auth.become('u1'); await session.idle; expect(http.calls, [put, put], reason: 'the server ties the device to the new session');
    platform.changes.add('rotated'); await pumpEventQueue(); await session.idle; expect(http.calls.length, 3);
  });

  test('no permission: nothing is sent; offline start: the token is kept', () async {
    platform.now = PushStatus.undetermined; auth.user = {'id': 'u1'}; start(); await session.idle;
    expect(http.calls, isEmpty);
    auth.known = false; auth.become(null); await session.idle;
    expect(platform.forgotten, 0);
  });

  test('a tapped push opens its target; unexpected data falls back to the list', () async {
    const id = '11111111-2222-4333-8444-555555555555';
    start(); platform.taps.add((title: 't', body: 'b', data: {'targetType': 'MATCH', 'targetId': id})); await pumpEventQueue();
    expect(opened.map((n) => pushRoute(n.data)), ['/matches/$id']);
    expect(pushRoute({'targetType': 'SEASON', 'targetId': id, 'slug': 'giai-a'}), '/seasons/giai-a');
    expect(pushRoute({'targetType': 'SEASON', 'targetId': id}), '/notifications');
    expect(pushRoute({'targetType': 'MATCH', 'targetId': '../admin'}), '/notifications');
    expect(pushRoute({}), '/notifications');
  });
}
