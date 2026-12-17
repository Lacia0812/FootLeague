import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/exports/export_actions.dart';
import 'package:footleague_client/features/teams/roster_import.dart';

const _previewJson = {
  'batchId': '11111111-1111-4111-8111-111111111111', 'registrationId': 'r', 'registrationVersion': 3, 'contentHash': 'h', 'delimiter': ',',
  'summary': {'total': 3, 'valid': 2, 'invalid': 1, 'warnings': 1, 'create': 2, 'reuse': 0},
  'rows': [
    {'line': 2, 'status': 'VALID', 'action': 'CREATE', 'playerId': null, 'values': {'displayName': 'Nguyễn Văn An', 'shirtNo': 9, 'position': 'FWD', 'birthDate': '2000-01-02'}, 'errors': [], 'warnings': []},
    {'line': 3, 'status': 'VALID', 'action': 'CREATE', 'playerId': null, 'values': {'displayName': "'=HYPERLINK(\"x\")", 'shirtNo': 10, 'position': null, 'birthDate': null}, 'errors': [],
      'warnings': [{'code': 'FORMULA_NEUTRALISED', 'field': 'displayName', 'message': 'neutralised', 'messageVi': 'Ký tự đầu = + - @ đã được vô hiệu hóa'}]},
    {'line': 4, 'status': 'INVALID', 'action': null, 'playerId': null, 'values': {'displayName': 'Trần Bình', 'shirtNo': null, 'position': 'GK', 'birthDate': null},
      'errors': [{'code': 'SHIRT_INVALID', 'field': 'shirtNo', 'message': 'Shirt number must be 1-99', 'messageVi': 'Số áo phải là số nguyên từ 1 đến 99'}], 'warnings': []},
  ],
};

class _FakeApi implements RosterImportApi {
  final calls = <String>[];
  @override
  Future<ImportPreview> preview(String csv, {String? fileName}) async { calls.add('preview:${csv.length}'); return ImportPreview.fromJson(Map<String, dynamic>.from(_previewJson)); }
  @override
  Future<ImportCommit> commit(String batchId, String mode) async {
    calls.add('commit:$mode');
    return ImportCommit.fromJson({'written': 2, 'skipped': 1, 'createdPlayers': 2, 'reusedPlayers': 0, 'rosterSize': 2, 'replayed': false});
  }
}

class _Bytes implements HttpClientAdapter {
  _Bytes(this.status, this.body, this.type);
  final int status;
  final List<int> body;
  final String type;
  Uri? last;
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? s, Future<void>? c) async { last = o.uri; return ResponseBody.fromBytes(body, status, headers: {Headers.contentTypeHeader: [type]}); }
  @override
  void close({bool force = false}) {}
}

void main() {
  test('preview JSON from the API is parsed into rows, errors and warnings', () {
    final p = ImportPreview.fromJson(Map<String, dynamic>.from(_previewJson));
    expect([p.total, p.valid, p.invalid], [3, 2, 1]);
    expect(p.rows[1].warnings.single.code, 'FORMULA_NEUTRALISED');
    expect(p.rows[2].valid, isFalse); expect(p.rows[2].errors.single.messageVi, contains('Số áo'));
    expect(ImportCommit.fromJson({'written': 2, 'skipped': 1, 'createdPlayers': 2, 'reusedPlayers': 0, 'rosterSize': 5, 'replayed': true}).summary, allOf(contains('Đã nhập 2'), contains('bỏ qua 1'), contains('đã được nhập trước đó')));
  });

  testWidgets('preview shows per-row Vietnamese errors; all-or-nothing is blocked while rows are invalid; valid-only commits', (tester) async {
    final api = _FakeApi();
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RosterImportView(api: api))));
    expect(tester.widget<FilledButton>(find.byKey(const Key('import-preview'))).onPressed, isNull); // nothing pasted yet
    await tester.enterText(find.byKey(const Key('import-csv')), 'displayName,shirtNo\nA,1');
    await tester.pump();
    await tester.tap(find.byKey(const Key('import-preview'))); await tester.pumpAndSettle();
    expect(api.calls, ['preview:${'displayName,shirtNo\nA,1'.length}']);
    expect(find.text('Hợp lệ 2'), findsOneWidget); expect(find.text('Lỗi 1'), findsOneWidget);
    expect(find.textContaining('Lỗi SHIRT_INVALID: Số áo phải là số nguyên từ 1 đến 99'), findsOneWidget);
    expect(find.textContaining('Cảnh báo FORMULA_NEUTRALISED'), findsOneWidget);
    expect(find.textContaining("'=HYPERLINK"), findsOneWidget); // shown inert, with its neutralising apostrophe
    expect(tester.widget<FilledButton>(find.byKey(const Key('import-commit'))).onPressed, isNull); // ALL_OR_NOTHING + 1 invalid row
    await tester.tap(find.byKey(const Key('import-mode-VALID_ONLY'))); await tester.pump();
    expect(tester.widget<FilledButton>(find.byKey(const Key('import-commit'))).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('import-commit'))); await tester.pumpAndSettle();
    expect(api.calls.last, 'commit:VALID_ONLY');
    expect(find.textContaining('Đã nhập 2 cầu thủ'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('import-commit'))).onPressed, isNull); // one commit per preview
    await tester.binding.setSurfaceSize(null);
  });

  test('import errors map to Vietnamese messages (413, invalid rows, stale roster, binary)', () {
    DioException err(int status, Object data) => DioException(requestOptions: RequestOptions(path: 'x'), response: Response(requestOptions: RequestOptions(path: 'x'), statusCode: status, data: data));
    expect(importErrorMessage(err(413, {'code': 'REQUEST_REJECTED'})), contains('quá lớn'));
    expect(importErrorMessage(err(422, {'code': 'IMPORT_HAS_INVALID_ROWS', 'rows': [{}, {}]})), contains('2 dòng lỗi'));
    expect(importErrorMessage(err(409, {'code': 'ROSTER_STALE'})), contains('xem trước lại'));
    expect(importErrorMessage(err(422, {'code': 'BINARY_CONTENT'})), contains('CSV'));
  });

  test('exports: file names, byte-download errors decoded to Vietnamese, CSV copy fallback without file support', () async {
    expect(exportFileName('schedule', 'pdf', DateTime(2027, 3, 4)), 'footleague-schedule-20270304.pdf');
    final denied = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = _Bytes(403, utf8.encode(jsonEncode({'code': 'FORBIDDEN', 'message': 'Permission denied'})), 'application/json');
    expect(await downloadExport(denied, 'seasons/x/export/teams', 'csv', 'teams', query: {'detail': 'players'}), contains('quyền'));
    final adapter = _Bytes(200, [0xef, 0xbb, 0xbf, ...utf8.encode('Mùa,Ơ\r\n')], 'text/csv');
    final ok = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1/'))..httpClientAdapter = adapter;
    TestWidgetsFlutterBinding.ensureInitialized();
    final csv = await downloadExport(ok, 'seasons/x/export/schedule', 'csv', 'schedule');
    expect(csv, contains('sao chép')); expect(adapter.last!.queryParameters['format'], 'csv');
    final pdf = await downloadExport(ok, 'seasons/x/export/schedule', 'pdf', 'schedule');
    expect(pdf, contains('Chưa hỗ trợ lưu tệp'));
  });
}
