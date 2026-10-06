import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/repositories/session_repository.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/workout_session.dart';
import '../models/set_entry.dart';
import '../services/pr_service.dart';
import '../services/previous_performance.dart';
import '../services/routine_change_set.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/rest_timer_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import 'active_session_screen.dart';

/// Starts a session against [routine] (or freeform when null) and opens the
/// active-session screen.
///
/// With [repeat] (History's "Repeat workout") it is a freeform workout of
/// that workout's exercises, under its name: each exercise's table repeats
/// that workout's sets, and its PREVIOUS column and prefill come from them.
Future<void> startWorkout(BuildContext context, {Routine? routine, WorkoutSession? repeat}) async {
  assert(routine == null || repeat == null, 'Start a routine or repeat a workout, not both');
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final library = context.read<LibraryStore>();
  final repo = context.read<SessionRepository>();
  final settings = context.read<SettingsController>();
  final training = context.read<TrainingProfile>();
  final alerts = context.read<RestAlerts>();
  final routines = context.read<RoutineStore>();
  final items = routine == null ? const <RoutineExercise>[] : routines.itemsFor(routine.id);
  final repeated = repeat == null ? const <SetEntry>[] : context.read<HistoryStore>().setsFor(repeat.id);
  final freeExercises = RoutineChangeSet.exercisesInOrder(repeated);

  final lookup = _previousLookup(repo, routine?.id);
  final lookupRecords = _recordsLookup(repo);
  final ids = {for (final i in items) i.exerciseId, ...freeExercises};
  // Read while the prompt (if any) is up.
  final previous = _orNothing(repeat == null ? lookup(ids) : _repeating(repo, repeated));
  final records = _noRecords(lookupRecords(ids));

  // Before the session starts, so time spent on the prompt isn't workout time.
  await _askForRestAlertsOnce(settings, alerts);

  try {
    final controller = await ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: items,
      freeExercises: freeExercises,
      title: repeat == null ? null : routines.find(repeat.routineId)?.name ?? repeat.name,
      library: library.byId,
      previous: await previous,
      lookupPrevious: lookup,
      records: await records,
      lookupRecords: lookupRecords,
      restFor: training.restFor,
      warmupRestSeconds: training.warmupRestSeconds,
      unit: settings.unit,
      prefillFrom: settings.prefillFrom,
    );
    await nav.push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ActiveSessionScreen(controller: controller),
    ));
  } catch (_) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Couldn\'t start the workout.')));
  }
}

/// "Last time" for a workout of [routineId] (or a freeform one), read from
/// the database rather than from the history in memory.
PreviousLookup _previousLookup(SessionRepository repo, String? routineId) =>
    (ids) => PreviousPerformance.load(repo, exerciseIds: ids, routineId: routineId);

/// "Last time" for repeating a workout: that workout ([sets]) for its own
/// exercises, and the newest anywhere for "the last value anywhere".
Future<PreviousPerformance> _repeating(SessionRepository repo, List<SetEntry> sets) async {
  final byExercise = <String, List<SetEntry>>{};
  for (final s in sets) {
    byExercise.putIfAbsent(s.exerciseId, () => []).add(s);
  }
  final global = await repo.recentSetsFor(byExercise.keys.toSet(), maxSessions: 3);
  return PreviousPerformance(routine: byExercise, global: global);
}

/// A workout still starts when history can't be read; it just isn't
/// pre-filled from last time.
Future<PreviousPerformance> _orNothing(Future<PreviousPerformance> reading) =>
    reading.catchError((Object e) {
      debugPrint('Couldn\'t read last time: $e');
      return PreviousPerformance.empty;
    });

/// Personal records to measure the workout's sets against, read from the
/// database (finished workouts only).
PrLookup _recordsLookup(SessionRepository repo) =>
    (ids) => PrBaseline.load(repo, exerciseIds: ids);

/// A workout still starts when records can't be read; its sets just can't
/// set a PR.
Future<PrBaseline> _noRecords(Future<PrBaseline> reading) => reading.catchError((Object e) {
      debugPrint('Couldn\'t read personal records: $e');
      return PrBaseline.unavailable;
    });

/// Shows the notification prompt for rest alerts the first time a workout
/// opens with alerts on. The timer itself never asks, so no prompt appears
/// mid-set.
Future<void> _askForRestAlertsOnce(SettingsController settings, RestAlerts alerts) async {
  if (!settings.restAlerts || settings.restPermissionAsked) return;
  try {
    // Marked first: one prompt whatever the answer, even if the app closes.
    await settings.markRestPermissionAsked();
    await alerts.requestPermission();
  } catch (e) {
    // The workout still opens; alerts just may not show.
    debugPrint('Rest alert permission: $e');
  }
}

/// Reopens a workout that was interrupted (e.g. the app was closed). Its
/// clock carries on as stored: still paused if it was, and time away is
/// left out once the screen opens.
Future<void> resumeWorkout(BuildContext context, WorkoutSession session) async {
  final nav = Navigator.of(context);
  final settings = context.read<SettingsController>();
  final training = context.read<TrainingProfile>();
  final alerts = context.read<RestAlerts>();
  final history = context.read<HistoryStore>();
  final routines = context.read<RoutineStore>();
  final library = context.read<LibraryStore>();
  final repo = context.read<SessionRepository>();
  final routine = routines.find(session.routineId);
  final items = routine == null ? const <RoutineExercise>[] : routines.itemsFor(routine.id);
  final sets = history.setsFor(session.id);
  final lookup = _previousLookup(repo, routine?.id);
  final lookupRecords = _recordsLookup(repo);
  final ids = {
    for (final i in items) i.exerciseId,
    for (final s in sets) s.exerciseId,
  };
  final previous = _orNothing(lookup(ids));
  final records = _noRecords(lookupRecords(ids));
  // The clock as stored now: History's copy is from when it last loaded,
  // before any pause or touch since.
  final stored = repo.getSession(session.id).then<WorkoutSession?>(
    (s) => s,
    onError: (Object e) {
      debugPrint('Couldn\'t read the workout: $e');
      return null;
    },
  );
  await _askForRestAlertsOnce(settings, alerts);
  final controller = ActiveSessionController.resume(
    repo: repo,
    session: await stored ?? session,
    sets: sets,
    routine: routine,
    items: items,
    library: library.byId,
    previous: await previous,
    lookupPrevious: lookup,
    records: await records,
    lookupRecords: lookupRecords,
    restFor: training.restFor,
    warmupRestSeconds: training.warmupRestSeconds,
    unit: settings.unit,
    prefillFrom: settings.prefillFrom,
  );
  await nav.push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => ActiveSessionScreen(controller: controller),
  ));
}
