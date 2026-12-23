import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../booking/booking_models.dart' show rangeLabel;
import '../auth/auth_page.dart' show authErrorMessage;
import '../auth/auth_repository.dart';
import '../exports/export_actions.dart';
import 'competition_logo.dart';
import 'public_seasons_page.dart';
import 'season_detail_page.dart' show RulesView;
import '../../core/feature_flags.dart';
import '../../shared/ui/ui.dart';
import '../../shared/main_shell.dart' show isAdminMode;
import '../admin/admin_season_actions.dart';

String apiMessage(DioException error) {
  final data = error.response?.data;
  if (data is Map) {
    // P22.08: a publication blocked by a pitch occupant names it (booking code, maintenance or another season's match).
    final clash = (data['fieldErrors'] as Map?)?['conflict'];
    if (data['code'] == 'RESOURCE_CONFLICT' && clash is List && clash.length >= 7) {
      final who = switch (clash[0]) { 'BOOKING' => 'lượt khách đặt sân mã ${clash[2]} (chọn giờ/sân khác hoặc trao đổi với chủ sân)', 'MAINTENANCE' => 'lịch bảo trì', _ => 'một trận đã công bố của mùa giải khác' };
      final what = switch (clash[1]) { 'PITCH' => 'sân ${clash[5]}', 'TEAM' => 'đội', _ => 'trọng tài' };
      return 'Không công bố được: trận ${clash[6]} trùng $who ở $what lúc ${rangeLabel('${clash[3]}', '${clash[4]}')}. Lịch đang áp dụng giữ nguyên.';
    }
    // P22.46: the API sends field details as `fieldErrors` (not `fields`); shown in Vietnamese, after the code's own sentence.
    final fieldText = fieldErrorsText(data['fieldErrors']);
    if (data['code'] == 'INVALID_RULES') return 'Điều lệ chưa hợp lệ với thể thức đã chọn${fieldText.isEmpty ? '.' : ':\n$fieldText'}';
    if (fieldText.isNotEmpty && const {'INVALID_INPUT', 'VALIDATION_FAILED', 'REQUEST_REJECTED', null}.contains(data['code'])) return 'Hãy kiểm tra lại:\n$fieldText';
    return switch (data['code']) {
      'RATE_LIMITED' => 'Đang có quá nhiều yêu cầu cùng lúc. Vui lòng chờ một phút rồi thử lại.',
      'CSRF_REJECTED' => 'Phiên xác thực không còn hợp lệ. Vui lòng đăng nhập lại.',
      'INVALID_IMAGE' => 'Ảnh không đúng định dạng hoặc quá kích thước cho phép.',
      'USER_NOT_ACTIVE' => 'Tài khoản này hiện không hoạt động.',
      'MANAGED_TEAM_LIMIT' => 'Bạn chỉ có thể quản lý tối đa 20 đội.',
      'TEAM_PLAYER_LIMIT' => 'Mỗi đội chỉ có thể có tối đa 60 cầu thủ.',
      'SELF_REVIEW_FORBIDDEN' => 'Bạn không thể tự duyệt hồ sơ của đội mình quản lý.',
      'NOT_LINKED' => 'Cầu thủ chưa liên kết với tài khoản nào.',
      'ALREADY_APPROVED' => 'Đội đã được duyệt vào mùa giải. Hãy tải lại danh sách.',
      'SEASON_STARTED' => 'Mùa giải đã bắt đầu, không thể đổi ngày khai mạc hoặc hạn đăng ký.',
      'INVALID_SEEDING' => 'Danh sách hạt giống phải có mỗi đội đúng một lần.',
      'NO_BYE_IMPOSSIBLE' => 'Không đủ đội để chia cặp mà không có đội được miễn thi đấu vòng đầu.',
      'REFEREE_IN_OTHER_ORGANIZATION' => 'Trọng tài này đang thuộc đơn vị tổ chức khác.',
      'MATCH_NOT_SCHEDULED' => 'Trận không còn ở trạng thái chờ thi đấu.',
      'SCHEDULE_NOT_EDITABLE' => 'Phiên bản lịch này không còn cho phép chỉnh sửa. Hãy tải lại.',
      'ALREADY_PUBLISHED' => 'Lịch đã được công bố. Hãy tải lại.',
      'NOT_PUBLISHED' => 'Chưa có lịch chính thức để thực hiện thao tác này.',
      'MATCH_NOT_MOVABLE' => 'Trạng thái hiện tại của trận không cho phép dời lịch.',
      'OPTIMIZATION_RUNNING' => 'Đang có một lần tối ưu lịch chạy. Vui lòng chờ hoàn tất.',
      'NO_USABLE_CANDIDATE' => 'Chưa có phương án hợp lệ để áp dụng.',
      'STALE_OPTIMIZATION' => 'Dữ liệu lịch đã thay đổi nên phương án này hết hiệu lực. Hãy chạy tối ưu lại.',
      'TEAMS_NOT_DECIDED' => 'Chưa xác định đủ hai đội của trận này.',
      'MATCH_STARTED' => 'Trận đã bắt đầu, không thể cập nhật nữa.',
      'MATCH_CLOSED' => 'Trận đã đóng, không thể ghi thêm sự kiện.',
      'PLAYER_NOT_IN_LINEUP' => 'Cầu thủ không có trong đội hình trận này.',
      'EVENT_VOIDED' => 'Sự kiện này đã được hủy trước đó.',
      'INVALID_MINUTE' => 'Phút thi đấu không hợp lệ.',
      'ASSIST_INVALID' => 'Cầu thủ kiến tạo không hợp lệ (phải cùng đội và khác người ghi bàn).',
      'SUBSTITUTE_REQUIRED' => 'Hãy chọn cầu thủ vào sân.',
      'WRONG_KICKING_TEAM' => 'Chưa đến lượt sút của đội này.',
      'KICKER_NOT_ELIGIBLE' => 'Cầu thủ này không đủ điều kiện sút luân lưu.',
      'KICKER_ALREADY_TOOK' => 'Cầu thủ đã sút trong vòng này.',
      'SHOOTOUT_DECIDED' => 'Loạt luân lưu đã có đội thắng.',
      'MATCH_NOT_FINISHED' => 'Trận chưa kết thúc nên chưa thể gửi biên bản.',
      'REPORT_SUPERSEDED' => 'Biên bản đã được thay bằng bản mới. Hãy tải lại trận đấu.',
      'STALE_DECISION' => 'Quyết định kỷ luật vừa được người khác cập nhật. Hãy tải lại.',
      'STALE_APPEAL' => 'Khiếu nại vừa thay đổi. Hãy tải lại trước khi xử lý.',
      'MATCH_SLOT_UNAVAILABLE' => 'Không thể mở lại trận vì khung giờ cũ đã có lịch khác. Hãy dời lịch hoặc giải phóng khung giờ trước.',
      'NO_PITCHES' => 'Cần ít nhất một sân con đang hoạt động. Hãy thêm sân con trước.',
      'USER_NOT_FOUND' => 'Không tìm thấy tài khoản đang hoạt động với email này. Hãy kiểm tra lại email.',
      'ALREADY_OWNER' => 'Tài khoản này đã là người quản lý sân này.',
      'DEVICE_LIMIT' => 'Đã đạt giới hạn số thiết bị nhận thông báo. Hãy đăng xuất bớt thiết bị cũ ở Trang cá nhân.',
      'IDEMPOTENCY_CONFLICT' => 'Yêu cầu trùng mã nhưng khác nội dung. Hãy gửi lại.',
      'ASSISTANT_BUSY' => 'Câu hỏi trước đang được xử lý. Vui lòng chờ.',
      'APPEAL_WINDOW_CLOSED' || 'APPEAL_DEADLINE_PASSED' => 'Đã quá hạn gửi khiếu nại.',
      'ALREADY_APPEALED' => 'Quyết định này đã có khiếu nại.',
      'SEASON_SUSPENDED' => 'Mùa giải đang bị Quản trị viên treo: tạm thời không thể thao tác. Liên hệ quản trị để biết lý do.',
      'FORMAT_LOCKED' => 'Thể thức đã bị khóa, không thể đổi.',
      'RULES_LOCKED' => 'Điều lệ đã khóa, không thể sửa.',
      'VERSION_CONFLICT' => 'Dữ liệu đã thay đổi. Hãy tải lại trước khi lưu.',
      'SLUG_TAKEN' => 'Slug đã được dùng.',
      'SLUG_LOCKED' => 'Slug đã công bố nên không thể đổi.',
      'INVALID_TRANSITION' => 'Thao tác không hợp lệ ở trạng thái hiện tại.',
      'SCHEDULE_REQUIRED' => 'Cần công bố lịch thi đấu trước khi chuyển sang đã có lịch.',
      'SEASON_CLOSED' => 'Mùa giải đã đóng.',
      'DUPLICATE_SHIRT' => 'Hai cầu thủ trùng số áo.',
      'DUPLICATE_NAME' => 'Tên này đã tồn tại, hãy chọn tên khác.',
      'PITCH_IN_USE' => 'Sân con đã có lịch thi đấu, lượt đặt hoặc lịch khóa nên không xóa được; hãy chuyển sang ngưng hoạt động.',
      'VENUE_IN_USE' => 'Sân đã có lịch thi đấu, lượt đặt, bảng giá hoặc nhân viên nên không xóa được; hãy ngưng hoạt động để giữ lịch sử.',
      'INVALID_ROSTER' => 'Danh sách không hợp lệ (số lượng hoặc cầu thủ ngoài đội).',
      'DEADLINE_PASSED' => 'Đã quá hạn nộp hồ sơ.',
      'REGISTRATION_CLOSED' => 'Mùa giải không mở đăng ký.',
      'REGISTRATION_LOCKED' => 'Hồ sơ đã khóa.',
      'ALREADY_REGISTERED' => 'Đội đã có hồ sơ cho mùa này.',
      'PLAYER_ALREADY_APPROVED' => 'Một cầu thủ đã được duyệt cho đội khác trong mùa này.',
      'DUPLICATE_PERSON' => 'Cùng một người đã được duyệt cho đội khác.',
      'IDENTITY_REVIEW_PENDING' => 'Cần đối chiếu danh tính nghi trùng trước khi duyệt.',
      'ALREADY_DECIDED' => 'Hồ sơ này đã được quyết định.',
      'SEASON_FULL' => 'Mùa giải đã đủ số đội.',
      'INVALID_STATE' => 'Trạng thái hiện tại không cho phép thao tác này.',
      'PENDING_REGISTRATIONS' => 'Còn hồ sơ đã nộp chưa được quyết định.',
      'ROSTERS_NOT_LOCKED' => 'Cần chốt danh sách đội trước khi tạo lịch.',
      'SEASON_NOT_READY' => 'Cần chốt danh sách đội trước khi tạo lịch.',
      'RULES_NOT_LOCKED' => 'Cần khóa điều lệ trước khi tạo lịch.',
      'FIXTURES_IN_USE' => 'Lịch đã có trận được xếp hoặc đã diễn ra nên không sinh lại được.',
      'TEAM_COUNT_OUT_OF_RANGE' => 'Số đội đã duyệt nằm ngoài khoảng điều lệ cho phép.',
      'FORMAT_NOT_IMPLEMENTED' => 'Thể thức này sẽ được hỗ trợ ở giai đoạn sau.',
      'SCHEDULE_VIOLATION' => 'Lịch vi phạm ràng buộc cứng (trùng sân/đội/trọng tài hoặc thiếu thời gian nghỉ); lịch cũ được giữ nguyên.',
      'NOT_VALIDATED' => 'Cần kiểm tra lại lịch trước khi công bố (dữ liệu đầu vào đã đổi).',
      'STALE_SCHEDULE' => 'Đã có lịch khác được công bố sau bản nháp này; hãy tạo bản nháp mới.',
      'DRAFT_EXISTS' => 'Đang có một bản nháp chưa hoàn tất.',
      'RESOURCE_CONFLICT' => 'Sân, đội hoặc trọng tài đã bị lịch khác chiếm.',
      'NO_DRAW' => 'Cần chia cặp đấu trước khi xếp lịch.',
      'NO_RESOURCES' => 'Cần ít nhất một sân và một tổ trọng tài.',
      'REFEREE_NOT_FOUND' => 'Không tìm thấy tài khoản trọng tài với email đã nhập.',
      'MATCH_NOT_POSTPONABLE' => 'Chỉ hoãn được trận đã có lịch.',
      'LINEUP_INVALID' => 'Đội hình vi phạm điều kiện (xem danh sách lỗi bên dưới hoặc dùng Kiểm tra lại).',
      'LINEUP_NOT_READY' => 'Chưa thể khóa: một đội thiếu đội hình hoặc có cầu thủ không đủ điều kiện.',
      'LINEUP_LOCKED' => 'Đội hình đã khóa hoặc trận đã bắt đầu.',
      'LINEUP_DEADLINE_PASSED' => 'Đã quá hạn nộp đội hình; cần BTC cho phép ngoại lệ.',
      'STALE_LINEUP' => 'Đội hình vừa được người khác thay đổi; hãy tải lại.',
      'STALE_MATCH_VERSION' => 'Trận vừa thay đổi; hãy tải lại trạng thái trực tiếp.',
      'MATCH_PAUSED' => 'Trận đang tạm dừng; hãy tiếp tục trước.',
      'MATCH_NOT_LIVE' => 'Trận không ở trạng thái cho phép ghi sự kiện này.',
      'PLAYER_NOT_ON_PITCH' => 'Cầu thủ không ở trên sân tại thời điểm đó.',
      'PLAYER_SENT_OFF' => 'Cầu thủ đã bị đuổi khỏi sân.',
      'SUBSTITUTION_LIMIT' => 'Đã quá số lượt thay người cho phép.',
      'SUBSTITUTION_WINDOWS_LIMIT' => 'Đã quá số lần dừng trận để thay người.',
      'SUBSTITUTE_UNAVAILABLE' => 'Cầu thủ vào sân không phải dự bị còn lượt.',
      'TIE_UNRESOLVED' => 'Trận loại trực tiếp cần có đội thắng (hiệp phụ hoặc luân lưu).',
      'SELF_APPROVAL' => 'Người gửi biên bản không được tự duyệt.',
      'BRANCH_STARTED' => 'Trận phụ thuộc đã bắt đầu hoặc đã có đội hình; không thể mở lại.',
      'STALE_REPORT' => 'Sự kiện đã đổi sau khi gửi biên bản; hãy trả lại để lập biên bản mới.',
      'UNSUPPORTED_CONFIG' => 'Cấu hình bảng/thể thức không hợp lệ (số đội, số bảng hoặc số đội đi tiếp).',
      'PLAYER_ALREADY_IN_TEAM' => 'Cầu thủ đã có trong đội.',
      'EXPORT_TOO_LARGE' => 'Dữ liệu xuất quá lớn (tối đa 5000 dòng).',
      'SLOT_TAKEN' => switch (data['conflict']) {
        'MATCH' => 'Khung giờ này đã có trận đấu của giải.',
        'MAINTENANCE' => 'Sân đang bảo trì trong khung giờ này.',
        _ => 'Khung giờ vừa được người khác giữ hoặc đặt. Hãy chọn giờ khác.',
      },
      'HOLD_EXPIRED' => 'Giữ chỗ đã hết hạn (10 phút) và khung giờ đã được nhả. Hãy đặt lại.',
      'HOLD_LIMIT' => 'Bạn đang giữ quá nhiều chỗ chưa được xác nhận. Hãy chờ xác nhận hoặc hủy bớt.',
      'OUTSIDE_OPENING_HOURS' => 'Khung giờ nằm ngoài giờ mở cửa của sân.',
      'INVALID_BOOKING_TIME' => 'Thời gian đặt không hợp lệ (bội số của khung giờ, tối đa 4 giờ, cùng một ngày, trong 180 ngày tới).',
      'NO_PRICE_RULE' => 'Khung giờ này chưa có bảng giá nên chưa thể đặt.',
      'BOOKING_STATE_INVALID' => 'Trạng thái đặt sân hiện tại không cho phép thao tác này.',
      'BOOKING_STARTED' => 'Lịch đặt đã bắt đầu nên không thể hủy hoặc đổi.',
      'BOOKING_NOT_STARTED' => 'Lịch đặt chưa đến giờ bắt đầu.',
      'RESCHEDULE_TOO_LATE' => 'Chính sách không cho đổi giờ sát giờ chơi như vậy.',
      'RESCHEDULE_LIMIT' => 'Đã hết số lần đổi giờ theo chính sách.',
      'PAYMENT_EXCEEDS_DUE' => 'Số tiền ghi nhận vượt quá số phải thu.',
      'VIETQR_UNAVAILABLE' => 'Lượt này không còn khoản cần chuyển, hoặc sân đã tắt VietQR.',
      'TRANSFER_NOT_REPORTED' => 'Không có khoản chuyển nào đang chờ kiểm tra.',
      'REFUND_EXCEEDS_PAID' => 'Số tiền hoàn vượt quá số đã ghi nhận thu.',
      'POLICY_NOT_PUBLISHED' => 'Cần công bố chính sách hủy/đổi trước khi mở đặt sân.',
      'NO_PRICE_RULES' => 'Cần ít nhất một bảng giá đang áp dụng.',
      'OWN_INVITATION' => 'Đội không thể gửi yêu cầu cho chính lời mời của mình.',
      'ALREADY_REQUESTED' => 'Đội này đã gửi yêu cầu cho lời mời này.',
      'INVITATION_NOT_OPEN' => 'Lời mời không còn mở (đã chốt cặp, bị hủy hoặc hết hạn).',
      'REQUEST_NOT_PENDING' => 'Yêu cầu này đã được xử lý.',
      'DATE_PASSED' => 'Ngày đề xuất đã qua.',
      'TOO_MANY_OPEN_INVITATIONS' => 'Mỗi đội chỉ có tối đa 5 lời mời đang mở.',
      'EMAIL_NOT_VERIFIED' => 'Cần tài khoản đã xác thực email để bình chọn.',
      'ALREADY_VOTED' => 'Bạn đã bình chọn trong cuộc này; lựa chọn không thể đổi.',
      'POLL_CLOSED' => 'Bình chọn đã đóng hoặc hết hạn.',
      'POLL_CANCELLED' => 'Bình chọn đã bị hủy.',
      'SELF_VOTE' => 'Không thể bình chọn cho chính mình.',
      'INELIGIBLE_CANDIDATE' => 'Ứng viên không hợp lệ cho mùa giải/cuộc bình chọn này.',
      'IDEMPOTENCY_KEY_REUSED' => 'Yêu cầu trùng khóa nhưng khác nội dung.',
      _ => authErrorMessage(error),
    };
  }
  return authErrorMessage(error);
}

