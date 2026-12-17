import 'package:flutter/material.dart';
import '../../shared/ui/ui.dart';

/// P21.S1 season calendar ("Cấu hình xếp lịch"): match days, fixed start slots, max matches per day, one round per week.
/// The server validates and enforces it in the baseline, CP-SAT and the independent validator; this file is only the form.
const weekdayLabels = {1: 'T2', 2: 'T3', 3: 'T4', 4: 'T5', 5: 'T6', 6: 'T7', 0: 'CN'};
/// Suggested starting point for grassroots seasons (weekend afternoons/evenings, 135 min apart so one pitch can host every slot).
const suggestedScheduleConfig = {'weekdays': [6, 0], 'slots': ['15:00', '17:15', '19:30'], 'maxPerDay': 4, 'weeklyRounds': false};

String scheduleConfigSummary(Map? cfg) {
  if (cfg == null) return 'Chưa thiết lập — đang dùng mặc định: mọi ngày, 08:00–21:00, không giới hạn số trận/ngày.';
  final days = [for (final d in const [1, 2, 3, 4, 5, 6, 0]) if ((cfg['weekdays'] as List).contains(d)) weekdayLabels[d]].join(', ');
  return [
    'Ngày thi đấu: $days',
    'Ca: ${(cfg['slots'] as List).join(', ')}',
    cfg['maxPerDay'] == null ? 'Không giới hạn số trận/ngày' : 'Tối đa ${cfg['maxPerDay']} trận/ngày',
    if (cfg['weeklyRounds'] == true) 'Mỗi vòng một tuần',
  ].join(' · ');
}

/// Returns {'config': Map|null, 'reason': String} or null when cancelled. `config: null` resets to the default behaviour.
Future<Map<String, dynamic>?> editScheduleConfig(BuildContext context, Map? current, int matchMinutes) async {
  final base = current ?? suggestedScheduleConfig;
  final days = {...(base['weekdays'] as List).cast<int>()};
  final slots = TextEditingController(text: (base['slots'] as List).join(', '));
  final maxDay = TextEditingController(text: base['maxPerDay'] == null ? '' : '${base['maxPerDay']}');
  final reason = TextEditingController();
  var weekly = base['weeklyRounds'] == true;
  final result = await showDialog<Map<String, dynamic>>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) {
    final slotList = slots.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final slotsOk = slotList.isNotEmpty && slotList.every((s) => RegExp(r'^\d{2}:\d{2}$').hasMatch(s));
    final maxOk = maxDay.text.trim().isEmpty || (int.tryParse(maxDay.text.trim()) ?? 0) >= 1;
    final ok = days.isNotEmpty && slotsOk && maxOk && reason.text.trim().length >= 3;
    return AlertDialog(
      title: const Text('Cấu hình xếp lịch'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Áp dụng cho Xếp tự động, Tối ưu lịch và Kiểm tra. Mỗi trận chiếm $matchMinutes phút; sân cần thêm thời gian đệm giữa hai trận.',
          style: Theme.of(c).textTheme.bodySmall),
        const SizedBox(height: Space.md),
        Text('Ngày thi đấu trong tuần', style: Theme.of(c).textTheme.titleSmall),
        const SizedBox(height: Space.xs),
        Wrap(spacing: Space.xs, runSpacing: Space.xs, children: [
          for (final d in const [1, 2, 3, 4, 5, 6, 0]) FilterChip(label: Text(weekdayLabels[d]!), selected: days.contains(d),
            onSelected: (v) => set(() => v ? days.add(d) : days.remove(d))),
        ]),
        const SizedBox(height: Space.md),
        TextField(controller: slots, onChanged: (_) => set(() {}), decoration: InputDecoration(labelText: 'Ca bắt đầu (HH:MM, cách nhau dấu phẩy)',
          helperText: 'Ví dụ 15:00, 17:15, 19:30', errorText: slotsOk ? null : 'Nhập giờ dạng HH:MM')),
        const SizedBox(height: Space.sm),
        TextField(controller: maxDay, onChanged: (_) => set(() {}), keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Tối đa số trận mỗi ngày (cả giải)',
          helperText: 'Để trống = không giới hạn', errorText: maxOk ? null : 'Số nguyên từ 1')),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: weekly, onChanged: (v) => set(() => weekly = v),
          title: const Text('Mỗi vòng đấu trong một tuần'), subtitle: const Text('Các trận cùng vòng đá trong cùng một tuần, vòng sau ở tuần sau')),
        TextField(controller: reason, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Lý do (ghi nhật ký)', helperText: 'Tối thiểu 3 ký tự')),
      ]))),
      actions: [
        if (current != null) TextButton(onPressed: reason.text.trim().length >= 3 ? () => Navigator.pop(c, {'config': null, 'reason': reason.text.trim()}) : null, child: const Text('Về mặc định')),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Hủy')),
        FilledButton(onPressed: ok ? () => Navigator.pop(c, {
          'config': {'weekdays': days.toList()..sort(), 'slots': slotList, 'maxPerDay': maxDay.text.trim().isEmpty ? null : int.parse(maxDay.text.trim()), 'weeklyRounds': weekly},
          'reason': reason.text.trim(),
        }) : null, child: const Text('Lưu cấu hình')),
      ],
    );
  }));
  // Controllers are not disposed here: the dialog's closing animation still rebuilds with them (they are GC'd with the closure).
  return result;
}
