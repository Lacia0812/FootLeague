import '../../shared/ui/ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/api_client.dart';
import 'safe_link.dart';

String contentDate(dynamic iso) {
  final d = DateTime.tryParse('$iso')?.toLocal();
  return d == null ? '' : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

/// FR-32 public section of the season page: published news, attached charter, sponsors and prizes. Everything is plain text; drafts never arrive from the API.
class SeasonContentSection extends ConsumerStatefulWidget {
  const SeasonContentSection({super.key, required this.slug});
  final String slug;
  @override
  ConsumerState<SeasonContentSection> createState() => _SeasonContentSectionState();
}

class _SeasonContentSectionState extends ConsumerState<SeasonContentSection> {
  Map<String, dynamic>? _data; bool _failed = false;
  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final r = await ref.read(apiClientProvider).get('public/seasons/${Uri.encodeComponent(widget.slug)}/content');
      if (mounted) setState(() { _data = r.data is Map ? Map<String, dynamic>.from(r.data as Map) : <String, dynamic>{}; _failed = false; });
    } on DioException { if (mounted) setState(() { _failed = true; }); }
  }

  List<Map> _list(String key) => (_data?[key] is List ? (_data![key] as List).whereType<Map>().toList() : const <Map>[]);

  Future<void> _read(Map news) async {
    var body = '${news['excerpt'] ?? ''}';
    try {
      final r = await ref.read(apiClientProvider).get('public/seasons/${Uri.encodeComponent(widget.slug)}/content/${news['id']}');
      if (r.data is Map) body = '${(r.data as Map)['body'] ?? body}';
    } on DioException { /* keep the excerpt */ }
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (_) => AlertDialog(title: Text('${news['title']}'), content: SingleChildScrollView(child: SelectableText(body)), actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Đóng'))]));
  }

  Future<void> _open(String? url) async {
    final message = await openSafely(url);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final news = _list('news'); final sponsors = _list('sponsors'); final prizes = _list('prizes');
    final charter = _data?['charter'] is Map ? _data!['charter'] as Map : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_failed) const Padding(padding: EdgeInsets.only(top: Space.lg), child: Text('Không tải được tin tức. Thử lại sau.'))
      else if (_data != null && news.isEmpty) Padding(padding: const EdgeInsets.only(top: Space.lg), child: Row(children: [
        Icon(Icons.article_outlined, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant), const SizedBox(width: Space.sm),
        Expanded(child: Text('Ban tổ chức chưa đăng tin tức.', key: const Key('content-news-empty'), style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)))]))
      else if (news.isNotEmpty) ...[
        const SectionHeader('Tin tức từ Ban tổ chức'),
        Card(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, n) in news.indexed) ...[if (i > 0) const Divider(height: 1),
            ListTile(leading: const Icon(Icons.article_outlined), title: Text('${n['title']}', style: t.titleSmall), subtitle: Text('${contentDate(n['publishedAt'])} • ${n['excerpt'] ?? ''}', maxLines: 3, overflow: TextOverflow.ellipsis), trailing: const Icon(Icons.chevron_right), onTap: () => _read(n))],
        ])),
      ],
      if (charter != null) ...[
        const SizedBox(height: 12),
        ExpansionTile(key: const Key('content-charter'), tilePadding: EdgeInsets.zero, title: Text('Điều lệ đính kèm: ${charter['title']}'), children: [Align(alignment: Alignment.centerLeft, child: SelectableText('${charter['body'] ?? ''}'))]),
      ],
      if (prizes.isNotEmpty) ...[
        const SectionHeader('Giải thưởng'),
        for (final p in prizes) ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.emoji_events, color: Theme.of(context).colorScheme.tertiary), title: Text('${p['title']}'), subtitle: (p['body'] ?? '').toString().isEmpty ? null : Text('${p['body']}')),
      ],
      if (sponsors.isNotEmpty) ...[
        const SectionHeader('Nhà tài trợ'),
        Wrap(spacing: 8, runSpacing: 4, children: [for (final s in sponsors)
          isSafeExternalUrl(s['linkUrl'] as String?)
            ? ActionChip(avatar: const Icon(Icons.open_in_new, size: 16), label: Text('${s['title']}'), tooltip: 'Mở trang của nhà tài trợ', onPressed: () => _open(s['linkUrl'] as String?))
            : Chip(label: Text('${s['title']}'))]),
      ],
    ]);
  }
}
