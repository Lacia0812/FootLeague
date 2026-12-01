import 'dart:math';
import 'package:flutter/material.dart';
import 'api.dart';
import '../ui/footleague_ui.dart';

String _newId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final s = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

const statuses = {
  'DRAFT': 'Nháp',
  'PENDING': 'Chờ duyệt',
  'APPROVED': 'Đã duyệt',
  'REJECTED': 'Đã từ chối',
};

class RegistrationPage extends StatefulWidget {
  const RegistrationPage(
    this.api,
    this.path, {
    required this.canRegister,
    this.detail = false,
    required this.maximum,
    super.key,
  });
  final LeagueApi api;
  final String path;
  final bool canRegister, detail;
  final int maximum;
  @override
  State<RegistrationPage> createState() => _RegistrationPageState();
}

class _RegistrationPageState extends State<RegistrationPage>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && !busy) refresh();
  }

  late Future<dynamic> data = load();
  bool busy = false;
  String error = '';
  Future<dynamic> load() => widget.api.request(widget.path);
  void refresh() => setState(() {
    error = '';
    data = load();
  });
  Future<void> action(String suffix, Json body) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await widget.api.request('${widget.path}/$suffix', body);
      if (mounted) refresh();
    } on ApiError catch (e) {
      if (mounted) {
        setState(
          () => error = e.fields.values.join(' ').isEmpty
              ? e.message
              : e.fields.values.join(' '),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> open(String id) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RegistrationPage(
          widget.api,
          '${widget.path}/$id',
          detail: true,
          canRegister: false,
          maximum: widget.maximum,
        ),
      ),
    );
    if (mounted) refresh();
  }

  Future<void> edit(String kind, [Json? member]) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            RegistrationForm(widget.api, widget.path, kind, member: member),
      ),
    );
    if (!mounted || result == null) return;
    refresh();
    if (kind == 'team') await open(result);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.detail ? 'Hồ sơ đội' : 'Hồ sơ đăng ký'),
      actions: [
        IconButton(
          onPressed: busy ? null : refresh,
          tooltip: 'Tải lại',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder(
      future: data,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (s.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: FlNotice(s.error.toString(), error: true),
                ),
                TextButton(onPressed: refresh, child: const Text('Thử lại')),
              ],
            ),
          );
        }
        if (!widget.detail) {
          final items = List.of(s.data as List);
          if (!widget.canRegister) {
            items.sort(
              (a, b) => (a['registrationStatus'] == 'PENDING' ? 0 : 1)
                  .compareTo(b['registrationStatus'] == 'PENDING' ? 0 : 1),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              FlSection(
                title: widget.canRegister ? 'Đội của bạn' : 'Quản lý hồ sơ đội',
                subtitle: widget.canRegister
                    ? 'Lưu nháp, bổ sung cầu thủ và theo dõi phản hồi từ BTC.'
                    : 'Ưu tiên hồ sơ chờ duyệt. Mở đội để kiểm tra danh sách đã gửi.',
                icon: Icons.groups_outlined,
              ),
              if (widget.canRegister)
                FilledButton(
                  onPressed: () => edit('team'),
                  child: const Text('Đăng ký đội'),
                ),
              if (items.isEmpty) const FlNotice('Chưa có hồ sơ để hiển thị.'),
              for (final t in items)
                Card(
                  child: ListTile(
                    leading: const FlTeamMark(),
                    title: Text(t['name']),
                    subtitle: Text(
                      '${statuses[t['registrationStatus']]} · ${t['count']} cầu thủ',
                    ),
                    onTap: () => open(t['id']),
                    trailing: const Icon(Icons.chevron_right),
                  ),
                ),
            ],
          );
        }
        final team = s.data as Json;
        final players = team['players'] as List;
        final editable = team['canEdit'] == true;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            FlSection(
              title: team['name'],
              subtitle: 'Danh sách đăng ký trong giải',
              icon: Icons.shield_outlined,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: FlStatus(
                statuses[team['registrationStatus']]!,
                code: team['registrationStatus'],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '${players.length}/${widget.maximum} cầu thủ',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (players.length / widget.maximum).clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: FlPalette.border,
              ),
            ),
            FlNotice(switch (team['registrationStatus']) {
              'DRAFT' =>
                'Bổ sung cầu thủ rồi gửi hồ sơ. Bạn có thể lưu nháp và quay lại sau.',
              'PENDING' =>
                'BTC đang xét duyệt. Danh sách đã gửi được khóa để giữ đúng hồ sơ.',
              'APPROVED' =>
                'Hồ sơ đã được duyệt. Theo dõi lịch thi đấu từ Chi tiết giải.',
              _ =>
                'Đọc lý do bên dưới và liên hệ BTC để được hướng dẫn tiếp theo.',
            }),
            if (team['rejectionReason'] != null)
              FlNotice(
                "Lý do từ chối: ${team['rejectionReason']}",
                error: true,
              ),
            if (error.isNotEmpty) FlNotice(error, error: true),
            if (editable) ...[
              OutlinedButton.icon(
                onPressed: busy ? null : () => edit('player'),
                icon: const Icon(Icons.person_add_outlined),
                label: const Text('Thêm cầu thủ'),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: busy ? null : () => action('submit', {}),
                child: const Text('Gửi duyệt'),
              ),
            ],
            if (team['canReview'] == true) ...[
              FilledButton(
                onPressed: busy
                    ? null
                    : () => action('decision', {'approve': true}),
                child: const Text('Duyệt hồ sơ'),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => edit('reason'),
                child: const Text('Từ chối hồ sơ'),
              ),
            ],
            const SizedBox(height: 20),
            Text(
              'Danh sách cầu thủ',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (players.isEmpty)
              const FlNotice('Chưa có cầu thủ. Chọn Thêm cầu thủ để bắt đầu.'),
            for (final m in players)
              Card(
                child: ListTile(
                  leading: const FlTeamMark(player: true),
                  title: Text(m['fullName']),
                  subtitle: Text(m['playerCode']),
                  onTap: editable && !busy ? () => edit('player', m) : null,
                  trailing: editable
                      ? IconButton(
                          tooltip: 'Xóa cầu thủ',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: busy
                              ? null
                              : () async {
                                  final confirm = await showDialog<bool>(
                                    context: context,
                                    builder: (c) => AlertDialog(
                                      title: Text(
                                        "Xóa ${m['fullName']} khỏi danh sách?",
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(c, false),
                                          child: const Text('Giữ lại'),
                                        ),
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(c, true),
                                          child: const Text('Xóa'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirm == true && mounted) {
                                    await action(
                                      "players/${m['id']}/remove",
                                      {},
                                    );
                                  }
                                },
                        )
                      : null,
                ),
              ),
          ],
        );
      },
    ),
  );
}

