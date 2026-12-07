import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../db/repositories/session_repository.dart';
import '../models/exercise.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/workout_session.dart';
import '../models/set_entry.dart';
import '../services/pr_service.dart';
import '../services/prefill_policy.dart';
import '../services/previous_performance.dart';
import '../services/progression_service.dart';
import '../services/rest_permission_flow.dart';
import '../services/rest_resolver.dart';
import '../services/routine_change_set.dart';
import '../services/session_planner.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_defaults.dart';
import '../state/training_profile.dart';
import '../state/workout_hooks.dart';
import '../utils/date_grouping.dart' show movedSessionStart;
import '../utils/units.dart';
import '../widgets/common.dart';
import '../widgets/workout_bar.dart';
import 'active_session_screen.dart';
import '../l10n/l10n.dart';

/// Navigators with a workout being opened: a second tap on Start (or
/// Resume) before the first workout's screen is up does nothing, so one
/// tap opens one workout. Per navigator, so nothing outlives its app.
final _opening = Expando<bool>('openingWorkout');

/// Runs [open] unless a workout is already being opened on [nav]. [open]
/// reads what it needs, then pushes the workout's screen; the guard lifts
/// as soon as the push has happened (or [open] has failed), not when the
/// screen closes.
Future<void> _openOnce(NavigatorState nav, Future<_Opened?> Function() open) async {
  if (_opening[nav] ?? false) return;
  _opening[nav] = true;
  _Opened? opened;
  try {
    opened = await open();
  } finally {
    _opening[nav] = null;
  }
  await opened?.closed;
}

/// A workout screen that was pushed: [closed] completes when it closes.
/// (A record, so `await` on the opening doesn't wait for the closing.)
typedef _Opened = ({Future<void> closed});

/// What a button that starts a freeform workout ([startWorkout] with no
/// routine) says, wherever it is: Home, Trends' empty states, the first
/// run (owner feedback, UX round 2: one name for one action).
const kStartFreeformLabel = 'Start freeform workout';

/// The workout screen up on each navigator, so sync can close it when the
/// workout continues on (or is deleted by) another phone
/// ([closeWorkoutScreen]).
final _shown = Expando<({String sessionId, Route<void> route})>('shownWorkout');

/// Pushes the workout screen on [controller], told [hooks] (sync's
/// [WorkoutHooks]), and remembers it until it closes or the summary takes
/// its place.
_Opened _show(NavigatorState nav, ActiveSessionController controller, WorkoutHooks hooks) {
  controller.hooks = hooks;
  final route = adaptiveFullscreenRoute<void>(
    builder: (_) => ActiveSessionScreen(controller: controller),
  );
  final shown = (sessionId: controller.session.id, route: route);
  _shown[nav] = shown;
  return (
    closed: nav.push<void>(route).whenComplete(() {
      if (identical(_shown[nav], shown)) _shown[nav] = null;
    }),
  );
}

/// Closes the workout screen of [sessionId] if it is up on [nav], with
/// anything opened over it, without saving or discarding anything (the
/// sets are in the database). Returns whether it was up.
bool closeWorkoutScreen(NavigatorState nav, String sessionId) {
  final shown = _shown[nav];
  if (shown == null || shown.sessionId != sessionId || !shown.route.isActive) return false;
  nav.popUntil((r) => r == shown.route);
  nav.pop();
  return true;
}

WorkoutHooks _hooks(BuildContext context) {
  try {
    return Provider.of<WorkoutHooks>(context, listen: false);
  } on ProviderNotFoundException {
    return WorkoutHooks.none;
  }
}

