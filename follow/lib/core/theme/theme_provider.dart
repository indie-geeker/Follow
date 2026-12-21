import 'dart:async';

import 'package:flutter/material.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'theme_provider.g.dart';

/// Synchronous SharedPreferences provider.
///
/// Overridden in `main.dart` with the preloaded instance to eliminate startup
/// theme/locale FOUC. Defaults to `null` when not overridden (such as in
/// isolated widget tests), allowing consumers to fall back asynchronously.
@Riverpod(keepAlive: true)
SharedPreferences? sharedPreferences(Ref ref) => null;

/// Theme mode provider with persistence
@riverpod
class AppThemeMode extends _$AppThemeMode {
  static const _key = 'theme_mode';

  @override
  ThemeMode build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    if (prefs != null) {
      final stored = prefs.getString(_key) ?? 'system';
      return _themeModeFromString(stored);
    }
    unawaited(_loadThemeMode());
    return ThemeMode.system;
  }

  Future<void> _loadThemeMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final stored = prefs.getString(_key) ?? 'system';
      state = _themeModeFromString(stored);
    } catch (_) {
      // Safe fallback when SharedPreferences channel is unavailable in tests.
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = mode;
    final prefs =
        ref.read(sharedPreferencesProvider) ??
        await SharedPreferences.getInstance();
    await prefs.setString(_key, _themeModeToString(mode));
  }

  void toggleTheme() {
    if (state == ThemeMode.dark) {
      setThemeMode(ThemeMode.light);
    } else {
      setThemeMode(ThemeMode.dark);
    }
  }

  ThemeMode _themeModeFromString(String value) {
    switch (value) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  String _themeModeToString(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }
}
