import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'push_unsupported.dart' if (dart.library.io) 'push_fcm.dart';

enum PushStatus { unsupported, denied, undetermined, granted }

/// Text of a push plus the routing data the server attached (eventType, targetType, targetId, slug, notificationId).
typedef PushNote = ({String title, String body, Map<String, String> data});

/// Platform seam for push. Web, iOS and Android builds without a Firebase config are "unsupported" and never pretend to register a device.
abstract class PushPlatform {
  Future<PushStatus> status();
  /// Asks the OS for permission.
  Future<PushStatus> enable();
  /// Opaque device token; null when push cannot work here. Never log it.
  Future<String?> token();
  /// Drops the device token (sign-out), so a signed-out phone stops receiving even when the server could not be told.
  Future<void> forget();
  Stream<String> get tokenChanges;
  /// Arrived while the app is in front (Android shows nothing by itself then).
  Stream<PushNote> get foreground;
  /// Taps on a system notification, including the one that launched the app.
  Stream<PushNote> get opened;
}

class UnsupportedPushPlatform implements PushPlatform {
  const UnsupportedPushPlatform();
  @override
  Future<PushStatus> status() async => PushStatus.unsupported;
  @override
  Future<PushStatus> enable() async => PushStatus.unsupported;
  @override
  Future<String?> token() async => null;
  @override
  Future<void> forget() async {}
  @override
  Stream<String> get tokenChanges => const Stream.empty();
  @override
  Stream<PushNote> get foreground => const Stream.empty();
  @override
  Stream<PushNote> get opened => const Stream.empty();
}

final pushPlatformProvider = Provider<PushPlatform>((_) => createPushPlatform());
