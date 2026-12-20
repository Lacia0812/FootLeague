import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../shared/ui/ui.dart';
import 'admin_audit_page.dart' show auditActionLabel;
import 'admin_ui.dart' show InitialsAvatar, RoleChip, roleColor;

const double _wideBreakpoint = 900;
const double _panelWidth = 420;

const _fallbackStatusLabels = {
  'ACTIVE': 'Hoạt động',
  'LOCKED': 'Bị khóa',
  'PENDING': 'Chưa xác minh email',
  'ANONYMIZED': 'Đã ẩn danh',
};

const _fallbackLockDurations = {
  '1D': '1 ngày',
  '3D': '3 ngày',
  '7D': '7 ngày',
  '1M': '1 tháng',
  'PERMANENT': 'vĩnh viễn',
};

String _two(int n) => n.toString().padLeft(2, '0');

String? _formatDateTime(Object? raw) {
  final text = '${raw ?? ''}'.trim();
  if (text.isEmpty) return null;
  final d = DateTime.tryParse(text)?.toLocal();
  if (d == null) return null;
  return '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';
}

String? _roleScopeLabel(Map role) {
  final scopeType = labelOf(scopeLabels, role['scopeType']).trim();
  final scopeName = '${role['scopeName'] ?? ''}'.trim();
  final parts = [
    if (scopeType.isNotEmpty) scopeType,
    if (scopeName.isNotEmpty) scopeName,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String _actionTitle(Map entry) {
  final code = '${entry['action'] ?? ''}'.trim();
  final base = code.isEmpty ? 'Thay đổi tài khoản' : auditActionLabel(code);
  final role = entry['role'];
  if (role != null && '$role'.trim().isNotEmpty) {
    final roleText = labelOf(roleLabels, role).trim();
    final scopeText = labelOf(scopeLabels, entry['scopeType']).trim();
    final suffix = scopeText.isEmpty ? roleText : '$roleText ($scopeText)';
    return '$base · $suffix';
  }
  final duration = entry['duration'];
  if (code == 'ACCOUNT_LOCKED' && duration != null) {
    final label = _fallbackLockDurations['$duration'];
    if (label != null) return '$base ($label)';
  }
  return base;
}

Color _actionDotColor(String action, ColorScheme scheme) => switch (action) {
  'ACCOUNT_CREATED_BY_ADMIN' ||
  'ROLE_GRANTED' ||
  'ACCOUNT_UNLOCKED' ||
  'ACCOUNT_LOCK_EXPIRED' => AppColors.pitch,
  'PASSWORD_RESET_BY_ADMIN' => AppColors.skyDeep,
  'ROLE_REVOKED' || 'ACCOUNT_LOCKED' => scheme.error,
  _ => scheme.primary,
};

String _auditErrorText(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    if (status == 403) return 'Bạn không có quyền xem lịch sử thay đổi.';
    if (status == 401) return 'Phiên đăng nhập đã hết hạn.';
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return 'Kết nối quá thời gian khi tải lịch sử thay đổi.';
    }
  }
  return 'Không tải được lịch sử thay đổi.';
}

Future<void> showAdminAccountDetail(
  BuildContext context, {
  required Map user,
  required Dio dio,
  VoidCallback? onChanged,
}) {
  final wide = MediaQuery.sizeOf(context).width >= _wideBreakpoint;
  final name = '${user['displayName'] ?? ''}'.trim();
  final semanticLabel = name.isEmpty ? 'Chi tiết tài khoản' : 'Chi tiết tài khoản $name';

  if (wide) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Đóng chi tiết tài khoản',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (ctx, animation, secondaryAnimation) {
        final surface = Theme.of(ctx).colorScheme.surfaceContainerLowest;
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: _panelWidth,
            height: double.infinity,
            child: Material(
              color: surface,
              elevation: 8,
              clipBehavior: Clip.antiAlias,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(Radii.card),
              ),
              child: SafeArea(
                left: false,
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  label: semanticLabel,
                  child: _AdminAccountDetailContent(
                    user: user,
                    dio: dio,
                    onClose: () => Navigator.of(ctx).pop(),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final surface = Theme.of(ctx).colorScheme.surfaceContainerLowest;
      return DraggableScrollableSheet(
        initialChildSize: 0.82,
        minChildSize: 0.45,
        maxChildSize: 0.96,
        expand: false,
        builder: (sheetCtx, scrollController) => Material(
          color: surface,
          elevation: 8,
          clipBehavior: Clip.antiAlias,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(Radii.card),
          ),
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: semanticLabel,
            child: _AdminAccountDetailContent(
              user: user,
              dio: dio,
              scrollController: scrollController,
              showHandle: true,
              onClose: () => Navigator.of(sheetCtx).pop(),
            ),
          ),
        ),
      );
    },
  );
}

