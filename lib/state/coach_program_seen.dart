import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The programs a coach sent whose Home card the client put off with Not now,
/// on this phone only: Settings › Account › Coach still shows them, and a newer
/// send is a new card.
///
/// Under `coach.programSeen.<id>`, which no backup claims ([PreferencePolicy]).
class CoachProgramSeen extends ChangeNotifier {
  CoachProgramSeen(this._prefs);

  final SharedPreferences _prefs;

  static String keyFor(String id) => '$_prefix$id';

  bool seen(String id) => _prefs.getBool(keyFor(id)) ?? false;

  Future<void> markSeen(String id) async {
    await _prefs.setBool(keyFor(id), true);
    notifyListeners();
  }

  /// Forgets every send but [pending]'s: one no longer pending never shows
  /// again. Called only with a list that has sends in it, since an empty
  /// list is also what shows before the first snapshot (and at sign-out);
  /// with one pending send per coach link, a newer send clears the last.
  Future<void> keepOnly(Iterable<String> pending) async {
    final keep = {for (final id in pending) keyFor(id)};
    for (final key in _prefs.getKeys().where((k) => k.startsWith(_prefix) && !keep.contains(k)).toList()) {
      await _prefs.remove(key);
    }
  }

  static const _prefix = 'coach.programSeen.';
}
