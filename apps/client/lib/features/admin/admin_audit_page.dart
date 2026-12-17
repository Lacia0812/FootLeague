import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/ui/ui.dart';
import '../teams/teams_pages.dart' show ApiPage;
import 'admin_roles_page.dart' show AdminPageHeader;

/// Vietnamese names for audit action codes; unknown codes are shown as-is (the log is append-only and grows with new features).
const auditActionLabels = {
  'ROLE_GRANTED': 'Cấp vai trò', 'ROLE_REVOKED': 'Thu hồi vai trò',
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
  'PRICE_RULE_CREATED': 'Thêm bảng giá', 'PRICE_RULE_DEACTIVATED': 'Ngưng bảng giá', 'RESOURCE_BLOCK_CREATED': 'Khóa khung giờ sân', 'RESOURCE_BLOCK_CANCELLED': 'Bỏ khóa khung giờ', 'BOOKING_PAYMENT_RECORDED': 'Ghi nhận thanh toán',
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
  String _day(DateTime? d) => d == null ? '' : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Scaffold(
      body: PageBody(maxWidth: 960, children: [
        const AdminPageHeader(icon: Icons.manage_search, title: 'Nhật ký hệ thống',
          description: 'Mọi thay đổi nghiệp vụ được ghi lại, không sửa và không xóa được: ai làm, lúc nào, với đối tượng nào và vì sao.'),
        if (busy) const LinearProgressIndicator(),
        if (notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(notice!, style: TextStyle(color: c.error)))),
        Card(child: Padding(padding: const EdgeInsets.all(Space.md), child: Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(width: 240, child: DropdownButtonFormField<String?>(
            initialValue: _action, isExpanded: true, decoration: const InputDecoration(labelText: 'Hành động'),
            items: [const DropdownMenuItem<String?>(value: null, child: Text('Tất cả')),
              for (final a in _actions) DropdownMenuItem<String?>(value: a, child: Text(auditActionLabels[a] ?? a, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _action = v))),
          SizedBox(width: 220, child: TextField(controller: _actor, decoration: const InputDecoration(labelText: 'Người thực hiện', hintText: 'Tên hoặc email'), onSubmitted: (_) => _filter())),
          OutlinedButton.icon(onPressed: () => _pick(true), icon: const Icon(Icons.event), label: Text(_from == null ? 'Từ ngày' : 'Từ ${_day(_from)}')),
          OutlinedButton.icon(onPressed: () => _pick(false), icon: const Icon(Icons.event), label: Text(_to == null ? 'Đến ngày' : 'Đến ${_day(_to)}')),
          FilledButton.icon(onPressed: busy ? null : _filter, icon: const Icon(Icons.filter_alt_outlined), label: const Text('Lọc')),
          if (_action != null || _actor.text.isNotEmpty || _from != null || _to != null)
            TextButton(onPressed: busy ? null : () { setState(() { _action = null; _actor.clear(); _from = null; _to = null; }); _filter(); }, child: const Text('Xóa bộ lọc')),
        ]))),
        SectionHeader('Trang $_page', subtitle: '${_items.length} mục${_hasMore ? ' · còn nữa' : ''}'),
        if (!busy && _items.isEmpty) const Card(child: EmptyState(icon: Icons.history, message: 'Không có mục nhật ký phù hợp.')),
        if (_items.isNotEmpty) Card(child: Column(children: [for (final (i, a) in _items.indexed) ...[
          if (i > 0) const Divider(height: 1),
          ListTile(
            leading: IconTile(icon: auditActionIcon(a['action'] as String?), color: AppColors.accentFor('${a['action']}'), size: 40),
            title: Text('${auditActionLabels[a['action']] ?? a['action']} · ${a['actor'] ?? 'Hệ thống'}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${DateTime.tryParse('${a['at']}')?.toLocal().toString().substring(0, 16) ?? ''} · ${a['objectType']}${auditReason(a['reason']) == null ? '' : ' — ${auditReason(a['reason'])}'}\n${a['action']}'),
            // The action code goes under the text, not in `trailing`: long codes took the whole row on a phone and broke the title into one letter per line.
            isThreeLine: true,
          ),
        ]])),
        Padding(padding: const EdgeInsets.symmetric(vertical: Space.md), child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: Space.sm, runSpacing: Space.sm, children: [
          OutlinedButton.icon(onPressed: busy || _page <= 1 ? null : () { _page--; run(_load); }, icon: const Icon(Icons.chevron_left), label: const Text('Trang trước')),
          OutlinedButton.icon(onPressed: busy || !_hasMore ? null : () { _page++; run(_load); }, icon: const Icon(Icons.chevron_right), label: const Text('Trang sau')),
        ])),
      ]),
    );
  }
}
