import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../seasons/manage_seasons_page.dart' show apiMessage;
import '../teams/teams_pages.dart' show ApiPage;

const contentKindLabels = {'NEWS': 'Tin tức', 'CHARTER': 'Điều lệ', 'SPONSOR': 'Nhà tài trợ', 'PRIZE': 'Giải thưởng'};
const contentStatusLabels = {'DRAFT': 'Nháp', 'PUBLISHED': 'Đã công bố', 'ARCHIVED': 'Đã lưu trữ'};

String contentErrorMessage(DioException e) {
  final data = e.response?.data;
  if (data is Map) {
    switch (data['code']) {
      case 'CHARTER_EXISTS': return 'Mùa giải đã có điều lệ đính kèm; hãy sửa bản hiện có.';
      case 'CONTENT_LIMIT': return 'Đã đạt số lượng tối đa cho mục này.';
      case 'VERSION_CONFLICT': return 'Nội dung vừa được người khác thay đổi. Hãy tải lại trước khi lưu.';
      case 'INVALID_INPUT':
        final fields = data['fields'];
        if (fields is Map && fields.isNotEmpty) return 'Nội dung chưa hợp lệ: ${fields.entries.map((x) => '${x.key} (${(x.value as List).join(', ')})').join('; ')}';
    }
  }
  if (e.response?.statusCode == 403) return 'Bạn không có quyền quản lý nội dung mùa giải này.';
  return apiMessage(e);
}

/// FR-32 organizer page: news, charter, sponsors and prizes with draft/publish. Text is stored as plain text (HTML tags are removed by the server).
class ManageContentPage extends ConsumerStatefulWidget {
  const ManageContentPage({super.key, required this.seasonId});
  final String seasonId;
  @override
  ConsumerState<ManageContentPage> createState() => _ManageContentPageState();
}

class _ManageContentPageState extends ConsumerState<ManageContentPage> with ApiPage {
  List<Map> _items = []; String _kind = 'NEWS';
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  String get _base => 'seasons/${widget.seasonId}/content';
  Future<void> _load() async { _items = ((await auth.dio.get(_base)).data['items'] as List).cast<Map>(); }

