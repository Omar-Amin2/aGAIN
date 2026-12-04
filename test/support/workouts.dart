// Routines and finished workouts for tests that need a history.
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats_service.dart';

import 'harness.dart';

/// Saves Push, Pull and Legs, in that list order, each with one exercise
/// (bench, pulldown, squat). Returns them in that order.
Future<List<Routine>> savePushPullLegs(AppHarness app) async {
  final days = [
    ('push', 'Push', 'seed-bench-press'),
    ('pull', 'Pull', 'seed-lat-pulldown'),
    ('legs', 'Legs', 'seed-back-squat'),
  ];
  // Each is filed in My workouts after its last day (RoutineStore.load),
  // so they are saved in order.
  for (final (id, name, exercise) in days) {
    await app.routines.save(Routine(id: id, name: name, createdAt: DateTime(2026)), [
      RoutineExercise(
        id: '$id-1',
        routineId: id,
        exerciseId: exercise,
        targetSets: 3,
        targetReps: 8,
        targetWeight: 60,
        orderInRoutine: 0,
      ),
    ]);
  }
  return [for (final (id, _, _) in days) app.routines.find(id)!];
}

var _logged = 0;

/// A workout of [routine] (freeform when null) started [ago] before now,
/// with one set, finished an hour later. History reloads.
Future<WorkoutSession> logFinished(AppHarness app, Routine? routine, {required Duration ago}) async {
  final id = 'logged-${_logged++}';
  final start = DateTime.now().subtract(ago);
  await app.sessions.insertSession(WorkoutSession(
    id: id,
    date: start,
    durationSeconds: 0,
    routineId: routine?.id,
    name: routine?.name,
  ));
  await app.sessions.insertSet(SetEntry(
    id: '$id-1',
    sessionId: id,
    exerciseId: 'seed-back-squat',
    actualReps: 5,
    actualWeight: 100,
    setNumber: 1,
  ));
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
  return app.history.sessions.firstWhere((s) => s.id == id);
}

/// A finished freeform workout started [ago] before now with one set of
/// each of [exerciseIds]. History reloads.
Future<WorkoutSession> logExercises(AppHarness app, List<String> exerciseIds,
    {required Duration ago}) async {
  final id = 'logged-${_logged++}';
  final start = DateTime.now().subtract(ago);
  await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0));
  for (final (i, exercise) in exerciseIds.indexed) {
    await app.sessions.insertSet(SetEntry(
      id: '$id-$i',
      sessionId: id,
      exerciseId: exercise,
      actualReps: 8,
      actualWeight: 40,
      setNumber: 1,
    ));
  }
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
  return app.history.sessions.firstWhere((s) => s.id == id);
}

/// [ago], shrunk when it would reach back past the start of this week (the
/// app's Settings week start): a test that logs "this week's" workouts then
/// still does just after midnight on that day (owner's run, Monday 00:09:
/// 90 minutes ago was last week). Longer stays longer, up to [within].
Duration thisWeeksAgo(AppHarness app, Duration ago, {Duration within = const Duration(hours: 2)}) {
  assert(ago <= within);
  final now = DateTime.now();
  final since = now.difference(StatsService.startOfWeek(now, firstWeekday: app.settings.weekStart));
  if (since >= within) return ago;
  return since * (ago.inMicroseconds / within.inMicroseconds);
}
