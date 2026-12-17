import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Read-only cache of PUBLIC GET responses with a timestamp, served only when the network fails. Private data and write commands are never cached
/// and nothing is ever replayed automatically.
class PublicCache extends Interceptor {
  static final ValueNotifier<DateTime?> servedFrom = ValueNotifier(null);
  static String _key(RequestOptions o) => 'pubcache:${o.uri}';
  /// EX-01: venue availability must never be replayed from a stale copy, so public/venues is excluded from the offline cache.
  @visibleForTesting
  static bool eligible(RequestOptions o) => o.method == 'GET' && o.path.startsWith('public/') && !o.path.startsWith('public/venues');
  static bool _eligible(RequestOptions o) => eligible(o);

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final o = response.requestOptions;
    if (_eligible(o) && response.statusCode == 200 && response.data is Map) {
      SharedPreferences.getInstance().then((p) => p.setString(_key(o), jsonEncode({'at': DateTime.now().toIso8601String(), 'data': response.data}))).catchError((_) => false);
      if (servedFrom.value != null) servedFrom.value = null;
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final o = err.requestOptions;
    final offline = err.type == DioExceptionType.connectionError || err.type == DioExceptionType.connectionTimeout || err.type == DioExceptionType.receiveTimeout;
    if (_eligible(o) && offline) {
      try {
        final raw = (await SharedPreferences.getInstance()).getString(_key(o));
        if (raw != null) {
          final m = jsonDecode(raw) as Map; final at = DateTime.parse(m['at'] as String);
          servedFrom.value = at;
          return handler.resolve(Response(requestOptions: o, statusCode: 200, data: m['data'], extra: {'cachedAt': at.toIso8601String()}));
        }
      } catch (_) { /* fall through to the real error */ }
    }
    handler.next(err);
  }
}