  Future<void> _edit([Map? item]) async {
    final title = TextEditingController(text: item?['title'] as String? ?? ''), body = TextEditingController(text: item?['body'] as String? ?? '');
    final link = TextEditingController(text: item?['linkUrl'] as String? ?? ''), logo = TextEditingController(text: item?['logoUrl'] as String? ?? '');
    final position = TextEditingController(text: '${item?['position'] ?? 0}');
    final long = _kind == 'NEWS' || _kind == 'CHARTER';
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(item == null ? 'Thêm ${contentKindLabels[_kind]!.toLowerCase()}' : 'Sửa ${contentKindLabels[_kind]!.toLowerCase()}'),
      content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: title, decoration: InputDecoration(labelText: _kind == 'SPONSOR' ? 'Tên nhà tài trợ' : _kind == 'PRIZE' ? 'Tên giải thưởng' : 'Tiêu đề'), maxLength: 200),
        TextField(controller: body, minLines: long ? 6 : 2, maxLines: long ? 14 : 4, decoration: InputDecoration(labelText: long ? 'Nội dung (văn bản thuần, thẻ HTML sẽ bị loại bỏ)' : 'Mô tả (tùy chọn)')),
        if (_kind == 'SPONSOR') ...[
          TextField(controller: link, decoration: const InputDecoration(labelText: 'Liên kết (https, tùy chọn)'), keyboardType: TextInputType.url),
          TextField(controller: logo, decoration: const InputDecoration(labelText: 'Liên kết logo (https, tùy chọn)'), keyboardType: TextInputType.url),
        ],
        if (_kind == 'PRIZE') TextField(controller: position, decoration: const InputDecoration(labelText: 'Thứ tự hiển thị (0–1000)'), keyboardType: TextInputType.number),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Lưu nháp'))],
    ));
    final data = <String, dynamic>{
      'title': title.text, 'body': body.text,
      if (_kind == 'SPONSOR') ...{'linkUrl': link.text.trim().isEmpty ? null : link.text.trim(), 'logoUrl': logo.text.trim().isEmpty ? null : logo.text.trim()},
      if (_kind == 'PRIZE') 'position': int.tryParse(position.text) ?? 0,
    };
    disposeAfterRoute([title, body, link, logo, position]);
    if (ok != true || !mounted) return;
    await run(() async {
      if (item == null) { await auth.dio.post(_base, data: {'kind': _kind, ...data}); } else { await auth.dio.patch('$_base/${item['id']}', data: {'expectedVersion': item['version'], ...data}); }
      await _load(); notice = 'Đã lưu. Nội dung vẫn là nháp cho đến khi bạn công bố.';
    });
  }

  Future<void> _transition(Map item, String action) => run(() async {
    await auth.dio.post('$_base/${item['id']}/transition', data: {'expectedVersion': item['version'], 'action': action});
    await _load();
    notice = switch (action) { 'PUBLISH' => item['kind'] == 'NEWS' ? 'Đã công bố. Người theo dõi giải sẽ nhận thông báo trong ứng dụng.' : 'Đã công bố.', 'UNPUBLISH' => 'Đã chuyển về nháp; khán giả không còn thấy nội dung này.', _ => 'Đã lưu trữ.' };
  });

  @override
  Widget build(BuildContext context) {
    final list = _items.where((i) => i['kind'] == _kind).toList(); final hasCharter = list.isNotEmpty && _kind == 'CHARTER';
    return Scaffold(
      appBar: PageBar(maxWidth: 900, title: const Text('Nội dung mùa giải'), leading: BackButton(onPressed: () => goBack(context, '/manage/${widget.seasonId}'))),
      body: PageBody(maxWidth: 900, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(notice!))),
        Padding(padding: const EdgeInsets.symmetric(vertical: Space.md), child: Text('Bài ở trạng thái nháp chỉ BTC nhìn thấy. Chỉ nội dung đã công bố của mùa giải công khai mới hiện cho khán giả.', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final k in contentKindLabels.entries) ChoiceChip(label: Text(k.value), selected: _kind == k.key, onSelected: (_) => setState(() { _kind = k.key; }))]),
        const SizedBox(height: Space.md),
        Align(alignment: Alignment.centerLeft, child: FilledButton.icon(onPressed: busy || hasCharter ? null : () => _edit(), icon: const Icon(Icons.add), label: Text('Thêm ${contentKindLabels[_kind]!.toLowerCase()}'))),
        const SizedBox(height: Space.md),
        if (!busy && list.isEmpty) Card(child: EmptyState(icon: Icons.newspaper_outlined, message: 'Chưa có ${contentKindLabels[_kind]!.toLowerCase()} nào.')),
        for (final i in list) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text('${i['title']}', style: Theme.of(context).textTheme.titleMedium)), StatusBadge(contentStatusLabels[i['status']] ?? '${i['status']}', tone: i['status'] == 'PUBLISHED' ? BadgeTone.success : BadgeTone.neutral)]),
          if ('${i['body']}'.isNotEmpty) Text('${i['body']}', maxLines: 3, overflow: TextOverflow.ellipsis),
          Text('Phiên bản ${i['version']}', style: Theme.of(context).textTheme.bodySmall),
          Wrap(spacing: 8, children: [
            TextButton(onPressed: busy ? null : () => _edit(i), child: const Text('Sửa')),
            if (i['status'] == 'PUBLISHED') TextButton(onPressed: busy ? null : () => _transition(i, 'UNPUBLISH'), child: const Text('Hủy công bố')) else TextButton(onPressed: busy ? null : () => _transition(i, 'PUBLISH'), child: const Text('Công bố')),
            TextButton(onPressed: busy ? null : () => _transition(i, 'ARCHIVE'), child: const Text('Lưu trữ')),
          ]),
        ])))),
      ]),
    );
  }
}
