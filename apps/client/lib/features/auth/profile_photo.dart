import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../shared/ui/ui.dart';
import 'auth_page.dart' show authErrorMessage;
import 'auth_repository.dart';

/// Side of the stored picture; the API accepts exactly this size.
const avatarPixels = 256;

/// Picks a picture from the device; replaced in tests.
final photoPickerProvider = Provider<Future<Uint8List?> Function()>((_) => () async => (await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false))?.readAsBytes());

/// Profile picture of the signed-in user, or the crest/initials they had before choosing one.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.auth, this.size = 56});
  final AuthRepository auth; final double size;
  @override
  Widget build(BuildContext context) {
    final fallback = TeamCrest(name: '${auth.user?['teamName'] ?? auth.user?['displayName'] ?? ''}', size: size);
    final photo = auth.avatar;
    return photo == null ? fallback : ExcludeSemantics(child: ClipOval(child: Image.memory(photo, width: size, height: size, fit: BoxFit.cover, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => fallback)));
  }
}

/// Where the picture sits in the round frame: zoom 1 = the short side just fills it; offset in fractions of the frame, centre = zero.
@immutable
class PhotoCrop {
  const PhotoCrop({this.zoom = 1, this.offset = Offset.zero});
  final double zoom; final Offset offset;
  /// Smallest zoom at which a whole logo still fits inside the round frame (the space around it stays white).
  static double fitting(Size image) => image.shortestSide / math.sqrt(image.width * image.width + image.height * image.height);
  /// Keeps the frame covered by the picture; a picture smaller than the frame (logos, [min] below 1) is centred instead.
  PhotoCrop clamped(Size image, {double min = 1}) {
    final z = zoom.clamp(min, 4.0); final short = image.shortestSide;
    final x = math.max(0.0, (image.width / short * z - 1) / 2), y = math.max(0.0, (image.height / short * z - 1) / 2);
    return PhotoCrop(zoom: z, offset: Offset(offset.dx.clamp(-x, x), offset.dy.clamp(-y, y)));
  }
  Rect place(Size image, double frame) {
    final s = frame / image.shortestSide * zoom;
    return Rect.fromCenter(center: Offset(frame / 2, frame / 2) + offset * frame, width: image.width * s, height: image.height * s);
  }
}

/// Decodes at a bounded size, so a 50-megapixel photo does not exhaust the phone's memory.
Future<ui.Image> decodePhoto(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (w, h) {
    final k = 1024 / (w < h ? w : h);
    return k >= 1 ? ui.TargetImageSize(width: w, height: h) : ui.TargetImageSize(width: (w * k).round(), height: (h * k).round());
  });
  try { return (await codec.getNextFrame()).image; } finally { codec.dispose(); }
}

/// Redraws the chosen square as a small PNG. Only pixels are copied, so the location and other data inside the original file are left behind.
Future<Uint8List> renderAvatar(ui.Image image, PhotoCrop crop, {double minZoom = 1}) async {
  final recorder = ui.PictureRecorder(); final side = avatarPixels.toDouble(); final size = Size(image.width.toDouble(), image.height.toDouble());
  Canvas(recorder, Rect.fromLTWH(0, 0, side, side))
    ..drawRect(Rect.fromLTWH(0, 0, side, side), Paint()..color = Colors.white)
    ..drawImageRect(image, Offset.zero & size, crop.clamped(size, min: minZoom).place(size, side), Paint()..filterQuality = FilterQuality.medium);
  final picture = recorder.endRecording(); final out = await picture.toImage(avatarPixels, avatarPixels);
  try { return (await out.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List(); } finally { out.dispose(); picture.dispose(); }
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.crop);
  final ui.Image image; final PhotoCrop crop;
  @override
  void paint(Canvas canvas, Size size) {
    final src = Size(image.width.toDouble(), image.height.toDouble());
    canvas..drawRect(Offset.zero & size, Paint()..color = Colors.white)
      ..drawImageRect(image, Offset.zero & src, crop.place(src, size.width), Paint()..filterQuality = FilterQuality.medium);
  }
  @override
  bool shouldRepaint(_CropPainter old) => old.crop != crop || old.image != image;
}

/// Positions a picture in the round frame: drag, pinch or slider.
class PhotoCropper extends StatefulWidget {
  const PhotoCropper({super.key, required this.image, required this.crop, required this.onChanged, this.minZoom = 1, this.enabled = true});
  final ui.Image image; final PhotoCrop crop; final ValueChanged<PhotoCrop> onChanged; final double minZoom; final bool enabled;
  @override
  State<PhotoCropper> createState() => _PhotoCropperState();
}

class _PhotoCropperState extends State<PhotoCropper> {
  static const _frame = 240.0;
  PhotoCrop _start = const PhotoCrop(); Offset _from = Offset.zero;
  void _set(PhotoCrop crop) { if (widget.enabled) widget.onChanged(crop.clamped(Size(widget.image.width.toDouble(), widget.image.height.toDouble()), min: widget.minZoom)); }
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
    Semantics(label: 'Khung ảnh, kéo để di chuyển', child: GestureDetector(
      onScaleStart: (d) { _start = widget.crop; _from = d.localFocalPoint; },
      onScaleUpdate: (d) => _set(PhotoCrop(zoom: _start.zoom * d.scale, offset: _start.offset + (d.localFocalPoint - _from) / _frame)),
      child: Container(width: _frame + 8, height: _frame + 8, padding: const EdgeInsets.all(4), decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brand),
        child: ClipOval(child: CustomPaint(size: const Size.square(_frame), painter: _CropPainter(widget.image, widget.crop)))))),
    Row(children: [const Icon(Icons.photo_size_select_small, size: 20), Expanded(child: Slider(min: widget.minZoom, max: 4, value: widget.crop.zoom.clamp(widget.minZoom, 4), label: 'Phóng to', semanticFormatterCallback: (v) => 'Phóng to ${v.toStringAsFixed(1)} lần',
      onChanged: widget.enabled ? (v) => _set(PhotoCrop(zoom: v, offset: widget.crop.offset)) : null)), const Icon(Icons.photo_size_select_large, size: 24)]),
    Text('Kéo ảnh để căn giữa, kéo thanh trượt để phóng to.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
  ]);
}

