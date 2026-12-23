import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config.dart';
import '../../core/network/api_client.dart';
import 'refresh_store.dart' if (dart.library.js_interop) 'refresh_store_web.dart';

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final repository = AuthRepository(ref.watch(apiClientProvider));
  ref.onDispose(repository.dispose);
  return repository;
});

/// The server refused the session (expired/revoked refresh, CSRF) as opposed to a transient failure (offline, 429, 5xx).
bool sessionRejected(Object e) => e is DioException && const {401, 403}.contains(e.response?.statusCode);

class AuthRepository extends ChangeNotifier {
  AuthRepository(this.dio) {
    _interceptor = InterceptorsWrapper(onRequest: (options, handler) {
      if (_access != null && !options.path.startsWith('auth/')) {
        options.headers['Authorization'] = 'Bearer $_access';
      }
      handler.next(options);
    }, onError: (error, handler) async {
      final request = error.requestOptions;
      if (error.response?.statusCode == 401 && !request.path.startsWith('auth/') && request.extra['retried'] != true) {
        try {
          await refresh();
        } catch (e) {
          // Only a refused refresh signs the user out; offline, 429 or 5xx keep the tokens for a later retry (review 12/12/2026).
          if (sessionRejected(e)) await _clear();
          return handler.next(error);
        }
        // P22.46: the retried request's own failure (e.g. a business 403) goes to the page as is and never ends the session.
        request.extra['retried'] = true;
        request.headers['Authorization'] = 'Bearer $_access';
        try {
          return handler.resolve(await dio.fetch(request));
        } on DioException catch (e) {
          return handler.next(e);
        }
      }
      handler.next(error);
    });
    dio.interceptors.add(_interceptor);
  }
  final Dio dio;
  final _store = RefreshStore();
  late final Interceptor _interceptor;
  String? _access;
  String? _csrf;
  Map<String, dynamic>? user;
  /// P22.26: own profile photo (PNG), kept in memory only and dropped on sign-out.
  Uint8List? avatar;
  String? _avatarVersion;
  String? get accessToken => _access;
  /// Known to be signed out, as opposed to "could not restore the session yet" (offline start).
  bool get signedOut => _restored && user == null;
  Future<void>? _refreshing;
  bool _restored = false;
  Future<void>? _restoring; // concurrent callers (shell + page) must wait for the same restore, not read a half-restored user

  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) async =>
      Map<String, dynamic>.from((await dio.post(path, data: body)).data as Map);
  Object? _restoreError;
  /// For pages that need an account: true when signed in, false when really signed out. A transient failure (offline, 429, 5xx) is thrown
  /// so the page says so; it must not look like a sign-out (P23.11).
  Future<bool> requireUser() async {
    await restore();
    if (user != null) return true;
    if (_restoreError case final Object error?) throw error;
    return false;
  }
  Future<void> restore() {
    if (_restored) return _restoring ?? Future<void>.value();
    _restored = true;
    return _restoring = () async {
      _restoreError = null;
      try { await refresh(); await loadUser(); } on DioException catch (e) {
        if (sessionRejected(e)) { await _clear(); } else { _restoreError = e; _restored = false; _restoring = null; } // transient: keep the stored session, try again on the next restore()
      }
    }();
  }
  Future<void> login(String email, String password) async => _open(await post('auth/login', {'email': email, 'password': password, 'deviceLabel': deviceLabel()}));
  /// P22.27: [credential] is Google's ID token; the server checks it and answers with an ordinary FootLeague session.
  Future<void> loginWithGoogle(String credential) async => _open(await post('auth/google', {'credential': credential, 'deviceLabel': deviceLabel()}));
  Future<void> _open(Map<String, dynamic> result) async {
    _access = result['accessToken'] as String;
    _csrf = result['csrfToken'] as String?;
    if (!kIsWeb) await _store.write(result['refreshToken'] as String);
    _restored = true; _restoring = null; _restoreError = null;
    await loadUser();
  }
  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() { _refreshing = null; });
  Future<void> _refresh() async {
    Map<String, dynamic> result;
    if (kIsWeb) {
      _csrf ??= (await post('auth/csrf', {}))['csrfToken'] as String;
      result = Map<String, dynamic>.from((await dio.post('auth/refresh', data: {}, options: Options(headers: {'X-CSRF-Token': _csrf}))).data as Map);
    } else {
      final refreshToken = await _store.read();
      if (refreshToken == null) {
        final ro = RequestOptions(path: 'auth/refresh');
        throw DioException(requestOptions: ro, response: Response(requestOptions: ro, statusCode: 401), message: 'Sign in');
      }
      result = await post('auth/refresh', {'refreshToken': refreshToken});
      await _store.write(result['refreshToken'] as String);
    }
    _access = result['accessToken'] as String;
  }
  Future<void> loadUser() async {
    user = Map<String, dynamic>.from((await dio.get('me')).data as Map);
    notifyListeners();
    final version = user!['avatarVersion'] as String?;
    if (version == _avatarVersion) return;
    if (version == null) { avatar = null; _avatarVersion = null; notifyListeners(); return; }
    // A photo that cannot be loaded never blocks the session: the initials stay.
    final owner = user!['id'];
    try {
      final bytes = Uint8List.fromList((await dio.get<List<int>>('me/avatar', options: Options(responseType: ResponseType.bytes))).data!);
      if (user?['id'] == owner) { avatar = bytes; _avatarVersion = version; notifyListeners(); }
    } on DioException { /* keep the initials */ }
  }
  Future<void> rename(String name) async {
    await dio.patch('me', data: {'displayName': name, 'expectedVersion': user!['version']});
    await loadUser();
  }
  Future<void> setAvatar(Uint8List png) async {
    final result = (await dio.put('me/avatar', data: png, options: Options(contentType: 'image/png'))).data as Map;
    avatar = png; _avatarVersion = user!['avatarVersion'] = result['avatarVersion'] as String?; notifyListeners();
  }
  Future<void> removeAvatar() async {
    await dio.delete('me/avatar'); avatar = null; _avatarVersion = user!['avatarVersion'] = null; notifyListeners();
  }
  Future<void> logout({bool all = false}) async {
    try {
      if (_access == null) await refresh();
      try {
        await dio.post('auth/logout', data: {'all': all}, options: Options(headers: {'Authorization': 'Bearer $_access'}));
      } on DioException catch (error) {
        if (error.response?.statusCode != 401) rethrow;
        await refresh();
        await dio.post('auth/logout', data: {'all': all}, options: Options(headers: {'Authorization': 'Bearer $_access'}));
      }
    } on DioException catch (error) {
      if (error.response?.statusCode != 401) rethrow;
    } finally { await _clear(); }
  }
  Future<void> _clear() async {
    _access = null; _csrf = null; user = null; avatar = null; _avatarVersion = null;
    await _store.clear(); notifyListeners();
  }
  @override
  void dispose() { dio.interceptors.remove(_interceptor); super.dispose(); }
}
