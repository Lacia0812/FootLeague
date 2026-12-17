import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/status/status_page.dart';
import 'package:footleague_client/core/contracts/health_dto.dart';
import 'package:footleague_client/features/status/status_repository.dart';

void main() {
  test('contract rejects unknown readiness/dependency values', () {
    expect(() => ReadinessDto.fromJson({'status': 'fake', 'dependencies': {'postgres': 'up', 'redis': 'up'}}), throwsFormatException);
    expect(() => ReadinessDto.fromJson({'status': 'ready', 'dependencies': {'postgres': 'up', 'redis': 'unknown'}}), throwsFormatException);
  });

  testWidgets('failed connection can recover through explicit retry', (tester) async {
    var calls = 0;
    await tester.pumpWidget(ProviderScope(overrides: [statusProvider.overrideWith((ref) async {
      if (++calls == 1) throw Exception('isolated test only');
      return const ReadinessDto(status: 'ready', dependencies: DependencyDto(postgres: 'up', redis: 'up'));
    })], child: const MaterialApp(home: StatusPage())));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('connection-error')), findsOneWidget);
    await tester.tap(find.text('Kiểm tra lại'));
    await tester.pumpAndSettle();
    expect(find.text('Hệ thống sẵn sàng'), findsOneWidget);
    expect(calls, 2);
  });
}
