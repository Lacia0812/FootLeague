import 'package:flutter_test/flutter_test.dart';
import 'package:footleague_mobile/leagues/api.dart';
import 'package:footleague_mobile/leagues/result_api.dart';

class RecordingApi extends LeagueApi {
  RecordingApi() : super('http://test');
  Json? score;
  String? route;
  @override
  Future<dynamic> request(String path, [Json? data]) async {
    route = path;
    if (data != null) score = data;
    return {
      'id': 'match',
      'homeTeamName': 'Đội A',
      'awayTeamName': 'Đội B',
      'canEditResult': true,
      'result': score,
    };
  }
}

void main() {
  test(
    'result API distinguishes absence from 0-0 and re-reads updates',
    () async {
      final transport = RecordingApi();
      final api = MatchResultApi(transport, 'league', 'match');
      expect((await api.load()).result, isNull);
      expect(transport.route, '/competitions/league/schedule/match/result');
      final draw = await api.save(0, 0);
      expect(draw.result!.homeScore, 0);
      expect(draw.result!.awayScore, 0);
      await api.save(2, 1);
      final saved = await api.load();
      expect(saved.result!.homeScore, 2);
      expect(saved.result!.awayScore, 1);
    },
  );
}
