import 'package:shared_preferences/shared_preferences.dart';

/// The Progress tab's page this phone showed last (History, Trends or
/// Measures, by name), so the tab opens where it was left, after a restart
/// too (owner, 17 Oct).
///
/// Under `progress.`, which no backup claims: it is how this phone's tab
/// was left, not a setting ([PreferencePolicy]).
class ProgressSegmentStore {
  ProgressSegmentStore(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'progress.segment';

  /// Null until a page is picked.
  String? get name => _prefs.getString(key);

  Future<void> save(String name) => _prefs.setString(key, name);
}
