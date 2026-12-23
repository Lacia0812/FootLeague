import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/ui/ui.dart';
import '../teams/teams_pages.dart' show ApiPage;
import 'admin_roles_page.dart' show AdminPageHeader;

/// Vietnamese names for audit action codes; unknown codes are shown as-is (the log is append-only and grows with new features).
const _auditCommand = {
  'KICK_OFF': 'Khai cuộc', 'END_FIRST_HALF': 'Hết hiệp 1', 'START_SECOND_HALF': 'Bắt đầu hiệp 2', 'END_REGULAR_TIME': 'Hết giờ chính thức', 'START_EXTRA_TIME': 'Bắt đầu hiệp phụ', 'END_EXTRA_FIRST': 'Hết hiệp phụ 1',
  'START_EXTRA_SECOND': 'Bắt đầu hiệp phụ 2', 'END_EXTRA_TIME': 'Hết hiệp phụ', 'START_SHOOTOUT': 'Bắt đầu luân lưu', 'END_SHOOTOUT': 'Kết thúc luân lưu', 'PAUSE': 'Tạm dừng trận', 'RESUME': 'Tiếp tục trận',
};
const _auditDecision = {'APPROVE': 'duyệt', 'APPROVED': 'duyệt', 'REJECT': 'từ chối', 'REJECTED': 'từ chối', 'NEEDS_UPDATE': 'yêu cầu bổ sung', 'REVOKED': 'thu hồi', 'REVOKE': 'thu hồi', 'ACCEPTED': 'chấp nhận', 'CORRECT': 'sửa', 'VOID': 'hủy'};
const auditObjectLabels = {'registration': 'Hồ sơ đăng ký', 'match': 'Trận đấu', 'season': 'Mùa giải', 'user': 'Tài khoản', 'team': 'Đội', 'booking': 'Đặt sân', 'schedule': 'Lịch thi đấu', 'schedule_version': 'Lịch thi đấu',
  'venue': 'Sân', 'appeal': 'Khiếu nại', 'discipline': 'Kỷ luật', 'discipline_decision': 'Kỷ luật', 'competition': 'Giải đấu', 'organization': 'Tổ chức', 'role_binding': 'Vai trò', 'news': 'Tin tức', 'poll': 'Bình chọn', 'player': 'Cầu thủ'};
/// P22.46: Vietnamese name of any audit action, including ones built at runtime (REGISTRATION_APPROVE, MATCH_KICK_OFF, DISCIPLINE_REVOKED...). Never shows the raw code.
String auditActionLabel(String? code) {
  if (code == null || code.isEmpty) return 'Thao tác';
  final known = auditActionLabels[code]; if (known != null) return known;
  String? tail(String prefix) => code.startsWith(prefix) ? code.substring(prefix.length) : null;
  if (tail('MATCH_EVENT_') case final t?) return 'Sự kiện trận: ${_auditDecision[t] ?? 'thay đổi'}';
  if (tail('REGISTRATION_') case final t?) return t == 'REOPENED' ? 'Mở lại hồ sơ đăng ký' : 'Hồ sơ đăng ký: ${_auditDecision[t] ?? 'cập nhật'}';
  if (tail('DISCIPLINE_') case final t?) return 'Kỷ luật: ${_auditDecision[t] ?? 'cập nhật'}';
  if (tail('APPEAL_') case final t?) return 'Khiếu nại: ${_auditDecision[t] ?? 'cập nhật'}';
  if (tail('MATCH_') case final t?) { final cmd = _auditCommand[t]; if (cmd != null) return 'Điều hành trận: $cmd'; }
  return const {'AVAILABILITY_SET': 'Báo tham gia trận', 'DRAW_REGENERATED': 'Chia cặp lại', 'PREDICTION_MODEL_ACTIVATED': 'Bật mô hình dự đoán', 'SCHEDULE_ASSIGNMENT_CHANGED': 'Đổi phân công lịch'}[code] ?? 'Thao tác khác';
}

