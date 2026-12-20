import 'package:dio/dio.dart';
import '../../shared/back_override.dart';
import '../../shared/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/push/push_platform.dart';
import '../../core/push/push_session.dart';
import '../teams/teams_pages.dart' show ApiPage;
export '../../core/push/push_platform.dart' show PushStatus, PushPlatform, UnsupportedPushPlatform, pushPlatformProvider;

const pushCategoryLabels = {
  'RESULT_CONFIRMED': 'Kết quả chính thức', 'MATCH_STARTED': 'Trận đấu bắt đầu', 'SCHEDULE_CHANGE': 'Thay đổi lịch thi đấu', 'NEWS': 'Tin mới từ Ban tổ chức',
};

String pushStatusMessage(PushStatus status) => switch (status) {
  PushStatus.unsupported => 'Push chưa khả dụng trên bản này. Bạn vẫn nhận thông báo trong ứng dụng.',
  PushStatus.denied => 'Đã từ chối push; vẫn nhận thông báo trong ứng dụng.',
  PushStatus.undetermined => 'Bật push để nhận thông báo cả khi không mở ứng dụng. Thông báo trong ứng dụng luôn hoạt động.',
  PushStatus.granted => 'Push đã được cho phép trên thiết bị này. Chọn loại thông báo muốn nhận.',
};

/// Presentational part (unit-testable). Category switches are only enabled when push can actually work; they never pretend otherwise.
class NotificationSettingsView extends StatelessWidget {
  const NotificationSettingsView({super.key, required this.status, required this.serverAvailable, required this.categories, required this.busy, required this.onToggle, required this.onEnable});
  final PushStatus status; final bool serverAvailable; final Map<String, bool> categories; final bool busy;
  final void Function(String category, bool value) onToggle; final VoidCallback onEnable;
  @override
  Widget build(BuildContext context) {
    final canToggle = status == PushStatus.granted && serverAvailable && !busy;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.notifications_active_outlined), title: Text('Thông báo trong ứng dụng'), subtitle: Text('Luôn bật, không phụ thuộc quyền push.')),
      Semantics(liveRegion: true, child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(pushStatusMessage(status), key: const Key('push-status')))),
      if (status == PushStatus.granted && !serverAvailable) const Text('Máy chủ chưa bật dịch vụ push; lựa chọn chưa có tác dụng.', key: Key('push-server-off')),
      if (status == PushStatus.denied) const Text('Muốn bật lại: mở Cài đặt của điện thoại → Ứng dụng → FootLeague → Thông báo, rồi quay lại đây.', key: Key('push-denied-help')),
      if (status == PushStatus.undetermined) Container(alignment: Alignment.centerLeft, padding: const EdgeInsets.only(bottom: Space.sm), child: FilledButton(onPressed: busy ? null : onEnable, child: const Text('Bật push trên thiết bị này'))),
      const Divider(),
      for (final e in pushCategoryLabels.entries) SwitchListTile(
        key: Key('push-${e.key}'), contentPadding: EdgeInsets.zero, title: Text(e.value), value: categories[e.key] ?? false,
        subtitle: canToggle ? null : const Text('Cần bật push trên thiết bị này để thay đổi'), onChanged: canToggle ? (v) => onToggle(e.key, v) : null),
    ]);
  }
}

/// FR-31 settings screen ("Cài đặt thông báo"): per-category push preferences (default OFF) and the device permission state.
class NotificationSettingsPage extends ConsumerStatefulWidget {
  const NotificationSettingsPage({super.key});
  @override
  ConsumerState<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends ConsumerState<NotificationSettingsPage> with ApiPage {
  PushStatus _status = PushStatus.unsupported; bool _serverAvailable = false; Map<String, bool> _categories = {};
  late final AppLifecycleListener _lifecycle;
  @override
  void initState() {
    super.initState(); Future.microtask(() => run(_load));
    // Back from the phone settings, where a refused permission may have just been allowed.
    _lifecycle = AppLifecycleListener(onResume: () { if (_status == PushStatus.denied && !busy) run(_load); });
  }
  @override
  void dispose() { _lifecycle.dispose(); super.dispose(); }
  void _apply(Map data) {
    _serverAvailable = (data['push'] as Map?)?['available'] == true;
    _categories = {for (final c in (data['categories'] as List).cast<Map>()) c['category'] as String: c['pushEnabled'] == true};
  }
  Future<void> _load() async {
    final was = _status;
    _status = await ref.read(pushPlatformProvider).status();
    if (was == PushStatus.denied && _status == PushStatus.granted) await _register();
    _apply((await auth.dio.get('me/notification-preferences')).data as Map);
  }
  Future<void> _toggle(String category, bool value) => run(() async {
    _apply((await auth.dio.put('me/notification-preferences', data: {'categories': {category: value}})).data as Map);
  });
  /// The OS permission alone is not enough: the server also needs this device's token. Say so when that part fails (no network, no Google Play services).
  Future<void> _register() async {
    var ok = false; String? code;
    try { ok = await ref.read(pushSessionProvider).register(); } on DioException catch (e) { code = (e.response?.data as Map?)?['code'] as String?; } catch (_) {}
    // P22.46: a device limit is not a network problem; say how to free a slot.
    notice = ok ? 'Đã đăng ký thiết bị nhận thông báo đẩy.'
      : code == 'DEVICE_LIMIT' ? 'Tài khoản đã đạt giới hạn số thiết bị nhận thông báo. Vào Trang cá nhân → Thiết bị đang đăng nhập, thu hồi thiết bị cũ rồi thử lại.'
      : 'Đã có quyền nhưng chưa đăng ký được thiết bị. Kiểm tra mạng rồi mở lại ứng dụng.';
  }
  Future<void> _enable() => run(() async {
    _status = await ref.read(pushPlatformProvider).enable();
    if (_status == PushStatus.granted) await _register();
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(maxWidth: 800, title: const Text('Cài đặt thông báo'), leading: BackButton(onPressed: () => goBack(context, '/notifications'))),
    body: PageBody(maxWidth: 800, padTop: false, children: [
      if (busy) const LinearProgressIndicator(),
      if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!))),
      const SizedBox(height: Space.sm),
      Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: NotificationSettingsView(status: _status, serverAvailable: _serverAvailable, categories: _categories, busy: busy, onToggle: _toggle, onEnable: _enable))),
    ]),
  );
}
