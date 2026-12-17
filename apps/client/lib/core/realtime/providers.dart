import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import '../../features/auth/auth_repository.dart';
import 'live_sync.dart';

/// One socket per app session. The token is read at connect time; after logout the socket is dropped so private rooms are left.
final liveSyncProvider = Provider<LiveSync>((ref) {
  final auth = ref.watch(authRepositoryProvider);
  final sync = LiveSync(token: () => auth.accessToken)..connect();
  ref.onDispose(sync.dispose);
  return sync;
});

final unreadProvider = StateProvider<int>((ref) => 0);