const _fieldNames = {
  'name': 'Tên', 'email': 'Email', 'password': 'Mật khẩu', 'displayName': 'Tên hiển thị', 'reason': 'Lý do', 'note': 'Ghi chú', 'phone': 'Số điện thoại',
  'startAt': 'Ngày khai mạc', 'endAt': 'Ngày kết thúc', 'registrationDeadline': 'Hạn đăng ký', 'slug': 'Đường dẫn', 'format': 'Thể thức', 'shirtNumber': 'Số áo',
  'birthDate': 'Ngày sinh', 'position': 'Vị trí', 'minute': 'Phút', 'addedMinute': 'Phút bù giờ', 'items': 'Danh sách cầu thủ', 'expectedVersion': 'Phiên bản',
  'orgName': 'Tên đơn vị', 'message': 'Nội dung', 'title': 'Tiêu đề', 'body': 'Nội dung', 'price': 'Giá', 'amount': 'Số tiền', 'startsAt': 'Giờ bắt đầu', 'endsAt': 'Giờ kết thúc',
  'matches': 'Số trận', 'q': 'Từ khóa', 'page': 'Trang', 'status': 'Trạng thái', 'type': 'Loại', 'kind': 'Loại', 'mode': 'Chế độ', 'pitchId': 'Sân con', 'venueId': 'Sân',
};
String _fieldMessage(Object? m) {
  final t = '$m'.trim(); if (RegExp(r'[À-ỹ]').hasMatch(t)) return t; // already Vietnamese
  final range = RegExp(r'^(\d+)\.\.(\d+)( characters)?$').firstMatch(t);
  if (range != null) return range[3] != null ? 'từ ${range[1]} đến ${range[2]} ký tự' : 'trong khoảng ${range[1]}–${range[2]}';
  return switch (t.toLowerCase()) {
    'required' => 'bắt buộc nhập', 'positive integer' => 'phải là số nguyên dương', 'boolean required' => 'phải là có/không', 'invalid identifier' => 'mã không hợp lệ',
    'already exists' || 'taken' => 'đã tồn tại', 'too long' => 'quá dài', 'too short' => 'quá ngắn', _ => 'không hợp lệ',
  };
}
/// `fieldErrors` from the API ({field: [messages]}) as Vietnamese lines: "Tên: từ 3 đến 120 ký tự".
String fieldErrorsText(Object? fieldErrors) {
  if (fieldErrors is! Map || fieldErrors.isEmpty) return '';
  return fieldErrors.entries.where((e) => e.key != 'conflict').map((e) {
    final key = '${e.key}'; final label = _fieldNames[key.split('.').last] ?? (key.contains('.') || key.contains('[') ? 'Mục $key' : key);
    final msgs = e.value is List ? (e.value as List).map(_fieldMessage).toSet().join(', ') : _fieldMessage(e.value);
    return '$label: $msgs';
  }).join('\n');
}

