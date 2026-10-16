import 'package:shared_preferences/shared_preferences.dart';

/// Whether Home's compact "Start with a plan" card was hidden with its ×,
/// for good (a plan card that came back after × would be the nagging the
/// roadmap rejects; the plans keep their home in Routines › Create).
///
/// Under `home.`, which no backup claims: it is this phone's Home, not a
/// setting ([PreferencePolicy]).
class PlanCardStore {
  PlanCardStore(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'home.planCardHidden';

  bool get hidden => _prefs.getBool(key) ?? false;

  Future<void> hide() => _prefs.setBool(key, true);

  /// Undo: the card shows again.
  Future<void> show() => _prefs.remove(key);
}
