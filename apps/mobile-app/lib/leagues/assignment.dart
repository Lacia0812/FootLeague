import 'package:flutter/material.dart';
import 'api.dart';
import '../ui/footleague_ui.dart';

String assignmentLabel(Json? assignment) {
  if (assignment == null) return 'Chưa xếp sân/giờ';
  final parts = (assignment['localDate'] as String).split('-');
  return '${assignment['venueName']} · ${parts[2]}/${parts[1]}/${parts[0]} · ${assignment['localTime']} (giờ Việt Nam)';
}

class AssignmentForm extends StatefulWidget {
  const AssignmentForm(this.api, this.path, this.match, {super.key});
  final LeagueApi api;
  final String path;
  final Json match;
  @override
  State<AssignmentForm> createState() => _AssignmentFormState();
}

class _AssignmentFormState extends State<AssignmentForm> {
  late final values = <String, String>{
    'venueName': widget.match['assignment']?['venueName'] ?? '',
    'localDate': widget.match['assignment']?['localDate'] ?? '',
    'localTime': widget.match['assignment']?['localTime'] ?? '',
  };
  static const labels = {
    'venueName': 'Sân thi đấu',
    'localDate': 'Ngày đá (YYYY-MM-DD)',
    'localTime': 'Giờ đá (HH:mm)',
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
      await widget.api.request(widget.path, values);
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Xếp sân và giờ')),
    body: ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        FlMatchHeading(
          widget.match['homeTeamName'],
          widget.match['awayTeamName'],
        ),
        const FlNotice(
          'Nhập giờ Việt Nam (UTC+7). Chỉ kiểm tra trùng thời điểm bắt đầu.',
        ),
        for (final key in values.keys) ...[
          TextFormField(
            initialValue: values[key],
            enabled: !busy,
            onChanged: (value) => values[key] = value,
            scrollPadding: const EdgeInsets.only(bottom: 120),
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => FocusScope.of(context).unfocus(),
            decoration: InputDecoration(
              labelText: labels[key],
              errorText: error?.fields[key],
              errorMaxLines: 4,
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (error != null) FlNotice(error!.message, error: true),
        FilledButton(
          onPressed: busy ? null : save,
          child: Text(busy ? 'Đang lưu…' : 'Lưu sân và giờ'),
        ),
        const SizedBox(height: 32),
      ],
    ),
  );
}