/// W04 (organizer): list managed seasons and create competition/season. Server decides all permissions.
class ManageSeasonsPage extends ConsumerStatefulWidget {
  const ManageSeasonsPage({super.key});
  @override
  ConsumerState<ManageSeasonsPage> createState() => _ManageSeasonsPageState();
}

class _ManageSeasonsPageState extends ConsumerState<ManageSeasonsPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _competitionName = TextEditingController(), _location = TextEditingController();
  final _start = TextEditingController(), _end = TextEditingController(), _deadline = TextEditingController();
  final _filter = TextEditingController();
  List<dynamic> _seasons = [], _competitions = [], _organizations = [];
  String _area = '';
  String? _competitionId, _organizationId, _format = 'LEAGUE', _notice, _info;
  bool _busy = true; bool? _creating; // null until the first load decides: the form starts open only for an organizer without seasons

  @override
  void initState() { super.initState(); Future.microtask(_load); }
  @override
  void dispose() { for (final c in [_name, _competitionName, _location, _start, _end, _deadline, _filter]) { c.dispose(); } super.dispose(); }

  Future<void> _load() async {
    final auth = ref.read(authRepositoryProvider);
    setState(() { _busy = true; _notice = null; });
    try {
      if (!await auth.requireUser()) { if (mounted) context.go('/login'); return; }
      _seasons = (await auth.dio.get('me/seasons')).data as List;
      final scopes = (await auth.dio.get('me/competitions')).data as Map;
      _competitions = scopes['competitions'] as List; _organizations = scopes['organizations'] as List;
      _creating ??= _seasons.isEmpty && _organizations.isNotEmpty;
      _organizationId ??= _organizations.isEmpty ? null : _organizations.first['id'] as String;
    } on DioException catch (e) { _notice = apiMessage(e); }
    finally { if (mounted) setState(() { _busy = false; }); }
  }

  String _iso(String date, String time) => '${date.trim()}T$time+07:00';
  String? _dateRule(String? v) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v ?? '') && DateTime.tryParse(v!) != null ? null : 'Nhập ngày dạng YYYY-MM-DD';

  Future<void> _create() async {
    if (!_form.currentState!.validate()) return;
    final auth = ref.read(authRepositoryProvider);
    setState(() { _busy = true; _notice = null; });
    try {
      var competitionId = _competitionId;
      competitionId ??= (await auth.dio.post('competitions', data: {'organizationId': _organizationId, 'name': _competitionName.text.trim()})).data['id'] as String;
      final season = (await auth.dio.post('seasons', data: {
        'competitionId': competitionId, 'name': _name.text.trim(), 'format': _format, 'location': [_location.text.trim(), _area].where((x) => x.isNotEmpty).join(', '),
        'startAt': _iso(_start.text, '08:00:00'), 'endAt': _iso(_end.text, '20:00:00'), 'registrationDeadline': _iso(_deadline.text, '00:00:00'),
      })).data as Map;
      if (mounted) context.go('/manage/${season['id']}');
    } on DioException catch (e) { if (mounted) setState(() { _notice = apiMessage(e); }); }
    finally { if (mounted) setState(() { _busy = false; }); }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final admin = isAdminMode((ref.watch(authRepositoryProvider).user?['roles'] as List?) ?? const []);
    void adminDone(String text, {bool error = false}) { setState(() { if (error) { _notice = text; _info = null; } else { _info = text; _notice = null; } }); if (!error) _load().then((_) { if (mounted) setState(() => _info = text); }); }
    return Scaffold(
      appBar: PageBar(title: const Text('Quản lý mùa giải'), leading: admin ? null : BackButton(onPressed: () => context.go('/dashboard')), actions: [IconButton(tooltip: 'Tải lại', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh))]),
      body: PageBody(padTop: false, children: [
        if (_busy) const LinearProgressIndicator(),
        if (_notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_notice!, style: TextStyle(color: Theme.of(context).colorScheme.error)))),
        if (_info != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Text(_info!, style: TextStyle(color: Theme.of(context).colorScheme.primary)))),
        SectionHeader(admin ? 'Tất cả mùa giải' : 'Mùa giải của bạn', subtitle: admin
          ? 'Quản trị viên xem mọi mùa ở chế độ chỉ xem. Treo (tạm ẩn, khóa thao tác, mở lại được) hoặc xóa giải vi phạm ngay trên từng mùa; mọi thao tác cần lý do và được ghi nhật ký.'
          : _seasons.isEmpty ? null : '${_seasons.length} mùa giải',
          action: _organizations.isEmpty ? null : _creating == true
            ? OutlinedButton.icon(onPressed: () => setState(() => _creating = false), icon: const Icon(Icons.close), label: const Text('Đóng'))
            : FilledButton.icon(onPressed: () => setState(() => _creating = true), icon: const Icon(Icons.add), label: const Text('Mùa mới'))),
        if (_organizations.isNotEmpty && _creating == true) ...[
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Form(key: _form, child: LayoutBuilder(builder: (context, box) {
            final two = box.maxWidth >= 640;
            Widget pair(Widget a, Widget b) => two ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: Space.md), Expanded(child: b)]) : Column(children: [a, const SizedBox(height: Space.md), b]);
            const gap = SizedBox(height: Space.md);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Mùa giải mới', style: t.titleMedium), Text('Mùa mới bắt đầu ở trạng thái Bản nháp; công bố khi đã sẵn sàng.', style: t.bodySmall), gap,
              pair(DropdownButtonFormField<String?>(
                initialValue: _competitionId, decoration: const InputDecoration(labelText: 'Giải'), isExpanded: true,
                items: [const DropdownMenuItem(value: null, child: Text('+ Tạo giải mới')), for (final c in _competitions.cast<Map>()) DropdownMenuItem(value: c['id'] as String, child: Text(c['name'] as String, overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() { _competitionId = v; }),
              ), _competitionId == null ? TextFormField(controller: _competitionName, decoration: const InputDecoration(labelText: 'Tên giải mới'), validator: (v) => (v?.trim().length ?? 0) < 3 ? 'Tối thiểu 3 ký tự' : null) : const SizedBox()),
              gap,
              pair(TextFormField(controller: _name, decoration: const InputDecoration(labelText: 'Tên mùa'), validator: (v) => (v?.trim().length ?? 0) < 3 ? 'Tối thiểu 3 ký tự' : null),
                DropdownButtonFormField<String>(initialValue: _format, decoration: const InputDecoration(labelText: 'Thể thức'), isExpanded: true,
                  items: [for (final e in formatLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))], onChanged: (v) => setState(() { _format = v; }))),
              gap,
              Builder(builder: (context) { final (province, ward) = areaFields(context, area: _area, onChanged: (v) => setState(() => _area = v)); return pair(province, ward); }),
              gap,
              pair(TextFormField(controller: _location, maxLength: 100, decoration: const InputDecoration(labelText: 'Tên sân, số nhà, đường (không bắt buộc)', counterText: '', prefixIcon: Icon(Icons.stadium_outlined))),
                TextFormField(controller: _deadline, decoration: const InputDecoration(labelText: 'Hạn đăng ký', helperText: 'Dạng YYYY-MM-DD', prefixIcon: Icon(Icons.how_to_reg_outlined)), validator: _dateRule)),
              gap,
              pair(TextFormField(controller: _start, decoration: const InputDecoration(labelText: 'Ngày bắt đầu', helperText: 'Dạng YYYY-MM-DD', prefixIcon: Icon(Icons.event_outlined)), validator: _dateRule),
                TextFormField(controller: _end, decoration: const InputDecoration(labelText: 'Ngày kết thúc', helperText: 'Dạng YYYY-MM-DD', prefixIcon: Icon(Icons.event_available_outlined)), validator: _dateRule)),
              const SizedBox(height: Space.lg),
              Align(alignment: Alignment.centerLeft, child: FilledButton.icon(onPressed: _busy ? null : _create, icon: const Icon(Icons.add), label: const Text('Tạo mùa giải'))),
            ]);
          })))),
          const SizedBox(height: Space.lg),
        ],
        if (admin || _seasons.length > 6) Padding(padding: const EdgeInsets.only(bottom: Space.md), child: TextField(controller: _filter, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Tìm mùa giải (tên mùa)', prefixIcon: Icon(Icons.search)))),
        if (!_busy && _seasons.isEmpty) const Card(child: EmptyState(keeper: true, icon: Icons.emoji_events_outlined, message: 'Bạn chưa quản lý mùa giải nào.')),
        CardGrid(children: [
          for (final s in _seasons.cast<Map>().where((s) => _filter.text.trim().isEmpty || '${s['name']}'.toLowerCase().contains(_filter.text.trim().toLowerCase()))) Lift(child: Card(clipBehavior: Clip.antiAlias, child: Semantics(button: true, label: '${s['name']}', child: InkWell(onTap: () => context.go('/manage/${s['id']}'), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CoverStrip(name: '${(s['competition'] as Map?)?['name'] ?? s['name']}', title: s['name'] as String, trailing: const Icon(Icons.chevron_right, color: Colors.white),
              crest: Container(padding: const EdgeInsets.all(3), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: TeamCrest(name: '${(s['competition'] as Map?)?['name'] ?? s['name']}', logoUrl: s['isPublic'] == true ? competitionLogoUrl(s['competition']) : null, size: 46))),
            Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: Space.sm, runSpacing: Space.xs, children: [
              StatusBadge(seasonStatusLabels[s['status']] ?? '${s['status']}', tone: StatusBadge.toneForSeason(s['status'] as String?)),
              if (formatLabels[s['format']] != null) StatusBadge(formatLabels[s['format']]!, icon: Icons.emoji_events_outlined),
              StatusBadge(s['isPublic'] == true ? 'Đã công bố' : 'Chưa công bố', icon: s['isPublic'] == true ? Icons.public : Icons.public_off_outlined),
              if (s['suspended'] != null) StatusBadge('Bị Admin treo: ${(s['suspended'] as Map)['reason']}', tone: BadgeTone.danger, icon: Icons.pause_circle_outline),
              if (s['access'] == 'VIEW') const StatusBadge('Chỉ xem', tone: BadgeTone.warning, icon: Icons.visibility_outlined),
            ]),
            if (admin) ...[const SizedBox(height: Space.md), AdminSeasonActions(season: s, onDone: adminDone)],
            ])),
          ]))))),
        ]),
        if (_organizations.isNotEmpty) Padding(padding: const EdgeInsets.only(top: Space.xl), child: ShortcutTile(icon: Icons.stadium_outlined, title: 'Sân của tôi', description: 'Thêm, sửa, ngưng hoặc xóa sân dùng cho giải và cho thuê', onTap: () => context.go('/manage/venues'))),
      ]),
    );
  }
}

