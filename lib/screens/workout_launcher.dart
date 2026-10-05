import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../db/repositories/session_repository.dart';
import '../models/routine.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../widgets/common.dart';
import 'active_session_screen.dart';

/// Starts a session against [routine] (or freeform when null) and opens the
/// active-session screen.
Future<void> startWorkout(BuildContext context, {Routine? routine}) async {
  final nav = Navigator.of(context);
  final history = context.read<HistoryStore>();
  final library = context.read<LibraryStore>();

  final lastSets = _lastSets(history);

  try {
    final controller = await ActiveSessionController.start(
      repo: context.read<SessionRepository>(),
      routine: routine,
      items: routine == null
          ? const []
          : context.read<RoutineStore>().itemsFor(routine.id),
      library: library.byId,
      lastSetByExercise: lastSets,
      defaultRestSeconds: context.read<SettingsController>().defaultRestSeconds,
    );
    await nav.push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ActiveSessionScreen(controller: controller),
    ));
  } catch (_) {
    if (context.mounted) showSnack(context, 'Couldn\'t start the workout.');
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
    defaultRestSeconds: context.read<SettingsController>().defaultRestSeconds,
  );
  await nav.push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => ActiveSessionScreen(controller: controller),
  ));
}
