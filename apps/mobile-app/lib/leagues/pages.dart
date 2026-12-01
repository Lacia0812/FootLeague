import '../ui/footleague_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api.dart';
import 'registrations.dart';
import 'schedule.dart';
import 'standings.dart';
import 'tournament.dart';

String formatLabel(dynamic code) => switch (code) {
  'KNOCKOUT' => 'Loại trực tiếp',
  'GROUP_KNOCKOUT' => 'Vòng bảng + loại trực tiếp',
  _ => 'League hai lượt',
};

String _formatViDate(Object? raw) {
  if (raw == null) return '';
  final text = raw.toString();
  final parts = text.split('-');
  if (parts.length == 3 && parts[0].length == 4) {
    return '${parts[2]}/${parts[1]}/${parts[0]}';
  }
  return text;
}

ButtonStyle _primaryButtonStyle({double minHeight = 52}) =>
    FilledButton.styleFrom(
      backgroundColor: FlPalette.green,
      foregroundColor: Colors.white,
      minimumSize: Size.fromHeight(minHeight),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    );

ButtonStyle _secondaryActionStyle({double minHeight = 56}) =>
    OutlinedButton.styleFrom(
      backgroundColor: FlPalette.soft,
      foregroundColor: FlPalette.deep,
      side: const BorderSide(color: FlPalette.green, width: 1.5),
      minimumSize: Size.fromHeight(minHeight),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    );

AppBar _leagueAppBar(String title, {List<Widget>? actions}) => AppBar(
  title: Text(title),
  backgroundColor: Colors.white,
  foregroundColor: FlPalette.ink,
  surfaceTintColor: Colors.transparent,
  elevation: 0,
  bottom: const PreferredSize(
    preferredSize: Size.fromHeight(1),
    child: Divider(height: 1, color: FlPalette.border),
  ),
  actions: actions,
);

class LeagueList extends StatefulWidget {
  const LeagueList(this.api, {super.key});
  final LeagueApi api;
  @override
  State<LeagueList> createState() => _LeagueListState();
}

class _LeagueListState extends State<LeagueList> {
  final storage = const FlutterSecureStorage();
  String get sessionKey => 'session_${widget.api.baseUrl}';
  late Future<dynamic> list;
  @override
  void initState() {
    super.initState();
    list = restore();
  }

  Future<dynamic> restore() async {
    widget.api.token = await storage.read(key: sessionKey);
    return load();
  }

  Future<dynamic> load() async {
    if (widget.api.token == null) return null;
    try {
      return await widget.api.request('/competitions');
    } on ApiError catch (e) {
      if (e.status != 401) rethrow;
      widget.api.token = null;
      return null;
    }
  }

  void reload() => setState(() {
    list = load();
  });

  Future<void> _refresh() async {
    reload();
    try {
      await list;
    } catch (_) {}
  }