const auditActionLabels = {
  'ROLE_GRANTED': 'Cấp vai trò', 'ROLE_REVOKED': 'Thu hồi vai trò',
  'ACCOUNT_CREATED_BY_ADMIN': 'Tạo tài khoản', 'PASSWORD_RESET_BY_ADMIN': 'Đặt lại mật khẩu',
  'ACCOUNT_LOCKED': 'Khóa tài khoản', 'ACCOUNT_UNLOCKED': 'Mở khóa tài khoản', 'ACCOUNT_LOCK_EXPIRED': 'Hết hạn khóa',
  'SINGLE_APPROVER_ENABLED': 'Bật duyệt một người', 'SINGLE_APPROVER_DISABLED': 'Tắt duyệt một người',
  'COMPETITION_CREATED': 'Tạo giải đấu', 'SEASON_CREATED': 'Tạo mùa giải', 'SEASON_UPDATED': 'Sửa mùa giải', 'SEASON_STATUS_CHANGED': 'Chuyển trạng thái mùa',
  'SEASON_PUBLISHED': 'Công bố mùa giải', 'RULES_SAVED': 'Lưu điều lệ', 'RULES_LOCKED': 'Khóa điều lệ',
  'TEAM_CREATED': 'Tạo đội', 'REGISTRATION_SUBMITTED': 'Nộp hồ sơ đăng ký', 'REGISTRATION_EXCEPTION': 'Ngoại lệ hồ sơ', 'IDENTITY_REVIEW_DECIDED': 'Xử lý trùng danh tính',
  'DRAW_GENERATED': 'Bốc thăm/chia cặp', 'SCHEDULE_DRAFT_CREATED': 'Tạo lịch dự thảo', 'SCHEDULE_ASSIGNMENT_SET': 'Xếp trận', 'SCHEDULE_VALIDATED': 'Kiểm tra lịch',
  'SCHEDULE_PUBLISHED': 'Công bố lịch', 'OPTIMIZATION_ACCEPTED': 'Nhận lịch tối ưu', 'MATCH_POSTPONED': 'Hoãn trận', 'SCHEDULE_REPUBLISHED': 'Công bố lại lịch', 'REFEREE_ACCEPTED': 'Trọng tài nhận trận', 'REFEREE_DECLINED': 'Trọng tài từ chối trận', 'SEASON_SUSPENDED': 'Treo giải', 'SEASON_UNSUSPENDED': 'Mở lại giải', 'SEASON_DELETED': 'Xóa giải',
  'LINEUP_SUBMITTED': 'Nộp đội hình', 'LINEUP_SUBMITTED_LATE': 'Nộp đội hình trễ', 'LINEUPS_LOCKED': 'Khóa đội hình',
  'MATCH_KICK_OFF': 'Bắt đầu trận', 'MATCH_EVENT_RECORDED': 'Ghi sự kiện trận', 'MATCH_REPORT_SUBMITTED': 'Nộp biên bản', 'MATCH_REPORT_RETURNED': 'Trả lại biên bản',
  'RESULT_CONFIRMED': 'Xác nhận kết quả', 'RESULT_ADMINISTRATIVE': 'Kết quả hành chính', 'RESULT_REOPENED': 'Mở lại kết quả',
  'DISCIPLINE_APPROVED': 'Duyệt kỷ luật', 'APPEAL_SUBMITTED': 'Nộp khiếu nại', 'DATA_EXPORTED': 'Xuất dữ liệu',
  'VENUE_CREATED': 'Tạo sân', 'REFEREE_TEAM_CREATED': 'Tạo tổ trọng tài',
  'COMPETITION_UPDATED': 'Sửa giải đấu', 'COMPETITION_LOGO_SET': 'Đổi logo giải', 'COMPETITION_LOGO_REMOVED': 'Xóa logo giải', 'TEAM_UPDATED': 'Sửa đội', 'PLAYER_ADDED': 'Thêm cầu thủ', 'PLAYER_UPDATED': 'Sửa cầu thủ', 'PLAYER_UNLINKED': 'Gỡ liên kết tài khoản cầu thủ', 'PLAYER_REMOVED': 'Xóa cầu thủ',
  'REGISTRATION_CREATED': 'Tạo hồ sơ đăng ký', 'REGISTRATION_WITHDRAWN': 'Rút hồ sơ', 'REGISTRATION_APPROVE': 'Duyệt hồ sơ', 'REGISTRATION_REJECT': 'Từ chối hồ sơ', 'REGISTRATION_NEEDS_UPDATE': 'Yêu cầu bổ sung hồ sơ',
  'ROSTER_DRAFT_SAVED': 'Lưu danh sách cầu thủ', 'ROSTER_IMPORT_COMMITTED': 'Nhập danh sách từ CSV',
  'SCHEDULE_AUTO_ASSIGNED': 'Xếp lịch tự động', 'SCHEDULE_ASSIGNMENT_REMOVED': 'Gỡ phân công trận', 'SCHEDULE_DRAFT_DISCARDED': 'Hủy lịch dự thảo', 'SCHEDULE_CONFIG_UPDATED': 'Sửa cấu hình xếp lịch',
  'OPTIMIZATION_REQUESTED': 'Chạy tối ưu lịch', 'LINEUP_DRAFT_SAVED': 'Lưu nháp đội hình',
  'MATCH_STARTED': 'Bắt đầu trận', 'MATCH_PAUSED': 'Tạm dừng trận', 'MATCH_RESUMED': 'Tiếp tục trận', 'MATCH_PHASE_CHANGED': 'Chuyển hiệp', 'MATCH_CLOSED': 'Kết thúc trận', 'MATCH_UPDATED': 'Sửa trận',
  'MATCH_EVENT_CORRECTED': 'Sửa sự kiện trận', 'MATCH_SHOOTOUT_KICK': 'Ghi lượt sút luân lưu', 'MATCH_VIDEO_ADDED': 'Thêm video trận', 'MATCH_VIDEO_REMOVED': 'Gỡ video trận',
  'DISCIPLINE_REJECTED': 'Bác kỷ luật', 'APPEAL_DECIDED': 'Xử lý khiếu nại', 'APPEAL_ACCEPTED': 'Chấp nhận khiếu nại', 'APPEAL_REJECTED': 'Bác khiếu nại',
  'CONTENT_CREATED': 'Tạo nội dung', 'CONTENT_UPDATED': 'Sửa nội dung', 'CONTENT_PUBLISHED': 'Công bố nội dung', 'CONTENT_UNPUBLISHED': 'Gỡ công bố nội dung', 'CONTENT_ARCHIVED': 'Lưu trữ nội dung',
  'VENUE_UPDATED': 'Sửa sân', 'VENUE_DELETED': 'Xóa sân', 'VENUE_STATUS_CHANGED': 'Đổi trạng thái sân', 'PITCH_CREATED': 'Thêm sân con', 'PITCH_UPDATED': 'Sửa sân con', 'PITCH_STATUS_CHANGED': 'Đổi trạng thái sân con', 'PITCH_DELETED': 'Xóa sân con',
  'VENUE_BOOKING_SETTINGS_UPDATED': 'Sửa cài đặt cho thuê', 'VENUE_STAFF_ADDED': 'Thêm nhân viên sân', 'VENUE_STAFF_REMOVED': 'Gỡ nhân viên sân',
  'PRICE_RULE_CREATED': 'Thêm bảng giá', 'PRICE_RULE_DEACTIVATED': 'Ngưng bảng giá', 'RESOURCE_BLOCK_CREATED': 'Khóa khung giờ sân', 'RESOURCE_BLOCK_CANCELLED': 'Bỏ khóa khung giờ', 'BOOKING_PAYMENT_RECORDED': 'Ghi nhận thanh toán', 'BOOKING_TRANSFER_REPORTED': 'Khách báo chuyển khoản', 'BOOKING_TRANSFER_DECLINED': 'Chưa nhận được chuyển khoản',
  'AWARD_POLL_CREATED': 'Tạo bình chọn', 'FRIENDLY_INVITATION_POSTED': 'Đăng lời mời giao hữu', 'FRIENDLY_INVITATION_CANCELLED': 'Hủy lời mời giao hữu',
  'FRIENDLY_REQUEST_SENT': 'Gửi yêu cầu giao hữu', 'FRIENDLY_REQUEST_ACCEPTED': 'Nhận lời giao hữu', 'FRIENDLY_REQUEST_DECLINED': 'Từ chối giao hữu', 'FRIENDLY_REQUEST_WITHDRAWN': 'Rút yêu cầu giao hữu',
  'MATCH_END_FIRST_HALF': 'Hết hiệp 1', 'MATCH_START_SECOND_HALF': 'Bắt đầu hiệp 2', 'MATCH_END_REGULAR_TIME': 'Hết giờ chính thức', 'MATCH_START_EXTRA_TIME': 'Bắt đầu hiệp phụ', 'MATCH_END_EXTRA_FIRST': 'Hết hiệp phụ 1',
  'MATCH_START_EXTRA_SECOND': 'Bắt đầu hiệp phụ 2', 'MATCH_END_EXTRA_TIME': 'Hết hiệp phụ', 'MATCH_START_SHOOTOUT': 'Bắt đầu luân lưu', 'MATCH_END_SHOOTOUT': 'Kết thúc luân lưu', 'MATCH_PAUSE': 'Tạm dừng trận', 'MATCH_RESUME': 'Tiếp tục trận', 'SHOOTOUT_STARTED': 'Chọn đội sút luân lưu trước',
  'PREDICTION_MODEL_REGISTERED': 'Đăng ký mô hình dự đoán',
  'ORGANIZER_REQUESTED': 'Xin làm Ban tổ chức', 'ORGANIZER_REQUEST_APPROVED': 'Duyệt yêu cầu làm BTC', 'ORGANIZER_REQUEST_REJECTED': 'Từ chối yêu cầu làm BTC', 'ORGANIZER_REQUEST_CANCELLED': 'Hủy yêu cầu làm BTC',
};

