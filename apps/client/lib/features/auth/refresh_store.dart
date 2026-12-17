import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class RefreshStore {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    // iOS Keychain: readable after first unlock, bound to this device (not migrated by backup/iCloud).
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  Future<String?> read() => _storage.read(key: 'footleague.refresh');
  Future<void> write(String value) => _storage.write(key: 'footleague.refresh', value: value);
  Future<void> clear() => _storage.delete(key: 'footleague.refresh');
}
