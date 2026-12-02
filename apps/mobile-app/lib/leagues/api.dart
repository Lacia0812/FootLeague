import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef Json = Map<String, dynamic>;

class ApiError implements Exception {
  ApiError(this.message, {this.fields = const {}, this.status = 0});
  final String message;
  final Map<String, String> fields;
  final int status;
  @override
  String toString() => message;
}

class LeagueApi {
  LeagueApi(this.baseUrl);
  final String baseUrl;
  String? token;

  Future<dynamic> request(String path, [Json? data]) async {
    final client = HttpClient();
    try {
      return await _send(
        client,
        path,
        data,
      ).timeout(const Duration(seconds: 10));
    } on IOException {
      throw ApiError('Mất kết nối. Hãy kiểm tra mạng và thử lại.');
    } on TimeoutException {
      throw ApiError('Máy chủ chưa phản hồi. Hãy kiểm tra lại danh sách giải.');
    } on FormatException {
      throw ApiError('Phản hồi của máy chủ không hợp lệ.');
    } finally {
      client.close(force: true);
    }
  }

  Future<dynamic> _send(HttpClient client, String path, Json? data) async {
    final req = await client.openUrl(
      data == null ? 'GET' : 'POST',
      Uri.parse('$baseUrl$path'),
    );
    if (token != null) req.headers.set('Authorization', 'Bearer $token');
    if (data != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(data)));
    }
    final res = await req.close();
    final body = await utf8.decoder.bind(res).join();
    if (res.statusCode == 401) {
      throw ApiError(
        path == '/auth/login'
            ? 'Email hoặc mật khẩu chưa đúng.'
            : 'Phiên đã hết hạn. Vui lòng đăng nhập lại.',
        status: 401,
      );
    }
    if (res.statusCode == 403) {
      throw ApiError('Tài khoản thiếu quyền thực hiện thao tác này.');
    }
    if ((res.statusCode == 400 || res.statusCode == 409) && body.isNotEmpty) {
      final errors = jsonDecode(body)['errors'] as Map?;
      throw ApiError(
        'Kiểm tra lại các trường bên dưới.',
        fields: {
          for (final e in (errors ?? {}).entries)
            e.key.toString(): (e.value as List).join(' '),
        },
      );
    }
    if (res.statusCode >= 300) {
      throw ApiError('Máy chủ báo lỗi HTTP ${res.statusCode}.');
    }
    return jsonDecode(body);
  }
}
