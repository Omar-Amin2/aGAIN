import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/nutrition_calculator.dart';

/// What the nutrition targets need beyond the body profile (owner, 13 Oct):
/// sex, birth year, how active the lifter is, their goal, and the calories
/// and protein they set by hand. Height comes from the body profile
/// (`user_profile`), weight and body fat from Measures (`BodyStore`), so a
/// new weigh-in moves the targets at once.
///
/// In SharedPreferences under `profile.nutrition.*`, so a backup carries it
/// with the lifter's name ([PreferencePolicy]). Every getter reads the
/// stored value; [reload] tells listeners after an erase or a restore.
class NutritionProfile extends ChangeNotifier {
  NutritionProfile(this._prefs);

  final SharedPreferences _prefs;

  static const prefix = 'profile.nutrition.';
  static const sexKey = '${prefix}sex';
  static const birthYearKey = '${prefix}birthYear';
  static const activityKey = '${prefix}activity';
  static const goalKey = '${prefix}goal';
  static const caloriesKey = '${prefix}calories';
  static const proteinKey = '${prefix}protein';

  /// Whether onboarding has offered the targets once (shown or skipped).
  static const offeredKey = '${prefix}offered';

  NutritionSex? get sex => NutritionSex.fromName(_prefs.getString(sexKey));
  int? get birthYear => _prefs.getInt(birthYearKey);
  ActivityLevel get activity => ActivityLevel.fromName(_prefs.getString(activityKey)) ?? ActivityLevel.moderate;
  NutritionGoal get goal => NutritionGoal.fromName(_prefs.getString(goalKey)) ?? NutritionGoal.maintain;

  /// The calories and protein set by hand; null while they follow the
  /// estimate.
  int? get customCalories => _prefs.getInt(caloriesKey);
  int? get customProteinG => _prefs.getInt(proteinKey);

  bool get offered => _prefs.getBool(offeredKey) ?? false;

  /// The age this year (a birthday later in the year is a year off, which
  /// moves the estimate by 5 kcal).
  int? get age {
    final year = birthYear;
    return year == null ? null : clock.now().year - year;
  }

  /// Whether the lifter has set up targets: the answers only they can give.
  bool get isSetUp => sex != null && birthYear != null && _prefs.containsKey(goalKey);

  Future<void> save({
    required NutritionSex sex,
    required int birthYear,
    required ActivityLevel activity,
    required NutritionGoal goal,
    int? customCalories,
    int? customProteinG,
  }) async {
    await _prefs.setString(sexKey, sex.name);
    await _prefs.setInt(birthYearKey, birthYear);
    await _prefs.setString(activityKey, activity.name);
    await _prefs.setString(goalKey, goal.name);
    await _setOrRemove(caloriesKey, customCalories);
    await _setOrRemove(proteinKey, customProteinG);
    await _prefs.setBool(offeredKey, true);
    notifyListeners();
  }

  /// Updates sex without clearing or overwriting unrelated target settings.
  Future<void> setSex(NutritionSex value) async {
    await _prefs.setString(sexKey, value.name);
    notifyListeners();
  }

  /// Updates birth year without clearing or overwriting unrelated target settings.
  Future<void> setBirthYear(int year) async {
    await _prefs.setInt(birthYearKey, year);
    notifyListeners();
  }

  Future<void> markOffered() async {
    await _prefs.setBool(offeredKey, true);
    notifyListeners();
  }

  /// "Turn off targets": the answers go; the body profile stays.
  Future<void> clear() async {
    for (final k in [sexKey, birthYearKey, activityKey, goalKey, caloriesKey, proteinKey]) {
      await _prefs.remove(k);
    }
    notifyListeners();
  }

  Future<void> _setOrRemove(String key, int? value) => value == null ? _prefs.remove(key) : _prefs.setInt(key, value);

  /// The targets for [heightCm] and [weightKg] (and a recent
  /// [bodyFatPercent]); null until [isSetUp], or without a height or a
  /// weight.
  NutritionTargets? targetsFor({double? heightCm, double? weightKg, double? bodyFatPercent}) {
    final s = sex;
    final a = age;
    if (!isSetUp || s == null || a == null || heightCm == null || weightKg == null) return null;
    return NutritionCalculator.targets(
      NutritionInputs(
        sex: s,
        age: a.clamp(NutritionCalculator.minAge, NutritionCalculator.maxAge),
        heightCm: heightCm,
        weightKg: weightKg,
        activity: activity,
        goal: goal,
        bodyFatPercent: bodyFatPercent,
      ),
      customCalories: customCalories,
      customProteinG: customProteinG,
    );
  }

  void reload() => notifyListeners();
}
