import '../../shared/ui/ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../shared/file_io.dart' if (dart.library.js_interop) '../../shared/file_io_web.dart' as file_io;
import '../seasons/manage_seasons_page.dart' show apiMessage;
import 'teams_pages.dart' show ApiPage, positionLabels;

/// FR-11: CSV roster import (preview -> commit). The server validates everything; this screen only renders its per-row answer.
class ImportIssue {
  ImportIssue({required this.code, required this.message, required this.messageVi, this.field});
  factory ImportIssue.fromJson(Map<String, dynamic> j) => ImportIssue(code: j['code'] as String, message: (j['message'] ?? '') as String, messageVi: (j['messageVi'] ?? j['message'] ?? '') as String, field: j['field'] as String?);
  final String code, message, messageVi;
  final String? field;
}

class ImportRow {
  ImportRow({required this.line, required this.valid, required this.action, required this.name, required this.shirtNo, required this.position, required this.birthDate, required this.errors, required this.warnings});
  factory ImportRow.fromJson(Map<String, dynamic> j) {
    final v = Map<String, dynamic>.from(j['values'] as Map? ?? {});
    List<ImportIssue> issues(Object? l) => ((l as List?) ?? const []).map((e) => ImportIssue.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    return ImportRow(line: j['line'] as int, valid: j['status'] == 'VALID', action: j['action'] as String?, name: v['displayName'] as String?, shirtNo: v['shirtNo'] as int?,
      position: v['position'] as String?, birthDate: v['birthDate'] as String?, errors: issues(j['errors']), warnings: issues(j['warnings']));
  }
  final int line;
  final bool valid;
  final String? action, name, position, birthDate;
  final int? shirtNo;
  final List<ImportIssue> errors, warnings;
}

class ImportPreview {
  ImportPreview({required this.batchId, required this.total, required this.valid, required this.invalid, required this.rows});
  factory ImportPreview.fromJson(Map<String, dynamic> j) {
    final s = Map<String, dynamic>.from(j['summary'] as Map);
    return ImportPreview(batchId: j['batchId'] as String, total: s['total'] as int, valid: s['valid'] as int, invalid: s['invalid'] as int,
      rows: (j['rows'] as List).map((e) => ImportRow.fromJson(Map<String, dynamic>.from(e as Map))).toList());
  }
  final String batchId;
  final int total, valid, invalid;
  final List<ImportRow> rows;
}

class ImportCommit {
  ImportCommit({required this.written, required this.skipped, required this.created, required this.reused, required this.rosterSize, required this.replayed});
  factory ImportCommit.fromJson(Map<String, dynamic> j) => ImportCommit(written: j['written'] as int, skipped: j['skipped'] as int, created: j['createdPlayers'] as int, reused: j['reusedPlayers'] as int, rosterSize: j['rosterSize'] as int, replayed: j['replayed'] == true);
  final int written, skipped, created, reused, rosterSize;
  final bool replayed;
  String get summary => 'Đã nhập $written cầu thủ (tạo mới $created, dùng lại $reused)${skipped > 0 ? ', bỏ qua $skipped dòng lỗi' : ''}. Danh sách nháp hiện có $rosterSize cầu thủ.${replayed ? ' (Lô này đã được nhập trước đó.)' : ''}';
}

abstract class RosterImportApi {
  Future<ImportPreview> preview(String csv, {String? fileName});
  Future<ImportCommit> commit(String batchId, String mode);
}

class DioRosterImportApi implements RosterImportApi {
  DioRosterImportApi(this.dio, this.registrationId);
  final Dio dio;
  final String registrationId;
  @override
  Future<ImportPreview> preview(String csv, {String? fileName}) async =>
      ImportPreview.fromJson(Map<String, dynamic>.from((await dio.post('registrations/$registrationId/roster-imports/preview', data: {'csv': csv, if (fileName != null) 'fileName': fileName})).data as Map));
  @override
  Future<ImportCommit> commit(String batchId, String mode) async =>
      ImportCommit.fromJson(Map<String, dynamic>.from((await dio.post('registrations/$registrationId/roster-imports/$batchId/commit', data: {'mode': mode})).data as Map));
}

/// Vietnamese message for failed import calls; falls back to the shared error mapping.
String importErrorMessage(DioException e) {
  final status = e.response?.statusCode;
  if (status == 413) return 'Tệp quá lớn (tối đa 64 KB, 100 cầu thủ).';
  final data = e.response?.data;
  if (data is Map) {
    switch (data['code']) {
      case 'IMPORT_HAS_INVALID_ROWS': return 'Còn ${(data['rows'] as List?)?.length ?? 'một số'} dòng lỗi nên chưa nhập gì. Sửa tệp hoặc chọn "Chỉ nhập dòng hợp lệ".';
      case 'NO_VALID_ROWS': return 'Tệp không có dòng hợp lệ để nhập.';
      case 'ROSTER_STALE': return 'Danh sách nháp đã thay đổi sau lần xem trước. Hãy xem trước lại.';
      case 'IMPORT_ALREADY_COMMITTED': return 'Lô này đã được nhập với chế độ khác.';
      case 'FILE_TOO_LARGE': return 'Tệp quá lớn (tối đa 64 KB, 100 cầu thủ).';
      case 'BINARY_CONTENT': return 'Chỉ nhận tệp văn bản CSV; tệp thực thi hoặc nhị phân bị từ chối.';
      case 'UNSUPPORTED_FILE_TYPE': return 'Chỉ nhận tệp .csv hoặc .txt.';
      case 'INVALID_CSV_HEADER': return 'Dòng tiêu đề không hợp lệ. Cần cột displayName (họ tên) và shirtNo (số áo); tùy chọn position, birthDate.';
      case 'TOO_MANY_ROWS': return 'Tệp có quá 100 dòng cầu thủ.';
      case 'EMPTY_FILE': return 'Tệp không có dòng cầu thủ nào.';
      case 'MALFORMED_CSV': return 'Tệp CSV bị lỗi dấu ngoặc kép.';
      case 'INVALID_ENCODING': return 'Tệp phải mã hóa UTF-8.';
      case 'IMPORT_RATE_LIMITED': return 'Bạn xem trước quá nhiều lần. Thử lại sau.';
    }
  }
  return apiMessage(e);
}

const _sample = 'displayName,shirtNo,position,birthDate\nNguyễn Văn An,9,FWD,2000-01-02\nTrần Bình,10,MID,2001-02-03';
const _modes = {'ALL_OR_NOTHING': 'Nhập nguyên lô (có dòng lỗi thì không ghi gì)', 'VALID_ONLY': 'Chỉ nhập các dòng hợp lệ'};

class RosterImportView extends StatefulWidget {
  const RosterImportView({super.key, required this.api, this.onCommitted});
  final RosterImportApi api;
  final VoidCallback? onCommitted;
  @override
  State<RosterImportView> createState() => _RosterImportViewState();
}

class _RosterImportViewState extends State<RosterImportView> {
  final _csv = TextEditingController();
  String? _fileName, _notice;
  String _mode = 'ALL_OR_NOTHING';
  ImportPreview? _preview;
  bool _busy = false, _done = false;