/// Fixed English texts the server writes when nobody typed a reason; they only repeat the action's name.
const _machineReasons = {
  'Approved after review', 'Assignment removed from draft', 'Availability recorded by team staff', 'Baseline assignment', 'Booking settings updated', 'Cancellation policy published',
  'Cancelled by requester', 'Competition created', 'Competition logo changed', 'Competition logo removed', 'Competition updated', 'Content draft created',
  'Content edited', 'Draft discarded', 'Draft fixtures generated', 'First kicker chosen', 'Lineup draft saved', 'Lineup submitted',
  'Lineups verified and locked before kick-off', 'Live event', 'Manual assignment', 'Manual demo record', 'Player account unlinked', 'Player added to team',
  'Player availability', 'Player left team', 'Player updated', 'Price rule created', 'Price rule deactivated', 'Private data export',
  'Referee accepted the assignment', 'Referee command', 'Referee crew registered', 'Referee report submitted', 'Registration draft created', 'Registration submitted',
  'Roster draft saved', 'Roster imported from CSV', 'Schedule draft created', 'Schedule validation', 'Season created', 'Season details updated',
  'Shootout kick', 'Team appeal', 'Team created', 'Team updated', 'Venue registered', 'Venue staff added',
  'Venue staff removed', 'Video link attached', 'Video link removed',
};

