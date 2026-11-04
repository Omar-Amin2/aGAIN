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

  static String keyFor(String id) => 'coach.programSeen.$id';

  bool seen(String id) => _prefs.getBool(keyFor(id)) ?? false;

  Future<void> markSeen(String id) async {
    await _prefs.setBool(keyFor(id), true);
    notifyListeners();
  }
}