/// W04 detail: edit info, rules (versioned JSON validated by the server), lock, publish, status transitions.
class ManageSeasonPage extends ConsumerStatefulWidget {
  const ManageSeasonPage({super.key, required this.id});
  final String id;
  @override
  ConsumerState<ManageSeasonPage> createState() => _ManageSeasonPageState();
}

class _ManageSeasonPageState extends ConsumerState<ManageSeasonPage> {
  final _rules = TextEditingController();
  Map<String, dynamic>? _season;
  bool _busy = true;
  String? _notice;
  static const _next = {
    'DRAFT': ['REGISTRATION_OPEN', 'CANCELLED'], 'REGISTRATION_OPEN': ['REGISTRATION_LOCKED', 'CANCELLED'], 'REGISTRATION_LOCKED': ['SCHEDULED', 'CANCELLED'],
    'SCHEDULED': ['ONGOING', 'CANCELLED'], 'ONGOING': ['COMPLETED'], 'COMPLETED': ['ARCHIVED'],
  };

  @override
  void initState() { super.initState(); Future.microtask(_load); }
  @override
  void dispose() { _rules.dispose(); super.dispose(); }

  static const _verbs = {
    'REGISTRATION_OPEN': ('Mở đăng ký', Icons.how_to_reg_outlined), 'REGISTRATION_LOCKED': ('Chốt đăng ký', Icons.lock_clock_outlined), 'SCHEDULED': ('Chốt lịch, chờ khai mạc', Icons.event_available_outlined),
    'ONGOING': ('Bắt đầu giải', Icons.play_circle_outline), 'COMPLETED': ('Kết thúc giải', Icons.flag_outlined), 'ARCHIVED': ('Lưu trữ', Icons.inventory_2_outlined), 'CANCELLED': ('Hủy giải', Icons.cancel_outlined),
  };
  /// Every change is audited with a reason: asked when the action is chosen, which also confirms it.
  Future<String?> _why(String title, {String? detail, required String action}) =>
    askReason(context, title, detail: detail, action: action, initial: 'Cập nhật bởi BTC', hint: 'Ít nhất 5 ký tự, ghi vào nhật ký', minLength: 5);
  Future<void> _publish(Map s) async {
    final public = s['isPublic'] == true;
    final why = await _why(public ? 'Hủy công bố mùa giải?' : 'Công bố mùa giải?', action: public ? 'Hủy công bố' : 'Công bố',
      detail: public ? 'Người xem sẽ không còn thấy trang giải, lịch và bảng xếp hạng cho đến khi bạn công bố lại.' : 'Trang giải sẽ hiện công khai cho mọi người.');
    if (why != null) await _post('publication', {'public': !public, 'expectedVersion': s['version'], 'reason': why}, public ? 'Đã hủy công bố.' : 'Đã công bố.');
  }
  Future<void> _move(Map s, String to) async {
    final why = await _why('${_verbs[to]?.$1 ?? seasonStatusLabels[to]}?', action: _verbs[to]?.$1 ?? 'Xác nhận',
      detail: 'Trạng thái chuyển từ "${seasonStatusLabels[s['status']]}" sang "${seasonStatusLabels[to]}" và không tự quay lại được.');
    if (why != null) await _post('transitions', {'to': to, 'expectedVersion': s['version'], 'reason': why}, 'Đã chuyển sang ${seasonStatusLabels[to]}.');
  }