class RegistrationForm extends StatefulWidget {
  const RegistrationForm(
    this.api,
    this.path,
    this.kind, {
    this.member,
    super.key,
  });
  final LeagueApi api;
  final String path, kind;
  final Json? member;
  @override
  State<RegistrationForm> createState() => _RegistrationFormState();
}

class _RegistrationFormState extends State<RegistrationForm> {
  late final String id = widget.member?['id'] ?? _newId();
  late final values = <String, String>{
    if (widget.kind == 'team') 'name': '',
    if (widget.kind == 'reason') 'reason': '',
    if (widget.kind == 'player') ...{
      'playerCode': widget.member?['playerCode'] ?? '',
      'fullName': widget.member?['fullName'] ?? '',
    },
  };
  static const labels = {
    'name': 'Tên đội',
    'reason': 'Lý do từ chối',
    'playerCode': 'Mã cầu thủ',
    'fullName': 'Họ tên',
  };
  ApiError? error;
  bool busy = false;
  Future<void> save() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final suffix = switch (widget.kind) {
        'player' => '/players/$id',
        'reason' => '/decision',
        _ => '',
      };
      await widget.api.request('${widget.path}$suffix', {
        ...values,
        if (widget.kind == 'reason') 'approve': false,
        if (widget.kind == 'team') 'id': id,
      });
      if (mounted) Navigator.pop(context, id);
    } on ApiError catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(switch (widget.kind) {
        'team' => 'Đăng ký đội',
        'reason' => 'Từ chối hồ sơ',
        _ => 'Thông tin cầu thủ',
      }),
    ),
    body: ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        FlSection(
          title: switch (widget.kind) {
            'team' => 'Đăng ký đội của bạn',
            'reason' => 'Phản hồi cho đội',
            _ => 'Hồ sơ cầu thủ',
          },
          subtitle: widget.kind == 'reason'
              ? 'Nêu lý do rõ ràng để HLV biết hồ sơ cần xử lý gì.'
              : 'Thông tin được lưu theo đúng đội và giải đang chọn.',
          icon: widget.kind == 'player'
              ? Icons.person_outline
              : Icons.edit_note,
        ),
        for (final k in values.keys) ...[
          TextFormField(
            initialValue: values[k],
            enabled: !busy,
            onChanged: (v) => values[k] = v,
            scrollPadding: const EdgeInsets.only(bottom: 120),
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => FocusScope.of(context).unfocus(),
            maxLines: k == 'reason' ? 3 : 1,
            decoration: InputDecoration(
              labelText: labels[k],
              errorText: error?.fields[k],
              errorMaxLines: 5,
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (error != null)
          FlNotice(error!.fields['status'] ?? error!.message, error: true),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(
            busy
                ? 'Đang lưu…'
                : error != null
                ? 'Thử lại'
                : widget.kind == 'reason'
                ? 'Xác nhận từ chối'
                : 'Lưu',
          ),
        ),
        const SizedBox(height: 32),
      ],
    ),
  );
}
