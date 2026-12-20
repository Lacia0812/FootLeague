import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../shared/ui/ui.dart';

String roleLabel(String role) => labelOf(roleLabels, role);

Color roleColor(String role) => switch (role) {
  'ADMIN' || 'SYSTEM_ADMIN' => AppColors.violet,
  'ORGANIZER' => AppColors.orangeDeep,
  'TEAM_MANAGER' => AppColors.skyDeep,
  'REFEREE' => AppColors.pitch,
  'VENUE_OWNER' => AppColors.warning,
  'VENUE_STAFF' => Colors.teal.shade700,
  _ => AppColors.muted,
};

IconData roleIcon(String role) => switch (role) {
  'ADMIN' || 'SYSTEM_ADMIN' => Icons.shield,
  'ORGANIZER' => Icons.emoji_events,
  'TEAM_MANAGER' => Icons.groups,
  'REFEREE' => Icons.sports,
  _ => Icons.person,
};

Color _ink(BuildContext context, Color color) =>
    Theme.of(context).brightness == Brightness.dark
        ? Color.lerp(color, Colors.white, .55)!
        : Color.lerp(color, Colors.black, .15)!;

class RoleChip extends StatelessWidget {
  const RoleChip({super.key, required this.role, this.scopeName, this.onRevoke, this.enabled = true});
  final String role;
  final String? scopeName;
  final VoidCallback? onRevoke;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final color = roleColor(role);
    final ink = _ink(context, color);
    return Container(
      decoration: BoxDecoration(color: color.withValues(alpha: .11), borderRadius: BorderRadius.circular(24)),
      padding: EdgeInsets.only(left: 12, right: onRevoke == null ? 12 : 0),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(roleIcon(role), size: 16, color: ink),
        const SizedBox(width: Space.xs),
        Flexible(child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text([roleLabel(role), if (scopeName != null) scopeName!].join(' · '),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: ink, fontWeight: FontWeight.w700)),
        )),
        if (onRevoke != null) IconButton(tooltip: 'Thu hồi', iconSize: 18,
          color: ink, onPressed: enabled ? onRevoke : null, icon: const Icon(Icons.close)),
      ]),
    );
  }
}

class InitialsAvatar extends StatelessWidget {
  const InitialsAvatar({super.key, required this.name, required this.color});
  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final words = name.trim().split(RegExp(r'\s+'));
    final initials = words.first.isEmpty ? '?' : words.last.characters.first +
        (words.length > 1 ? words.first.characters.first : '');
    return ExcludeSemantics(child: CircleAvatar(radius: 23,
      backgroundColor: color.withValues(alpha: .13), foregroundColor: _ink(context, color),
      child: Text(initials.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w800))));
  }
}

class AdminStatTile extends StatelessWidget {
  const AdminStatTile({super.key, required this.icon, required this.label, required this.value,
    required this.color, this.onTap, this.compact = false, this.selected = false});
  final IconData icon;
  final String label;
  final int value;
  final Color color;
  final VoidCallback? onTap;
  final bool compact;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Semantics(selected: selected, button: onTap != null, child: Card(
      margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias,
      shape: selected ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: _ink(context, color), width: 1.5)) : null,
      child: InkWell(onTap: onTap, child: Padding(padding: EdgeInsets.all(compact ? 8 : 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            IconTile(icon: icon, color: color, size: compact ? 28 : 34),
            const SizedBox(width: Space.sm),
            Flexible(child: FittedBox(fit: BoxFit.scaleDown,
              child: Text('$value', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800)))),
          ]),
          const SizedBox(height: Space.xs),
          if (compact) Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: t.labelLarge)))
          else Text(label, style: t.labelLarge),
        ]),
      )),
    ));
  }
}

typedef AdminRoleSlice = ({String label, Color color, int count});

class AdminRoleChart extends StatelessWidget {
  const AdminRoleChart({super.key, required this.total, required this.roles});
  final int total;
  final List<AdminRoleSlice> roles;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sum = roles.fold<int>(0, (n, role) => n + role.count);
    final ring = SizedBox.square(dimension: 136, child: CustomPaint(
      painter: _RolePainter(roles, sum, theme.colorScheme.surfaceContainerHighest),
      child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 88, child: FittedBox(fit: BoxFit.scaleDown,
          child: Text('$total', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)))),
        Text('Tài khoản', style: theme.textTheme.labelMedium),
      ])),
    ));
    final legend = Column(children: [
      for (final role in roles)
        Padding(padding: const EdgeInsets.symmetric(vertical: Space.xs), child: Row(children: [
          Icon(Icons.circle, size: 10, color: role.color),
          const SizedBox(width: Space.sm),
          Expanded(child: Text(role.label, style: theme.textTheme.bodySmall)),
          const SizedBox(width: Space.sm),
          Text('${role.count}', style: theme.textTheme.titleSmall),
          SizedBox(width: 56, child: Text('${(100 * role.count / sum).toStringAsFixed(1).replaceFirst('.0', '').replaceFirst('.', ',')}%',
            textAlign: TextAlign.end, style: theme.textTheme.bodySmall)),
        ])),
    ]);
    return Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(Space.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Phân bố vai trò', style: theme.textTheme.titleMedium),
        const SizedBox(height: Space.md),
        LayoutBuilder(builder: (_, box) {
          if (box.maxWidth >= 365 && roles.isNotEmpty) {
            return Row(children: [ring, const SizedBox(width: Space.md), Expanded(child: legend)]);
          }
          return Column(children: [Center(child: ring), const SizedBox(height: Space.sm), legend]);
        }),
        if (roles.isNotEmpty) ...[
          const SizedBox(height: Space.sm),
          Text('Tỷ lệ tính theo tổng lượt vai trò.', style: theme.textTheme.bodySmall),
        ],
      ])));
  }
}

class _RolePainter extends CustomPainter {
  const _RolePainter(this.roles, this.sum, this.track);
  final List<AdminRoleSlice> roles;
  final int sum;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = 14..color = track;
    final bounds = (Offset.zero & size).deflate(7);
    canvas.drawOval(bounds, paint);
    var start = -math.pi / 2;
    for (final role in roles) {
      final sweep = 2 * math.pi * role.count / sum;
      canvas.drawArc(bounds, start, sweep, false, paint..color = role.color);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_RolePainter oldDelegate) => roles != oldDelegate.roles || track != oldDelegate.track;
}
