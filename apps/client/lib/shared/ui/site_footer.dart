import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../core/site_info.dart';
import '../../core/theme/app_theme.dart';
import '../external_link.dart' if (dart.library.js_interop) '../external_link_web.dart' as ext;
import 'brand_mark.dart';

/// Site footer in the sports-portal style (P20.13): brand + study-only notice, public/help links, author contact, credits.
/// Links only go to routes that exist; contact rows copy to the clipboard (no launcher package added).
/// PageBody hosts it in a bottom-filling sliver that measures its real height (any child widget is safe here).
class SiteFooter extends StatelessWidget {
  const SiteFooter({super.key, required this.width});
  /// Width of the page body (not the window), so the content lines up with PageBody's column next to a rail.
  final double width;

  static const _explore = [
    ('Tất cả giải đấu', '/seasons'),
    ('Giải đang mở đăng ký', '/seasons?status=REGISTRATION_OPEN'),
    ('Giải đang diễn ra', '/seasons?status=ONGOING'),
    ('Giải đã kết thúc', '/seasons?status=COMPLETED'),
  ];
  static const _help = [
    ('Đăng nhập / Đăng ký', '/login'),
    ('Lịch của tôi', '/schedule'),
    ('Giải đang theo dõi', '/follows'),
    ('Trạng thái hệ thống', '/status'),
  ];

  /// 0348781553 → "0348 781 553" (display only; the raw value is what gets copied).
  static String phoneDisplay(String p) => p.length == 10 ? '${p.substring(0, 4)} ${p.substring(4, 7)} ${p.substring(7)}' : p;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final wide = width >= 1000;
    final g = Space.gutter(width);
    final side = width - 2 * g > Space.maxContent ? (width - Space.maxContent) / 2 : g;
    final muted = Colors.white.withValues(alpha: .68);
    final body = t.bodyMedium?.copyWith(color: muted);
    final heading = t.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16);

    Widget column(String title, List<Widget> items) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text(title, style: heading)), const SizedBox(height: Space.sm), ...items,
    ]);
    final explore = column('Khám phá', [for (final (label, path) in _explore) _FooterLink(label: label, path: path)]);
    final help = column('Hỗ trợ', [for (final (label, path) in _help) _FooterLink(label: label, path: path), if (ext.canOpenExternal) ...const [_FooterLink(label: 'Quyền riêng tư', path: SiteInfo.privacyPath, external: true), _FooterLink(label: 'Tải app Android', path: SiteInfo.androidApk, external: true)]]);
    final contact = column('Liên hệ', [
      _ContactRow(icon: Icons.call_rounded, color: AppColors.green, what: 'số điện thoại', display: phoneDisplay(SiteInfo.phone), value: SiteInfo.phone),
      // Zero-width space after "@" lets the long student e-mail wrap cleanly in narrow columns.
      _ContactRow(icon: Icons.mail_rounded, color: AppColors.sky, what: 'email', display: SiteInfo.email.replaceFirst('@', '@​'), value: SiteInfo.email),
    ]);
    final wordmark = t.titleLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.3);
    final brand = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(label: SiteInfo.appName, excludeSemantics: true, child: Row(mainAxisSize: MainAxisSize.min, children: [
        const BrandMark(),
        const SizedBox(width: Space.sm),
        // Scales down instead of overflowing on very narrow screens with large text.
        Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text.rich(TextSpan(children: [
          TextSpan(text: 'Foot', style: wordmark?.copyWith(color: Colors.white)),
          TextSpan(text: 'League', style: wordmark?.copyWith(color: const Color(0xffff6b72))),
        ])))),
      ])),
      const SizedBox(height: Space.md),
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Text(
        'Nền tảng quản lý giải bóng đá phong trào: tạo giải, bốc thăm, xếp lịch, cập nhật tỷ số trực tiếp và bảng xếp hạng.', style: body)),
      const SizedBox(height: Space.lg),
      Text(SiteInfo.projectKind, style: heading),
      const SizedBox(height: 4),
      Text.rich(TextSpan(children: [
        const TextSpan(text: 'Sinh viên thực hiện: '),
        TextSpan(text: SiteInfo.author, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      ]), style: body),
      const SizedBox(height: Space.md),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: AppColors.orange.withValues(alpha: .12), borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.orange.withValues(alpha: .45))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.school_rounded, size: 20, color: Color(0xffffb27a)), const SizedBox(width: Space.sm),
          Flexible(child: Text('Website và ứng dụng chỉ phục vụ mục đích học tập, phi thương mại.',
            style: t.bodyMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w600))),
        ]),
      ),
    ]);

    final content = wide
      ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 5, child: brand), const SizedBox(width: 48),
          Expanded(flex: 3, child: explore), const SizedBox(width: Space.lg),
          Expanded(flex: 3, child: help), const SizedBox(width: Space.lg),
          Expanded(flex: 4, child: contact),
        ])
      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          brand, const SizedBox(height: Space.xl),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: explore), const SizedBox(width: Space.md), Expanded(child: help)]),
          const SizedBox(height: Space.xl), contact,
        ]);
    final small = t.bodySmall?.copyWith(color: muted);
    final copyright = Text('© ${SiteInfo.year} ${SiteInfo.author} · ${SiteInfo.appName} — ${SiteInfo.projectKind}.', style: small);
    final disclaimer = Text('Tên giải, câu lạc bộ và cầu thủ trong dữ liệu demo chỉ để minh họa; ${SiteInfo.appName} không liên kết với các tổ chức này.',
      style: small, textAlign: wide ? TextAlign.right : TextAlign.left);

    return Material(
      color: dark ? const Color(0xff0b0d12) : AppColors.navy,
      child: DecoratedBox(
        decoration: BoxDecoration(border: dark ? Border(top: BorderSide(color: Colors.white.withValues(alpha: .08))) : null),
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, wide ? 56 : 36, side, Space.xl),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            content,
            SizedBox(height: wide ? 40 : 28),
            Divider(height: 1, color: Colors.white.withValues(alpha: .1)),
            const SizedBox(height: Space.lg),
            if (wide) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: copyright), const SizedBox(width: Space.xl), Expanded(child: disclaimer)])
            else ...[copyright, const SizedBox(height: Space.sm), disclaimer],
          ]),
        ),
      ),
    );
  }
}