/// The reason a person gave, or null when there is none worth showing.
String? auditReason(Object? raw) { final s = '${raw ?? ''}'.trim(); return s.isEmpty || _machineReasons.contains(s) ? null : s; }

/// Icon for an audit action, by its subject.
IconData auditActionIcon(String? a) {
  final s = a ?? '';
  if (s.startsWith('SCHEDULE') || s.startsWith('OPTIMIZATION')) return Icons.calendar_month_outlined;
  if (s.startsWith('REGISTRATION') || s.startsWith('ROSTER') || s.startsWith('IDENTITY')) return Icons.assignment_ind_outlined;
  if (s.startsWith('MATCH') || s.startsWith('LINEUP')) return Icons.sports_soccer_outlined;
  if (s.startsWith('RESULT') || s.startsWith('DISCIPLINE') || s.startsWith('APPEAL')) return Icons.fact_check_outlined;
  if (s.startsWith('SEASON') || s.startsWith('RULES') || s.startsWith('COMPETITION') || s.startsWith('DRAW')) return Icons.emoji_events_outlined;
  if (s.startsWith('VENUE') || s.startsWith('PITCH') || s.startsWith('PRICE') || s.startsWith('RESOURCE') || s.startsWith('BOOKING')) return Icons.stadium_outlined;
  if (s.startsWith('CONTENT')) return Icons.newspaper_outlined;
  if (s.startsWith('ROLE') || s.startsWith('ORGANIZER') || s.startsWith('ACCOUNT') || s.startsWith('SINGLE')) return Icons.admin_panel_settings_outlined;
  if (s.startsWith('DATA')) return Icons.download_outlined;
  return Icons.history;
}

