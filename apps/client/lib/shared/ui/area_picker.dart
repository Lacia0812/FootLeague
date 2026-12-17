import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';

/// Vietnamese provinces and their wards after the 01/07/2025 reorganisation (34 provinces, no district level).
/// An area is written "TP. Hồ Chí Minh" or "Phường Phú Lợi, TP. Hồ Chí Minh"; seasons store it as the end of their location text.
abstract final class VnAreas {
  static Future<Map<String, List<String>>>? _data;
  static Future<Map<String, List<String>>> load() => _data ??= rootBundle.loadString('assets/data/vn-areas.json').then(
    (s) => (jsonDecode(s) as Map).map((k, v) => MapEntry(k as String, (v as List).cast<String>())));

  static String join(String ward, String province) => [ward, province].where((x) => x.isNotEmpty).join(', ');
  static (String ward, String province) split(String area) {
    final i = area.lastIndexOf(', ');
    return i < 0 ? ('', area) : (area.substring(0, i), area.substring(i + 2));
  }
}

const _accents = {
  'a': 'àáảãạăằắẳẵặâầấẩẫậ', 'e': 'èéẻẽẹêềếểễệ', 'i': 'ìíỉĩị', 'o': 'òóỏõọôồốổỗộơờớởỡợ', 'u': 'ùúủũụưừứửữự', 'y': 'ỳýỷỹỵ', 'd': 'đ',
};
final _plain = {for (final e in _accents.entries) for (final c in e.value.split('')) c: e.key};
/// Lower case without Vietnamese accents, so "phu loi" finds "Phú Lợi".
String foldVi(String s) => s.toLowerCase().split('').map((c) => _plain[c] ?? c).join();

final _type = RegExp(r'^(phuong|xa|dac khu|tp) ');
/// Matches the typed words in order from the start of a word of the name itself: "phu" must not match every "Phường".
bool areaMatches(String option, String query) {
  String norm(String s) => foldVi(s).replaceAll('.', '').split(' ').where((w) => w.isNotEmpty).join(' ');
  final name = norm(option), q = norm(query);
  return ' ${name.replaceFirst(_type, '')}'.contains(' $q') || (q.contains(' ') && name.startsWith(q));
}

/// The two linked fields (province, then its wards). [area] is the current value; [onChanged] gets the new one ('' = anywhere).
(Widget province, Widget ward) areaFields(BuildContext context, {required String area, required ValueChanged<String> onChanged, bool filter = false}) {
  final (ward, province) = VnAreas.split(area);
  Future<void> pick({required bool wards}) async {
    final data = await VnAreas.load();
    if (!context.mounted) return;
    final picked = await _showPicker(context,
      title: wards ? 'Chọn phường, xã' : 'Chọn tỉnh, thành phố', current: wards ? ward : province,
      all: filter ? (wards ? 'Tất cả phường, xã' : 'Tất cả tỉnh, thành phố') : 'Để trống',
      options: wards ? data[province] ?? const [] : data.keys.toList());
    if (picked == null) return;
    onChanged(wards ? VnAreas.join(picked, province) : picked == province ? area : picked);
  }
  return (
    _PickField(label: 'Tỉnh/Thành phố', value: province, icon: Icons.place_outlined, onTap: () => pick(wards: false)),
    _PickField(label: 'Phường/Xã', value: ward, icon: Icons.holiday_village_outlined, onTap: province.isEmpty ? null : () => pick(wards: true)),
  );
}

class _PickField extends StatelessWidget {
  const _PickField({required this.label, required this.value, required this.icon, required this.onTap});
  final String label, value; final IconData icon; final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(button: true, enabled: onTap != null, label: value.isEmpty ? label : '$label: $value', onTap: onTap, excludeSemantics: true,
    child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(Radii.field), child: InputDecorator(
      isEmpty: value.isEmpty,
      decoration: InputDecoration(labelText: label, enabled: onTap != null, prefixIcon: Icon(icon), suffixIcon: const Icon(Icons.expand_more)),
      // A blank line keeps the empty field as tall as the text fields next to it.
      child: Text(value.isEmpty ? ' ' : value, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
    )));
}

/// Searchable list: a bottom sheet on phones, a dialog on wider screens. Returns null when dismissed and '' for [all].
Future<String?> _showPicker(BuildContext context, {required String title, required String current, required String all, required List<String> options}) {
  final body = _PickerList(title: title, current: current, all: all, options: options);
  if (MediaQuery.sizeOf(context).width < Breakpoints.compact) {
    return showModalBottomSheet<String>(context: context, useRootNavigator: true, useSafeArea: true, isScrollControlled: true, showDragHandle: true,
      builder: (context) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom), child: FractionallySizedBox(heightFactor: .85, child: body)));
  }
  return showDialog<String>(context: context, builder: (_) => Dialog(child: SizedBox(width: 460, height: 560, child: Padding(padding: const EdgeInsets.only(top: Space.lg), child: body))));
}

class _PickerList extends StatefulWidget {
  const _PickerList({required this.title, required this.current, required this.all, required this.options});
  final String title, current, all; final List<String> options;
  @override
  State<_PickerList> createState() => _PickerListState();
}

class _PickerListState extends State<_PickerList> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme; final c = Theme.of(context).colorScheme;
    final searching = _query.trim().isNotEmpty;
    final hits = [for (final o in widget.options) if (!searching || areaMatches(o, _query)) o];
    final rows = [if (!searching) '', ...hits];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.symmetric(horizontal: Space.lg), child: Semantics(header: true, child: Text(widget.title, style: t.titleLarge))),
      Padding(padding: const EdgeInsets.all(Space.lg), child: TextField(
        autofocus: MediaQuery.sizeOf(context).width >= Breakpoints.compact, textInputAction: TextInputAction.done,
        decoration: const InputDecoration(labelText: 'Tìm nhanh (có hoặc không dấu)', prefixIcon: Icon(Icons.search)),
        onChanged: (v) => setState(() => _query = v),
        onSubmitted: (_) { if (searching && hits.length == 1) Navigator.of(context).pop(hits.single); },
      )),
      const Divider(),
      Expanded(child: rows.isEmpty
        ? Center(child: Text('Không có kết quả phù hợp.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)))
        : Material(type: MaterialType.transparency, child: ListView.builder(itemCount: rows.length, itemBuilder: (context, i) {
            final selected = rows[i] == widget.current;
            return ListTile(selected: selected, title: Text(rows[i].isEmpty ? widget.all : rows[i]), trailing: selected ? const Icon(Icons.check) : null, onTap: () => Navigator.of(context).pop(rows[i]));
          }))),
    ]);
  }
}
