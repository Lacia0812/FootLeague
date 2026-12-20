import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/theme/app_theme.dart';
import 'package:footleague_client/features/scheduling/schedule_page.dart';

class _FakeScheduleApi implements HttpClientAdapter {
  _FakeScheduleApi({required this.hasDraw, this.hasResources = true, this.format = 'LEAGUE'});

  final bool hasDraw;
  final bool hasResources;
  final String format;
  final calls = <String>[];
  final bodies = <String, dynamic>{};
  bool _draftCreated = false;
  bool _autoDone = false;

  ResponseBody _json(Object body, [int status = 200]) =>
      ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: ['application/json']});

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async {
    final key = '${o.method} ${o.path}';
    calls.add(key);
    if (o.method == 'POST' || o.method == 'PUT') {
      bodies[key] = o.data is String ? jsonDecode(o.data as String) : o.data;
    }
    switch (key) {
      case 'POST auth/refresh':
        return _json({'accessToken': 'a', 'refreshToken': 'r'});
      case 'GET me':
        return _json({
          'id': 'u',
          'displayName': 'BTC',
          'email': 'btc@example.invalid',
          'version': 1,
          'roles': [
            {'role': 'ORGANIZER', 'scope_type': 'ORGANIZATION', 'organization_id': 'org'},
          ],
        });
      case 'GET seasons/s1':
        return _json({'id': 's1', 'organizationId': 'org', 'format': format});
      case 'GET organizations/org/venues':
        return _json({
          'venues': hasResources
              ? [
                  {
                    'id': 'v1',
                    'name': 'Sân A',
                    'pitches': [
                      {'id': 'p1', 'name': 'Sân 1', 'status': 'ACTIVE'},
                    ],
                  },
                ]
              : [],
        });
      case 'GET organizations/org/referee-teams':
        return _json({
          'refereeTeams': hasResources
              ? [
                  {
                    'id': 'c1',
                    'name': 'Tổ 1',
                    'members': [
                      {'id': 'r1'},
                    ],
                  },
                ]
              : [],
        });
      case 'GET seasons/s1/schedule-config':
        return _json({'config': null, 'matchMinutes': 105});
      case 'GET seasons/s1/schedules':
        return _json({
          'versions': _draftCreated
              ? [
                  {'id': 'v1', 'versionNo': 1, 'status': 'DRAFT', 'current': false},
                ]
              : [],
        });
      case 'GET seasons/s1/schedules/v1':
        return _json({
          'version': {'id': 'v1', 'versionNo': 1, 'status': 'DRAFT'},
          'matches': [
            {
              'id': 'm1',
              'round': 1,
              'status': 'DRAFT',
              'label': null,
              'home': 'Đội A',
              'away': 'Đội B',
              'homeTeamId': 't1',
              'awayTeamId': 't2',
              'assignment': _autoDone
                  ? {
                      'startsAt': '2027-03-01T08:00:00.000Z',
                      'endsAt': '2027-03-01T09:45:00.000Z',
                      'pitchId': 'p1',
                      'pitch': 'Sân 1',
                      'refereeTeamId': 'c1',
                      'refereeTeam': 'Tổ 1',
                    }
                  : null,
              'refereeResponses': [],
            },
          ],
          'violations': [],
        });
      case 'GET seasons/s1/draws/active':
        if (!hasDraw) return _json({'code': 'NOT_FOUND', 'message': 'No draft fixtures yet'}, 404);
        return _json({'drawId': 'd1', 'seed': 123, 'matches': 6, 'fixtures': []});
      case 'POST seasons/s1/draws':
        return _json({'drawId': 'd1', 'seed': 999, 'matches': 6, 'unchanged': false}, 201);
      case 'POST seasons/s1/schedules':
        _draftCreated = true;
        return _json({'id': 'v1', 'versionNo': 1, 'status': 'DRAFT'}, 201);
      case 'POST seasons/s1/schedules/v1/auto':
        _autoDone = true;
        return _json({
          'assigned': 5,
          'unassigned': [
            {'matchId': 'm6', 'reason': 'NO_FEASIBLE_SLOT'},
          ],
        });
      default:
        return _json({}, 404);
    }
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('violations are shown in Vietnamese and warnings are labelled', () {
    expect(violationLabel({'code': 'PITCH_OVERLAP', 'severity': 'ERROR'}), contains('Sân bị trùng'));
    expect(violationLabel({'code': 'RESOURCE_BLOCKED', 'severity': 'WARNING'}), endsWith('(cảnh báo)'));
    expect(violationLabel({'code': 'SOMETHING_NEW', 'severity': 'ERROR'}), 'SOMETHING_NEW');
  });

  Future<_FakeScheduleApi> pumpSchedule(
    WidgetTester tester, {
    required bool hasDraw,
    bool hasResources = true,
    String format = 'LEAGUE',
  }) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (c) async => c.method == 'read' ? 'r' : null,
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _FakeScheduleApi(hasDraw: hasDraw, hasResources: hasResources, format: format);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWith((ref) => Dio(BaseOptions(baseUrl: 'http://x.invalid/'))..httpClientAdapter = api),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const SchedulePage(seasonId: 's1')),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    return api;
  }

  testWidgets('Tạo lịch thi đấu creates draw, draft and runs auto when no draw exists', (tester) async {
    final api = await pumpSchedule(tester, hasDraw: false, format: 'LEAGUE');
    expect(find.text('Xem cặp đấu (nâng cao)'), findsOneWidget);
    api.calls.clear();

    await tester.tap(find.text('Tạo lịch thi đấu'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final actionCalls = api.calls.where((c) => c.startsWith('POST ') || c == 'GET seasons/s1/draws/active').toList();
    expect(actionCalls, [
      'GET seasons/s1/draws/active',
      'POST seasons/s1/draws',
      'POST seasons/s1/schedules',
      'POST seasons/s1/schedules/v1/auto',
    ]);
    expect(api.bodies['POST seasons/s1/draws'], {'reason': 'Tạo lịch thi đấu'});
    expect(api.bodies['POST seasons/s1/schedules'], {'reason': 'Lịch đầu tiên'});
    expect(find.text('Đã tạo lịch: xếp 5 trận, còn 1 trận chưa xếp được. Kiểm tra rồi bấm Công bố.'), findsOneWidget);
  });

  testWidgets('Tạo lịch thi đấu skips draw POST when an active draw already exists', (tester) async {
    final api = await pumpSchedule(tester, hasDraw: true, format: 'GROUP_KNOCKOUT');
    expect(find.text('Tùy chỉnh chia bảng, hạt giống (nâng cao)'), findsOneWidget);
    api.calls.clear();

    await tester.tap(find.text('Tạo lịch thi đấu'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final actionCalls = api.calls.where((c) => c.startsWith('POST ') || c == 'GET seasons/s1/draws/active').toList();
    expect(actionCalls, [
      'GET seasons/s1/draws/active',
      'POST seasons/s1/schedules',
      'POST seasons/s1/schedules/v1/auto',
    ]);
    expect(api.calls, isNot(contains('POST seasons/s1/draws')));
  });

  testWidgets('Tạo lịch thi đấu creates draw and draft but skips auto when pitches/crews are missing', (tester) async {
    final api = await pumpSchedule(tester, hasDraw: false, hasResources: false);
    api.calls.clear();

    await tester.tap(find.text('Tạo lịch thi đấu'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final actionCalls = api.calls.where((c) => c.startsWith('POST ') || c == 'GET seasons/s1/draws/active').toList();
    expect(actionCalls, [
      'GET seasons/s1/draws/active',
      'POST seasons/s1/draws',
      'POST seasons/s1/schedules',
    ]);
    expect(find.text('Cần có ít nhất một sân và một tổ trọng tài.'), findsOneWidget);
  });
}
