import 'package:flutter/material.dart';

abstract final class FlPalette {
  static const green = Color(0xFF147D42);
  static const soft = Color(0xFFE6F4EA);
  static const deep = Color(0xFF123D27);
  static const canvas = Color(0xFFF3F7F4);
  static const border = Color(0xFFD9E5DD);
  static const ink = Color(0xFF142B20);
  static const muted = Color(0xFF51665A);
  static const lime = Color(0xFFDEFA80);
}

ThemeData footLeagueTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: FlPalette.green).copyWith(
    primary: FlPalette.green,
    onPrimary: Colors.white,
    primaryContainer: FlPalette.soft,
    onPrimaryContainer: FlPalette.deep,
    surface: Colors.white,
    onSurface: FlPalette.ink,
    onSurfaceVariant: FlPalette.muted,
    outlineVariant: FlPalette.border,
  );
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(18),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: FlPalette.canvas,
    visualDensity: VisualDensity.standard,
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: FlPalette.soft,
      height: 72,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      showDragHandle: true,
    ),
    textTheme: const TextTheme(
      headlineSmall: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w800,
        height: 1.25,
        color: FlPalette.ink,
      ),
      titleLarge: TextStyle(
        fontSize: 21,
        fontWeight: FontWeight.w800,
        height: 1.3,
        color: FlPalette.ink,
      ),
      titleMedium: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        height: 1.35,
        color: FlPalette.ink,
      ),
      bodyLarge: TextStyle(fontSize: 16, height: 1.5, color: FlPalette.ink),
      bodyMedium: TextStyle(fontSize: 15, height: 1.45, color: FlPalette.ink),
      labelLarge: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: FlPalette.deep,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: Colors.white,
      ),
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      shape: rounded.copyWith(side: const BorderSide(color: FlPalette.border)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: rounded,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: FlPalette.deep,
        minimumSize: const Size.fromHeight(52),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: rounded,
        side: const BorderSide(color: FlPalette.border),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      errorMaxLines: 5,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: FlPalette.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: FlPalette.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: FlPalette.green, width: 2),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      shape: rounded,
      titleTextStyle: const TextStyle(
        fontSize: 21,
        fontWeight: FontWeight.w800,
        color: FlPalette.ink,
      ),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      minVerticalPadding: 12,
    ),
    dividerTheme: const DividerThemeData(
      color: FlPalette.border,
      space: 24,
      thickness: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: FlPalette.deep,
      shape: rounded,
    ),
  );
}

/// Compact identity banner shared by public discovery and league pages.
class FlHero extends StatelessWidget {
  const FlHero({
    required this.title,
    required this.subtitle,
    this.eyebrow = 'BÓNG ĐÁ PHONG TRÀO',
    this.onAction,
    this.actionLabel = 'Xem giải đấu',
    super.key,
  });
  final String title, subtitle, eyebrow;
  final VoidCallback? onAction;
  final String actionLabel;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [FlPalette.deep, FlPalette.green],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(20),
    ),
    child: CustomPaint(
      painter: const _PitchPainter(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            eyebrow,
            style: const TextStyle(
              color: FlPalette.lime,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.3,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 23,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            subtitle,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.5,
            ),
          ),
          if (onAction != null) ...[
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: FlPalette.lime,
                foregroundColor: FlPalette.deep,
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
              ),
              onPressed: onAction,
              child: Text(actionLabel),
            ),
          ],
        ],
      ),
    ),
  );
}

class _PitchPainter extends CustomPainter {
  const _PitchPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = FlPalette.lime.withValues(alpha: .08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final field = Rect.fromLTWH(
      size.width * .5,
      0,
      size.width * .5,
      size.height,
    );
    canvas.drawRect(field, paint);
    canvas.drawCircle(field.center, field.width * .22, paint);
    canvas.drawLine(
      Offset(field.center.dx, 0),
      Offset(field.center.dx, size.height),
      paint,
    );
  }

  @override
  bool shouldRepaint(_PitchPainter oldDelegate) => false;
}

class FlSection extends StatelessWidget {
  const FlSection({
    required this.title,
    required this.subtitle,
    this.icon = Icons.sports_soccer,
    this.trailing,
    super.key,
  });
  final String title, subtitle;
  final IconData icon;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    margin: const EdgeInsets.only(bottom: 16),
    decoration: BoxDecoration(
      color: FlPalette.soft,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: FlPalette.green, size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                subtitle,
                style: const TextStyle(color: FlPalette.muted, height: 1.45),
              ),
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}

class FlNotice extends StatelessWidget {
  const FlNotice(this.message, {this.error = false, super.key});
  final String message;
  final bool error;
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 8),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: error
          ? Theme.of(context).colorScheme.errorContainer
          : FlPalette.soft,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          error ? Icons.error_outline : Icons.info_outline,
          color: error ? Theme.of(context).colorScheme.error : FlPalette.green,
          size: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: TextStyle(
              color: error
                  ? Theme.of(context).colorScheme.onErrorContainer
                  : FlPalette.deep,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}

class FlStatus extends StatelessWidget {
  const FlStatus(this.label, {this.code = '', super.key});
  final String label, code;
  @override
  Widget build(BuildContext context) {
    final color = switch (code) {
      'REJECTED' => const Color(0xFF9E3029),
      'PENDING' => const Color(0xFF815900),
      _ => FlPalette.green,
    };
    final icon = switch (code) {
      'REJECTED' => Icons.cancel_outlined,
      'PENDING' => Icons.schedule,
      'APPROVED' => Icons.verified_outlined,
      _ => Icons.edit_note,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class FlTeamMark extends StatelessWidget {
  const FlTeamMark({this.player = false, this.name, super.key});
  final bool player;
  final String? name;
  @override
  Widget build(BuildContext context) => Container(
    width: 42,
    height: 42,
    decoration: BoxDecoration(
      color: FlPalette.soft,
      borderRadius: BorderRadius.circular(12),
    ),
    child: name != null
        ? Center(
            child: Text(
              name!
                  .trim()
                  .split(RegExp(r'\s+'))
                  .where((s) => s.isNotEmpty)
                  .take(2)
                  .map((s) => s.characters.first)
                  .join()
                  .toUpperCase(),
              style: const TextStyle(
                color: FlPalette.green,
                fontWeight: FontWeight.w800,
              ),
            ),
          )
        : Icon(
            player ? Icons.person_outline : Icons.shield_outlined,
            color: FlPalette.green,
            size: 23,
          ),
  );
}

class FlMatchHeading extends StatelessWidget {
  const FlMatchHeading(this.home, this.away, {super.key});
  final String home, away;
  @override
  Widget build(BuildContext context) => FlSection(
    title: '$home — $away',
    subtitle: 'Chủ nhà / Đội khách',
    icon: Icons.sports_soccer,
  );
}
