import '../models/routine.dart';
import '../models/workout_session.dart';

/// The routine Home offers next ("Up next"), worked out from the routine
/// list and the finished workouts alone, so it is easy to test.
class NextWorkout {
  const NextWorkout({required this.routine, this.lastDone, this.needsExercises = false});

  final Routine routine;

  /// When [routine] was last finished; null if it never was.
  final DateTime? lastDone;

  /// No routine has exercises yet, so there is nothing to start: Home
  /// offers to add some to [routine] instead.
  final bool needsExercises;

  /// A routine finished this recently is skipped in the rotation: it was
  /// done out of turn, and doing it again tomorrow is rarely the plan.
  static const recentGap = Duration(hours: 20);

  /// When each routine was last finished, by routine id. Unfinished and
  /// deleted workouts don't count.
  static Map<String, DateTime> lastDoneByRoutine(Iterable<WorkoutSession> sessions) {
    final last = <String, DateTime>{};
    for (final s in sessions) {
      final id = s.routineId;
      if (id == null || !s.isFinished || s.isDeleted) continue;
      final seen = last[id];
      if (seen == null || s.date.isAfter(seen)) last[id] = s.date;
    }
    return last;
  }

  /// The next routine to do, or null when there are no routines.
  ///
  /// [routines] is the routine list in its order (`routines.position`);
  /// [withExercises] holds the ids of the routines that have at least one
  /// exercise, the only ones that can start. [sessions] may be in any order.
  ///
  /// 1. Nothing finished yet: the first routine.
  /// 2. The newest workout was a routine: the next routine after it in list
  ///    order, wrapping round, skipping any done in the last [recentGap].
  ///    If every routine was, the one done longest ago.
  /// 3. The newest workout was freeform, or its routine is gone: routines
  ///    never done come first, then the one done longest ago.
  /// 4. No routine has exercises: the first routine, with
  ///    [needsExercises] set.
  static NextWorkout? resolve({
    required List<Routine> routines,
    required Set<String> withExercises,
    required Iterable<WorkoutSession> sessions,
    required DateTime now,
  }) {
    if (routines.isEmpty) return null;
    final lastDone = lastDoneByRoutine(sessions);
    NextWorkout pick(Routine r, {bool needsExercises = false}) =>
        NextWorkout(routine: r, lastDone: lastDone[r.id], needsExercises: needsExercises);

    final candidates = [
      for (final r in routines)
        if (withExercises.contains(r.id)) r,
    ];
    if (candidates.isEmpty) return pick(routines.first, needsExercises: true);

    WorkoutSession? newest;
    for (final s in sessions) {
      if (!s.isFinished || s.isDeleted) continue;
      if (newest == null || s.date.isAfter(newest.date)) newest = s;
    }
    if (newest == null) return pick(candidates.first);

    final last = routines.indexWhere((r) => r.id == newest!.routineId);
    if (last < 0) {
      for (final r in candidates) {
        if (!lastDone.containsKey(r.id)) return pick(r);
      }
      return pick(_doneLongestAgo(candidates, lastDone));
    }

    // The routines after the last one done, then round to it again.
    final rotation = [...routines.skip(last + 1), ...routines.take(last + 1)];
    for (final r in rotation) {
      if (!withExercises.contains(r.id)) continue;
      final done = lastDone[r.id];
      if (done == null || now.difference(done) >= recentGap) return pick(r);
    }
    return pick(_doneLongestAgo(candidates, lastDone));
  }

  /// The routine finished longest ago; a never-done one before any, and the
  /// earlier in the list on a tie.
  static Routine _doneLongestAgo(List<Routine> candidates, Map<String, DateTime> lastDone) {
    Routine? oldest;
    DateTime? oldestAt;
    for (final r in candidates) {
      final at = lastDone[r.id];
      if (at == null) return r;
      if (oldestAt == null || at.isBefore(oldestAt)) {
        oldest = r;
        oldestAt = at;
      }
    }
    return oldest!;
  }
}