  @override
  void dispose() { _csv.dispose(); super.dispose(); }

  Future<void> _guard(Future<void> Function() action) async {
    setState(() { _busy = true; _notice = null; });
    try { await action(); } on DioException catch (e) { if (mounted) setState(() { _notice = importErrorMessage(e); }); }
    finally { if (mounted) setState(() { _busy = false; }); }
  }

  Future<void> _pick() async {
    final picked = await file_io.pickTextFile();
    if (picked == null || !mounted) return;
    setState(() { _csv.text = picked.text; _fileName = picked.name; _preview = null; _done = false; });
  }

  Future<void> _previewNow() => _guard(() async {
    final p = await widget.api.preview(_csv.text, fileName: _fileName);
    if (mounted) setState(() { _preview = p; _done = false; });
  });

  Future<void> _commitNow() => _guard(() async {
    final result = await widget.api.commit(_preview!.batchId, _mode);
    if (mounted) setState(() { _notice = result.summary; _done = true; });
    widget.onCommitted?.call();
  });

  @override
  Widget build(BuildContext context) {
    final p = _preview;
    final canCommit = p != null && !_done && !_busy && p.valid > 0 && (_mode == 'VALID_ONLY' || p.invalid == 0);
    return PageBody(maxWidth: 900, children: [
      if (_busy) const LinearProgressIndicator(),
      if (_notice != null) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Semantics(liveRegion: true, child: Text(_notice!, key: const Key('import-notice')))),
      Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Dán nội dung CSV hoặc chọn tệp. Cột bắt buộc: displayName (họ tên), shirtNo (số áo). Tùy chọn: position (GK/DEF/MID/FWD/FIELD), birthDate (YYYY-MM-DD hoặc DD/MM/YYYY). Phân tách bằng dấu , hoặc ;.', style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: Space.md),
      TextField(key: const Key('import-csv'), controller: _csv, minLines: 6, maxLines: 14, onChanged: (_) => setState(() { _preview = null; _done = false; }),
        style: const TextStyle(fontFamily: 'monospace', fontSize: 13), decoration: const InputDecoration(border: OutlineInputBorder(), filled: false, hintText: _sample)),
      const SizedBox(height: Space.md),
      Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
        if (file_io.canPickFiles) OutlinedButton(key: const Key('import-pick'), onPressed: _busy ? null : _pick, child: Text(_fileName == null ? 'Chọn tệp CSV' : 'Tệp: $_fileName')),
        FilledButton(key: const Key('import-preview'), onPressed: _busy || _csv.text.trim().isEmpty ? null : _previewNow, child: const Text('Xem trước')),
      ]),
      ]))),
      if (p != null) ...[
        const SizedBox(height: Space.lg),
        Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [StatusBadge('Tổng ${p.total} dòng', icon: Icons.table_rows_outlined), StatusBadge('Hợp lệ ${p.valid}', tone: BadgeTone.success, icon: Icons.check), StatusBadge('Lỗi ${p.invalid}', tone: p.invalid > 0 ? BadgeTone.danger : BadgeTone.neutral, icon: Icons.error_outline)]),
        const SizedBox(height: Space.md),
        for (final r in p.rows) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Card(key: Key('import-row-${r.line}'), child: ListTile(
          dense: true,
          leading: Icon(r.valid ? Icons.check_circle_outline : Icons.error_outline, color: r.valid ? AppColors.success : Theme.of(context).colorScheme.error),
          title: Text('Dòng ${r.line}: ${r.name ?? '—'} • số áo ${r.shirtNo ?? '—'}${r.position != null ? ' • ${positionLabels[r.position] ?? r.position}' : ''}${r.birthDate != null ? ' • sinh ${ymdLabel(r.birthDate)}' : ''}'),
          subtitle: (r.errors.isEmpty && r.warnings.isEmpty) ? Text(r.action == 'REUSE' ? 'Dùng lại cầu thủ đã có trong đội' : 'Sẽ tạo cầu thủ mới') : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final e in r.errors) Text('Lỗi: ${e.messageVi}', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            for (final w in r.warnings) Text('Cảnh báo: ${w.messageVi}', style: TextStyle(color: Theme.of(context).colorScheme.tertiary)),
          ]),
        ))),
        const SizedBox(height: Space.sm),
        RadioGroup<String>(groupValue: _mode, onChanged: (v) { if (!_busy && !_done && v != null) setState(() { _mode = v; }); },
          child: Column(children: [for (final m in _modes.entries) RadioListTile<String>(key: Key('import-mode-${m.key}'), value: m.key, title: Text(m.value), enabled: !_busy && !_done)])),
        if (_mode == 'ALL_OR_NOTHING' && p.invalid > 0) const Text('Có dòng lỗi: sửa tệp rồi xem trước lại, hoặc chọn "Chỉ nhập các dòng hợp lệ".'),
        const SizedBox(height: Space.md),
        FilledButton(key: const Key('import-commit'), onPressed: canCommit ? _commitNow : null, child: const Text('Nhập vào danh sách nháp')),
      ],
    ]);
  }
}

/// Route /registrations/:id/import
class RosterImportPage extends ConsumerStatefulWidget {
  const RosterImportPage({super.key, required this.registrationId});
  final String registrationId;
  @override
  ConsumerState<RosterImportPage> createState() => _RosterImportPageState();
}

class _RosterImportPageState extends ConsumerState<RosterImportPage> with ApiPage {
  bool _ready = false;
  @override
  void initState() { super.initState(); Future.microtask(() => run(() async { if (mounted) setState(() { _ready = true; }); })); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(maxWidth: 900, title: const Text('Nhập danh sách cầu thủ từ CSV'), leading: BackButton(onPressed: () => context.go('/registrations/${widget.registrationId}'))),
    body: !_ready
      ? PageBody(children: [if (busy) const LinearProgressIndicator(), if (notice != null) ErrorState(message: notice!)])
      : RosterImportView(api: DioRosterImportApi(auth.dio, widget.registrationId)),
  );
}
