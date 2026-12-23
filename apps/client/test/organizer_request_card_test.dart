import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_client/features/auth/organizer_request_card.dart';

/// Shows the card for one build, then removes it in the same frame (what a lazy list does on a phone).
class _Flash extends StatefulWidget {
  const _Flash();
  @override
  State<_Flash> createState() => _FlashState();
}

class _FlashState extends State<_Flash> {
  bool _show = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      setState(() => _show = false);
      final binding = WidgetsBinding.instance;
      binding.buildOwner!..buildScope(binding.rootElement!)..finalizeTree(); // disposed before the card's own microtask
    });
  }
  @override
  Widget build(BuildContext context) => _show ? const OrganizerRequestCard(isOrganizer: false) : const SizedBox();
}

void main() {
  testWidgets('a card dropped before its first load does not throw', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: Scaffold(body: _Flash()))));
    await tester.pump();
    expect(find.byType(OrganizerRequestCard), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
