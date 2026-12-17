import 'package:flutter/material.dart';

/// FootLeague design tokens (P20.12 — sports-portal look inspired by fagleague.vn: navy ink, red brand, multicolour accents).
/// Brand red is fixed and tuned for AA on white; accents are always paired with text/icons, never colour alone.
abstract final class AppColors {
  static const brand = Color(0xffd32f3a); // ≈5.0:1 on white
  static const brandDeep = Color(0xffb81e20);
  static const orange = Color(0xfff97316);
  static const orangeDeep = Color(0xffc2410c);
  static const sky = Color(0xff0ea5e9);
  static const skyDeep = Color(0xff0369a1);
  static const green = Color(0xff16a34a);
  static const violet = Color(0xff7c3aed);
  static const amber = Color(0xfff59e0b);
  static const navy = Color(0xff1f2330);
  static const navyDeep = Color(0xff141824);
  static const ink = Color(0xff393e4e);
  static const muted = Color(0xff65718a);
  static const canvas = Color(0xfff6f7f9);
  static const line = Color(0xffe6e9ef);
  static const pitch = Color(0xff0e7a43);
  static const trophy = Color(0xffe0a100);
  static const live = Color(0xffd92d20);
  static const success = Color(0xff1b873f);
  /// Light-surface only (≈5.4:1 on white). For text/icons that must also work in dark mode use colorScheme.tertiary.
  static const warning = Color(0xffb54708);

  /// Rotating accent palette (icon tiles, covers). Deep shades keep white icons/text ≥4.5:1.
  static const accents = [brand, skyDeep, green, orangeDeep, violet, Color(0xffb45309)];
  /// Cover gradients for generated season banners.
  static const covers = [
    [Color(0xff6d28d9), Color(0xffa855f7)],
    [Color(0xffc2410c), Color(0xfff59e0b)],
    [Color(0xff1f2330), Color(0xff475569)],
    [Color(0xff15803d), Color(0xff22c55e)],
    [Color(0xff0369a1), Color(0xff0ea5e9)],
    [Color(0xffd32f3a), Color(0xfff97316)],
  ];
  /// FNV-1a (32-bit) + xor-shift finaliser; split multiply keeps it exact on the web (JS doubles) as well as the VM.
  static int _hash(String key) {
    var h = 0x811c9dc5;
    for (final c in key.codeUnits) {
      h = (h ^ c) & 0xffffffff;
      h = ((h & 0xff) * 0x1000000 + h * 0x193) % 0x100000000;
    }
    return h ^ (h >> 16);
  }
  static Color accentFor(String key) => accents[_hash(key) % accents.length];
  static List<Color> coverFor(String key) => covers[_hash(key) % covers.length];
}

/// Spacing scale (P20 polish: one step roomier than the first pass — user feedback "khoảng cách còn gần nhau quá").
abstract final class Space {
  static const xs = 6.0, sm = 10.0, md = 16.0, lg = 20.0, xl = 28.0, xxl = 40.0;
  static const maxContent = 1200.0;
  /// Page gutter by width: phone 20, tablet 28, desktop 40.
  static double gutter(double width) => width >= 1280 ? xxl : width >= 600 ? xl : lg;
}

abstract final class Radii {
  static const card = 20.0, button = 14.0, field = 14.0;
}

abstract final class Breakpoints {
  static const compact = 600.0, expanded = 1280.0;
}

const fontFamily = 'BeVietnamPro';

/// Soft card shadow used by white cards on the light canvas.
List<BoxShadow> softShadow(BuildContext context, {bool hover = false}) => Theme.of(context).brightness == Brightness.dark ? const [] : [
  BoxShadow(color: AppColors.navy.withValues(alpha: hover ? .12 : .06), blurRadius: hover ? 28 : 18, offset: Offset(0, hover ? 12 : 6)),
];