/// Audit query parameters: only filled filters are sent; `to` is the day after the chosen date (exclusive upper bound).
Map<String, String> auditQuery({String? action, String actor = '', DateTime? from, DateTime? to, int page = 1}) => {
  if (action != null) 'action': action,
  if (actor.trim().isNotEmpty) 'actor': actor.trim(),
  if (from != null) 'from': DateTime(from.year, from.month, from.day).toUtc().toIso8601String(),
  if (to != null) 'to': DateTime(to.year, to.month, to.day + 1).toUtc().toIso8601String(),
  'page': '$page',
};

class AdminAuditPage extends ConsumerStatefulWidget {
  const AdminAuditPage({super.key});
  @override
  ConsumerState<AdminAuditPage> createState() => _AdminAuditPageState();
}

class _AdminAuditPageState extends ConsumerState<AdminAuditPage> with ApiPage {
  final _actor = TextEditingController();
  String? _action; DateTime? _from, _to; int _page = 1; bool _hasMore = false;
  List<Map> _items = []; List<String> _actions = [];

  @override
  void initState() { super.initState(); Future.microtask(() => run(_load)); }
  @override
  void dispose() { _actor.dispose(); super.dispose(); }

  Future<void> _load() async {
    final data = (await auth.dio.get('admin/audit-logs', queryParameters: auditQuery(action: _action, actor: _actor.text, from: _from, to: _to, page: _page))).data as Map;
    _items = (data['items'] as List).cast<Map>(); _hasMore = data['hasMore'] == true;
    _actions = (data['actions'] as List).cast<String>();
  }
  void _filter() { _page = 1; run(_load); }
  Future<void> _pick(bool from) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, firstDate: DateTime(now.year - 3), lastDate: now, initialDate: (from ? _from : _to) ?? now,
      helpText: from ? 'Từ ngày' : 'Đến ngày');
    if (d != null) setState(() => from ? _from = d : _to = d);
  }
  String _day(DateTime? d) => d == null ? '' : '${_two(d.day)}/${_two(d.month)}/${d.year}';
  bool _hasFilters() => _action != null || _actor.text.trim().isNotEmpty || _from != null || _to != null;
  void _clearFilters() {
    setState(() { _action = null; _actor.clear(); _from = null; _to = null; });
    _filter();
  }
  void _applyPresetDays(int? days) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    setState(() {
      if (days == null) {
        _from = null;
        _to = null;
      } else {
        _from = days <= 1 ? today : DateTime(today.year, today.month, today.day - (days - 1));
        _to = today;
      }
    });
    _filter();
  }
  int? _activePresetDays() {
    if (_from == null || _to == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (!_sameDay(_to!, today)) return null;
    final diff = DateTime.utc(today.year, today.month, today.day)
        .difference(DateTime.utc(_from!.year, _from!.month, _from!.day))
        .inDays;
    return switch (diff) { 0 => 1, 6 => 7, 29 => 30, _ => null };
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final groups = _groupAuditByDay(_items);
    return Scaffold(
      body: PageBody(maxWidth: 960, children: [
        const AdminPageHeader(icon: Icons.manage_search, title: 'Nhật ký hệ thống',
          description: 'Mọi thay đổi nghiệp vụ được ghi lại, không sửa và không xóa được: ai làm, lúc nào, với đối tượng nào và vì sao.'),
        if (busy) const Padding(padding: EdgeInsets.only(bottom: Space.sm), child: LinearProgressIndicator()),
        if (notice != null) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Semantics(liveRegion: true, child: Container(
          padding: const EdgeInsets.all(Space.md),
          decoration: BoxDecoration(color: c.errorContainer, borderRadius: BorderRadius.circular(Radii.field)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.error_outline, size: 20, color: c.onErrorContainer),
            const SizedBox(width: Space.sm),
            Expanded(child: Text(notice!, style: TextStyle(color: c.onErrorContainer))),
          ]),
        ))),
        _AuditFilterCard(
          actions: _actions,
          selectedAction: _action,
          actorController: _actor,
          from: _from,
          to: _to,
          busy: busy,
          hasFilters: _hasFilters(),
          activePresetDays: _activePresetDays(),
          dayFormatter: _day,
          onActionChanged: (v) => setState(() => _action = v),
          onClearAction: () { setState(() => _action = null); _filter(); },
          onActorChanged: (_) => setState(() {}),
          onClearActor: () { setState(() => _actor.clear()); _filter(); },
          onPickFrom: () => _pick(true),
          onClearFrom: () { setState(() => _from = null); _filter(); },
          onPickTo: () => _pick(false),
          onClearTo: () { setState(() => _to = null); _filter(); },
          onPreset: _applyPresetDays,
          onFilter: _filter,
          onClearAll: _clearFilters,
        ),
        SectionHeader('Trang $_page', subtitle: '${_items.length} mục${_hasMore ? ' · còn nữa' : ''}'),
        if (!busy && _items.isEmpty) const Card(child: EmptyState(icon: Icons.history, message: 'Không có mục nhật ký phù hợp.')),
        for (final entry in groups.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.md),
            child: _AuditDaySection(label: entry.key, items: entry.value),
          ),
        Padding(padding: const EdgeInsets.symmetric(vertical: Space.md), child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: Space.sm, runSpacing: Space.sm, children: [
          OutlinedButton.icon(onPressed: busy || _page <= 1 ? null : () { _page--; run(_load); }, icon: const Icon(Icons.chevron_left), label: const Text('Trang trước')),
          OutlinedButton.icon(onPressed: busy || !_hasMore ? null : () { _page++; run(_load); }, icon: const Icon(Icons.chevron_right), label: const Text('Trang sau')),
        ])),
      ]),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
