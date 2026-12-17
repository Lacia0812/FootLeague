import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/auth/auth_repository.dart';
import '../config.dart';
import 'push_platform.dart';

final pushSessionProvider = Provider<PushSession>((ref) {
  final session = PushSession(ref.watch(authRepositoryProvider), ref.watch(pushPlatformProvider));
  ref.onDispose(session.dispose);
  return session;
});

/// Keeps the device registration in step with the signed-in account: the server ties a device to one login session, so every
/// sign-in (and every token rotation) registers again, and signing out drops the token. Registering sends nothing by itself:
/// each category stays off until the user turns it on.
class PushSession {
  PushSession(this._auth, this._platform);
  final AuthRepository _auth;
  final PushPlatform _platform;
  final _subs = <StreamSubscription<Object?>>[];
  Future<void> _queue = Future.value(); // register/forget must not overtake each other
  Object? _boundTo;
  bool _started = false;

  void start({required void Function(PushNote) onOpened, required void Function(PushNote) onForeground}) {
    if (_started) return;
    _started = true;
    _subs
      ..add(_platform.opened.listen(onOpened, onError: (_) {}))
      ..add(_platform.foreground.listen(onForeground, onError: (_) {}))
      ..add(_platform.tokenChanges.listen((_) => _enqueue(() async { await register(); }), onError: (_) {}));
    _auth.addListener(_sync);
    _sync();
  }

  void _sync() {
    final user = _auth.user?['id'];
    if (user == null && !_auth.signedOut) return; // offline start: the session is only unknown, keep the registration
    if (user != null && user == _boundTo) return;
    _boundTo = user;
    _enqueue(() async { if (user == null) { await _platform.forget(); } else { await register(); } });
  }

  void _enqueue(Future<void> Function() job) => _queue = _queue.then((_) => job()).catchError((Object _) {}); // best effort; in-app notifications do not depend on it

  /// Sends the token of this device to the server; false when permission or token is missing.
  Future<bool> register() async {
    if (_auth.user == null || await _platform.status() != PushStatus.granted) return false;
    final token = await _platform.token();
    if (token == null || _auth.user == null) return false;
    await _auth.dio.put('me/push-devices', data: {'platform': pushPlatformName(), 'token': token});
    return true;
  }

  @visibleForTesting
  Future<void> get idle => _queue;
  void dispose() { _auth.removeListener(_sync); for (final s in _subs) { s.cancel(); } }
}