  Future<void> detail(String id) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => LeagueDetail(widget.api, id)),
    );
  }

  Future<void> create() async {
    final id = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => LeagueForm(widget.api)),
    );
    if (!mounted || id == null) return;
    reload();
    await detail(id);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: FlPalette.canvas,
    appBar: _leagueAppBar(
      'Danh sách giải',
      actions: [
        IconButton(
          tooltip: 'Tải lại',
          icon: const Icon(Icons.refresh),
          onPressed: reload,
        ),
        IconButton(
          tooltip: 'Đổi tài khoản',
          icon: const Icon(Icons.switch_account),
          onPressed: () async {
            await storage.delete(key: sessionKey);
            widget.api.token = null;
            if (mounted) reload();
          },
        ),
      ],
    ),
    body: FutureBuilder(
      future: list,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: FlPalette.green),
                SizedBox(height: 12),
                Text(
                  'Đang tải danh sách giải…',
                  style: TextStyle(fontSize: 15, color: FlPalette.muted),
                ),
              ],
            ),
          );
        }
        if (s.hasError) return RetryPanel(s.error.toString(), reload);
        if (s.data == null) {
          return LoginForm(widget.api, () async {
            await storage.write(key: sessionKey, value: widget.api.token);
            if (mounted) reload();
          });
        }
        final items = s.data as List;
        return Column(
          children: [
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: FlPalette.border),
                          ),
                          child: const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircleAvatar(
                                radius: 28,
                                backgroundColor: FlPalette.soft,
                                child: Icon(
                                  Icons.sports_soccer_outlined,
                                  color: FlPalette.green,
                                  size: 28,
                                ),
                              ),
                              SizedBox(height: 14),
                              Text(
                                'Chưa có giải đấu.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: FlPalette.ink,
                                ),
                              ),
                              SizedBox(height: 6),
                              Text(
                                'Các giải đấu mới tạo hoặc đang tham gia sẽ hiển thị tại đây.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: FlPalette.muted,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      color: FlPalette.green,
                      onRefresh: _refresh,
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                        itemCount: items.length + 1,
                        separatorBuilder: (_, index) =>
                            SizedBox(height: index == 0 ? 10 : 12),
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return FlSection(
                              title: '${items.length} giải đấu',
                              subtitle: items.first['canCreate'] == false
                                  ? 'HLV · Chọn giải để mở đội của bạn, theo dõi hồ sơ và lịch thi đấu.'
                                  : 'Ban tổ chức · Chọn giải để duyệt hồ sơ, xếp lịch và cập nhật kết quả.',
                              icon: Icons.emoji_events_outlined,
                            );
                          }
                          final item = items[index - 1] as Json;
                          return _CompetitionCard(
                            format: formatLabel(item['formatCode']),
                            name: item['name']?.toString() ?? '',
                            dateRange:
                                '${_formatViDate(item['startsOn'])} – ${_formatViDate(item['endsOn'])}',
                            onTap: () => detail(item['id'] as String),
                          );
                        },
                      ),
                    ),
            ),
            if (items.isEmpty || items.first['canCreate'] != false)
              Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: FlPalette.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton.icon(
                      style: _primaryButtonStyle(),
                      onPressed: create,
                      icon: const Icon(Icons.add_circle_outline),
                      label: const Text('Tạo giải'),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _CompetitionCard extends StatelessWidget {
  const _CompetitionCard({
    required this.name,
    required this.dateRange,
    required this.onTap,
    required this.format,
  });

  final String name;
  final String format;
  final String dateRange;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: FlPalette.border),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: FlPalette.soft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.emoji_events_outlined,
                color: FlPalette.green,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: FlPalette.ink,
                      height: 1.35,
                    ),
                    softWrap: true,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.calendar_today_outlined,
                          size: 15,
                          color: FlPalette.muted,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          dateRange,
                          style: const TextStyle(
                            fontSize: 14,
                            color: FlPalette.muted,
                            height: 1.35,
                          ),
                          softWrap: true,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: FlPalette.soft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      format,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: FlPalette.deep,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Icon(Icons.chevron_right, color: FlPalette.muted),
            ),
          ],
        ),
      ),
    ),
  );
}

class RetryPanel extends StatelessWidget {
  const RetryPanel(this.message, this.retry, {super.key});
  final String message;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: FlPalette.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, color: errorColor, size: 36),
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 15,
                  color: FlPalette.ink,
                  height: 1.4,
                ),
                softWrap: true,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: _secondaryActionStyle(minHeight: 48),
                onPressed: retry,
                icon: const Icon(Icons.refresh),
                label: const Text('Thử lại'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LoginForm extends StatefulWidget {
  const LoginForm(this.api, this.onLogin, {super.key});
  final LeagueApi api;
  final Future<void> Function() onLogin;
  @override
  State<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<LoginForm> {
  String email = 'btc@footleague.test', password = '', error = '';
  bool busy = false;
  Future<void> submit() async {
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final data = await widget.api.request('/auth/login', {
        'email': email,
        'password': password,
      });
      widget.api.token = data['accessToken'];
      await widget.onLogin();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: const EdgeInsets.all(16),
    children: [
      const FlSection(
        title: 'Chào mừng trở lại',
        subtitle: 'Đăng nhập để tiếp tục với giải đấu và đội bóng của bạn.',
        icon: Icons.sports_soccer,
      ),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: FlPalette.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Đăng nhập tài khoản',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: FlPalette.ink,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Sử dụng tài khoản BTC hoặc HLV để quản lý giải đấu.',
              style: TextStyle(
                fontSize: 14,
                color: FlPalette.muted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              initialValue: email,
              onChanged: (v) => email = v,
              decoration: const InputDecoration(labelText: 'Email'),
              keyboardType: TextInputType.emailAddress,
              scrollPadding: const EdgeInsets.only(bottom: 120),
              autofillHints: const [AutofillHints.username],
            ),
            const SizedBox(height: 12),
            TextField(
              obscureText: true,
              scrollPadding: const EdgeInsets.only(bottom: 120),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              onChanged: (v) => password = v,
              decoration: const InputDecoration(labelText: 'Mật khẩu'),
            ),
            if (error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                error,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 14,
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              style: _primaryButtonStyle(),
              onPressed: busy ? null : submit,
              child: Text(busy ? 'Đang đăng nhập…' : 'Đăng nhập'),
            ),
          ],
        ),
      ),
    ],
  );
}

