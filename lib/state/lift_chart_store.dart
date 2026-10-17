import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the lift charts were left showing, so a cold start (or the OS
/// closing the app) doesn't put them back on their default: the lift the
/// lifter follows, one for Trends' 1RM chart and Insights+'s custom chart
/// alike ([liftKey]: picked in either, it shows in both), and the custom
/// chart's other exercise, metric, range and this-year-against-last switch.
///
/// Under `charts.`, which no backup claims: it is how this phone's charts
/// were left, not a setting ([PreferencePolicy]); Erase all data clears it.
/// It reads prefs on each call, and notifies when the lift changes: Trends,
/// kept alive beside the other tabs, follows a pick made in Insights+.
class LiftChartStore extends ChangeNotifier {
  LiftChartStore(this._prefs);

  final SharedPreferences _prefs;

  static const liftKey = 'charts.liftId';
  static const insightsMetricKey = 'charts.insightsMetric';
  static const insightsRangeKey = 'charts.insightsRange';
  static const insightsYoYKey = 'charts.insightsYoY';
  static const insightsExerciseKey = 'charts.insightsExerciseId';

  /// The lift last picked; kept when its sets are gone (a chart then falls
  /// back to its default), so it shows again if they come back.
  String? get liftId => switch (_prefs.get(liftKey)) {
        final String id => id,
        _ => null,
      };

  /// An exercise the 1RM chart can't show (a hold, a run, bodyweight reps)
  /// picked last in Insights+'s custom chart: kept apart from [liftId], so
  /// Trends stays on its lift. Picking a lift in either chart clears it.
  String? get insightsExerciseId => switch (_prefs.get(insightsExerciseKey)) {
        final String id => id,
        _ => null,
      };

  Future<void> setInsightsExerciseId(String id) => _prefs.setString(insightsExerciseKey, id);

  Future<void> setLiftId(String id) async {
    // The cache is written at once: read back before the writes land, it
    // is already the new lift.
    final cleared = _prefs.remove(insightsExerciseKey);
    if (id == liftId) {
      await cleared;
      return;
    }
    final write = _prefs.setString(liftKey, id);
    notifyListeners();
    await Future.wait([cleared, write]);
  }

  /// The one of [values] saved at [key] by its name; null for none, or a
  /// name this build doesn't know.
  T? choice<T extends Enum>(String key, List<T> values) {
    final name = _prefs.get(key);
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }

  Future<void> setChoice(String key, Enum value) => _prefs.setString(key, value.name);

  bool? flag(String key) => switch (_prefs.get(key)) {
        final bool on => on,
        _ => null,
      };

  Future<void> setFlag(String key, bool on) => _prefs.setBool(key, on);
}
