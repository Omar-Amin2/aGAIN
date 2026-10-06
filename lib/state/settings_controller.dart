import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_palette.dart';
import '../theme/backdrop.dart';
import '../utils/units.dart';

/// Local app preferences: theme preset, light or dark, backdrop, weight
/// unit, rest alerts and the lifter's name. Rest times belong to
/// `TrainingProfile`.
class SettingsController extends ChangeNotifier {
  SettingsController(this._prefs)
      : _palette = AppPalettes.byId(_prefs.getString(_kTheme)),
        _themeMode = ThemeMode.values.firstWhere(
          (m) => m.name == _prefs.getString(themeModeKey),
          orElse: () => ThemeMode.dark,
        ),
        _unit = WeightUnit.values.firstWhere(
          (u) => u.name == _prefs.getString(_kUnit),
          orElse: () => WeightUnit.kg,
        ),
        _backdrop = BackdropStyle.byName(_prefs.getString(_kBackdrop)),
        _displayName = _prefs.getString(displayNameKey) ?? '',
        _restAlerts = _prefs.getBool(_kRestAlerts) ?? true,
        _restPermissionAsked = _prefs.getBool(_kRestPermissionAsked) ?? false;

  static const _kTheme = 'settings.theme';
  static const _kUnit = 'settings.unit';
  static const _kBackdrop = 'settings.backdrop';
  static const _kRestAlerts = 'settings.restAlerts';
  static const _kRestPermissionAsked = 'rest.permissionAsked';

  /// `system`, `light` or `dark` (the default, and the only look before P2).
  static const themeModeKey = 'settings.themeMode';

  /// The lifter's name, shown in Home's greeting. Builds before P1 kept it
  /// on the local account; `LegacyAuthMigration` copies it here.
  static const displayNameKey = 'profile.displayName';

  final SharedPreferences _prefs;
  AppPalette _palette;
  ThemeMode _themeMode;
  WeightUnit _unit;
  BackdropStyle _backdrop;
  String _displayName;
  bool _restAlerts;
  bool _restPermissionAsked;

  /// Notify when rest ends while the phone is locked / app in background.
  bool get restAlerts => _restAlerts;

  Future<void> setRestAlerts(bool on) async {
    _restAlerts = on;
    notifyListeners();
    await _prefs.setBool(_kRestAlerts, on);
  }

  /// Whether the notification prompt for rest alerts has been shown. It is
  /// shown once, before a workout opens, whatever the answer.
  bool get restPermissionAsked => _restPermissionAsked;

  Future<void> markRestPermissionAsked() async {
    _restPermissionAsked = true;
    await _prefs.setBool(_kRestPermissionAsked, true);
  }

  /// The preset, as its dark variant; the app shows it through
  /// `AppPalettes.resolve` in the brightness [themeMode] picks.
  AppPalette get palette => _palette;

  /// Dark by default: it is the brand, and installs from before the light
  /// palette keep their look.
  ThemeMode get themeMode => _themeMode;

  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) return;
    _themeMode = mode;
    notifyListeners();
    await _prefs.setString(themeModeKey, mode.name);
  }

  WeightUnit get unit => _unit;
  BackdropStyle get backdrop => _backdrop;

  /// The lifter's name, trimmed; empty when they haven't given one.
  String get displayName => _displayName;

  /// Saves [name] trimmed. An empty name removes it.
  Future<void> setDisplayName(String name) async {
    final trimmed = name.trim();
    if (trimmed == _displayName) return;
    _displayName = trimmed;
    notifyListeners();
    if (trimmed.isEmpty) {
      await _prefs.remove(displayNameKey);
    } else {
      await _prefs.setString(displayNameKey, trimmed);
    }
  }

  Future<void> setBackdrop(BackdropStyle s) async {
    _backdrop = s;
    notifyListeners();
    await _prefs.setString(_kBackdrop, s.name);
  }

  Future<void> setPalette(AppPalette p) async {
    _palette = p;
    notifyListeners();
    await _prefs.setString(_kTheme, p.id);
  }

  Future<void> setUnit(WeightUnit u) async {
    _unit = u;
    notifyListeners();
    await _prefs.setString(_kUnit, u.name);
  }
}
