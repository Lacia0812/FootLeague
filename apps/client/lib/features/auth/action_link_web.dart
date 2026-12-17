import 'package:web/web.dart' as web;

String _captured = '';

/// Called before runApp: the router may rewrite the URL before any page builds.
void captureActionLink() {
  if (_captured.isNotEmpty) return;
  _captured = Uri.base.fragment;
  if (_captured.isNotEmpty) web.window.history.replaceState(null, '', Uri.base.path);
}

Map<String, String> consumeActionLink() {
  final fragment = _captured;
  _captured = '';
  if (fragment.isEmpty) return {};
  try { return Uri.splitQueryString(fragment); } on FormatException { return {}; }
}