class _AdminAccountDetailContent extends StatefulWidget {
  const _AdminAccountDetailContent({
    required this.user,
    required this.dio,
    required this.onClose,
    this.scrollController,
    this.showHandle = false,
  });

  final Map user;
  final Dio dio;
  final VoidCallback onClose;
  final ScrollController? scrollController;
  final bool showHandle;

  @override
  State<_AdminAccountDetailContent> createState() =>
      _AdminAccountDetailContentState();
}

class _AdminAccountDetailContentState extends State<_AdminAccountDetailContent> {
  List<Map> _history = const [];
  bool _loading = true;
  String? _error;

  String get _userEmail =>
      '${widget.user['email'] ?? ''}'.trim().toLowerCase();

  @override
  void initState() {
    super.initState();
    _loadAudit();
  }

  Future<void> _loadAudit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await widget.dio.get('admin/audit');
      if (!mounted) return;
      final raw = response.data;
      final targetEmail = _userEmail;
      final filtered = <Map>[];
      if (raw is List && targetEmail.isNotEmpty) {
        for (final item in raw) {
          if (item is Map) {
            final entryEmail =
                '${item['targetEmail'] ?? ''}'.trim().toLowerCase();
            if (entryEmail == targetEmail) filtered.add(item);
          }
        }
      }
      setState(() {
        _history = filtered;
        _loading = false;
      });
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _auditErrorText(e);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _auditErrorText(e);
        _loading = false;
      });
    }
  }

  Widget _buildStatusBadge() {
    final status = '${widget.user['status'] ?? ''}'.trim();
    if (status == 'ACTIVE') {
      return const StatusBadge(
        'Hoạt động',
        tone: BadgeTone.success,
        icon: Icons.check_circle_outline,
      );
    }
    if (status == 'LOCKED') {
      final until = _formatDateTime(widget.user['lockedUntil']);
      final label = until == null ? 'Bị khóa' : 'Bị khóa đến $until';
      return StatusBadge(
        label,
        tone: BadgeTone.danger,
        icon: Icons.lock_outline,
      );
    }
    final fallback = _fallbackStatusLabels[status] ??
        (status.isEmpty ? 'Không rõ' : status);
    return StatusBadge(fallback, tone: BadgeTone.warning);
  }

  Widget _buildHeader(BuildContext context, List<Map> roles) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final displayName = '${widget.user['displayName'] ?? ''}'.trim();
    final nameText = displayName.isEmpty ? 'Tài khoản' : displayName;
    final emailText =
        '${widget.user['email'] ?? widget.user['username'] ?? ''}'.trim();
    final avatarColor = roles.isEmpty
        ? scheme.primary
        : roleColor('${roles.first['role'] ?? ''}');

    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.xs, Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showHandle)
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: Space.sm),
                decoration: BoxDecoration(
                  color: scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 60,
                height: 60,
                child: FittedBox(
                  child: InitialsAvatar(name: nameText, color: avatarColor),
                ),
              ),
              const SizedBox(width: Space.md),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          nameText,
                          style: t.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (emailText.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          emailText,
                          style: t.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Đóng',
                onPressed: widget.onClose,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: Space.sm),
          Padding(
            padding: const EdgeInsets.only(right: Space.sm),
            child: _buildStatusBadge(),
          ),
        ],
      ),
    );
  }

  Widget _buildRolesSection(BuildContext context, List<Map> roles) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('Vai trò', style: t.titleMedium),
        ),
        const SizedBox(height: Space.sm),
        if (roles.isEmpty)
          Text(
            'Chỉ có quyền khán giả mặc định',
            style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          )
        else
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final r in roles)
                RoleChip(
                  role: '${r['role'] ?? ''}',
                  scopeName: _roleScopeLabel(r),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildHistorySection(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('Lịch sử thay đổi', style: t.titleMedium),
        ),
        const SizedBox(height: Space.sm),
        if (_loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.md),
            child: Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Text(
                    'Đang tải lịch sử thay đổi...',
                    style: t.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (_error != null)
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(Space.sm),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(Radii.field),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 18,
                        color: scheme.onErrorContainer,
                      ),
                      const SizedBox(width: Space.xs),
                      Expanded(
                        child: Text(
                          _error!,
                          style: t.bodySmall?.copyWith(
                            color: scheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Space.xs),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _loadAudit,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Thử lại'),
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (_history.isEmpty)
          Text(
            'Chưa có thay đổi nào cho tài khoản này.',
            style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          )
        else
          Column(
            children: [
              for (final (i, entry) in _history.indexed)
                _HistoryTimelineItem(
                  entry: entry,
                  isFirst: i == 0,
                  isLast: i == _history.length - 1,
                ),
            ],
          ),
        const SizedBox(height: Space.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: Space.xs),
            Expanded(
              child: Text(
                'Hiển thị trong 30 thay đổi gần nhất của hệ thống',
                style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawRoles = widget.user['roles'];
    final roles = rawRoles is List
        ? rawRoles.whereType<Map>().toList(growable: false)
        : const <Map>[];
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Column(
      children: [
        _buildHeader(context, roles),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            controller: widget.scrollController,
            padding: EdgeInsets.fromLTRB(
              Space.md,
              Space.md,
              Space.md,
              Space.xl + bottomInset,
            ),
            children: [
              _buildRolesSection(context, roles),
              const SizedBox(height: Space.lg),
              const Divider(height: 1),
              const SizedBox(height: Space.lg),
              _buildHistorySection(context),
            ],
          ),
        ),
      ],
    );
  }
}

class _HistoryTimelineItem extends StatelessWidget {
  const _HistoryTimelineItem({
    required this.entry,
    required this.isFirst,
    required this.isLast,
  });

  final Map entry;
  final bool isFirst;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final action = '${entry['action'] ?? ''}'.trim();
    final dotColor = _actionDotColor(action, scheme);
    final actor = '${entry['actor'] ?? ''}'.trim();
    final actorLabel = actor.isEmpty ? 'Hệ thống' : actor;
    final timeLabel = _formatDateTime(entry['at']) ?? '';
    final reason = '${entry['reason'] ?? ''}'.trim();
    final lockedUntil = action == 'ACCOUNT_LOCKED'
        ? _formatDateTime(entry['lockedUntil'])
        : null;
    final metaParts = [
      actorLabel,
      if (timeLabel.isNotEmpty) timeLabel,
    ];

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 20,
            child: Column(
              children: [
                Container(
                  width: 1.5,
                  height: 7,
                  color: isFirst ? Colors.transparent : scheme.outlineVariant,
                ),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: dotColor.withValues(alpha: 0.25),
                      width: 2,
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    width: 1.5,
                    color: isLast ? Colors.transparent : scheme.outlineVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : Space.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _actionTitle(entry),
                    style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    metaParts.join(' · '),
                    style: t.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (lockedUntil != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Khóa đến $lockedUntil',
                      style: t.bodySmall?.copyWith(color: scheme.error),
                    ),
                  ],
                  if (reason.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      reason,
                      style: t.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
