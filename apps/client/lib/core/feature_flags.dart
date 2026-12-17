import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'network/api_client.dart';

/// Optional modules are switched off server-side (route answers 404). The client probes once so disabled modules are hidden
/// instead of showing dead buttons. Any non-404 answer (200/401/403) means the module exists; no answer means unknown.
/// No backend contract change.
class FeatureFlags {
  const FeatureFlags({this.bookingState, this.communityState});
  /// null = could not check (offline); otherwise whether the server serves the module.
  final bool? bookingState, communityState;
  bool get booking => bookingState == true;
  bool get community => communityState == true;
}

final featureFlagsProvider = FutureProvider<FeatureFlags>((ref) async {
  final dio = ref.watch(apiClientProvider);
  Future<bool?> probe(String path) async {
    try {
      await dio.get(path, queryParameters: {'pageSize': '1'});
      return true;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      return code == null ? null : code != 404;
    } catch (_) { return null; }
  }
  final r = await Future.wait([probe('public/venues'), probe('award-polls')]);
  return FeatureFlags(bookingState: r[0], communityState: r[1]);
});

/// Synchronous view used by widgets: hidden until the probe confirms the module is on.
FeatureFlags flagsOf(WidgetRef ref) => ref.watch(featureFlagsProvider).value ?? const FeatureFlags();
