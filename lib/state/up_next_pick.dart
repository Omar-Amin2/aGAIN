import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The routine picked with Home's "Change" ([UpNextPick]), kept in
/// SharedPreferences so it outlives the app being closed (owner, 13 Oct:
/// the pick "disappeared sometimes"; it was only in the screen's state).
///
/// Under `home.`, which no backup claims: it is this phone's Home, not a
/// setting ([PreferencePolicy]).
class UpNextPickStore {
  UpNextPickStore(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'home.upNextPick';

  /// The pick saved; null when there is none, or it can't be read.
  UpNextPick? read() {
    final raw = _prefs.getString(key);
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map || m['routine'] is! String) return null;
      return UpNextPick(
        routineId: m['routine'] as String,
        afterSessionId: m['after'] as String?,
        programId: m['program'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(UpNextPick pick) => _prefs.setString(
    key,
    jsonEncode({'routine': pick.routineId, 'after': pick.afterSessionId, 'program': pick.programId}),
  );

  Future<void> clear() => _prefs.remove(key);
}

/// A routine picked for Up next, with the newest finished workout when it
/// was picked ([afterSessionId]) and the program running then
/// ([programId]): finishing another workout, or starting or ending a
/// program, brings the rotation back.
class UpNextPick {
  const UpNextPick({required this.routineId, this.afterSessionId, this.programId});

  final String routineId;
  final String? afterSessionId;
  final String? programId;
}
