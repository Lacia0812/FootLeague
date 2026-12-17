import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/auth_repository.dart';
import 'assistant_models.dart';

/// Talks to /assistant through the shared Dio of AuthRepository, so the bearer token, refresh-on-401 and sign-out
/// behaviour follow the existing auth contract. No identity or permission is ever sent by the client.
class AssistantRepository {
  AssistantRepository(this.dio);
  final Dio dio;
  static const _timeout = Duration(seconds: 35); // server bounds the LLM call itself; this only guards a dead connection

  /// true = served, false = switched off (404), null = could not check.
  Future<bool?> available() async {
    try { await dio.get('assistant/status'); return true; }
    on DioException catch (e) { final code = e.response?.statusCode; return code == null ? null : code == 404 ? false : null; }
  }

  Future<AssistantReply> send({required String message, required String clientMessageId, String? conversationId, AssistantTopic? topic, CancelToken? cancel}) async {
    final r = await dio.post('assistant/messages', cancelToken: cancel, options: Options(receiveTimeout: _timeout, sendTimeout: _timeout),
      data: {'message': message, 'clientMessageId': clientMessageId, if (conversationId != null) 'conversationId': conversationId, if (topic != null) 'context': topic.toJson()});
    return AssistantReply.fromJson(Map<String, dynamic>.from(r.data as Map));
  }

  /// Best effort: drop this session's server memory (only meaningful when signed in).
  Future<void> clear() async { try { await dio.delete('assistant/conversations'); } catch (_) {} }
}

final assistantRepositoryProvider = Provider<AssistantRepository>((ref) => AssistantRepository(ref.watch(authRepositoryProvider).dio));

/// Probed once; entry points stay hidden unless the server confirms the assistant is on (no dead buttons).
final assistantAvailableProvider = FutureProvider<bool?>((ref) => ref.watch(assistantRepositoryProvider).available());

String newMessageId() {
  final r = Random.secure(); final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40; b[8] = (b[8] & 0x3f) | 0x80;
  String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
  final s = List.generate(16, h).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}