ColorScheme _scheme(bool dark) {
  final seed = ColorScheme.fromSeed(seedColor: AppColors.brand, brightness: dark ? Brightness.dark : Brightness.light);
  if (dark) {
    return seed.copyWith(
      primary: const Color(0xffff8a8f), onPrimary: const Color(0xff5c0a10), primaryContainer: const Color(0xff7a1a22), onPrimaryContainer: const Color(0xffffdadb),
      secondary: const Color(0xff7dd3fc), secondaryContainer: const Color(0xff5c1a20), onSecondaryContainer: const Color(0xffffdadb),
      tertiary: const Color(0xfffdba74), surface: const Color(0xff12151c), onSurface: const Color(0xffe8eaf0), onSurfaceVariant: const Color(0xffaab3c5),
      surfaceContainerLowest: const Color(0xff0d1016), surfaceContainerLow: const Color(0xff1a1e28), surfaceContainer: const Color(0xff1e2330),
      surfaceContainerHigh: const Color(0xff262b38), surfaceContainerHighest: const Color(0xff2f3543), outline: const Color(0xff6b7488), outlineVariant: const Color(0xff2f3543),
    );
  }
  return seed.copyWith(
    primary: AppColors.brand, onPrimary: Colors.white, primaryContainer: const Color(0xfffde8e9), onPrimaryContainer: AppColors.brandDeep,
    // Selected chips / nav pills use the pink tint with red text, like the reference portal.
    secondary: AppColors.brandDeep, onSecondary: Colors.white, secondaryContainer: const Color(0xfffdecec), onSecondaryContainer: AppColors.brandDeep,
    tertiary: AppColors.orangeDeep, onTertiary: Colors.white, tertiaryContainer: const Color(0xffffedd5), onTertiaryContainer: const Color(0xff7c2d12),
    surface: AppColors.canvas, onSurface: AppColors.navy, onSurfaceVariant: AppColors.muted,
    surfaceContainerLowest: Colors.white, surfaceContainerLow: Colors.white, surfaceContainer: const Color(0xfff0f2f5),
    surfaceContainerHigh: const Color(0xffebeef2), surfaceContainerHighest: const Color(0xffe4e8ee),
    outline: const Color(0xffb0b8c8), outlineVariant: AppColors.line, inverseSurface: AppColors.navy, onInverseSurface: Colors.white, shadow: AppColors.navy,
  );
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = _scheme(dark);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: fontFamily, brightness: brightness);
  // Type scale one step larger than Material defaults (Vietnamese diacritics need the extra height to stay legible); heavy display weights.
  final b = base.textTheme;
  final text = b.copyWith(
    displaySmall: b.displaySmall?.copyWith(fontSize: 38, fontWeight: FontWeight.w800, height: 1.15, letterSpacing: -0.5),
    headlineMedium: b.headlineMedium?.copyWith(fontSize: 30, fontWeight: FontWeight.w800, height: 1.2, letterSpacing: -0.3),
    headlineSmall: b.headlineSmall?.copyWith(fontSize: 26, fontWeight: FontWeight.w800, height: 1.25, letterSpacing: -0.2),
    titleLarge: b.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w700, height: 1.3),
    titleMedium: b.titleMedium?.copyWith(fontSize: 18, fontWeight: FontWeight.w700, height: 1.35, letterSpacing: 0),
    titleSmall: b.titleSmall?.copyWith(fontSize: 15.5, fontWeight: FontWeight.w600, height: 1.35, letterSpacing: 0),
    bodyLarge: b.bodyLarge?.copyWith(fontSize: 17, height: 1.5, letterSpacing: 0),
    bodyMedium: b.bodyMedium?.copyWith(fontSize: 15.5, height: 1.5, letterSpacing: 0),
    bodySmall: b.bodySmall?.copyWith(fontSize: 13.5, height: 1.45, letterSpacing: 0),
    labelLarge: b.labelLarge?.copyWith(fontSize: 15.5, fontWeight: FontWeight.w700, letterSpacing: 0),
    labelMedium: b.labelMedium?.copyWith(fontSize: 13.5, fontWeight: FontWeight.w600, letterSpacing: 0),
    labelSmall: b.labelSmall?.copyWith(fontSize: 12, letterSpacing: 0.2),
  ).apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  final radius = BorderRadius.circular(Radii.card);
  const buttonShape = StadiumBorder();
  const buttonPadding = EdgeInsets.symmetric(horizontal: 24, vertical: 14);
  // Buttons: 48 px pills, lift on hover, quick press feedback; filled buttons glow in the brand colour.
  WidgetStateProperty<double> lift(double rest, double hover) => WidgetStateProperty.resolveWith((s) =>
      s.contains(WidgetState.disabled) || s.contains(WidgetState.pressed) ? rest : s.contains(WidgetState.hovered) || s.contains(WidgetState.focused) ? hover : rest);
  final fieldRadius = BorderRadius.circular(Radii.field);
  OutlineInputBorder fieldBorder(Color color, [double width = 1]) => OutlineInputBorder(borderRadius: fieldRadius, borderSide: BorderSide(color: color, width: width));
  return base.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(backgroundColor: dark ? scheme.surface : Colors.white, surfaceTintColor: Colors.transparent, scrolledUnderElevation: 1, centerTitle: false,
      shadowColor: scheme.shadow.withValues(alpha: .2), titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w800)),
    cardTheme: CardThemeData(elevation: dark ? 0 : 1.5, shadowColor: AppColors.navy.withValues(alpha: .25), surfaceTintColor: Colors.transparent, margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow, clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: scheme.outlineVariant))),
    listTileTheme: ListTileThemeData(contentPadding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: 2), minVerticalPadding: 10,
      titleTextStyle: text.bodyLarge?.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w600), subtitleTextStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: dark ? scheme.surfaceContainerHigh : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18), labelStyle: text.bodyLarge, hintStyle: text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
      border: fieldBorder(scheme.outline), enabledBorder: fieldBorder(scheme.outline.withValues(alpha: .7)), focusedBorder: fieldBorder(scheme.primary, 2),
      errorBorder: fieldBorder(scheme.error), focusedErrorBorder: fieldBorder(scheme.error, 2)),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(64, 48), padding: buttonPadding, shape: buttonShape, textStyle: text.labelLarge,
      animationDuration: const Duration(milliseconds: 160)).copyWith(elevation: lift(2, 8), shadowColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: dark ? .3 : .45)))),
    elevatedButtonTheme: ElevatedButtonThemeData(style: ElevatedButton.styleFrom(minimumSize: const Size(64, 48), padding: buttonPadding, shape: buttonShape, textStyle: text.labelLarge,
      backgroundColor: dark ? null : Colors.white, surfaceTintColor: Colors.transparent).copyWith(elevation: lift(1, 5), shadowColor: WidgetStatePropertyAll(AppColors.navy.withValues(alpha: .3)))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48), padding: buttonPadding, shape: buttonShape, textStyle: text.labelLarge,
      foregroundColor: scheme.onSurface, backgroundColor: dark ? null : Colors.white, side: BorderSide(color: scheme.outline), animationDuration: const Duration(milliseconds: 160))
      .copyWith(side: WidgetStateProperty.resolveWith((s) => BorderSide(color: s.contains(WidgetState.hovered) || s.contains(WidgetState.focused) ? scheme.primary : scheme.outline)),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? scheme.onSurface.withValues(alpha: .38) : s.contains(WidgetState.hovered) || s.contains(WidgetState.focused) ? scheme.primary : scheme.onSurface))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), shape: buttonShape, textStyle: text.labelLarge)),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(minimumSize: const Size(44, 44))),
    segmentedButtonTheme: SegmentedButtonThemeData(style: SegmentedButton.styleFrom(minimumSize: const Size(48, 46), textStyle: text.labelLarge,
      selectedBackgroundColor: scheme.primaryContainer, selectedForegroundColor: scheme.onPrimaryContainer)),
    chipTheme: base.chipTheme.copyWith(shape: const StadiumBorder(), side: BorderSide(color: scheme.outlineVariant), labelStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      backgroundColor: dark ? null : Colors.white, selectedColor: scheme.secondaryContainer, checkmarkColor: scheme.onSecondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary, shape: const StadiumBorder()),
    // Page changes fade/slide instead of cutting (all platforms, incl. web).
    pageTransitionsTheme: PageTransitionsTheme(builders: {
      for (final p in TargetPlatform.values) p: const FadeForwardsPageTransitionsBuilder(),
    }),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: dark ? scheme.surfaceContainer : Colors.white, indicatorColor: scheme.primaryContainer, height: 72,
      surfaceTintColor: Colors.transparent, elevation: 3, shadowColor: AppColors.navy.withValues(alpha: .2),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant)),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => text.labelMedium?.copyWith(fontWeight: FontWeight.w700, color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant))),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: dark ? scheme.surfaceContainerLow : Colors.white, indicatorColor: scheme.primaryContainer,
      selectedIconTheme: IconThemeData(color: scheme.primary), selectedLabelTextStyle: text.labelLarge?.copyWith(color: scheme.primary), unselectedLabelTextStyle: text.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
    tabBarTheme: TabBarThemeData(labelStyle: text.titleSmall?.copyWith(fontWeight: FontWeight.w700), unselectedLabelStyle: text.titleSmall?.copyWith(fontWeight: FontWeight.w500), dividerColor: scheme.outlineVariant,
      labelColor: scheme.primary, unselectedLabelColor: scheme.onSurfaceVariant, indicatorColor: scheme.primary,
      labelPadding: const EdgeInsets.symmetric(horizontal: 20), indicatorSize: TabBarIndicatorSize.label),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    dialogTheme: DialogThemeData(backgroundColor: dark ? null : Colors.white, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: radius)),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.button)),
      backgroundColor: AppColors.navy, contentTextStyle: text.bodyMedium?.copyWith(color: Colors.white), actionTextColor: const Color(0xffffb4b8)),
  );
}
