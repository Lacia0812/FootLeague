import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/core/network/api_client.dart';
import 'package:footleague_client/core/theme/app_theme.dart';
import 'package:footleague_client/features/auth/auth_repository.dart';
import 'package:footleague_client/features/lineups/lineup_page.dart';

class _Http implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async => ResponseBody.fromString(jsonEncode({
    'viewer': 'manager', 'version': 0, 'lineup': null, 'issues': [], 'limits': {'startersMin': 7, 'startersMax': 11},
    'roster': [{'id': 'p1', 'shirtNo': 1, 'name': 'Alisson Becker', 'position': 'GK', 'eligibility': 'APPROVED'}]}),
    200, headers: {Headers.contentTypeHeader: ['application/json']});
  @override
  void close({bool force = false}) {}
}

class _Manager extends AuthRepository {
  _Manager(super.dio) { user = {'id': 'u', 'roles': [{'role': 'TEAM_MANAGER'}]}; }
  @override
  Future<void> restore() async {}
}

void main() {
  test('lineup issues are shown in Vietnamese; warnings are labelled', () {
    expect(issueLabel({'code': 'PLAYER_SUSPENDED', 'severity': 'ERROR'}), contains('treo giò'));
    expect(issueLabel({'code': 'DISCIPLINE_PENDING', 'severity': 'WARNING'}), endsWith('(cảnh báo)'));
  });

  for (final width in [360.0, 1200.0]) {
    testWidgets('width $width: the player name, every choice, goalkeeper and captain are on screen and usable', (t) async {
      t.view.physicalSize = Size(width, 1600); t.view.devicePixelRatio = 1; addTearDown(t.view.reset);
      final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Http();
      await t.pumpWidget(ProviderScope(overrides: [apiClientProvider.overrideWithValue(dio), authRepositoryProvider.overrideWithValue(_Manager(dio))], child: MaterialApp(theme: buildTheme(Brightness.light), home: const LineupPage(matchId: 'm', seasonTeamId: 's'))));
      for (var i = 0; i < 8; i++) { await t.pump(const Duration(milliseconds: 200)); }
      expect(t.takeException(), isNull); // no overflow
      expect(t.getSize(find.text('Alisson Becker')).width, greaterThan(90));
      for (final f in [find.text('Xuất phát'), find.text('Không'), find.byTooltip('Thủ môn'), find.byTooltip('Đội trưởng')]) { expect(t.getRect(f).right, lessThanOrEqualTo(width)); }
      await t.tap(find.text('Xuất phát')); await t.pumpAndSettle();
      await t.tap(find.byTooltip('Thủ môn')); await t.tap(find.byTooltip('Đội trưởng')); await t.pumpAndSettle();
      expect(find.textContaining('Thủ môn · Đội trưởng'), findsOneWidget);
    });
  }
}
