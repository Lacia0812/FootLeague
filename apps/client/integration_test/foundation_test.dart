import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:footleague_client/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('real API readiness and retry', (tester) async {
    app.main();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(seconds: 1));
      if (find.text('Hệ thống sẵn sàng').evaluate().isNotEmpty) break;
    }
    expect(find.byKey(const Key('connection-status')), findsOneWidget);
    expect(find.text('Hệ thống sẵn sàng'), findsOneWidget);
    await tester.tap(find.text('Kiểm tra lại'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Hệ thống sẵn sàng'), findsOneWidget);
  });
}
