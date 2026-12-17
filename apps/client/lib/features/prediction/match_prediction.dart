import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/api_client.dart';

const predictionInsufficientText = 'Chưa đủ dữ liệu để dự đoán';
/// Shown when the server reports PREDICTION_ENABLED=false (P20: disabled modules say so instead of implying missing data).
const predictionDisabledText = 'Tính năng dự đoán chưa khả dụng';
const predictionDisclaimer = 'Chỉ mang tính tham khảo';

/// "45,3%" from integer basis points (10000 = 100%); the server guarantees the three values sum to 10000.
String percentFromBasisPoints(int bp) => '${(bp / 100).toStringAsFixed(1).replaceAll('.', ',')}%';

/// Basis points from a payload: prefers the server integers, falls back to the three probabilities.
({int home, int draw, int away})? predictionBasisPoints(Map<String, dynamic> d) {
  int? asInt(Object? v) => v is num ? v.round() : null;
  final bp = d['basisPoints']; final p = d['probabilities'];
  if (bp is Map && asInt(bp['home']) != null && asInt(bp['draw']) != null && asInt(bp['away']) != null) return (home: asInt(bp['home'])!, draw: asInt(bp['draw'])!, away: asInt(bp['away'])!);
  if (p is Map && p['home'] is num && p['draw'] is num && p['away'] is num) return (home: ((p['home'] as num) * 10000).round(), draw: ((p['draw'] as num) * 10000).round(), away: ((p['away'] as num) * 10000).round());
  return null;
}

/// EX-08 advisory prediction card on the public match page. The card is rendered only when the server says `available: true`;
/// every other state (disabled, insufficient data, match started, error) shows the plain explanatory text and never a probability.
class MatchPredictionCard extends ConsumerStatefulWidget {
  const MatchPredictionCard({super.key, required this.matchId, this.homeName = 'Đội 1', this.awayName = 'Đội 2'});
  final String matchId; final String homeName, awayName;
  @override
  ConsumerState<MatchPredictionCard> createState() => _MatchPredictionCardState();
}

class _MatchPredictionCardState extends ConsumerState<MatchPredictionCard> {
  Map<String, dynamic>? _d; bool _loading = true;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    Map<String, dynamic>? d;
    try {
      final r = await ref.read(apiClientProvider).get('public/matches/${widget.matchId}/prediction');
      if (r.data is Map) d = Map<String, dynamic>.from(r.data as Map);
    } on DioException { d = null; }
    if (mounted) setState(() { _d = d; _loading = false; });
  }
  @override
  Widget build(BuildContext context) {
    final d = _d; final theme = Theme.of(context);
    final title = Text('Dự đoán kết quả 90 phút', style: theme.textTheme.titleMedium);
    if (_loading) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, const SizedBox(height: 4), const LinearProgressIndicator()]);
    final bp = d != null && d['available'] == true ? predictionBasisPoints(d) : null;
    if (d == null || bp == null) {
      final message = d?['reason'] == 'FEATURE_DISABLED' ? predictionDisabledText
          : d != null && d['message'] is String && (d['message'] as String).isNotEmpty ? d['message'] as String : predictionInsufficientText;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, Text(message, key: const Key('prediction-unavailable'))]);
    }
    final trained = DateTime.tryParse('${d['trainedAt']}')?.toLocal();
    final date = trained == null ? '' : '${trained.day.toString().padLeft(2, '0')}/${trained.month.toString().padLeft(2, '0')}/${trained.year}';
    Widget row(String label, int v, Key key) => Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
      Expanded(child: Text(label)), Text(percentFromBasisPoints(v), key: key, style: theme.textTheme.titleSmall)]));
    return Column(key: const Key('prediction-card'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      title,
      row('${widget.homeName} thắng', bp.home, const Key('prediction-home')),
      row('Hòa', bp.draw, const Key('prediction-draw')),
      row('${widget.awayName} thắng', bp.away, const Key('prediction-away')),
      const SizedBox(height: 4),
      Text('Mô hình ${d['modelVersion']}${date.isEmpty ? '' : ' • huấn luyện ngày $date'}', style: theme.textTheme.bodySmall, key: const Key('prediction-model')),
      Text('$predictionDisclaimer; không thay đổi tỷ số, bảng xếp hạng hay suất đi tiếp.', style: theme.textTheme.bodySmall, key: const Key('prediction-disclaimer')),
    ]);
  }
}
