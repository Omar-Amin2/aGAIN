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
  /// With [activeProgramId] (the program running, `RoutineStore
  /// .activeProgram`), its days rotate first ([programDay]), counting only
  /// the workouts finished since [programStartedAt] (its `startedAt`): a
  /// program just made from routines with history starts on its first day,
  /// in the order the lifter set. Only when none
  /// of its days has an exercise left do the rules below apply, to the
  /// lifter's own routines while one of them has exercises: those in no
  /// program, and the days of [ownProgramIds] (owner, 4 Dec: the programs
  /// the lifter's routines were filed in, `RoutineStore.ownProgramIds`).
  /// An ended program's days wait in the list, so ending a program hands
  /// Up next back to the lifter's own rotation. With none of their own to
  /// start, the rules apply to the whole list.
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
    String? activeProgramId,
    DateTime? programStartedAt,
    Set<String> ownProgramIds = const {},
  }) {
    if (routines.isEmpty) return null;
    final lastDone = lastDoneByRoutine(sessions);
    NextWorkout pick(Routine r, {bool needsExercises = false}) =>
        NextWorkout(routine: r, lastDone: lastDone[r.id], needsExercises: needsExercises);

    if (activeProgramId != null) {
      final day = programDay(
        days: [for (final r in routines) if (r.programId == activeProgramId) r],
        withExercises: withExercises,
        sessions: sessions,
        since: programStartedAt,
      );
      if (day != null) return pick(day);
    }

    final own = [
      for (final r in routines)
        if (r.programId == null || ownProgramIds.contains(r.programId)) r,
    ];
    final pool = own.any((r) => withExercises.contains(r.id)) ? own : routines;
    final candidates = [
      for (final r in pool)
        if (withExercises.contains(r.id)) r,
    ];
    if (candidates.isEmpty) return pick(routines.first, needsExercises: true);

    WorkoutSession? newest;
    for (final s in sessions) {
      if (!s.isFinished || s.isDeleted) continue;
      if (newest == null || s.date.isAfter(newest.date)) newest = s;
    }
    if (newest == null) return pick(candidates.first);

    // A workout of an ended program's day (not in [pool]) is rule 3's: the
    // lifter's own routines carry on, never done first, then the one done
    // longest ago.
    final last = pool.indexWhere((r) => r.id == newest!.routineId);
    if (last < 0) {
      for (final r in candidates) {
        if (!lastDone.containsKey(r.id)) return pick(r);
      }
      return pick(_doneLongestAgo(candidates, lastDone));
    }

    // The routines after the last one done, then round to it again.
    final rotation = [...pool.skip(last + 1), ...pool.take(last + 1)];
    for (final r in rotation) {
      if (!withExercises.contains(r.id)) continue;
      final done = lastDone[r.id];
      if (done == null || now.difference(done) >= recentGap) return pick(r);
    }
    return pick(_doneLongestAgo(candidates, lastDone));
  }

  /// The program day to do next (roadmap §4.9): [days] are one program's
  /// routines, rotated by `program_day`, cyclic. After the newest finished
  /// workout of one of them comes the next day that has exercises, wrapping
  /// round; with none finished yet, the first such day. A day the lifter
  /// deleted isn't in [days], so the rotation skips it; a workout of a
  /// deleted day no longer names it (`routine_id` is set to NULL) and so
  /// doesn't count. Workouts of other routines don't move the rotation, and
  /// unlike the lifter's own routines a day done recently isn't skipped:
  /// the program says what comes next. Null when no day has exercises.
  ///
  /// With [since] (the program's `startedAt`) only workouts finished then or
  /// later count, so the program's own rotation starts on its first day
  /// whatever its routines were done before it (UX round 1's verification:
  /// a program made of routines with history had started after the most
  /// recently done one, against the order the lifter just set and the
  /// "Up next: day 1" its start said). Ending a program and starting it
  /// again keeps its `startedAt`, so it carries on where it was.
  static Routine? programDay({
    required List<Routine> days,
    required Set<String> withExercises,
    required Iterable<WorkoutSession> sessions,
    DateTime? since,
  }) {
    final order = [...days]..sort((a, b) {
        final c = (a.programDay ?? 0).compareTo(b.programDay ?? 0);
        return c != 0 ? c : days.indexOf(a).compareTo(days.indexOf(b));
      });
    if (!order.any((r) => withExercises.contains(r.id))) return null;
    final index = {for (var i = 0; i < order.length; i++) order[i].id: i};
    WorkoutSession? newest;
    for (final s in sessions) {
      if (!s.isFinished || s.isDeleted || !index.containsKey(s.routineId)) continue;
      if (since != null && (s.finishedAt ?? s.date).isBefore(since)) continue;
      if (newest == null || s.date.isAfter(newest.date)) newest = s;
    }
    final start = newest == null ? 0 : index[newest.routineId]! + 1;
    for (var k = 0; k < order.length; k++) {
      final r = order[(start + k) % order.length];
      if (withExercises.contains(r.id)) return r;
    }
    return null;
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
