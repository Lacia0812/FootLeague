import 'package:web/web.dart' as web;

const bool canOpenExternal = true;

/// New tab with noopener/noreferrer so the target page can never reach window.opener or see this app's URL.
Future<bool> openExternal(String url) async {
  web.window.open(url, '_blank', 'noopener,noreferrer');
  return true;
}