class LeagueForm extends StatefulWidget {
  const LeagueForm(this.api, {super.key});
  final LeagueApi api;
  @override
  State<LeagueForm> createState() => _LeagueFormState();
}

class _LeagueFormState extends State<LeagueForm> {
  String formatCode = 'DOUBLE_ROUND_ROBIN';
  int legs = 1;
  bool finalSingle = true, extraTime = false;
  String groups = '2', qualifiers = '2';
  final values = <String, String>{
    'name': '',
    'startsOn': '',
    'endsOn': '',
    'matchDurationMinutes': '105',
    'slotBufferMinutes': '0',
    'minimumRestMinutes': '0',
  };
  static const labels = {
    'name': 'Tên giải',
    'startsOn': 'Ngày bắt đầu',
    'endsOn': 'Ngày kết thúc',
    'matchDurationMinutes': 'Thời lượng trận (phút)',
    'slotBufferMinutes': 'Thời gian đệm (phút)',
    'minimumRestMinutes': 'Nghỉ tối thiểu (phút)',
  };
  Map<String, String> errors = {};
  String message = '';
  bool busy = false;
  Future<void> save() async {
    final data = <String, dynamic>{...values};
    data['formatCode'] = formatCode;
    data['cup'] = {
      'legs': legs,
      'finalSingle': finalSingle,
      'extraTime': extraTime,
      'groupCount': int.tryParse(groups) ?? 0,
      'qualifyPerGroup': int.tryParse(qualifiers) ?? 0,
    };
    final invalid = <String, String>{};
    if (values['name']!.trim().isEmpty) {
      invalid['name'] = 'Vui lòng nhập tên giải.';
    }
    for (final k in values.keys.where((k) => k.endsWith('Minutes'))) {
      data[k] = int.tryParse(values[k]!);
      if (data[k] == null || data[k] > 2147483647 || data[k] < 0) {
        invalid[k] = 'Nhập số phút hợp lệ.';
      }
    }
    setState(() {
      errors = invalid;
      message = '';
    });
    if (invalid.isNotEmpty) return;
    setState(() => busy = true);
    try {
      final result = await widget.api.request('/competitions', data);
      if (mounted) Navigator.pop(context, result['id']);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() {
          errors = e.fields;
          message = e.message;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: FlPalette.canvas,
    appBar: _leagueAppBar('Tạo giải'),
    body: ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: formatCode,
          decoration: const InputDecoration(labelText: 'Thể thức'),
          items: [
            for (final code in [
              'DOUBLE_ROUND_ROBIN',
              'KNOCKOUT',
              'GROUP_KNOCKOUT',
            ])
              DropdownMenuItem(value: code, child: Text(formatLabel(code))),
          ],
          onChanged: busy ? null : (v) => setState(() => formatCode = v!),
        ),
        if (formatCode != 'DOUBLE_ROUND_ROBIN') ...[
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: legs,
            decoration: const InputDecoration(labelText: 'Nhánh đấu'),
            items: const [
              DropdownMenuItem(value: 1, child: Text('Một trận')),
              DropdownMenuItem(value: 2, child: Text('Hai lượt tổng tỷ số')),
            ],
            onChanged: busy ? null : (v) => setState(() => legs = v!),
          ),
          SwitchListTile(
            title: const Text('Chung kết một trận'),
            value: finalSingle,
            onChanged: busy ? null : (v) => setState(() => finalSingle = v),
          ),
          SwitchListTile(
            title: const Text('Hiệp phụ trước luân lưu khi hòa'),
            value: extraTime,
            onChanged: busy ? null : (v) => setState(() => extraTime = v),
          ),
          const Text(
            'Không tính bàn sân khách. Nếu vẫn hòa: luân lưu, lưu riêng tỷ số.',
          ),
          if (formatCode == 'GROUP_KNOCKOUT') ...[
            TextFormField(
              initialValue: groups,
              decoration: const InputDecoration(labelText: 'Số bảng'),
              keyboardType: TextInputType.number,
              onChanged: (v) => groups = v,
            ),
            TextFormField(
              initialValue: qualifiers,
              decoration: const InputDecoration(
                labelText: 'Suất đi tiếp mỗi bảng',
              ),
              keyboardType: TextInputType.number,
              onChanged: (v) => qualifiers = v,
            ),
          ],
        ],
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: FlPalette.soft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            '${formatLabel(formatCode)} · Thắng 3, hòa 1, thua 0 · 11–25 cầu thủ/đội',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: FlPalette.deep,
              height: 1.35,
            ),
          ),
        ),
        const SizedBox(height: 16),
        for (final k in values.keys) ...[
          TextFormField(
            initialValue: values[k],
            enabled: !busy,
            scrollPadding: const EdgeInsets.only(bottom: 120),
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => FocusScope.of(context).unfocus(),
            onChanged: (v) => values[k] = v,
            keyboardType: k.endsWith('Minutes')
                ? TextInputType.number
                : TextInputType.text,
            decoration: InputDecoration(
              labelText: labels[k],
              hintText: k.endsWith('On') ? 'yyyy-MM-dd' : null,
              errorText: errors[k],
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (message.isNotEmpty) ...[
          Text(
            message,
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 12),
        ],
        FilledButton(
          style: _primaryButtonStyle(),
          onPressed: busy ? null : save,
          child: Text(busy ? 'Đang lưu…' : 'Lưu giải'),
        ),
      ],
    ),
  );
}