/// Opens the gallery. Returns (picture, null), (null, message) or (null, null) when nothing was chosen. The caller disposes the picture.
Future<(ui.Image?, String?)> pickPhoto(WidgetRef ref) async {
  Uint8List? bytes;
  try { bytes = await ref.read(photoPickerProvider)(); } catch (_) { return (null, 'Không mở được thư viện ảnh.'); }
  if (bytes == null) return (null, null);
  if (bytes.length > 30 * 1024 * 1024) return (null, 'Ảnh quá lớn (tối đa 30 MB).');
  try { return (await decodePhoto(bytes), null); } catch (_) { return (null, 'Không đọc được ảnh này. Hãy chọn ảnh JPG, PNG hoặc WebP.'); }
}

Future<void> showProfileEditor(BuildContext context) => showDialog<void>(context: context, builder: (_) => const ProfileEditor());

/// P22.26: name and photo in one place. A new photo is positioned first (drag, pinch or slider), then uploaded.
class ProfileEditor extends ConsumerStatefulWidget {
  const ProfileEditor({super.key});
  @override
  ConsumerState<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends ConsumerState<ProfileEditor> {
  late final _auth = ref.read(authRepositoryProvider);
  late final _name = TextEditingController(text: '${_auth.user?['displayName'] ?? ''}');
  ui.Image? _photo; PhotoCrop _crop = const PhotoCrop();
  bool _busy = false; String? _error;

  @override
  void dispose() { _photo?.dispose(); _name.dispose(); super.dispose(); }

  Future<void> _run(Future<void> Function() action) async {
    setState(() { _busy = true; _error = null; });
    try { await action(); }
    on DioException catch (e) { _error = e.response?.statusCode == 409 ? 'Hồ sơ vừa được đổi ở nơi khác. Hãy đóng và mở lại để sửa.' : authErrorMessage(e); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _pick() => _run(() async {
    final (image, error) = await pickPhoto(ref);
    if (!mounted) { image?.dispose(); return; }
    _error = error;
    if (image != null) { _photo?.dispose(); _photo = image; _crop = const PhotoCrop(); }
  });

  void _close(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context); Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }
  Future<void> _savePhoto() => _run(() async { await _auth.setAvatar(await renderAvatar(_photo!, _crop)); _close('Đã đổi ảnh hồ sơ.'); });
  Future<void> _removePhoto() => _run(() async { await _auth.removeAvatar(); _close('Đã xóa ảnh hồ sơ.'); });
  Future<void> _saveName() async {
    final name = _name.text.trim();
    if (name.characters.length < 2 || name.characters.length > 100) { setState(() => _error = 'Tên hiển thị cần từ 2 đến 100 ký tự.'); return; }
    await _run(() async { await _auth.rename(name); _close('Đã lưu tên hiển thị.'); });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final error = _error == null ? null : Padding(padding: const EdgeInsets.only(top: Space.md), child: Semantics(liveRegion: true, child: Text(_error!, style: t.bodyMedium?.copyWith(color: c.error))));
    if (_photo != null) {
      return AlertDialog(title: const Text('Căn ảnh hồ sơ'), scrollable: true,
        content: SizedBox(width: 320, child: Column(mainAxisSize: MainAxisSize.min, children: [
          PhotoCropper(image: _photo!, crop: _crop, enabled: !_busy, onChanged: (v) => setState(() => _crop = v)),
          ?error,
        ])),
        actions: [
          TextButton(onPressed: _busy ? null : () => setState(() { _photo!.dispose(); _photo = null; _error = null; }), child: const Text('Quay lại')),
          FilledButton(onPressed: _busy ? null : _savePhoto, child: Text(_busy ? 'Đang lưu…' : 'Dùng ảnh này')),
        ]);
    }
    return AlertDialog(title: const Text('Sửa hồ sơ'), scrollable: true,
      content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: ProfileAvatar(auth: _auth, size: 112)), const SizedBox(height: Space.md),
        Wrap(alignment: WrapAlignment.center, spacing: Space.sm, runSpacing: Space.sm, children: [
          FilledButton.tonalIcon(onPressed: _busy ? null : _pick, icon: const Icon(Icons.photo_camera_outlined), label: Text(_auth.avatar == null ? 'Chọn ảnh' : 'Đổi ảnh')),
          if (_auth.avatar != null) TextButton.icon(onPressed: _busy ? null : _removePhoto, style: TextButton.styleFrom(foregroundColor: c.error), icon: const Icon(Icons.delete_outline), label: const Text('Xóa ảnh')),
        ]),
        const SizedBox(height: Space.sm),
        Text('Chỉ bạn nhìn thấy ảnh này. Vị trí chụp và thông tin kèm trong tệp được bỏ đi trước khi lưu.', textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
        const SizedBox(height: Space.lg),
        TextField(controller: _name, enabled: !_busy, maxLength: 100, textInputAction: TextInputAction.done, onSubmitted: (_) => _saveName(), decoration: const InputDecoration(labelText: 'Tên hiển thị', prefixIcon: Icon(Icons.badge_outlined), counterText: '')),
        ?error,
      ])),
      actions: [TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Đóng')), FilledButton(onPressed: _busy ? null : _saveName, child: const Text('Lưu tên'))]);
  }
}