DateTime? _localTime(Object? raw) => DateTime.tryParse('${raw ?? ''}')?.toLocal();
bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

String _dayLabel(DateTime? d) {
  if (d == null) return 'Không rõ ngày';
  final now = DateTime.now();
  final diff = DateTime.utc(now.year, now.month, now.day)
      .difference(DateTime.utc(d.year, d.month, d.day))
      .inDays;
  if (diff == 0) return 'Hôm nay';
  if (diff == 1) return 'Hôm qua';
  return '${_two(d.day)}/${_two(d.month)}/${d.year}';
}

String _hhmm(DateTime? d) => d == null ? '--:--' : '${_two(d.hour)}:${_two(d.minute)}';

Map<String, List<Map>> _groupAuditByDay(List<Map> items) {
  final groups = <String, List<Map>>{};
  for (final item in items) {
    final key = _dayLabel(_localTime(item['at']));
    groups.putIfAbsent(key, () => []).add(item);
  }
  return groups;
}

bool _isDangerAction(String s) =>
    s.contains('DELETED') ||
    s.contains('SUSPENDED') ||
    s.contains('REMOVED') ||
    s == 'ACCOUNT_LOCKED' ||
    s == 'ROLE_REVOKED' ||
    s.contains('REJECTED') ||
    s.endsWith('_REJECT') ||
    s.contains('CANCELLED') ||
    s.contains('DISCARDED') ||
    s.contains('DECLINED');

(IconData, Color, bool) _auditCategoryStyle(String? action, ColorScheme scheme, bool dark) {
  final s = action ?? '';
  final danger = _isDangerAction(s);
  final dangerColor = dark ? scheme.error : AppColors.live;
  final (IconData icon, Color categoryColor) = switch (s) {
    _ when s.startsWith('ACCOUNT') || s.startsWith('PASSWORD') => (Icons.person_outline, dark ? const Color(0xff7dd3fc) : AppColors.skyDeep),
    _ when s.startsWith('ROLE') || s.startsWith('ORGANIZER') || s.startsWith('SINGLE') => (Icons.admin_panel_settings_outlined, dark ? const Color(0xffc4b5fd) : AppColors.violet),
    _ when s.startsWith('SEASON') || s.startsWith('COMPETITION') || s.startsWith('RULES') || s.startsWith('DRAW') => (Icons.emoji_events_outlined, dark ? const Color(0xfffcd34d) : const Color(0xffb45309)),
    _ when s.startsWith('SCHEDULE') || s.startsWith('OPTIMIZATION') || s.startsWith('REFEREE') || s == 'MATCH_POSTPONED' => (Icons.calendar_month_outlined, dark ? const Color(0xff38bdf8) : AppColors.skyDeep),
    _ when s.startsWith('RESULT') || s.startsWith('DISCIPLINE') || s.startsWith('APPEAL') => (Icons.fact_check_outlined, dark ? const Color(0xff4ade80) : AppColors.green),
    _ => (auditActionIcon(action), AppColors.accentFor(s)),
  };
  return (icon, danger ? dangerColor : categoryColor, danger);
}