  Future<void> _run(Future<void> Function() action) async {
    final auth = ref.read(authRepositoryProvider);
    setState(() { _busy = true; _notice = null; });
    try {
      if (!await auth.requireUser()) { if (mounted) context.go('/login'); return; }
      await action();
    } on DioException catch (e) { if (mounted) setState(() { _notice = apiMessage(e); }); }
    on FormatException { if (mounted) setState(() { _notice = 'Điều lệ phải là JSON hợp lệ.'; }); }
    finally { if (mounted) setState(() { _busy = false; }); }
  }

  Future<void> _load() => _run(() async {
    final data = Map<String, dynamic>.from((await ref.read(authRepositoryProvider).dio.get('seasons/${widget.id}')).data as Map);
    _season = data; _rules.text = const JsonEncoder.withIndent('  ').convert(data['rules']['rules']);
  });

  Future<void> _post(String path, Map<String, dynamic> body, String ok) => _run(() async {
    await ref.read(authRepositoryProvider).dio.post('seasons/${widget.id}/$path', data: body);
    await _loadInner(); _notice = ok;
  });
  Future<void> _loadInner() async {
    final data = Map<String, dynamic>.from((await ref.read(authRepositoryProvider).dio.get('seasons/${widget.id}')).data as Map);
    _season = data; _rules.text = const JsonEncoder.withIndent('  ').convert(data['rules']['rules']);
  }

