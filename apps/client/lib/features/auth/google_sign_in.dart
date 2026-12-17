import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/api_client.dart';
import '../../shared/ui/ui.dart';
import 'google_button.dart' if (dart.library.js_interop) 'google_button_web.dart';

/// P22.27: asked once; after a failure (offline) the next visit to the sign-in page asks again. The server says whether Google sign-in is on and for which (public) client id, so web and app need no rebuild. null = no button.
final googleClientIdProvider = FutureProvider<String?>((ref) async {
  final data = (await ref.watch(apiClientProvider).get('auth/providers')).data; return data is Map ? data['google'] as String? : null;
}, retry: (_, _) => null);

/// "hoặc" line and the Google button under the email form; takes no room while Google sign-in is off.
class GoogleSignInSection extends ConsumerWidget {
  const GoogleSignInSection({super.key, required this.busy, required this.onCredential, required this.onError});
  final bool busy;
  /// Receives Google's ID token. Hand it to the API only; never log or store it.
  final ValueChanged<String> onCredential;
  final ValueChanged<String> onError;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(googleClientIdProvider).value;
    if (id == null || !googleButtonSupported) return const SizedBox.shrink();
    final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: Space.lg),
      Row(children: [const Expanded(child: Divider()), Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md), child: Text('hoặc', style: TextStyle(color: c.onSurfaceVariant))), const Expanded(child: Divider())]),
      const SizedBox(height: Space.lg),
      GoogleButton(clientId: id, busy: busy, onCredential: onCredential, onError: onError),
    ]);
  }
}
