import '../booking/booking_models.dart' show rangeLabel;
import '../../shared/ui/ui.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/realtime/providers.dart';
import '../booking/booking_models.dart' show formatVnd;
import '../competition/fixtures_tab.dart' show DayCard, dayTitle;
import '../teams/teams_pages.dart' show ApiPage;

const _kinds = {'RESULT_CONFIRMED': 'Kết quả chính thức', 'MATCH_STARTED': 'Trận đã bắt đầu', 'NEWS_PUBLISHED': 'Tin mới', 'MATCH_POSTPONED': 'Trận bị hoãn'};
const _registrationStatus = {'APPROVED': 'Hồ sơ đăng ký được duyệt', 'REJECTED': 'Hồ sơ đăng ký bị từ chối', 'NEEDS_UPDATE': 'Hồ sơ đăng ký cần bổ sung'};
String _money(Map p) => p['amount'] is num ? formatVnd(p['amount'] as num) : 'tiền';
String notificationTitle(Map n) {
  final p = (n['payload'] as Map?) ?? const {};
  switch (n['eventType']) {
    case 'NEWS_PUBLISHED': return 'Tin mới: ${p['title'] ?? ''}';
    case 'SCHEDULE_PUBLISHED': return 'Lịch thi đấu đã công bố: ${p['season'] ?? ''}';
    case 'SCHEDULE_CHANGED': return 'Lịch thi đấu thay đổi: ${p['season'] ?? ''}${p['changedMatches'] is int ? ' (${p['changedMatches']} trận)' : ''}';
    case 'ORGANIZER_REQUEST_APPROVED': return 'Yêu cầu làm Ban tổ chức được duyệt: ${p['orgName'] ?? ''}. Bạn có thể tạo giải ngay.';
    case 'ORGANIZER_REQUEST_REJECTED': return 'Yêu cầu làm Ban tổ chức bị từ chối: ${p['orgName'] ?? ''} (${p['reason'] ?? ''})';
    case 'BOOKING_REQUESTED': return 'Yêu cầu đặt sân mới ${p['code'] ?? ''}: ${p['venueName'] ?? ''} ${_when(p)}';
    case 'BOOKING_SERIES_REQUESTED': return 'Yêu cầu đặt cố định ${p['weeks'] ?? ''} tuần (${p['sessions'] ?? ''} buổi): ${p['venueName'] ?? ''}${p['autoConfirmed'] == true ? ' — đã tự động xác nhận' : ''}';
    case 'BOOKING_CONFIRMED': return 'Chủ sân đã xác nhận ${p['code'] ?? ''}: ${p['venueName'] ?? ''} ${_when(p)}. Mở lượt đặt để xem cách thanh toán.';
    case 'BOOKING_TRANSFER_REPORTED': return 'Khách báo đã chuyển ${_money(p)} cho ${p['code'] ?? ''}: ${p['venueName'] ?? ''}. Kiểm tra tài khoản rồi xác nhận.';
    case 'BOOKING_TRANSFER_CONFIRMED': return 'Sân đã nhận ${_money(p)} cho ${p['code'] ?? ''}: ${p['venueName'] ?? ''}';
    case 'BOOKING_TRANSFER_DECLINED': return 'Sân chưa thấy tiền chuyển khoản của ${p['code'] ?? ''}: ${p['venueName'] ?? ''}${_why(p)}';
    case 'BOOKING_REJECTED': return 'Chủ sân từ chối ${p['code'] ?? ''}: ${p['venueName'] ?? ''}${_why(p)}';
    case 'BOOKING_CANCELLED': return 'Lượt đặt ${p['code'] ?? ''} bị hủy: ${p['venueName'] ?? ''}${_why(p)}';
    case 'BOOKING_CANCELLED_BY_CUSTOMER': return 'Khách hủy ${p['code'] ?? ''}: ${p['venueName'] ?? ''} ${_when(p)}${_why(p)}';
    case 'BOOKING_RESCHEDULED': return 'Lượt đặt ${p['code'] ?? ''} đổi giờ: ${p['venueName'] ?? ''} ${_when(p)}';
    case 'BOOKING_COMPLETED': return 'Đã hoàn thành ${p['code'] ?? ''} tại ${p['venueName'] ?? ''}. Cảm ơn bạn!';
    case 'BOOKING_NO_SHOW': return 'Lượt ${p['code'] ?? ''} được ghi là không đến: ${p['venueName'] ?? ''}';
    case 'BOOKING_EXPIRED': return 'Lượt đặt ${p['code'] ?? ''} đã hết hạn: ${p['venueName'] ?? ''} (${p['reason'] == 'Hold expired before the request was sent' ? 'chưa gửi yêu cầu kịp' : 'chủ sân chưa xác nhận kịp'})';
    case 'REFEREE_DECLINED': return 'Trọng tài từ chối trận ${p['home'] ?? ''} – ${p['away'] ?? ''}: ${p['referee'] ?? ''} (${p['reason'] ?? ''})';
    case 'REGISTRATION_DECIDED': return '${_registrationStatus[p['status']] ?? 'Hồ sơ đăng ký đổi trạng thái'}: ${p['team'] ?? ''} – ${p['season'] ?? ''}${_why(p)}${p['status'] == 'NEEDS_UPDATE' ? '. Mở hồ sơ để bổ sung.' : ''}';
    case 'MATCH_POSTPONED': return 'Trận bị hoãn: ${p['home'] ?? ''} – ${p['away'] ?? ''}${_why(p)}';
  }
  return '${_kinds[n['eventType']] ?? n['eventType']}: ${p['home'] ?? ''} – ${p['away'] ?? ''}';
}

