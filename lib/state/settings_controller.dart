import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/experience_level.dart';
import '../services/prefill_policy.dart';
import '../theme/app_palette.dart';
import '../theme/backdrop.dart';
import '../utils/units.dart';
import 'session_layout_store.dart';

/// Local app preferences: theme preset, backdrop, weight unit, rest alerts
/// and the lifter's name. Rest times belong to `TrainingProfile`.
class SettingsController extends ChangeNotifier {
  SettingsController(this._prefs)
      : _palette = AppPalettes.byId(_prefs.getString(_kTheme)),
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
  static const _kPrefillFrom = 'settings.prefillFrom';
  static const _kEffortScale = 'settings.effortScale';
  static const _kPlatesExpanded = 'session.platesExpanded';

  /// The lifter's name, shown in Home's greeting. Builds before P1 kept it
  /// on the local account; `LegacyAuthMigration` copies it here.
  static const displayNameKey = 'profile.displayName';

  final SharedPreferences _prefs;
  AppPalette _palette;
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

  /// What a workout's sets are pre-filled from: last time (the default) or
  /// the routine's targets. Read when a workout starts.
  PrefillFrom get prefillFrom => PrefillFrom.fromName(_prefs.getString(_kPrefillFrom));

  Future<void> setPrefillFrom(PrefillFrom from) async {
    await _prefs.setString(_kPrefillFrom, from.name);
    notifyListeners();
  }

  /// How sets are rated in a workout (RPE, RIR, Easy/Good/Hard, or not at
  /// all); RPE when never chosen. Moves to `TrainingProfile` in P5.
  EffortScale get effortScale =>
      EffortScale.fromName(_prefs.getString(_kEffortScale)) ?? EffortScale.rpe;

  Future<void> setEffortScale(EffortScale scale) async {
    await _prefs.setString(_kEffortScale, scale.name);
    notifyListeners();
  }

  /// Whether barbell cards draw the plates on the bar, or show them as one
  /// line ("20 + 2×25"). The lifter's last choice; one line at first.
  bool get platesExpanded => _prefs.getBool(_kPlatesExpanded) ?? false;

  Future<void> setPlatesExpanded(bool expanded) async {
    await _prefs.setBool(_kPlatesExpanded, expanded);
    notifyListeners();
  }

  /// Where open workouts keep their tables (order, rows, rest) between
  /// being minimised or closed and reopened.
  late final SessionLayoutStore sessionLayouts = SessionLayoutStore(_prefs);

  AppPalette get palette => _palette;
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
