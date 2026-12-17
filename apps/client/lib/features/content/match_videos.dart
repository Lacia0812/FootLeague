import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/api_client.dart';
import '../auth/auth_repository.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import 'safe_link.dart';

const videoKindLabels = {'HIGHLIGHT': 'Highlight', 'FULL': 'Toàn trận'};
const _providerLabels = {'YOUTUBE': 'YouTube', 'VIMEO': 'Vimeo', 'FACEBOOK': 'Facebook'};

String videoErrorMessage(DioException e) {
  final data = e.response?.data;
  if (data is Map) {
    switch (data['code']) {
      case 'VIDEO_SOURCE_NOT_ALLOWED': return 'Nguồn video không nằm trong danh sách được phép (YouTube, Vimeo, Facebook Watch...).';
      case 'VIDEO_LIMIT': return 'Trận này đã có quá nhiều liên kết video.';
      case 'INVALID_INPUT': return 'Liên kết không hợp lệ: chỉ nhận https, không chứa tài khoản/mật khẩu, không dùng địa chỉ nội bộ.';
    }
  }
  if (e.response?.statusCode == 403) return 'Bạn không có quyền gắn video cho trận này.';
  return apiMessage(e);
}

/// FR-40 public part of the match page: links open outside the app; no video means an explicit empty state, never an error.
class MatchVideosSection extends ConsumerStatefulWidget {
  const MatchVideosSection({super.key, required this.matchId});
  final String matchId;
  @override
  ConsumerState<MatchVideosSection> createState() => _MatchVideosSectionState();
}

class _MatchVideosSectionState extends ConsumerState<MatchVideosSection> {
  List<Map>? _videos; bool _failed = false;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    try {
      final r = await ref.read(apiClientProvider).get('public/matches/${widget.matchId}/videos');
      final raw = r.data is Map ? (r.data as Map)['videos'] : null;
      if (mounted) setState(() { _videos = raw is List ? raw.whereType<Map>().toList() : <Map>[]; _failed = false; });
    } on DioException { if (mounted) setState(() { _failed = true; }); }
  }
  Future<void> _open(Map v) async {
    final message = await openSafely(v['url'] as String?);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
  @override
  Widget build(BuildContext context) {
    final videos = _videos;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Video', style: Theme.of(context).textTheme.titleMedium),
      if (_failed) const Text('Không tải được video.')
      else if (videos != null && videos.isEmpty) const Text('Chưa có video', key: Key('match-videos-empty')),
      for (final v in videos ?? const <Map>[]) ListTile(
        contentPadding: EdgeInsets.zero, leading: Icon(v['kind'] == 'FULL' ? Icons.live_tv_outlined : Icons.movie_outlined),
        title: Text('${v['label']}'), subtitle: Text('${videoKindLabels[v['kind']] ?? v['kind']} • ${_providerLabels[v['provider']] ?? v['provider']}'),
        trailing: TextButton(onPressed: () => _open(v), child: Text(linkCopyOnly ? 'Sao chép liên kết' : 'Mở liên kết'))),
    ]);
  }
}

/// Shown on the operator page: attach/remove links. The server validates every URL again (https, allow-list, no credentials, no private hosts).
class MatchVideosManager extends ConsumerStatefulWidget {
  const MatchVideosManager({super.key, required this.matchId});
  final String matchId;
  @override
  ConsumerState<MatchVideosManager> createState() => _MatchVideosManagerState();
}

class _MatchVideosManagerState extends ConsumerState<MatchVideosManager> {
  final _url = TextEditingController(), _label = TextEditingController();
  String _kind = 'HIGHLIGHT'; List<Map> _videos = []; List<String> _sources = []; String? _notice; bool _busy = false;
  AuthRepository get _auth => ref.read(authRepositoryProvider);
  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _url.dispose(); _label.dispose(); super.dispose(); }
  Future<void> _guard(Future<void> Function() action) async {
    setState(() { _busy = true; _notice = null; });
    try { await action(); } on DioException catch (e) { if (mounted) setState(() { _notice = videoErrorMessage(e); }); } finally { if (mounted) setState(() { _busy = false; }); }
  }
  Future<void> _load() => _guard(() async {
    final d = (await _auth.dio.get('matches/${widget.matchId}/videos')).data as Map;
    if (mounted) setState(() { _videos = (d['videos'] as List).cast<Map>(); _sources = (d['allowedSources'] as List).cast<String>(); });
  });
  Future<void> _add() => _guard(() async {
    await _auth.dio.post('matches/${widget.matchId}/videos', data: {'url': _url.text.trim(), 'kind': _kind, if (_label.text.trim().isNotEmpty) 'label': _label.text.trim()});
    _url.clear(); _label.clear(); await _load();
  });
  Future<void> _remove(Map v) => _guard(() async { await _auth.dio.delete('matches/${widget.matchId}/videos/${v['id']}'); await _load(); });
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Divider(), Text('Liên kết video (highlight / toàn trận)', style: Theme.of(context).textTheme.titleMedium),
    if (_sources.isNotEmpty) Text('Nguồn được phép: ${_sources.join(', ')}. Hệ thống chỉ lưu liên kết, không lưu hay phát video.'),
    if (_notice != null) Semantics(liveRegion: true, child: Text(_notice!)),
    for (final v in _videos) ListTile(dense: true, title: Text('${v['label']} (${videoKindLabels[v['kind']] ?? v['kind']})'), subtitle: Text('${v['url']}', maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(tooltip: 'Gỡ liên kết', icon: const Icon(Icons.delete_outline), onPressed: _busy ? null : () => _remove(v))),
    if (_videos.isEmpty) const Text('Chưa có video'),
    TextField(controller: _url, decoration: const InputDecoration(labelText: 'Liên kết video (https)'), keyboardType: TextInputType.url),
    TextField(controller: _label, decoration: const InputDecoration(labelText: 'Nhãn hiển thị (tùy chọn)')),
    Row(children: [
      DropdownButton<String>(value: _kind, items: [for (final e in videoKindLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))], onChanged: (v) => setState(() { _kind = v!; })),
      const SizedBox(width: 12), FilledButton(onPressed: _busy ? null : _add, child: const Text('Gắn liên kết')),
    ]),
  ]);
}
