import 'api.dart';

int homeGoals(Json s) => (s['home'] as int) + ((s['extraHome'] as int?) ?? 0);
int awayGoals(Json s) => (s['away'] as int) + ((s['extraAway'] as int?) ?? 0);
String scoreLabel(Json? s) => s == null
    ? 'Chưa có tỷ số'
    : '${homeGoals(s)}–${awayGoals(s)}${s['extraHome'] != null ? ' sau hiệp phụ' : ''}';
String scoreDetails(Json? s) => s == null
    ? ''
    : [
        if (s['extraHome'] != null)
          '90 phút: ${s['home']}–${s['away']} · Hiệp phụ: ${s['extraHome']}–${s['extraAway']}',
        if (s['penaltyHome'] != null)
          'Luân lưu: ${s['penaltyHome']}–${s['penaltyAway']}',
      ].join(' · ');
String aggregateLabel(Json game) {
  final a = game['aggregate'] as Json?;
  if (a == null) return '';
  final home = a['homeId'] == game['homeId']
      ? game['homeName']
      : game['awayName'];
  final away = a['awayId'] == game['awayId']
      ? game['awayName']
      : game['homeName'];
  return 'Tổng hai lượt: $home ${a['home']}–${a['away']} $away (${a['played']}/${a['legs']} lượt)';
}

String nodeAggregate(Json node) {
  final matches = (node['matches'] as List).cast<Json>();
  if (matches.length < 2) return '';
  var home = 0, away = 0, played = 0;
  for (final m in matches) {
    final s = m['score'] as Json?;
    if (s == null) continue;
    played++;
    home += m['home'] == node['home'] ? homeGoals(s) : awayGoals(s);
    away += m['home'] == node['home'] ? awayGoals(s) : homeGoals(s);
  }
  return 'Tổng hai lượt: $home–$away ($played/${matches.length} lượt)';
}
