import 'dart:async';
import 'package:footleague_client/shared/ui/motion.dart';

/// Endless decorative loops would keep pumpAndSettle waiting forever.
Future<void> testExecutable(FutureOr<void> Function() testMain) async { Motion.ambient = false; await testMain(); }
