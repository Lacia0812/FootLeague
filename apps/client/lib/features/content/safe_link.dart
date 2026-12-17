import 'package:flutter/services.dart';
import '../../shared/external_link.dart' if (dart.library.js_interop) '../../shared/external_link_web.dart' as ext;

/// True on builds without a launcher plugin (Android today): the link is copied rather than opened.
bool get linkCopyOnly => !ext.canOpenExternal;

/// Client-side defence in depth (the server already validated and normalised the link): https only, a real host, no credentials, no controls.
bool isSafeExternalUrl(String? value) {
  if (value == null || value.isEmpty || value.length > 500 || RegExp(r'[\s\u0000-\u001f\u007f\\]').hasMatch(value)) return false;
  final uri = Uri.tryParse(value);
  return uri != null && uri.scheme == 'https' && uri.host.contains('.') && uri.userInfo.isEmpty && !uri.hasPort;
}

/// Opens a link safely and returns a message for the user. Without a launcher (Android build) the link is copied instead of being opened in-app.
Future<String> openSafely(String? url) async {
  if (!isSafeExternalUrl(url)) return 'Liên kết không hợp lệ nên không được mở.';
  if (ext.canOpenExternal && await ext.openExternal(url!)) return 'Đã mở liên kết ở thẻ mới.';
  await Clipboard.setData(ClipboardData(text: url!));
  return 'Đã sao chép liên kết; dán vào trình duyệt để mở.';
}
