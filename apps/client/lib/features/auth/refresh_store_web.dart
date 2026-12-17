// Web refresh belongs exclusively to the server's HttpOnly cookie.
class RefreshStore {
  Future<String?> read() async => null;
  Future<void> write(String value) async {}
  Future<void> clear() async {}
}