/// Deep link of a notification; the target page re-checks permission on the server (a registration page answers 403 to anyone but its team/organizer).
String? notificationRoute(Map n) {
  final p = (n['payload'] as Map?) ?? const {};
  return switch (n['targetType']) {
    'MATCH' => '/matches/${n['targetId']}',
    'SEASON' when p['slug'] is String => '/seasons/${Uri.encodeComponent(p['slug'] as String)}',
    'REGISTRATION' => '/registrations/${n['targetId']}',
    'BOOKING' => '/bookings/${n['targetId']}',
    'ORGANIZER_REQUEST' => n['eventType'] == 'ORGANIZER_REQUEST_APPROVED' ? '/manage' : '/dashboard',
    _ => null,
  };
}

/// Same deep link for a tapped push: FCM data is flat strings. Anything unexpected opens the notification list instead.
String pushRoute(Map<String, String> data) {
  if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(data['targetId'] ?? '')) return '/notifications';
  return notificationRoute({...data, 'payload': {'slug': ?data['slug']}}) ?? '/notifications';
}

/// A10/W13: notifications with read/unread state. Opening one marks it read and deep-links to its target (match, season or the team's registration).
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});
  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> with ApiPage {
  List<Map> _rows = []; bool _unreadOnly = false;
  StreamSubscription<Map>? _sub;
  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  Future<void> _load() async {
    final d = (await auth.dio.get('me/notifications')).data as Map;
    _rows = (d['notifications'] as List).cast<Map>(); ref.read(unreadProvider.notifier).state = d['unread'] as int;
    _sub ??= ref.read(liveSyncProvider).notifications.listen((_) => run(_load));
  }
  @override
  void dispose() { _sub?.cancel(); super.dispose(); }
  static IconData _icon(Object? type) => switch (type) { 'RESULT_CONFIRMED' => Icons.verified_outlined, 'MATCH_STARTED' => Icons.sports_soccer, 'NEWS_PUBLISHED' => Icons.article_outlined, 'SCHEDULE_PUBLISHED' || 'SCHEDULE_CHANGED' || 'MATCH_POSTPONED' => Icons.event_note_outlined, 'REGISTRATION_DECIDED' => Icons.assignment_turned_in_outlined, 'REFEREE_DECLINED' => Icons.person_off_outlined, 'ORGANIZER_REQUEST_APPROVED' || 'ORGANIZER_REQUEST_REJECTED' => Icons.how_to_reg_outlined, String s when s.startsWith('BOOKING_') => Icons.stadium_outlined, _ => Icons.notifications_none };
  @override
  Widget build(BuildContext context) {
    final unread = _rows.where((n) => n['read'] != true).length;
    final days = <String, List<Map>>{};
    for (final n in _rows) { if (!_unreadOnly || n['read'] != true) (days[notificationDay(n, DateTime.now())] ??= []).add(n); }
    return Scaffold(
      appBar: PageBar(maxWidth: 800, title: const Text('Thông báo'), actions: [
        TextButton(onPressed: busy || _rows.every((n) => n['read'] == true) ? null : () => run(() async { await auth.dio.post('me/notifications/read-all'); await _load(); }), child: const Text('Đã đọc tất cả')),
        IconButton(tooltip: 'Cài đặt thông báo', icon: const Icon(Icons.settings_outlined), onPressed: () => context.go('/settings/notifications')),
      ]),
      body: PageBody(maxWidth: 800, padTop: false, children: [
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: NoticeBanner(notice!))),
        if (_rows.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
          ChoiceChip(label: const Text('Tất cả'), selected: !_unreadOnly, onSelected: (_) => setState(() => _unreadOnly = false)),
          ChoiceChip(label: Text(unread > 0 ? 'Chưa đọc ($unread)' : 'Chưa đọc'), selected: _unreadOnly, onSelected: (_) => setState(() => _unreadOnly = true)),
        ])),
        if (!busy && _rows.isEmpty) const Padding(padding: EdgeInsets.only(top: Space.md), child: Card(child: EmptyState(keeper: true, icon: Icons.notifications_none, message: 'Chưa có thông báo.')))
        else if (_rows.isNotEmpty && days.isEmpty) const Padding(padding: EdgeInsets.only(top: Space.md), child: Card(child: EmptyState(icon: Icons.mark_email_read_outlined, message: 'Bạn đã đọc hết thông báo.'))),
        for (final day in days.entries) DayCard(title: day.key, count: day.value.length, unit: 'thông báo', children: [for (final n in day.value) _tile(n)]),
      ]),
    );
  }

  Widget _tile(Map n) {
    final c = Theme.of(context).colorScheme; final at = DateTime.tryParse('${n['createdAt']}')?.toLocal(); final read = n['read'] == true;
    return Container(color: read ? null : c.primaryContainer.withValues(alpha: .25), child: ListTile(
      leading: Stack(clipBehavior: Clip.none, children: [
        CircleAvatar(backgroundColor: c.surfaceContainerHighest, child: Icon(_icon(n['eventType']), color: c.primary)),
        if (!read) Positioned(right: -2, top: -2, child: Container(width: 10, height: 10, decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle, border: Border.all(color: c.surface, width: 1.5)))),
      ]),
      title: Text(notificationTitle(n), style: read ? null : const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text('${read ? 'Đã đọc' : 'Chưa đọc'}${at == null ? '' : ' • ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}'}'),
      trailing: notificationRoute(n) == null ? null : Icon(Icons.chevron_right, color: c.onSurfaceVariant),
      onTap: () async { await run(() async { await auth.dio.post('me/notifications/${n['id']}/read'); await _load(); }); if (!mounted) return; final to = notificationRoute(n); if (to != null) context.go(to); }));
  }
}

/// Heading of the day a notification belongs to: "Hôm nay", "Hôm qua" or the full date.
String notificationDay(Map n, DateTime now) {
  final at = DateTime.tryParse('${n['createdAt']}')?.toLocal(); if (at == null) return 'Trước đây';
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
  return switch (days) { 0 => 'Hôm nay', 1 => 'Hôm qua', _ => dayTitle({'startsAt': n['createdAt']}) };
}

String _when(Map p) => p['startsAt'] is String && p['endsAt'] is String ? rangeLabel(p['startsAt'] as String, p['endsAt'] as String) : '';
String _why(Map p) => (p['reason'] as String?)?.isNotEmpty == true ? ' (${p['reason']})' : '';
