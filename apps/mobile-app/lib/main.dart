import 'ui/footleague_ui.dart';
import 'package:flutter/material.dart';

import 'leagues/api.dart';
import 'platform/platform_shell.dart';
import 'health/health_service.dart';

const apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://10.0.2.2:5080',
);

void main() {
  runApp(
    FootLeagueApp(
      healthService: HttpHealthService(baseUrl: apiBaseUrl),
      apiUrl: apiBaseUrl,
    ),
  );
}

class FootLeagueApp extends StatelessWidget {
  const FootLeagueApp({
    required this.healthService,
    required this.apiUrl,
    super.key,
  });

  final HealthService healthService;
  final String apiUrl;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FootLeague',
      debugShowCheckedModeBanner: false,
      theme: footLeagueTheme(),
      home: PlatformShell(LeagueApi(apiUrl), healthService),
    );
  }
}