/// Starts a session against [routine] (or freeform when null) and opens the
/// active-session screen, full screen over the tabs and handed its
/// controller (not a named route). A second call while one is still
/// opening does nothing.
///
/// With [repeat] (History's "Repeat workout") it is a freeform workout of
/// that workout's cards, under its name (the same exercise twice is two
/// cards again, a superset a superset again): each card's table repeats
/// that workout's sets of it, and its PREVIOUS column and prefill come from
/// them.
///
/// With [loggedFor] a workout is saved against an earlier calendar date
/// (`ActiveSessionController.loggedFor`): freeform, or [routine]'s (F58).
/// The history viewer itself does not start this flow.
/// A routine's past workout has no progression plans: they are worked out
/// from today and the newest history (a return from a break, a later
/// workout's step), not that day's; it fills in from the routine's targets
/// and last time.
///
/// With a workout still open (the one the workout bar shows), it asks first
/// ([StillOpenSheet]): Resume it, start anyway (it stays in the bar), or
/// discard it (with Undo) and start. Every Start goes through here, so every
/// one asks; another phone's workout never does.
Future<void> startWorkout(BuildContext context, {Routine? routine, WorkoutSession? repeat, DateTime? loggedFor}) {
  assert(routine == null || repeat == null, 'Start a routine or repeat a workout, not both');
  final nav = Navigator.of(context);
  return _openOnce(nav, () async {
    final open = workoutOnBar(context);
    if (open != null) {
      final name =
          repeat == null ? routine?.name : context.read<RoutineStore>().find(repeat.routineId)?.name ?? repeat.name;
      final choice = await showGlassSheet<StillOpenChoice>(
        context,
        builder: (_) => StillOpenSheet(
          title: open.title,
          sets: open.sets,
          started: startedLabel(open.session.date, DateTime.now()),
          startLabel: loggedFor != null
              ? tr('Log {0} anyway', [DateFormat.MMMd().format(loggedFor)])
              : name == null
                  ? tr('Start a freeform workout anyway')
                  : routine != null && routine.id == open.session.routineId
                      ? tr('Start a new {0}', [name])
                      : tr('Start {0} anyway', [name]),
        ),
      );
      if (choice == null || !context.mounted) return null;
      switch (choice) {
        case StillOpenChoice.resume:
          // Not resumeWorkout: this Start holds the navigator's guard.
          return _resume(context, nav, open.session);
        case StillOpenChoice.discardAndStart:
          discardOpenWorkoutIn(context, open.session.id, title: open.title);
        case StillOpenChoice.startAnyway:
      }
    }
    if (!context.mounted) return null;
    return _start(context, nav, routine: routine, repeat: repeat, loggedFor: loggedFor);
  });
}