class LeagueDetail extends StatefulWidget {
  const LeagueDetail(this.api, this.id, {super.key});
  final LeagueApi api;
  final String id;
  @override
  State<LeagueDetail> createState() => _LeagueDetailState();
}

class _LeagueDetailState extends State<LeagueDetail> {
  bool publishing = false;
  Future<void> publish(bool value) async {
    if (publishing) return;
    setState(() => publishing = true);
    try {
      await widget.api.request('/competitions/${widget.id}/publication', {
        'published': value,
      });
      if (mounted) reload();
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.fields.isEmpty ? e.message : e.fields.values.join(' '),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => publishing = false);
    }
  }

  late Future<dynamic> data = load();
  Future<dynamic> load() => widget.api.request('/competitions/${widget.id}');
  void reload() => setState(() {
    data = load();
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: FlPalette.canvas,
    appBar: _leagueAppBar(
      'Chi tiết giải',
      actions: [
        IconButton(
          tooltip: 'Tải lại',
          icon: const Icon(Icons.refresh),
          onPressed: reload,
        ),
      ],
    ),
    body: FutureBuilder(
      future: data,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: FlPalette.green),
                SizedBox(height: 12),
                Text(
                  'Đang tải thông tin giải…',
                  style: TextStyle(fontSize: 15, color: FlPalette.muted),
                ),
              ],
            ),
          );
        }
        if (s.hasError) {
          return RetryPanel(s.error.toString(), reload);
        }
        final item = s.data as Json;
        final rules = item['rules'] as Json;
        final canRegister = item['canRegister'] == true;
        final canReview = item['canReview'] == true;
        final showRegistration = canRegister || canReview;
        final cup =
            item['formatCode'] != null &&
            item['formatCode'] != 'DOUBLE_ROUND_ROBIN';

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: FlPalette.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: FlPalette.soft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      formatLabel(item['formatCode']),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: FlPalette.deep,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    item['name']?.toString() ?? '',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: FlPalette.ink,
                      height: 1.3,
                    ),
                    softWrap: true,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.date_range_outlined,
                          size: 18,
                          color: FlPalette.green,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${_formatViDate(item['startsOn'])} – ${_formatViDate(item['endsOn'])}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: FlPalette.muted,
                            height: 1.35,
                          ),
                          softWrap: true,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            FlNotice(
              canReview
                  ? 'Ban tổ chức · Duyệt hồ sơ, quản lý lịch và kết quả tại đây.'
                  : 'HLV · Mở hồ sơ đội để bổ sung cầu thủ hoặc theo dõi duyệt.',
            ),
            if (showRegistration) ...[
              if (canReview) ...[
                FlNotice(
                  item['publishedAt'] != null
                      ? 'Giải đã công bố. Kết quả và lịch lưu mới sẽ cập nhật cho khán giả.'
                      : 'Giải đang riêng tư. Công bố khi lịch đã sẵn sàng.',
                ),
                OutlinedButton(
                  onPressed: publishing
                      ? null
                      : () => publish(item['publishedAt'] == null),
                  child: Text(
                    item['publishedAt'] == null
                        ? 'Công bố giải'
                        : 'Ẩn giải công khai',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              FilledButton(
                style: _primaryButtonStyle(minHeight: 58),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RegistrationPage(
                      widget.api,
                      '/competitions/${widget.id}/teams',
                      canRegister: canRegister,
                      maximum: rules['maxPlayersPerTeam'],
                    ),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.groups_rounded, size: 22),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Hồ sơ đăng ký đội',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        softWrap: true,
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 22),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (showRegistration)
              OutlinedButton(
                style: _secondaryActionStyle(minHeight: 58),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => cup
                        ? TournamentPage(widget.api, widget.id)
                        : SchedulePage(widget.api, widget.id),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.calendar_month_rounded, size: 22),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        cup ? 'Bảng đấu / Nhánh đấu' : 'Lịch thi đấu',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        softWrap: true,
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 22),
                  ],
                ),
              )
            else
              FilledButton(
                style: _primaryButtonStyle(minHeight: 58),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => cup
                        ? TournamentPage(widget.api, widget.id)
                        : SchedulePage(widget.api, widget.id),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.calendar_month_rounded, size: 22),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        cup ? 'Bảng đấu / Nhánh đấu' : 'Lịch thi đấu',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        softWrap: true,
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 22),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            if (!cup)
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => StandingsPage(widget.api, widget.id),
                  ),
                ),
                icon: const Icon(Icons.leaderboard_outlined),
                label: const Text('Bảng xếp hạng'),
              ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: FlPalette.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Thể thức & Quy định',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: FlPalette.ink,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _RuleRow(
                    label: 'Thời lượng trận',
                    value: "${rules['matchDurationMinutes']} phút",
                  ),
                  const Divider(height: 16, color: FlPalette.border),
                  _RuleRow(
                    label: 'Thời gian đệm',
                    value: "${rules['slotBufferMinutes']} phút",
                  ),
                  const Divider(height: 16, color: FlPalette.border),
                  _RuleRow(
                    label: 'Nghỉ tối thiểu',
                    value: "${rules['minimumRestMinutes']} phút",
                  ),
                  const Divider(height: 16, color: FlPalette.border),
                  _RuleRow(
                    label: 'Điểm thắng / hòa / thua',
                    value:
                        "${rules['pointsForWin']} / ${rules['pointsForDraw']} / ${rules['pointsForLoss']}",
                  ),
                  const Divider(height: 16, color: FlPalette.border),
                  _RuleRow(
                    label: 'Danh sách đăng ký',
                    value:
                        "${rules['minPlayersPerTeam']}–${rules['maxPlayersPerTeam']} cầu thủ",
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 14.5,
            color: FlPalette.muted,
            height: 1.35,
          ),
          softWrap: true,
        ),
      ),
      const SizedBox(width: 12),
      Flexible(
        child: Text(
          value,
          textAlign: TextAlign.end,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: FlPalette.ink,
            height: 1.35,
          ),
          softWrap: true,
        ),
      ),
    ],
  );
}
