import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../config.dart';
import 'public_cache.dart';
import 'adapter.dart' if (dart.library.js_interop) 'adapter_web.dart';

final apiClientProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: apiBaseUrl().toString(),
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 5),
  ));
  configureAdapter(dio);
  dio.interceptors.add(PublicCache());
  ref.onDispose(() => dio.close(force: true));
  return dio;
});
