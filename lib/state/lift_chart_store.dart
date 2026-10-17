import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the lift charts were left showing, so a cold start (or the OS
/// closing the app) doesn't put them back on their default: the lift the
/// lifter follows, one for Trends' 1RM chart and Insights+'s custom chart
/// alike ([liftKey]: picked in either, it shows in both), and the custom
/// chart's metric, range and this-year-against-last switch.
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

  /// The lift last picked; kept when its sets are gone (a chart then falls
  /// back to its default), so it shows again if they come back.
  String? get liftId => switch (_prefs.get(liftKey)) {
        final String id => id,
        _ => null,
      };

  Future<void> setLiftId(String id) async {
    if (id == liftId) return;
    // The cache is written at once: read back before the write lands, it
    // is already the new lift.
    final write = _prefs.setString(liftKey, id);
    notifyListeners();
    await write;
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
