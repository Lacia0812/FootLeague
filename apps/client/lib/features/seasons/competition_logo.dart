import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/config.dart';
import '../../shared/ui/ui.dart';
import '../auth/auth_repository.dart';
import '../auth/profile_photo.dart';
import 'manage_seasons_page.dart' show apiMessage;

/// Address of a published competition's logo, or null when it has none (the crest then shows initials).
String? competitionLogoUrl(Object? competition) {
  final c = competition is Map ? competition : const {};
  return c['logoVersion'] == null ? null : '${apiBaseUrl()}public/competitions/${Uri.encodeComponent('${c['slug']}')}/logo?v=${c['logoVersion']}';
}

/// P22.35: logo on the season control page. Loaded with the organizer's session, so it also shows before the season is published.
class CompetitionLogo extends ConsumerStatefulWidget {
  const CompetitionLogo({super.key, required this.seasonId, required this.competition, required this.onChanged, this.size = 72});
  final String seasonId; final Map competition; final VoidCallback onChanged; final double size;
  @override
  ConsumerState<CompetitionLogo> createState() => _CompetitionLogoState();
}

class _CompetitionLogoState extends ConsumerState<CompetitionLogo> {
  Uint8List? _png;
  @override
  void initState() { super.initState(); _load(); }
  @override
  void didUpdateWidget(CompetitionLogo old) { super.didUpdateWidget(old); if (old.competition['logoVersion'] != widget.competition['logoVersion']) _load(); }

  Future<void> _load() async {
    final version = widget.competition['logoVersion'];
    if (version == null) { _png = null; return; }
    try {
      final bytes = (await ref.read(authRepositoryProvider).dio.get<List<int>>('seasons/${widget.seasonId}/logo', options: Options(responseType: ResponseType.bytes))).data!;
      if (mounted && widget.competition['logoVersion'] == version) setState(() => _png = Uint8List.fromList(bytes));
    } on DioException { /* the initials stay */ }
  }

  @override
  Widget build(BuildContext context) {
    final fallback = TeamCrest(name: '${widget.competition['name']}', size: widget.size);
    final logo = _png == null ? fallback : ExcludeSemantics(child: Container(width: widget.size, height: widget.size, clipBehavior: Clip.antiAlias, foregroundDecoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
      decoration: const BoxDecoration(shape: BoxShape.circle), child: Image.memory(_png!, width: widget.size, height: widget.size, fit: BoxFit.cover, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => fallback)));
    if (widget.competition['canEditLogo'] != true) return logo;
    final label = _png == null ? 'Thêm logo giải' : 'Đổi logo giải';
    return Tooltip(message: label, child: Semantics(button: true, label: label, child: InkWell(customBorder: const CircleBorder(),
      onTap: () async {
        final done = await showDialog<String>(context: context, builder: (_) => _LogoEditor(competition: widget.competition, current: _png));
        if (done == null || !context.mounted) return;
        widget.onChanged(); ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      },
      child: Stack(clipBehavior: Clip.none, children: [logo, Positioned(right: -4, bottom: -4, child: Container(padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(color: AppColors.brand, shape: BoxShape.circle, border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2)), child: const Icon(Icons.photo_camera, size: 14, color: Colors.white)))]))));
  }
}

class _LogoEditor extends ConsumerStatefulWidget {
  const _LogoEditor({required this.competition, required this.current});
  final Map competition; final Uint8List? current;
  @override
  ConsumerState<_LogoEditor> createState() => _LogoEditorState();
}

class _LogoEditorState extends ConsumerState<_LogoEditor> {
  ui.Image? _photo; PhotoCrop _crop = const PhotoCrop(); bool _busy = false; String? _error;
  double get _min => PhotoCrop.fitting(Size(_photo!.width.toDouble(), _photo!.height.toDouble()));
  @override
  void dispose() { _photo?.dispose(); super.dispose(); }

  Future<void> _run(Future<String?> Function(Dio dio, String path) action) async {
    setState(() { _busy = true; _error = null; });
    try {
      final done = await action(ref.read(authRepositoryProvider).dio, 'competitions/${widget.competition['id']}/logo');
      if (done != null && mounted) { Navigator.of(context).pop(done); return; }
    } on DioException catch (e) { _error = apiMessage(e); }
    if (mounted) setState(() => _busy = false);
  }
  Future<void> _pick() => _run((_, _) async {
    final (image, error) = await pickPhoto(ref);
    if (!mounted) { image?.dispose(); return null; }
    _error = error;
    // Starts with the whole width visible: logos are rarely square. It can be made smaller still, until the corners fit in the circle too.
    if (image != null) { _photo?.dispose(); _photo = image; _crop = PhotoCrop(zoom: image.width < image.height ? image.width / image.height : image.height / image.width); }
    return null;
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme; final current = widget.current; final photo = _photo;
    return AlertDialog(title: Text(photo == null ? 'Logo giải đấu' : 'Căn logo'), scrollable: true,
      content: SizedBox(width: 340, child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (photo != null) PhotoCropper(image: photo, crop: _crop, minZoom: _min, enabled: !_busy, onChanged: (v) => setState(() => _crop = v))
        else ...[
          current == null ? TeamCrest(name: '${widget.competition['name']}', size: 112) : ClipOval(child: Image.memory(current, width: 112, height: 112, fit: BoxFit.cover)),
          const SizedBox(height: Space.md),
          Text('${widget.competition['name']}', textAlign: TextAlign.center, style: t.titleSmall),
          const SizedBox(height: Space.md),
          Wrap(alignment: WrapAlignment.center, spacing: Space.sm, runSpacing: Space.sm, children: [
            FilledButton.tonalIcon(onPressed: _busy ? null : _pick, icon: const Icon(Icons.image_outlined), label: Text(current == null ? 'Chọn ảnh' : 'Đổi logo')),
            if (current != null) TextButton.icon(onPressed: _busy ? null : () => _run((dio, path) async { await dio.delete(path); return 'Đã xóa logo giải.'; }),
              style: TextButton.styleFrom(foregroundColor: c.error), icon: const Icon(Icons.delete_outline), label: const Text('Xóa logo')),
          ]),
          const SizedBox(height: Space.sm),
          Text('Dùng chung cho mọi mùa của giải, hiện ở trang Khám phá và trang giải. Chỉ dùng hình bạn có quyền sử dụng.', textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: Space.md), child: Semantics(liveRegion: true, child: Text(_error!, style: t.bodyMedium?.copyWith(color: c.error)))),
      ])),
      actions: photo == null ? [TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Đóng'))] : [
        TextButton(onPressed: _busy ? null : () => setState(() { _photo!.dispose(); _photo = null; _error = null; }), child: const Text('Quay lại')),
        FilledButton(onPressed: _busy ? null : () => _run((dio, path) async {
          await dio.put(path, data: await renderAvatar(photo, _crop, minZoom: _min), options: Options(contentType: 'image/png')); return 'Đã đổi logo giải.';
        }), child: Text(_busy ? 'Đang lưu…' : 'Dùng logo này')),
      ]);
  }
}
