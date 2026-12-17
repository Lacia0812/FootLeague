import 'package:flutter/foundation.dart';

Uri apiBaseUrl() {
  const configured = String.fromEnvironment('API_BASE_URL');
  final uri = configured.isNotEmpty
      ? Uri.parse(configured)
      : kIsWeb
          ? Uri.base.resolve('/api/v1/')
          : defaultTargetPlatform == TargetPlatform.iOS
              ? Uri.parse('http://localhost:3000/api/v1/') // iOS simulator shares the host loopback
              : Uri.parse('http://10.0.2.2:3000/api/v1/'); // Android emulator host alias
  final local = ['localhost', '127.0.0.1', '10.0.2.2'].contains(uri.host);
  if (!uri.hasAuthority || uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment ||
      (!['http', 'https'].contains(uri.scheme)) ||
      (uri.scheme != 'https' && (!local || (!kIsWeb && kReleaseMode)))) {
    throw StateError('API_BASE_URL requires HTTPS; local HTTP is for development only.');
  }
  return uri.replace(path: uri.path.endsWith('/') ? uri.path : '${uri.path}/');
}

/// Human-readable device label sent at login (session list).
String deviceLabel() => kIsWeb ? 'Web' : defaultTargetPlatform == TargetPlatform.iOS ? 'iOS' : 'Android';

/// Platform value of the push-device API (WEB, ANDROID or IOS).
String pushPlatformName() => kIsWeb ? 'WEB' : defaultTargetPlatform == TargetPlatform.iOS ? 'IOS' : 'ANDROID';
