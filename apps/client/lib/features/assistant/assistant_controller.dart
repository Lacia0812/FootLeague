import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/auth_repository.dart';
import 'assistant_models.dart';
import 'assistant_repository.dart';

/// Why a request produced no reply; each maps to a Vietnamese message and the actions the UI offers.
enum AssistantProblem { network, stopped, session, disabled, limit, busy, conflict, invalid, server }

const problemText = {
  AssistantProblem.network: 'Không kết nối được tới máy chủ. Kiểm tra mạng rồi thử lại.',
  AssistantProblem.stopped: 'Đã dừng chờ câu trả lời.',
  AssistantProblem.session: 'Phiên đăng nhập đã hết. Hãy đăng nhập lại để hỏi tiếp.',
  AssistantProblem.disabled: 'Trợ lý hiện không khả dụng.',
  AssistantProblem.limit: 'Bạn đã hỏi quá nhiều trong thời gian ngắn. Hãy thử lại sau ít phút.',
  AssistantProblem.busy: 'Câu hỏi trước vẫn đang được xử lý. Hãy đợi giây lát.',
  AssistantProblem.conflict: 'Yêu cầu trùng mã nhưng khác nội dung. Hãy gửi lại câu hỏi.',
  AssistantProblem.invalid: 'Câu hỏi chưa hợp lệ (tối đa 500 ký tự).',
  AssistantProblem.server: 'Dịch vụ trợ lý tạm lỗi. Hãy thử lại sau.',
};

@immutable
class ChatEntry {
  const ChatEntry.user(this.text) : fromUser = true, reply = null, problem = null;
  const ChatEntry.reply(AssistantReply this.reply) : fromUser = false, text = '', problem = null;
  const ChatEntry.problem(AssistantProblem this.problem) : fromUser = false, text = '', reply = null;
  final bool fromUser; final String text; final AssistantReply? reply; final AssistantProblem? problem;
}

@immutable
class AssistantState {
  const AssistantState({this.topic, this.entries = const [], this.sending = false, this.conversationId, this.docked = false});
  final AssistantTopic? topic; final List<ChatEntry> entries; final bool sending; final String? conversationId;
  /// Wide screens: the side panel is open next to the content.
  final bool docked;
  String? get lastQuestion { for (final e in entries.reversed) { if (e.fromUser) return e.text; } return null; }
  AssistantState copyWith({AssistantTopic? topic, bool clearTopic = false, List<ChatEntry>? entries, bool? sending, String? conversationId, bool clearConversation = false, bool? docked}) => AssistantState(
    topic: clearTopic ? null : topic ?? this.topic, entries: entries ?? this.entries, sending: sending ?? this.sending,
    conversationId: clearConversation ? null : conversationId ?? this.conversationId, docked: docked ?? this.docked);
}

/// One conversation shared by the side panel (wide) and the conversation page (narrow), so switching layout keeps it.
class AssistantController extends Notifier<AssistantState> {
  int _seq = 0; CancelToken? _cancel; Object? _userId;

  @override
  AssistantState build() {
    final auth = ref.watch(authRepositoryProvider);
    _userId = auth.user?['id'];
    void onAuth() {
      // Sign-out or another account: private answers must not stay in memory.
      if (auth.user?['id'] != _userId) { _userId = auth.user?['id']; _abort(); state = AssistantState(docked: state.docked); }
    }
    auth.addListener(onAuth);
    ref.onDispose(() { auth.removeListener(onAuth); _abort(); });
    return const AssistantState();
  }

  void _abort() { _seq++; _cancel?.cancel('reset'); _cancel = null; }

  /// Opens the assistant on a topic. A different topic starts a fresh conversation and ignores late replies of the old one.
  void open(AssistantTopic? topic, {bool docked = false}) {
    if (topic?.key != state.topic?.key) { _abort(); state = AssistantState(topic: topic, docked: docked); }
    else { state = state.copyWith(docked: docked); }
  }
  void close() => state = state.copyWith(docked: false);

  Future<void> ask(String text, {AssistantTopic? topic}) async {
    final message = text.trim();
    if (message.isEmpty || state.sending) return;
    if (topic != null && topic.key != state.topic?.key) state = state.copyWith(topic: topic);
    final seq = ++_seq; final cancel = _cancel = CancelToken(); final askedTopic = state.topic;
    state = state.copyWith(entries: [...state.entries, ChatEntry.user(message)], sending: true);
    try {
      final reply = await ref.read(assistantRepositoryProvider).send(message: message, clientMessageId: newMessageId(), conversationId: state.conversationId, topic: askedTopic, cancel: cancel);
      if (seq != _seq || askedTopic?.key != state.topic?.key) return; // late answer for an old topic: dropped
      // Guests keep no server memory: carry the topic the server resolved into the next question.
      final next = state.topic ?? reply.topic;
      state = state.copyWith(entries: [...state.entries, ChatEntry.reply(reply)], sending: false, conversationId: reply.conversationId, topic: next);
    } on DioException catch (e) {
      if (seq != _seq) return;
      state = state.copyWith(entries: [...state.entries, ChatEntry.problem(_problemOf(e))], sending: false);
    } catch (_) {
      if (seq != _seq) return;
      state = state.copyWith(entries: [...state.entries, const ChatEntry.problem(AssistantProblem.server)], sending: false);
    }
  }

  static AssistantProblem _problemOf(DioException e) {
    if (CancelToken.isCancel(e)) return AssistantProblem.stopped;
    final data = e.response?.data;
    if (data is Map) {
      if (data['code'] == 'ASSISTANT_BUSY') return AssistantProblem.busy;
      if (data['code'] == 'IDEMPOTENCY_CONFLICT') return AssistantProblem.conflict;
    }
    switch (e.response?.statusCode) {
      case null: return AssistantProblem.network;
      case 401: return AssistantProblem.session;
      case 404: return AssistantProblem.disabled;
      case 429: return AssistantProblem.limit;
      case 409: return AssistantProblem.busy;
      case 400: case 422: return AssistantProblem.invalid;
      default: return AssistantProblem.server;
    }
  }

  void stop() { if (!state.sending) return; _cancel?.cancel('stop'); }

  Future<void> retry() async { final q = state.lastQuestion; if (q != null && !state.sending) await ask(q); }

  /// Clarification chosen: same question again, now with the option's server-validated context.
  Future<void> choose(AssistantOption option) async {
    final q = state.lastQuestion; if (q == null || state.sending) return;
    state = state.copyWith(topic: option.topic);
    await ask(q);
  }

  /// "Bắt đầu lại": new conversation, server memory of this session dropped.
  Future<void> restart({bool clearTopic = false}) async {
    _abort();
    state = AssistantState(topic: clearTopic ? null : state.topic, docked: state.docked);
    if (ref.read(authRepositoryProvider).user != null) await ref.read(assistantRepositoryProvider).clear();
  }
}

final assistantProvider = NotifierProvider<AssistantController, AssistantState>(AssistantController.new);
