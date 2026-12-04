import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/next_workout.dart';
import 'history_store.dart';
import 'routine_store.dart';

/// The routine picked with Home's "Change" ([UpNextPick]), kept in
/// SharedPreferences so it outlives the app being closed (owner, 13 Oct:
/// the pick "disappeared sometimes"; it was only in the screen's state).
/// It notifies once a pick is saved or cleared, so the Routines tab, kept
/// alive beside Home, marks the same Up next ([offeredNext]).
///
/// Under `home.`, which no backup claims: it is this phone's Home, not a
/// setting ([PreferencePolicy]).
class UpNextPickStore extends ChangeNotifier {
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

  // Told once written: Home clears a pick while it builds.
  Future<void> save(UpNextPick pick) async {
    await _prefs.setString(
      key,
      jsonEncode({'routine': pick.routineId, 'after': pick.afterSessionId, 'program': pick.programId}),
    );
    notifyListeners();
  }

  Future<void> clear() async {
    final had = _prefs.containsKey(key);
    await _prefs.remove(key);
    if (had) notifyListeners();
  }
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

  /// Whether it still stands: its routine is there with exercises
  /// ([withExercises]), with the same program running and no workout
  /// finished since. A new program then starts on its first day, as its
  /// start said.
  bool holds(RoutineStore routines, HistoryStore history, Set<String> withExercises) =>
      routines.find(routineId) != null &&
      withExercises.contains(routineId) &&
      programId == routines.activeProgram?.id &&
      afterSessionId == history.sessions.firstOrNull?.id;
}

/// The routine Home's Up next offers: [pick]'s while it [UpNextPick.holds],
/// else the rotation ([NextWorkout.resolve]). The one answer for Home and
/// the Routines tab's "Up next" mark, so the two never disagree after a
/// Change. Clearing a pick that no longer holds is the caller's.
NextWorkout? offeredNext(RoutineStore routines, HistoryStore history, Set<String> withExercises,
    {UpNextPick? pick}) {
  if (pick != null && pick.holds(routines, history, withExercises)) {
    final picked = routines.find(pick.routineId)!;
    return NextWorkout(
      routine: picked,
      lastDone: NextWorkout.lastDoneByRoutine(history.sessions)[picked.id],
    );
  }
  return NextWorkout.resolve(
    routines: routines.routines,
    withExercises: withExercises,
    sessions: history.sessions,
    now: DateTime.now(),
    activeProgramId: routines.activeProgram?.id,
    programStartedAt: routines.activeProgram?.startedAt,
    ownProgramIds: routines.ownProgramIds,
  );
}
