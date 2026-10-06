import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/rest_limits.dart';
import '../theme/app_palette.dart';
import '../theme/backdrop.dart';
import '../utils/units.dart';

/// Local app preferences: theme preset, backdrop, weight unit and default
/// rest. The rest of Settings persistence is Phase 3.
class SettingsController extends ChangeNotifier {
  SettingsController(this._prefs)
      : _palette = AppPalettes.byId(_prefs.getString(_kTheme)),
        _unit = WeightUnit.values.firstWhere(
          (u) => u.name == _prefs.getString(_kUnit),
          orElse: () => WeightUnit.kg,
        ),
        _backdrop = BackdropStyle.byName(_prefs.getString(_kBackdrop)),
        _defaultRestSeconds = _prefs.getInt(_kRest) ?? RestLimits.fallback,
        _restAlerts = _prefs.getBool(_kRestAlerts) ?? true,
        _restPermissionAsked = _prefs.getBool(_kRestPermissionAsked) ?? false;

  static const _kTheme = 'settings.theme';
  static const _kUnit = 'settings.unit';
  static const _kBackdrop = 'settings.backdrop';
  static const _kRest = 'settings.defaultRestSeconds';
  static const _kRestAlerts = 'settings.restAlerts';
  static const _kRestPermissionAsked = 'rest.permissionAsked';

  final SharedPreferences _prefs;
  AppPalette _palette;
  WeightUnit _unit;
  BackdropStyle _backdrop;
  int _defaultRestSeconds;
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

  AppPalette get palette => _palette;
  WeightUnit get unit => _unit;
  BackdropStyle get backdrop => _backdrop;

  /// Rest used for new routine exercises and freeform exercises.
  int get defaultRestSeconds => _defaultRestSeconds;

  Future<void> setBackdrop(BackdropStyle s) async {
    _backdrop = s;
    notifyListeners();
    await _prefs.setString(_kBackdrop, s.name);
  }

  Future<void> setDefaultRestSeconds(int seconds) async {
    _defaultRestSeconds = seconds;
    notifyListeners();
    await _prefs.setInt(_kRest, seconds);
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
