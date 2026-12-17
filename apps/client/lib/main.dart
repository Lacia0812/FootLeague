import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'features/auth/action_link.dart' if (dart.library.js_interop) 'features/auth/action_link_web.dart';
import 'core/router/url_strategy.dart' if (dart.library.js_interop) 'core/router/url_strategy_web.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  captureActionLink();
  configureUrls();
  runApp(const ProviderScope(child: FootLeagueApp()));
}