/// [startWorkout]'s work: the pushed screen, or null when the workout
/// couldn't start.
Future<_Opened?> _start(
  BuildContext context,
  NavigatorState nav, {
  Routine? routine,
  WorkoutSession? repeat,
  DateTime? loggedFor,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final library = context.read<LibraryStore>();
  final repo = context.read<SessionRepository>();
  final settings = context.read<SettingsController>();
  final training = context.read<TrainingProfile>();
  final routines = context.read<RoutineStore>();
  final items = routine == null ? const <RoutineExercise>[] : routines.itemsFor(routine.id);
  final repeated = repeat == null ? const <SetEntry>[] : context.read<HistoryStore>().setsFor(repeat.id);
  // One per card, in the order they were done: an exercise on two cards is
  // there twice; a superset's cards together, in their superset again.
  final cards = RoutineChangeSet.cardsInGroupOrder(repeated);
  final supersets = RoutineChangeSet.supersetsByCard(repeated);
  final freeExercises = [for (final c in cards) c.exerciseId];

  final lookup = _previousLookup(repo, routine?.id);
  final now = clock.now();
  // A past workout is dated at this time of day on its day when it is saved.
  final lookupRecords = _recordsLookup(repo,
      until: loggedFor == null
          ? null
          : DateTime(loggedFor.year, loggedFor.month, loggedFor.day, now.hour, now.minute, now.second, now.millisecond));
  final ids = {for (final i in items) i.exerciseId, ...freeExercises};
  final previous = _orNothing(repeat == null ? lookup(ids) : _repeating(repo, repeated));
  final records = _noRecords(lookupRecords(ids));
  // Progression's one history read, beside last time's and the records.
  final progression = training.progressionSettings(settings.workoutUnit);
  final deloadDays = SessionPlanner.deloadDaysIn(routines);
  final plans = loggedFor != null
      ? Future.value(const <String, ExercisePlan>{})
      : _plans(repo, items, library, progression, deloadDays);

  // Rest alerts are asked for by the workout's own card, before its first
  // set (`RestPermissionCard`), never here: no prompt stands between Start
  // and the workout. What the card will show is read with the rest, so it
  // is there in the screen's first frame.
  final card = _prepareRestCard(context.read<RestPermissionFlow?>());
  final hooks = _hooks(context);
  try {
    final controller = await ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: items,
      freeExercises: freeExercises,
      freeGroups: [for (final c in cards) supersets[c]],
      title: repeat == null ? null : routines.find(repeat.routineId)?.name ?? repeat.name,
      library: library.byId,
      previous: await previous,
      lookupPrevious: lookup,
      records: await records,
      lookupRecords: lookupRecords,
      restFor: training.restFor,
      warmupRestSeconds: training.warmupRestSeconds,
      restSettings: _restSettings(settings, training),
      unit: settings.workoutUnit,
      prefillFrom: settings.prefillFrom,
      freshDraft: _freshDraft(training),
      plans: await plans,
      lookupPlans: loggedFor != null ? null : _planLookup(repo, library, progression, deloadDays),
      progression: progression,
      layouts: settings.sessionLayouts,
      rests: settings.rest,
      loggedFor: loggedFor,
    );
    // This phone writes it (money.md §3.6).
    await hooks.started(controller.session.id);
    await card;
    return _show(nav, controller, hooks);
  } catch (_) {
    messenger
      ..hideCurrentSnackBar()
      // The Start just tapped is still there to try again with.
      ..showSnackBar(SnackBar(content: Text(tr('Couldn\'t start the workout. Try again.'))));
    return null;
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

/// The progression plans of [items] (`SessionPlanner.load`): one read of
/// their exercises' last workouts, [deloadDays]' left out for the other
/// days. A workout still starts when it fails, with no suggestions.
Future<Map<String, ExercisePlan>> _plans(
  SessionRepository repo,
  List<RoutineExercise> items,
  LibraryStore library,
  ProgressionSettings settings,
  Set<String> deloadDays,
) async {
  if (items.isEmpty) return const {};
  try {
    return await SessionPlanner.load(repo,
        items: items, library: library.byId, settings: settings, deloadDays: deloadDays);
  } catch (e) {
    debugPrint('Couldn\'t work out the suggestions: $e');
    return const {};
  }
}

/// The plans of exercises switched in for a routine item mid-workout
/// ("Replace exercise"): the same read and settings as the workout's own,
/// with the library as it is then (an exercise made in the picker too).
PlanLookup _planLookup(
        SessionRepository repo, LibraryStore library, ProgressionSettings settings, Set<String> deloadDays) =>
    (items) =>
        SessionPlanner.load(repo, items: items, library: library.byId, settings: settings, deloadDays: deloadDays);

/// A workout still starts when history can't be read; it just isn't
/// pre-filled from last time.
Future<PreviousPerformance> _orNothing(Future<PreviousPerformance> reading) =>
    reading.catchError((Object e) {
      debugPrint('Couldn\'t read last time: $e');
      return PreviousPerformance.empty;
    });

/// Personal records to measure the workout's sets against, read from the
/// database (finished workouts only). A past workout's are those of the
/// workouts dated [until] (when it will be dated) or before, as its
/// summary, History and Trends measure it: one that becomes an exercise's
/// earliest is its baseline in the workout too (F266).
PrLookup _recordsLookup(SessionRepository repo, {DateTime? until}) =>
    (ids) => PrBaseline.load(repo, exerciseIds: ids, until: until);

/// A workout still starts when records can't be read; its sets just can't
/// set a PR.
Future<PrBaseline> _noRecords(Future<PrBaseline> reading) => reading.catchError((Object e) {
      debugPrint('Couldn\'t read personal records: $e');
      return PrBaseline.unavailable;
    });

/// [RestPermissionFlow.prepareCard], never holding the workout up for
/// long: a platform that doesn't answer in time leaves the card to ask
/// itself.
Future<void> _prepareRestCard(RestPermissionFlow? flow) async {
  if (flow == null) return;
  await flow.prepareCard().timeout(const Duration(milliseconds: 400), onTimeout: () {});
}

/// The rest settings as they are when each set is logged: the Settings
/// switch and Settings' rest times, read live.
RestSettings Function() _restSettings(SettingsController settings, TrainingProfile training) =>
    () => RestSettings(
          timersEnabled: settings.restTimersEnabled,
          warmupSeconds: training.warmupRestSeconds,
          beforeNextSeconds: training.restBeforeNextSeconds,
          restFor: training.restFor,
        );

/// What an exercise with nothing to go by starts at, at the lifter's level
/// as it is at that moment (`TrainingDefaults.freeformDraft`).
DraftSeed Function(Exercise, WeightUnit) _freshDraft(TrainingProfile training) =>
    (exercise, unit) => training.freeformDraftFor(exercise, unit: unit);

/// Reopens a workout that was interrupted (e.g. the app was closed) or
/// minimised. Its clock carries on as stored: still paused if it was, and
/// time away is left out once the screen opens. A second call while one
/// is still opening does nothing.
Future<void> resumeWorkout(BuildContext context, WorkoutSession session) {
  final nav = Navigator.of(context);
  return _openOnce(nav, () => _resume(context, nav, session));
}

Future<_Opened?> _resume(BuildContext context, NavigatorState nav, WorkoutSession session) async {
  final live = context.read<LiveWorkout>();
  // Its screen is still up (closing after a minimise): a second one on the
  // same workout would share its cards, and only one screen is followed.
  if (live.onScreenId == session.id) return null;
  // Minimised in this run: it is still in memory, rest and all.
  final kept = live.minimised(session.id);
  final hooks = _hooks(context);
  if (kept != null) return _show(nav, kept, hooks);
  final settings = context.read<SettingsController>();
  final training = context.read<TrainingProfile>();
  final history = context.read<HistoryStore>();
  final routines = context.read<RoutineStore>();
  final library = context.read<LibraryStore>();
  final repo = context.read<SessionRepository>();
  final routine = routines.find(session.routineId);
  final items = routine == null ? const <RoutineExercise>[] : routines.itemsFor(routine.id);
  final sets = history.setsFor(session.id);
  // As its tables were left: order, rows, rest, exercises added.
  final layout = settings.sessionLayouts.load(session.id);
  final lookup = _previousLookup(repo, routine?.id);
  final day = layout?.loggedFor;
  final lookupRecords =
      _recordsLookup(repo, until: day == null ? null : movedSessionStart(session, day, now: clock.now()));
  final ids = {
    for (final i in items) i.exerciseId,
    for (final s in sets) s.exerciseId,
    // Added before it was left, with nothing logged yet.
    ...?layout?.exercises.map((e) => e.exerciseId),
  };
  final previous = _orNothing(lookup(ids));
  final records = _noRecords(lookupRecords(ids));
  // The suggestions it started with (finished workouts only), for every
  // routine exercise: one with sets still has sets to do that follow it.
  final progression = training.progressionSettings(settings.workoutUnit);
  final deloadDays = SessionPlanner.deloadDaysIn(routines);
  final plans = _plans(repo, items, library, progression, deloadDays);
  // The clock as stored now: History's copy is from when it last loaded,
  // before any pause or touch since.
  final stored = repo.getSession(session.id).then<WorkoutSession?>(
    (s) => s,
    onError: (Object e) {
      debugPrint('Couldn\'t read the workout: $e');
      return null;
    },
  );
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
    restSettings: _restSettings(settings, training),
    unit: settings.workoutUnit,
    prefillFrom: settings.prefillFrom,
    freshDraft: _freshDraft(training),
    plans: await plans,
    lookupPlans: _planLookup(repo, library, progression, deloadDays),
    progression: progression,
    layout: layout,
    layouts: settings.sessionLayouts,
    // The rest edits it was left with.
    restPlan: settings.rest.loadSessionPlan(session.id),
    rests: settings.rest,
  );
  return _show(nav, controller, hooks);
}
