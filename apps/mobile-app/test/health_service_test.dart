import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/health/health_service.dart';

void main() {
  test('đọc trạng thái healthy từ endpoint thật', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'status': 'Healthy',
          'checks': [
            {'name': 'postgresql', 'status': 'Healthy'},
          ],
        }),
      );
      await request.response.close();
    });

    final service = HttpHealthService(
      baseUrl: 'http://127.0.0.1:${server.port}',
    );

    final result = await service.check();
    await server.close(force: true);

    expect(result.isSuccessful, isTrue);
    expect(result.isDatabaseHealthy, isTrue);
  });

  test('trả lỗi dễ hiểu khi backend không truy cập được', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = server.port;
    await server.close(force: true);

    final service = HttpHealthService(
      baseUrl: 'http://127.0.0.1:$closedPort',
      requestTimeout: const Duration(seconds: 1),
    );

    final result = await service.check();

    expect(result.isSuccessful, isFalse);
    expect(result.isBackendReachable, isFalse);
    expect(result.message, contains('Không thể truy cập backend'));
  });
}