class _AuditFilterCard extends StatelessWidget {
  const _AuditFilterCard({
    required this.actions,
    required this.selectedAction,
    required this.actorController,
    required this.from,
    required this.to,
    required this.busy,
    required this.hasFilters,
    required this.activePresetDays,
    required this.dayFormatter,
    required this.onActionChanged,
    required this.onClearAction,
    required this.onActorChanged,
    required this.onClearActor,
    required this.onPickFrom,
    required this.onClearFrom,
    required this.onPickTo,
    required this.onClearTo,
    required this.onPreset,
    required this.onFilter,
    required this.onClearAll,
  });

  final List<String> actions;
  final String? selectedAction;
  final TextEditingController actorController;
  final DateTime? from, to;
  final bool busy, hasFilters;
  final int? activePresetDays;
  final String Function(DateTime?) dayFormatter;
  final ValueChanged<String?> onActionChanged;
  final VoidCallback onClearAction;
  final ValueChanged<String> onActorChanged;
  final VoidCallback onClearActor;
  final VoidCallback onPickFrom, onClearFrom, onPickTo, onClearTo;
  final ValueChanged<int?> onPreset;
  final VoidCallback onFilter, onClearAll;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final actorText = actorController.text.trim();
    return Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, box) {
        final actionField = DropdownButtonFormField<String?>(
          key: ValueKey(selectedAction),
          initialValue: selectedAction,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Hành động', prefixIcon: Icon(Icons.bolt_outlined)),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('Tất cả')),
            for (final a in actions) DropdownMenuItem<String?>(value: a, child: Text(auditActionLabel(a), overflow: TextOverflow.ellipsis)),
          ],
          onChanged: onActionChanged,
        );
        final actorField = TextField(
          controller: actorController,
          decoration: const InputDecoration(labelText: 'Người thực hiện', hintText: 'Tên hoặc email', prefixIcon: Icon(Icons.person_search_outlined)),
          onChanged: onActorChanged,
          onSubmitted: (_) => onFilter(),
        );
        if (box.maxWidth >= Breakpoints.compact) {
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: actionField),
            const SizedBox(width: Space.sm),
            Expanded(child: actorField),
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          actionField,
          const SizedBox(height: Space.sm),
          actorField,
        ]);
      }),
      const SizedBox(height: Space.sm),
      Wrap(spacing: Space.xs, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (final (days, label) in const [(1, 'Hôm nay'), (7, '7 ngày'), (30, '30 ngày')])
          ChoiceChip(
            label: Text(label),
            selected: activePresetDays == days,
            showCheckmark: false,
            onSelected: busy ? null : (selected) => onPreset(selected ? days : null),
          ),
        InputChip(
          avatar: Icon(Icons.event_outlined, size: 16, color: from != null ? c.onSecondaryContainer : c.onSurfaceVariant),
          label: Text(from == null ? 'Từ ngày' : 'Từ ${dayFormatter(from)}'),
          selected: from != null,
          showCheckmark: false,
          onPressed: busy ? null : onPickFrom,
          onDeleted: from == null || busy ? null : onClearFrom,
        ),
        InputChip(
          avatar: Icon(Icons.event_available_outlined, size: 16, color: to != null ? c.onSecondaryContainer : c.onSurfaceVariant),
          label: Text(to == null ? 'Đến ngày' : 'Đến ${dayFormatter(to)}'),
          selected: to != null,
          showCheckmark: false,
          onPressed: busy ? null : onPickTo,
          onDeleted: to == null || busy ? null : onClearTo,
        ),
      ]),
      if (selectedAction != null || actorText.isNotEmpty) ...[
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.xs, runSpacing: Space.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('Đang lọc:', style: t.labelSmall?.copyWith(color: c.onSurfaceVariant)),
          if (selectedAction != null)
            InputChip(
              label: Text(auditActionLabel(selectedAction), overflow: TextOverflow.ellipsis),
              selected: true,
              showCheckmark: false,
              onDeleted: busy ? null : onClearAction,
            ),
          if (actorText.isNotEmpty)
            InputChip(
              avatar: const Icon(Icons.person_outline, size: 16),
              label: Text(actorText, overflow: TextOverflow.ellipsis),
              selected: true,
              showCheckmark: false,
              onDeleted: busy ? null : onClearActor,
            ),
        ]),
      ],
      const SizedBox(height: Space.sm),
      Divider(height: 1, color: c.outlineVariant.withValues(alpha: .6)),
      const SizedBox(height: Space.sm),
      Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: Space.sm, runSpacing: Space.xs, children: [
        if (hasFilters) TextButton.icon(onPressed: busy ? null : onClearAll, icon: const Icon(Icons.close, size: 18), label: const Text('Xóa bộ lọc')),
        FilledButton.icon(onPressed: busy ? null : onFilter, icon: const Icon(Icons.filter_alt_outlined), label: const Text('Lọc')),
      ]),
    ])));
  }
}

