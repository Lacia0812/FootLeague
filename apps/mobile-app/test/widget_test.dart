import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:footleague_mobile/health/health_page.dart';
import 'package:footleague_mobile/health/health_result.dart';
import 'package:footleague_mobile/health/health_service.dart';

void main() {
  testWidgets('hiển thị kết nối thành công', (tester) async {
    final service = _SequenceHealthService([const HealthResult.success()]);

    await tester.pumpWidget(
      MaterialApp(
        home: HealthPage(healthService: service, apiUrl: 'http://test:5080'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kết nối thành công'), findsOneWidget);
    expect(find.text('Sẵn sàng'), findsNWidgets(2));
  });

  testWidgets('cho phép thử lại sau lỗi kết nối', (tester) async {
    final service = _SequenceHealthService([
      const HealthResult(
        isSuccessful: false,
        isBackendReachable: false,
        isDatabaseHealthy: false,
        message: 'Không thể truy cập backend.',
      ),
      const HealthResult.success(),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: HealthPage(healthService: service, apiUrl: 'http://test:5080'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Không thể kết nối'), findsOneWidget);

    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();

    expect(find.text('Kết nối thành công'), findsOneWidget);
  });
}

class _SequenceHealthService implements HealthService {
  _SequenceHealthService(this.results);

  final List<HealthResult> results;
  int _index = 0;

  @override
  Future<HealthResult> check() async {
    final current = results[_index];
    if (_index < results.length - 1) {
      _index++;
    }
    return current;
  }
}
