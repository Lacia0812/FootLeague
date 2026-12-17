import 'dart:typed_data';

/// Platform adapter (stub for Android/VM). Web uses file_io_web.dart. No token, no web storage: only Blob download and a file input.
const bool canSaveFiles = false;
const bool canPickFiles = false;

/// Saves bytes as a downloaded file. Returns false when the platform cannot do it.
Future<bool> saveBytes(String name, Uint8List bytes, String mime) async => false;

/// Lets the user choose a local text/CSV file. Returns null when cancelled or unsupported.
Future<({String name, String text})?> pickTextFile() async => null;
