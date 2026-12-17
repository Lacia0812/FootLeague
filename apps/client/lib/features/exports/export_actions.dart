import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/file_io.dart' if (dart.library.js_interop) '../../shared/file_io_web.dart' as file_io;
import '../auth/auth_repository.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;

String exportFileName(String kind, String format, DateTime now) {
  final d = '${now.year.toString().padLeft(4, '0')}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
  return 'footleague-$kind-$d.$format';
}

/// The API answers errors as JSON even for byte downloads; decode it so apiMessage can show a Vietnamese message.
String exportErrorMessage(DioException e) {
  final data = e.response?.data;
  if (data is List<int>) {
    try {
      final decoded = jsonDecode(utf8.decode(data));
      return apiMessage(DioException(requestOptions: e.requestOptions, response: Response(requestOptions: e.requestOptions, statusCode: e.response?.statusCode, data: decoded), type: e.type));
    } catch (_) { /* not JSON */ }
  }
  if (e.response?.statusCode == 403) return 'Bạn không có quyền xuất dữ liệu này.';
  return apiMessage(e);
}

/// Downloads an export and hands it to the platform. Web: Blob download. Android: CSV text is copied (no file plugin is bundled), PDF is not supported yet.
Future<String> downloadExport(Dio dio, String path, String format, String kind, {Map<String, dynamic>? query}) async {
  try {
    final res = await dio.get<List<int>>(path, queryParameters: {...?query, 'format': format}, options: Options(responseType: ResponseType.bytes));
    final bytes = Uint8List.fromList(res.data ?? const []);
    final name = exportFileName(kind, format, DateTime.now());
    if (file_io.canSaveFiles) {
      await file_io.saveBytes(name, bytes, format == 'pdf' ? 'application/pdf' : 'text/csv;charset=utf-8');
      return 'Đã tải $name';
    }
    if (format == 'csv') {
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.startsWith('﻿')) text = text.substring(1);
      await Clipboard.setData(ClipboardData(text: text));
      return 'Thiết bị chưa hỗ trợ lưu tệp: đã sao chép nội dung CSV vào bộ nhớ tạm.';
    }
    return 'Chưa hỗ trợ lưu tệp trên thiết bị này. Hãy xuất PDF từ bản Web.';
  } on DioException catch (e) { return exportErrorMessage(e); }
}

/// A labelled CSV / PDF button pair. Permissions are enforced by the server; a refused export shows a message.
class ExportButtons extends ConsumerWidget {
  const ExportButtons({super.key, required this.label, required this.path, required this.kind, this.query});
  final String label, path, kind;
  final Map<String, dynamic>? query;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> go(String format) async {
      final messenger = ScaffoldMessenger.of(context);
      final message = await downloadExport(ref.read(authRepositoryProvider).dio, path, format, kind, query: query);
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label), const SizedBox(width: 4),
      TextButton(key: Key('export-$kind-csv'), onPressed: () => go('csv'), child: const Text('CSV')),
      TextButton(key: Key('export-$kind-pdf'), onPressed: () => go('pdf'), child: const Text('PDF')),
    ]);
  }
}
