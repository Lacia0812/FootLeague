/// Platform adapter (stub for Android/VM): no launcher plugin is bundled, so callers fall back to copying the link. Web uses external_link_web.dart.
const bool canOpenExternal = false;

/// Opens an already validated https URL outside the app. Returns false when the platform cannot do it.
Future<bool> openExternal(String url) async => false;
