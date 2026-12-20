/// P21 assistant DTOs (contract: packages/contracts/openapi.json → /assistant/messages, inline schemas).
/// Parsed defensively: unknown kinds are kept as text, routes outside the allow-list are dropped (the server builds them
/// from validated ids; the client never opens anything the model could have written).
library;

final _routeAllow = RegExp(r'^/(seasons(/[a-z0-9-]{3,80}(/standings)?)?|matches/[0-9a-f-]{36}|venues|dashboard|follows|manage(/[0-9a-f-]{36}(/(results|schedule|registrations))?)?|teams|schedule|admin(/audit)?|lineups/[0-9a-f-]{36}/[0-9a-f-]{36})$');
bool isAllowedRoute(String? route) => route != null && _routeAllow.hasMatch(route);

String? _s(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _i(Object? v) => v is int ? v : null;

class AssistantTopic {
  const AssistantTopic({this.seasonSlug, this.matchId, this.teamId, required this.label});
  final String? seasonSlug, matchId, teamId;
  /// What the user sees: "Premier League 2026/27", "Trận Arsenal – Chelsea".
  final String label;
  String get key => '${seasonSlug ?? ''}|${matchId ?? ''}|${teamId ?? ''}';
  Map<String, dynamic> toJson() => {if (seasonSlug != null) 'seasonSlug': seasonSlug, if (matchId != null) 'matchId': matchId, if (teamId != null) 'teamId': teamId};
  static AssistantTopic? fromJson(Object? json, {String? label}) {
    if (json is! Map) return null;
    final t = AssistantTopic(seasonSlug: _s(json['seasonSlug']), matchId: _s(json['matchId']), teamId: _s(json['teamId']),
      label: label ?? _s(json['teamName']) ?? _s(json['seasonName']) ?? 'Câu hỏi chung');
    return t.seasonSlug == null && t.matchId == null && t.teamId == null ? null : t;
  }
}

class AssistantSource {
  const AssistantSource({required this.kind, required this.label, required this.route, this.revision, this.versionNo, this.updatedAt, this.official, this.timezone});
  final String kind, label, route; final int? revision, versionNo; final DateTime? updatedAt; final bool? official; final String? timezone;
  static AssistantSource? fromJson(Object? j) {
    if (j is! Map || !isAllowedRoute(_s(j['route'])) || _s(j['label']) == null) return null;
    return AssistantSource(kind: _s(j['kind']) ?? 'SOURCE', label: j['label'] as String, route: j['route'] as String, revision: _i(j['revision']), versionNo: _i(j['versionNo']),
      updatedAt: DateTime.tryParse(_s(j['updatedAt']) ?? ''), official: j['official'] is bool ? j['official'] as bool : null, timezone: _s(j['timezone']));
  }
}

class AssistantLink {
  const AssistantLink(this.label, this.route);
  final String label, route;
  static AssistantLink? fromJson(Object? j) => j is Map && _s(j['label']) != null && isAllowedRoute(_s(j['route'])) ? AssistantLink(j['label'] as String, j['route'] as String) : null;
}

class AssistantOption {
  const AssistantOption(this.label, this.topic);
  final String label; final AssistantTopic topic;
  static AssistantOption? fromJson(Object? j) {
    if (j is! Map || _s(j['label']) == null) return null;
    final topic = AssistantTopic.fromJson(j['context'], label: j['label'] as String);
    return topic == null ? null : AssistantOption(j['label'] as String, topic);
  }
}

enum ReplyStatus { answered, clarify, noData, refused, limit }

class AssistantReply {
  const AssistantReply({required this.conversationId, required this.messageId, required this.status, required this.llm, required this.degraded, required this.text,
    required this.sources, required this.links, required this.options, required this.topic, required this.turn, required this.maxTurns, required this.generatedAt});
  final String conversationId, messageId, text; final ReplyStatus status; final bool llm, degraded;
  final List<AssistantSource> sources; final List<AssistantLink> links; final List<AssistantOption> options;
  final AssistantTopic? topic; final int turn, maxTurns; final DateTime generatedAt;

  static const _statuses = {'ANSWERED': ReplyStatus.answered, 'CLARIFY': ReplyStatus.clarify, 'NO_DATA': ReplyStatus.noData, 'REFUSED': ReplyStatus.refused, 'LIMIT': ReplyStatus.limit};
  static AssistantReply fromJson(Map<String, dynamic> j) {
    List<T> list<T>(Object? v, T? Function(Object?) f) => v is List ? v.map(f).whereType<T>().toList() : <T>[];
    final id = _s(j['conversationId']); final text = j['text'];
    if (id == null || text is! String) throw const FormatException('Invalid assistant reply');
    return AssistantReply(conversationId: id, messageId: _s(j['messageId']) ?? '', status: _statuses[j['status']] ?? ReplyStatus.noData, llm: j['mode'] == 'LLM', degraded: j['degraded'] == true,
      text: text, sources: list(j['sources'], AssistantSource.fromJson), links: list(j['links'], AssistantLink.fromJson), options: list(j['clarifications'], AssistantOption.fromJson),
      topic: AssistantTopic.fromJson(j['context']), turn: _i(j['turn']) ?? 1, maxTurns: _i(j['maxTurns']) ?? 10, generatedAt: DateTime.tryParse(_s(j['generatedAt']) ?? '') ?? DateTime.now());
  }
}
