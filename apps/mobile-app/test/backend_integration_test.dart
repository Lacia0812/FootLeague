import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/health/health_service.dart';

void main() {
  final apiUrl = Platform.environment['FOOTLEAGUE_API_URL'];

  test(
    'kết nối tới backend và PostgreSQL đang chạy',
    () async {
      final result = await HttpHealthService(baseUrl: apiUrl!).check();

      expect(result.isSuccessful, isTrue, reason: result.message);
      expect(result.isBackendReachable, isTrue);
      expect(result.isDatabaseHealthy, isTrue);
    },
    skip: apiUrl == null
        ? 'Đặt FOOTLEAGUE_API_URL để chạy kiểm thử tích hợp.'
        : false,
  );
}