/// Footer navigation entry: exposed as a link (not a button) so it never shadows a page action of the same name.
class _FooterLink extends StatefulWidget {
  const _FooterLink({required this.label, required this.path, this.external = false});
  final String label, path; final bool external;
  @override
  State<_FooterLink> createState() => _FooterLinkState();
}

class _FooterLinkState extends State<_FooterLink> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Semantics(container: true, link: true, child: InkWell(
      borderRadius: BorderRadius.circular(6), onTap: () => widget.external ? ext.openExternal(widget.path) : context.go(widget.path), onHover: (h) => setState(() => _hover = h),
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: AnimatedPadding(
        duration: const Duration(milliseconds: 160), curve: Curves.easeOutCubic, padding: EdgeInsets.only(left: _hover ? 6 : 0),
        child: Text(widget.label, style: t.bodyMedium?.copyWith(color: _hover ? Colors.white : Colors.white.withValues(alpha: .72), fontWeight: _hover ? FontWeight.w600 : FontWeight.w500)),
      )),
    ));
  }
}

/// Contact entry: shows the value and copies it on tap (works on web and Android without extra packages).
class _ContactRow extends StatelessWidget {
  const _ContactRow({required this.icon, required this.color, required this.what, required this.display, required this.value});
  final IconData icon; final Color color; final String what, display, value;

  Future<void> _copy(BuildContext context) async {
    var ok = true;
    try { await Clipboard.setData(ClipboardData(text: value)); } catch (_) { ok = false; }
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(ok ? 'Đã sao chép $what' : 'Không sao chép được $what, hãy chọn và sao chép thủ công.')));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(padding: const EdgeInsets.only(bottom: Space.xs), child: Semantics(container: true, button: true, label: 'Sao chép $what $value', onTap: () => _copy(context), excludeSemantics: true,
      child: InkWell(borderRadius: BorderRadius.circular(12), onTap: () => _copy(context), child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: color.withValues(alpha: .18), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, size: 18, color: Color.lerp(color, Colors.white, .35))),
          const SizedBox(width: 12),
          Expanded(child: Text(display, style: t.bodyMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w600))),
          const SizedBox(width: Space.sm),
          Icon(Icons.content_copy_rounded, size: 16, color: Colors.white.withValues(alpha: .5)),
        ]),
      )),
    ));
  }
}