  @override
  Widget build(BuildContext context) {
    final s = _season;
    final locked = s?['rules']?['locked'] == true;
    final viewOnly = s?['access'] == 'VIEW';
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final flags = flagsOf(ref);
    return Scaffold(
      appBar: PageBar(title: Text(s?['name'] as String? ?? 'Mùa giải'), leading: BackButton(onPressed: () => context.go('/manage'))),
      body: PageBody(padTop: false, children: [
        if (_busy) const LinearProgressIndicator(),
        if (_notice != null) Padding(padding: const EdgeInsets.only(top: Space.sm), child: Semantics(liveRegion: true, child: Container(padding: const EdgeInsets.all(Space.md),
          decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(12)), child: Text(_notice!, style: TextStyle(color: c.onSecondaryContainer))))),
        if (s != null) ...[
          const SizedBox(height: Space.sm),
          if (viewOnly) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: Semantics(container: true, child: Container(padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(color: c.tertiaryContainer, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [Icon(Icons.visibility_outlined, color: c.onTertiaryContainer), const SizedBox(width: Space.sm),
              Expanded(child: Text('Chế độ chỉ xem (Quản trị hệ thống): bạn xem được toàn bộ dữ liệu mùa giải nhưng không sửa thay Ban tổ chức.', style: TextStyle(color: c.onTertiaryContainer)))])))),
          BannerCard(closed: s['status'] == 'CANCELLED', title: '${s['name']}',
            crest: s['competition'] is Map ? CompetitionLogo(seasonId: widget.id, competition: s['competition'] as Map, onChanged: _load) : TeamCrest(name: '${s['name']}', size: 64),
            subtitle: (s['competition'] as Map?)?['canEditLogo'] == true ? 'Bấm vào hình để ${(s['competition'] as Map)['logoVersion'] == null ? 'thêm' : 'đổi'} logo giải' : (s['competition'] as Map?)?['name'] as String?,
            chips: [
              StatusBadge(seasonStatusLabels[s['status']] ?? '${s['status']}', tone: StatusBadge.toneForSeason(s['status'] as String?)),
              HeroChip(formatLabels[s['format']] ?? '${s['format']}', icon: Icons.emoji_events_outlined),
              HeroChip(s['isPublic'] == true ? 'Đã công bố (bản ${s['publishedRevision']})' : 'Chưa công bố', icon: s['isPublic'] == true ? Icons.public : Icons.public_off_outlined),
              HeroChip(locked ? 'Điều lệ đã khóa' : 'Điều lệ chưa khóa', icon: locked ? Icons.lock_outline : Icons.lock_open),
            ],
            below:             Wrap(spacing: Space.sm, runSpacing: Space.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (!viewOnly && s['isPublic'] != true) FilledButton.icon(onPressed: _busy ? null : () => _publish(s), icon: const Icon(Icons.publish_outlined), label: const Text('Công bố')),
              if (s['isPublic'] == true) OutlinedButton.icon(onPressed: () => context.go('/seasons/${Uri.encodeComponent('${s['slug']}')}'), icon: const Icon(Icons.open_in_new), label: const Text('Trang công khai')),
              if (!viewOnly) for (final to in _next[s['status']] ?? const <String>[]) if (to != 'CANCELLED') FilledButton.tonalIcon(onPressed: _busy ? null : () => _move(s, to), icon: Icon(_verbs[to]!.$2), label: Text(_verbs[to]!.$1)),
              OutlinedButton.icon(onPressed: _busy ? null : () => _run(() async {
                final preview = (await ref.read(authRepositoryProvider).dio.get('seasons/${widget.id}/preview')).data as Map;
                _notice = 'Xem trước: ${preview['name']} • ${preview['teamCount']} đội • điều lệ v${preview['rules']['versionNo']}';
              }), icon: const Icon(Icons.visibility_outlined), label: const Text('Xem trước')),
              // Rare and hard to undo: out of the way of the everyday buttons.
              if (!viewOnly && (s['isPublic'] == true || (_next[s['status']] ?? const []).contains('CANCELLED'))) PopupMenuButton<String>(tooltip: 'Thao tác khác', enabled: !_busy, icon: const Icon(Icons.more_horiz),
                onSelected: (v) => v == 'hide' ? _publish(s) : _move(s, 'CANCELLED'), itemBuilder: (_) => [
                  if (s['isPublic'] == true) const PopupMenuItem(value: 'hide', child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.public_off_outlined), SizedBox(width: Space.md), Text('Hủy công bố')])),
                  if ((_next[s['status']] ?? const []).contains('CANCELLED')) PopupMenuItem(value: 'cancel', child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.cancel_outlined, color: c.error), const SizedBox(width: Space.md), Text('Hủy giải', style: TextStyle(color: c.error))])),
                ]),
            ])),
          const SectionHeader('Điều hành mùa giải'),
          CardGrid(minTileWidth: 360, children: [
            ShortcutTile(icon: Icons.assignment_ind_outlined, title: 'Hồ sơ đăng ký', description: 'Duyệt đội và danh sách cầu thủ', onTap: () => context.go('/manage/${widget.id}/registrations')),
            ShortcutTile(icon: Icons.calendar_month_outlined, title: 'Lịch thi đấu', description: 'Tạo lịch tự động, xếp sân, giờ, trọng tài rồi công bố', onTap: () => context.go('/manage/${widget.id}/schedule')),
            ShortcutTile(icon: Icons.fact_check_outlined, title: 'Duyệt kết quả', description: 'Biên bản, kỷ luật, khiếu nại', onTap: () => context.go('/manage/${widget.id}/results')),
            ShortcutTile(icon: Icons.newspaper_outlined, title: 'Tin tức, điều lệ, tài trợ', description: 'Bài viết, giải thưởng, nhà tài trợ', onTap: () => context.go('/manage/${widget.id}/content')),
            if (flags.community && !viewOnly) ShortcutTile(icon: Icons.how_to_vote_outlined, title: 'Tạo bình chọn giải thưởng', onTap: () => context.go('/manage/${widget.id}/polls/new')),
            ShortcutTile(icon: Icons.history, title: 'Nhật ký kiểm toán', description: 'Ai đổi gì, khi nào, vì sao', onTap: () => context.go('/manage/${widget.id}/audit')),
          ]),
          const SectionHeader('Xuất dữ liệu (CSV/PDF)', subtitle: 'Dữ liệu riêng tư chỉ dành cho Ban tổ chức; mỗi lần xuất được ghi nhật ký. Biên bản từng trận xuất ở màn "Duyệt kết quả".'),
          Card(child: Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.md), child: Wrap(spacing: Space.xl, runSpacing: Space.sm, children: [
            ExportButtons(label: 'Lịch thi đấu', kind: 'schedule', path: 'seasons/${widget.id}/export/schedule'),
            ExportButtons(label: 'Bảng xếp hạng', kind: 'standings', path: 'seasons/${widget.id}/export/standings'),
            ExportButtons(label: 'Danh sách đội (có liên hệ)', kind: 'teams', path: 'seasons/${widget.id}/export/teams'),
            ExportButtons(label: 'Danh sách cầu thủ (có ngày sinh)', kind: 'players', path: 'seasons/${widget.id}/export/teams', query: const {'detail': 'players'}),
          ]))),
          SectionHeader('Điều lệ', subtitle: 'Phiên bản ${s['rules']['versionNo']} ${locked ? '· đã khóa khi mở đăng ký; quy tắc cốt lõi không sửa bằng luồng thông thường.' : '· chưa khóa'}'),
          Card(child: Padding(padding: const EdgeInsets.all(Space.lg), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            RulesView(Map<String, dynamic>.from(s['rules']['rules'] as Map)),
            const SizedBox(height: Space.sm),
            ExpansionTile(tilePadding: EdgeInsets.zero, title: Text(locked || viewOnly ? 'Xem cấu hình đầy đủ (JSON)' : 'Chỉnh sửa nâng cao (JSON)', style: t.titleSmall), children: [
              TextField(controller: _rules, enabled: !locked && !viewOnly, minLines: 8, maxLines: 18, style: const TextStyle(fontFamily: 'monospace', fontSize: 13), decoration: const InputDecoration(border: OutlineInputBorder(), filled: false)),
              const SizedBox(height: Space.sm),
            ]),
            if (!viewOnly) Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
              FilledButton(onPressed: _busy || locked ? null : () async {
                final reason = await _why('Lưu điều lệ?', action: 'Lưu'); if (reason == null) return;
                await _run(() async {
                final rules = jsonDecode(_rules.text);
                await ref.read(authRepositoryProvider).dio.put('seasons/${widget.id}/rules', data: {'rules': rules, 'expectedVersionNo': s['rules']['versionNo'], 'reason': reason});
                await _loadInner(); _notice = 'Đã lưu phiên bản điều lệ mới.';
                });
              }, child: const Text('Lưu điều lệ')),
              OutlinedButton.icon(onPressed: _busy || locked ? null : () async {
                // P22.46: the API locks the latest SAVED version; never lock while the editor holds unsaved changes.
                final saved = const JsonEncoder.withIndent('  ').convert(s['rules']['rules']);
                if (_rules.text.trim() != saved.trim()) { setState(() => _notice = 'Điều lệ đang có thay đổi chưa lưu. Hãy bấm "Lưu điều lệ" (hoặc tải lại trang để bỏ thay đổi) trước khi khóa.'); return; }
                final why = await _why('Khóa điều lệ phiên bản ${s['rules']['versionNo']}?', detail: 'Sau khi khóa, quy tắc cốt lõi không sửa được bằng cách thông thường.', action: 'Khóa');
                if (why != null) await _post('rules/lock', {'reason': why, 'expectedVersionNo': s['rules']['versionNo']}, 'Đã khóa điều lệ.');
              }, icon: const Icon(Icons.lock_outline), label: const Text('Khóa điều lệ')),
            ]),
          ]))),
        ],
      ]),
    );
  }
}
