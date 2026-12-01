import 'api.dart';

class MatchResult {
  const MatchResult(this.homeScore, this.awayScore);
  final int homeScore;
  final int awayScore;

  factory MatchResult.fromJson(Json json) =>
      MatchResult(json['homeScore'] as int, json['awayScore'] as int);
}

class MatchResultDetail {
  const MatchResultDetail({
    required this.id,
    required this.homeTeamName,
    required this.awayTeamName,
    required this.canEditResult,
    required this.result,
  });
  final String id;
  final String homeTeamName;
  final String awayTeamName;
  final bool canEditResult;
  final MatchResult? result;

  factory MatchResultDetail.fromJson(Json json) => MatchResultDetail(
    id: json['id'] as String,
    homeTeamName: json['homeTeamName'] as String,
    awayTeamName: json['awayTeamName'] as String,
    canEditResult: json['canEditResult'] == true,
    result: json['result'] == null
        ? null
        : MatchResult.fromJson(json['result'] as Json),
  );
}

class MatchResultApi {
  MatchResultApi(this.api, String competitionId, String fixtureId)
    : path = '/competitions/$competitionId/schedule/$fixtureId/result';
  final LeagueApi api;
  final String path;

  Future<MatchResultDetail> load() async =>
      MatchResultDetail.fromJson(await api.request(path) as Json);

  Future<MatchResultDetail> save(int? homeScore, int? awayScore) async =>
      MatchResultDetail.fromJson(
        await api.request(path, {
              'homeScore': homeScore,
              'awayScore': awayScore,
            })
            as Json,
      );
}
