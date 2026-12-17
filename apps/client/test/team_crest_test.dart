import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/shared/ui/team_crest.dart';

void main() {
  test('every bundled crest exists', () {
    expect(TeamCrest.logos.length, 20);
    for (final f in TeamCrest.logos.values) { expect(File('assets/teams/$f.png').existsSync() && File('assets/teams/small/$f.png').existsSync(), isTrue, reason: f); }
  });
  testWidgets('known club shows its crest, other names keep their initials', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Row(children: [TeamCrest(name: 'Arsenal'), TeamCrest(name: 'Đội Phú Lợi')])));
    expect(find.byType(Image), findsOneWidget); expect(find.text('ĐL'), findsOneWidget);
  });
}