class _AuditDaySection extends StatelessWidget {
  const _AuditDaySection({required this.label, required this.items});
  final String label;
  final List<Map> items;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(top: Space.xs, bottom: Space.sm),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(999)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.calendar_today_outlined, size: 14, color: c.primary),
              const SizedBox(width: 6),
              Text(label, style: t.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
          const SizedBox(width: Space.sm),
          Expanded(child: Divider(height: 1, color: c.outlineVariant)),
          const SizedBox(width: Space.sm),
          Text('${items.length} mục', style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)),
        ]),
      ),
      Card(child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
        child: Column(children: [
          for (final (i, item) in items.indexed)
            _AuditTimelineEntry(
              entry: item,
              isFirst: i == 0,
              isLast: i == items.length - 1,
            ),
        ]),
      )),
    ]);
  }
}

class _AuditTimelineEntry extends StatelessWidget {
  const _AuditTimelineEntry({required this.entry, required this.isFirst, required this.isLast});
  final Map entry;
  final bool isFirst, isLast;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final actionCode = entry['action'] as String?;
    final (icon, accent, danger) = _auditCategoryStyle(actionCode, c, dark);
    final title = auditActionLabel(actionCode);
    final actor = '${entry['actor'] ?? 'Hệ thống'}';
    final target = auditObjectLabels['${entry['objectType'] ?? ''}'.trim()] ?? '';
    final actorTarget = target.isEmpty ? actor : '$actor · $target';
    final reason = auditReason(entry['reason']);
    final timeText = _hhmm(_localTime(entry['at']));
    final lineColor = c.outlineVariant;

    return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 36,
        child: Column(children: [
          Container(width: 2, height: 10, color: isFirst ? Colors.transparent : lineColor),
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: dark ? .22 : .12),
              shape: BoxShape.circle,
              border: Border.all(color: accent.withValues(alpha: dark ? .55 : .35), width: 1.5),
            ),
            child: Icon(icon, size: 17, color: accent),
          ),
          Expanded(child: Container(width: 2, color: isLast ? Colors.transparent : lineColor)),
        ]),
      ),
      const SizedBox(width: Space.sm + 2),
      Expanded(child: Padding(
        padding: EdgeInsets.only(top: 8, bottom: isLast ? 8 : Space.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(
              title,
              style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: danger ? accent : c.onSurface),
            )),
            const SizedBox(width: Space.sm),
            Text(
              timeText,
              style: t.labelMedium?.copyWith(
                color: c.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ]),
          const SizedBox(height: 2),
          Text(
            actorTarget,
            style: t.bodyMedium?.copyWith(color: c.onSurface.withValues(alpha: .85)),
          ),
          if (reason != null) Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              reason,
              style: t.bodySmall?.copyWith(color: c.onSurfaceVariant, fontStyle: FontStyle.italic),
            ),
          ),
          if (actionCode != null && actionCode.isNotEmpty) Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              actionCode,
              style: t.labelSmall?.copyWith(color: c.onSurfaceVariant.withValues(alpha: .7)),
            ),
          ),
          if (!isLast) Padding(padding: const EdgeInsets.only(top: Space.sm + 2), child: Divider(height: 1, color: c.outlineVariant.withValues(alpha: .55))),
        ]),
      )),
    ]));
  }
}
