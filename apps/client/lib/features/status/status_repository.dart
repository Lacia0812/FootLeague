import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/contracts/health_dto.dart';
import '../../core/network/api_client.dart';

class StatusRepository {
  const StatusRepository(this.client);
  final Dio client;

  Future<ReadinessDto> fetch() async {
    final response = await client.get<Map<String, dynamic>>('ready');
    return ReadinessDto.fromJson(response.data!);
  }
}

final statusRepositoryProvider = Provider((ref) => StatusRepository(ref.watch(apiClientProvider)));
final statusProvider = FutureProvider<ReadinessDto>(
  (ref) => ref.watch(statusRepositoryProvider).fetch(),
  retry: (_, _) => null,
);
