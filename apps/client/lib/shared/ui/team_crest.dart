import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Team/competition crest: bundled club logo, or the logo URL from the server, otherwise initials on a colour derived from the name.
class TeamCrest extends StatelessWidget {
  const TeamCrest({super.key, required this.name, this.logoUrl, this.size = 36});
  final String name; final String? logoUrl; final double size;

  /// Club crests bundled for the demo data (sources and rights: docs/UI-references.md). Keyed by the exact team name.
  static const logos = {
    'Arsenal': 'arsenal', 'Aston Villa': 'astonvilla', 'AFC Bournemouth': 'bournemouth', 'Brentford': 'brentford', 'Brighton & Hove Albion': 'brighton',
    'Burnley': 'burnley', 'Chelsea': 'chelsea', 'Crystal Palace': 'crystalpalace', 'Everton': 'everton', 'Fulham': 'fulham',
    'Leeds United': 'leeds', 'Liverpool': 'liverpool', 'Manchester City': 'mancity', 'Manchester United': 'manutd', 'Newcastle United': 'newcastle',
    'Nottingham Forest': 'nottingham', 'Sunderland': 'sunderland', 'Tottenham Hotspur': 'tottenham', 'West Ham United': 'westham', 'Wolverhampton Wanderers': 'wolves',
  };

  /// Main club colour behind white text; other teams get a fixed accent from their name.
  static const _colors = {
    'Arsenal': Color(0xffc8102e), 'Aston Villa': Color(0xff670e36), 'AFC Bournemouth': Color(0xffb50e12), 'Brentford': Color(0xffc10a14), 'Brighton & Hove Albion': Color(0xff0057b8),
    'Burnley': Color(0xff6c1d45), 'Chelsea': Color(0xff034694), 'Crystal Palace': Color(0xff1b458f), 'Everton': Color(0xff003399), 'Fulham': Color(0xff374151),
    'Leeds United': Color(0xff1d428a), 'Liverpool': Color(0xffc8102e), 'Manchester City': Color(0xff1f6fa8), 'Manchester United': Color(0xffc4161c), 'Newcastle United': Color(0xff3a3f4a),
    'Nottingham Forest': Color(0xffc8102e), 'Sunderland': Color(0xffc8102e), 'Tottenham Hotspur': Color(0xff132257), 'West Ham United': Color(0xff7a263a), 'Wolverhampton Wanderers': Color(0xff9a5f06),
  };
  static Color colorOf(String name) => _colors[name.trim()] ?? AppColors.accentFor(name.trim());

  static String initials(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty && RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(w)).toList();
    if (words.isEmpty) return '?';
    final picked = words.length == 1 ? [words.first] : [words.first, words.last];
    return picked.map((w) => w.characters.first.toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final asset = logos[name.trim()];
    if (asset != null && (logoUrl == null || logoUrl!.isEmpty)) {
      return ExcludeSemantics(child: Container(
        width: size, height: size, padding: EdgeInsets.all(size * .12), decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
        child: Image.asset('assets/teams/${size <= 36 ? 'small/' : ''}$asset.png', fit: BoxFit.contain, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => const SizedBox.shrink()),
      ));
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hue = (name.codeUnits.fold<int>(7, (a, b) => (a * 31 + b) & 0xffff) % 360).toDouble();
    final bg = HSLColor.fromAHSL(1, hue, .45, dark ? .32 : .88).toColor();
    final fg = HSLColor.fromAHSL(1, hue, .55, dark ? .88 : .25).toColor();
    final fallback = Center(child: Text(initials(name), style: TextStyle(fontSize: size * .38, fontWeight: FontWeight.w700, color: fg)));
    return ExcludeSemantics(child: Container(
      width: size, height: size, clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      foregroundDecoration: logoUrl == null || logoUrl!.isEmpty ? null : BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
      child: logoUrl == null || logoUrl!.isEmpty ? fallback : Image.network(logoUrl!, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
    ));
  }
}
