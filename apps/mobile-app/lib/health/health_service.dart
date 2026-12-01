import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'health_result.dart';

abstract interface class HealthService {
  Future<HealthResult> check();
}

class HttpHealthService implements HealthService {
  HttpHealthService({
    required String baseUrl,
    this.requestTimeout = const Duration(seconds: 8),
  }) : baseUrl = baseUrl.replaceFirst(RegExp(r'/+$'), '');

  final String baseUrl;
  final Duration requestTimeout;

  @override
  Future<HealthResult> check() async {
    final client = HttpClient()..connectionTimeout = requestTimeout;

    try {
      final request = await client.getUrl(Uri.parse('$baseUrl/health'));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');

      final response = await request.close().timeout(requestTimeout);
      final body = await response.transform(utf8.decoder).join();
      final payload = jsonDecode(body) as Map<String, dynamic>;
      final overallStatus = payload['status'] as String?;
      final checks = payload['checks'] as List<dynamic>? ?? const [];
      final databaseStatus = checks
          .whereType<Map<String, dynamic>>()
          .where((check) => check['name'] == 'postgresql')
          .map((check) => check['status'] as String?)
          .firstOrNull;

      if (response.statusCode == HttpStatus.ok &&
          overallStatus == 'Healthy' &&
          databaseStatus == 'Healthy') {
        return const HealthResult.success();
      }

      return const HealthResult(
        isSuccessful: false,
        isBackendReachable: true,
        isDatabaseHealthy: false,
        message:
            'Backend đang chạy nhưng PostgreSQL chưa sẵn sàng. '
            'Hãy kiểm tra container và chuỗi kết nối.',
      );
    } on TimeoutException {
      return const HealthResult(
        isSuccessful: false,
        isBackendReachable: false,
        isDatabaseHealthy: false,
        message: 'Kết nối quá thời gian. Hãy kiểm tra backend và địa chỉ API.',
      );
    } on SocketException {
      return const HealthResult(
        isSuccessful: false,
        isBackendReachable: false,
        isDatabaseHealthy: false,
        message:
            'Không thể truy cập backend. Hãy kiểm tra backend, mạng và địa chỉ API.',
      );
    } on FormatException {
      return const HealthResult(
        isSuccessful: false,
        isBackendReachable: true,
        isDatabaseHealthy: false,
        message: 'Backend trả về dữ liệu kiểm tra không đúng định dạng.',
      );
    } finally {
      client.close(force: true);
    }
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
