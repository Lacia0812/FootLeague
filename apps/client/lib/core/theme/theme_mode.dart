import 'package:flutter/material.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Light/dark preference (system by default). Only the UI choice is stored, never tokens or personal data.
class ThemeModeController extends StateNotifier<ThemeMode> {
  ThemeModeController() : super(ThemeMode.system) { _load(); }
  static const _key = 'fl_theme_mode';
  Future<void> _load() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(_key);
      if (mounted && v != null) state = ThemeMode.values.firstWhere((m) => m.name == v, orElse: () => ThemeMode.system);
    } catch (_) {}
  }
  Future<void> set(ThemeMode mode) async {
    state = mode;
    try { await (await SharedPreferences.getInstance()).setString(_key, mode.name); } catch (_) {}
  }
}

final themeModeProvider = StateNotifierProvider<ThemeModeController, ThemeMode>((ref) => ThemeModeController());
