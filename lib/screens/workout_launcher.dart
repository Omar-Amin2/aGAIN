import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../db/repositories/session_repository.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/rest_timer_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import 'active_session_screen.dart';

/// Starts a session against [routine] (or freeform when null) and opens the
/// active-session screen, full screen over the tabs and handed its
/// controller (not a named route).
Future<void> startWorkout(BuildContext context, {Routine? routine}) async {
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final history = context.read<HistoryStore>();
  final library = context.read<LibraryStore>();
  final repo = context.read<SessionRepository>();
  final settings = context.read<SettingsController>();
  final training = context.read<TrainingProfile>();
  final alerts = context.read<RestAlerts>();
  final items = routine == null
      ? const <RoutineExercise>[]
      : context.read<RoutineStore>().itemsFor(routine.id);

  final lastSets = _lastSets(history);

  // Before the session starts, so time spent on the prompt isn't workout time.
  await _askForRestAlertsOnce(settings, alerts);

  try {
    final controller = await ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: items,
      library: library.byId,
      lastSetByExercise: lastSets,
      restFor: training.restFor,
    );
    await nav.push(adaptiveFullscreenRoute<void>(
      builder: (_) => ActiveSessionScreen(controller: controller),
    ));
  } catch (_) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Couldn\'t start the workout.')));
  }
}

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

/// Most recent set per exercise, to pre-fill freeform/extra exercises.
Map<String, SetEntry> _lastSets(HistoryStore history) {
  final lastSets = <String, SetEntry>{};
  for (final s in history.sessions.reversed) {
    for (final e in history.setsFor(s.id)) {
      lastSets[e.exerciseId] = e;
    }
  }
  return lastSets;
}

/// Reopens a workout that was interrupted (e.g. the app was closed).
Future<void> resumeWorkout(BuildContext context, WorkoutSession session) async {
  final nav = Navigator.of(context);
  final settings = context.read<SettingsController>();
  final training = context.read<TrainingProfile>();
  final alerts = context.read<RestAlerts>();
  final history = context.read<HistoryStore>();
  final routines = context.read<RoutineStore>();
  final routine = routines.find(session.routineId);
  final controller = ActiveSessionController.resume(
    repo: context.read<SessionRepository>(),
    session: session,
    sets: history.setsFor(session.id),
    routine: routine,
    items: routine == null ? const [] : routines.itemsFor(routine.id),
    library: context.read<LibraryStore>().byId,
    lastSetByExercise: _lastSets(history),
    restFor: training.restFor,
  );
  await _askForRestAlertsOnce(settings, alerts);
  await nav.push(adaptiveFullscreenRoute<void>(
    builder: (_) => ActiveSessionScreen(controller: controller),
  ));
}
