// The merge of main into p5b: P7's lock-screen Complete set (`LiveWorkout`,
// `logWithRest`) on P5b's workout. It logs the row as the workout shows it,
// so a suggestion in use (a Beginner's by itself, Use otherwise) is what it
// logs and Undo is what it doesn't; calibration follows the same ratings as
// a set logged on the dock (the effort row rates the set logged last,
// whichever logged it); and after "Replace exercise" the countdown names the
// exercise that took over, which is the one Complete set logs.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/session_layout_store.dart';
import 'package:workout_tracker/widgets/session/effort_row.dart';

import '../support/harness.dart';

const _beginner = {'training.level': 'beginner'};
const _intermediate = {'training.level': 'intermediate'};

/// Leg Press 3 × 10–12 at 40 kg, rep range (B1's).
const _legPress = RoutineExercise(
  id: 'item-leg-press',
  routineId: 'routine-legs',
  exerciseId: 'seed-leg-press',
  targetSets: 3,
  targetReps: 10,
  targetRepsMax: 12,
  targetWeight: 40,
  orderInRoutine: 0,
  restSeconds: 90,
  progression: ProgressionRule.doubleProgression,
);

/// Barbell Bench Press 3 × 5 at 60 kg, linear.
const _bench = RoutineExercise(
  id: 'item-bench',
  routineId: 'routine-legs',
  exerciseId: 'seed-bench-press',
  targetSets: 3,
  targetReps: 5,
  targetWeight: 60,
  orderInRoutine: 1,
  restSeconds: 90,
  progression: ProgressionRule.linear,
);

var _workouts = 0;

/// A finished workout three days ago: [exercise] at [kg] × each of [reps].
Future<void> _finished(AppHarness app, String exercise, double kg, List<int> reps) async {
  final id = 'past-${_workouts++}';
  final start = DateTime.now().subtract(const Duration(days: 3));
  await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0, routineId: 'routine-legs'));
  for (final (i, r) in reps.indexed) {
    await app.sessions.insertSet(SetEntry(
      id: '$id-$i',
      sessionId: id,
      exerciseId: exercise,
      actualReps: r,
      actualWeight: kg,
      setNumber: i + 1,
      loggedAt: start.add(Duration(minutes: i * 3)),
    ));
  }
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
}

void main() {
  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  (int, double) last(SessionExercise e) => (e.sets.last.actualReps, e.sets.last.actualWeight);

  testWidgets("a Beginner's suggestion in use is what Complete set logs, and after Undo it isn't",
      (tester) async {
    final s = await pumpSession(tester,
        prefs: _beginner, beforeStart: (app) => _finished(app, 'seed-back-squat', 100, [5, 5, 5]));
    final c = s.controller;
    final squat = c.exercises.single;
    expect(c.rowValues(squat, c.currentRowOf(squat)).source, PrefillSource.suggested);

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(last(squat), (5, 105.0), reason: 'linear: +5 kg, applied by itself');
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2 · 5 × 105 kg');
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect(squat.sets, hasLength(2));
    expect(last(squat), (5, 105.0), reason: 'the suggested draft, as the dock would');
    lifecycle(tester, comeBack);
    await tester.pump();

    // Undo, during the rest: the countdown follows the row it now shows.
    c.undoSuggestion(squat);
    await tester.pump();
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 3 · 5 × 100 kg');
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect(last(squat), (5, 100.0), reason: "last time's numbers after Undo");
    final stored = await s.app.sessions.getSetsForSession(c.session.id);
    expect([for (final e in stored) e.actualWeight], [105.0, 105.0, 100.0]);
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets("an Intermediate's suggestion is logged from the lock screen only after Use", (tester) async {
    final s = await pumpSession(tester,
        prefs: _intermediate,
        items: [testRoutineItems.single.copyWith(progression: () => ProgressionRule.linear)],
        beforeStart: (app) => _finished(app, 'seed-back-squat', 100, [5, 5, 5]));
    final c = s.controller;
    final squat = c.exercises.single;
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(last(squat), (5, 100.0), reason: 'Use not tapped: last time');
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2 · 5 × 100 kg');
    lifecycle(tester, comeBack);
    await tester.pump();

    await tester.tap(find.text('Use'));
    await tester.pump();
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2 · 5 × 105 kg', reason: 'Use moved the rows still to do');
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect(last(squat), (5, 105.0));
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets(
      'calibration: Complete set logs the weight the last rating found; rating that set moves the next ones as a dock set would',
      (tester) async {
    await FakeClock().run(() async {
      final s = await pumpSession(tester, prefs: _beginner, items: const [_legPress]);
      final c = s.controller;
      final press = c.exercises.single;
      expect(press.progression!.calibrating, isTrue);
      Finder face(String label) => find.descendant(of: find.byType(EffortRow), matching: find.text(label));

      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      expect(last(press), (10, 40.0));
      await tester.tap(face('Easy'));
      await tester.pumpAndSettle();
      expect(press.progression!.calibration!.weightKg, 45);

      lifecycle(tester, leave);
      expect(s.alerts.ongoing!.body, 'Next: Leg Press · Set 2 · 10 × 45 kg');
      s.alerts.tapOngoing(RestActionKind.complete);
      await tester.pump();
      expect(last(press), (10, 45.0), reason: 'the calibrated draft');
      expect(press.sets.last.effort, isNull, reason: 'the lock screen rates nothing');
      lifecycle(tester, comeBack);
      await tester.pumpAndSettle();
      // Unlocked a while later, the rest still counting down: past Undo's
      // 10 s, the effort row still rates the set just done (decisions.md,
      // P7: rate a lock-screen set after unlocking).
      await tester.pump(const Duration(seconds: 20));
      expect(c.undoable, isNull);
      expect(s.rest.isRunning, isTrue);

      // Unrated, it moves nothing: set 3 is where set 1's Easy put it.
      expect(c.rowValues(press, c.currentRowOf(press)).weightKg, 45);
      // The effort row now rates the lock-screen set ("set 2"), and Easy
      // moves set 3 on, as for a set logged on the dock.
      expect(find.text('How did it feel? · set 2'), findsOneWidget);
      await tester.tap(face('Easy'));
      await tester.pumpAndSettle();
      expect(press.sets.last.effort, Effort.easy);
      expect(c.rowValues(press, c.currentRowOf(press)).weightKg, 50);
      lifecycle(tester, leave);
      expect(s.alerts.ongoing!.body, 'Next: Leg Press · Set 3 · 10 × 50 kg');
      s.alerts.tapOngoing(RestActionKind.complete);
      await tester.pump();
      expect(last(press), (10, 50.0));
      lifecycle(tester, comeBack);
      s.rest.skip();
    });
  });

  testWidgets(
      'Replace exercise during a rest: the countdown names the exercise that took over, and Complete set logs it there',
      (tester) async {
    final s = await pumpSession(tester,
        prefs: _intermediate,
        items: const [_legPress, _bench],
        beforeStart: (app) => _finished(app, 'seed-back-squat', 80, [10, 10, 10]));
    final c = s.controller;
    final press = c.exercises.first;
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    lifecycle(tester, leave);
    final before = s.alerts.ongoing!;
    expect(before.body, 'Next: Leg Press · Set 2 · 10 × 40 kg');
    lifecycle(tester, comeBack);
    await tester.pump();

    // After a set: Leg Press closes, Back Squat goes below with the 2 sets
    // left, at its own last time (80 kg), and takes the focus.
    expect(c.switchExercise(press, s.app.library.find('seed-back-squat')!), isNull);
    await tester.pumpAndSettle();
    final squat = c.exercises[1];
    expect((squat.exercise.id, squat.replaces), ('seed-back-squat', _legPress.id));
    expect(identical(c.focusedExercise, squat), isTrue);
    expect(c.nextUpLabel(s.app.settings.unit), 'Back Squat · Set 1 · 10 × 80 kg');
    expect(c.nextUpLoggable, isTrue);

    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 1 · 10 × 80 kg');
    // The countdown posted before the switch names Leg Press set 2: stale.
    s.alerts.tap(RestAction(kind: RestActionKind.complete, target: before.target!, at: DateTime.now()));
    await tester.pump();
    expect(press.sets, hasLength(1));
    expect(squat.sets, isEmpty, reason: 'an older countdown logs nothing');

    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect(squat.sets.single.exerciseId, 'seed-back-squat');
    expect(last(squat), (10, 80.0));
    expect(press.sets, hasLength(1), reason: 'the closed card has nothing to do');
    expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2 · 10 × 80 kg');
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  testWidgets('Replace before its first set, during the rest before it: Complete set logs the new exercise',
      (tester) async {
    final s = await pumpSession(tester, prefs: _intermediate, items: const [_legPress, _bench]);
    final c = s.controller;
    final press = c.exercises.first;
    for (var i = 1; i <= 3; i++) {
      c.logNext(press);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final bench = c.exercises[1];
    expect(identical(c.focusedExercise, bench), isTrue);
    // The rest after the leg press, then Bench Press is switched in place.
    s.rest.start(90, title: 'Leg Press', next: c.nextUpLabel(s.app.settings.unit), completable: c.nextUpLoggable);
    await tester.pump();
    expect(c.switchExercise(bench, s.app.library.find('seed-overhead-press')!), isNull);
    await tester.pumpAndSettle();
    final press2 = c.exercises[1];
    expect((press2.exercise.id, press2.itemId), ('seed-overhead-press', _bench.id));
    expect(identical(c.focusedExercise, press2), isTrue);

    lifecycle(tester, leave);
    final label = c.nextUpLabel(s.app.settings.unit)!;
    expect(label, startsWith('Overhead Press · Set 1 · 5 × '));
    expect(s.alerts.ongoing!.body, 'Next: $label');
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect(press2.sets.single.exerciseId, 'seed-overhead-press');
    expect(press2.sets.single.actualReps, 5);
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  // The merge's review fixes: after a kill, the Complete set kept from the
  // lock screen is replayed once the reopened workout's switched card has
  // its plan (`ActiveSessionController.plansSettled`), and a Beginner's Undo
  // is kept with the tables (`PlanChoice`), so what it logs is what the
  // countdown named.
  group('after a kill', () {
    final now = FakeClock.defaultStart;
    final ends = now.add(const Duration(seconds: 60));
    final tapped = now.subtract(const Duration(seconds: 5));

    /// The prefs a killed app leaves: [next]'s countdown, its Complete set
    /// tapped and kept, and the workout's tables.
    Map<String, Object> left(String next, SessionPlan tables) => {
          ..._beginner,
          RestStore.activeKey: jsonEncode(RestSnapshot(
            sessionId: 'open',
            phase: RestPhase.running,
            totalSeconds: 90,
            endsAt: ends,
            title: 'Rest',
            next: next,
          ).toJson()),
          RestStore.generationKey: 7,
          RestStore.actionQueueKey: [
            jsonEncode(RestAction(
              kind: RestActionKind.complete,
              target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends, next: next),
              at: tapped,
            ).toJson()),
          ],
          SessionLayoutStore.keyFor('open'): jsonEncode(tables.toJson()),
        };

    /// Legs ([_legPress], [_bench]) open since 20 minutes ago, with [sets]
    /// logged; [history] finished three days ago.
    Future<void> Function(Database db) seed(List<SetEntry> sets, List<(String, double, List<int>)> history) =>
        (db) async {
          await RoutineRepository(db).save(testRoutine, const [_legPress, _bench]);
          final repo = SessionRepository(db);
          final past = now.subtract(const Duration(days: 3));
          for (final (i, (exercise, kg, reps)) in history.indexed) {
            await repo.insertSession(WorkoutSession(
                id: 'past-$i', date: past, durationSeconds: 3600, finishedAt: past.add(const Duration(hours: 1))));
            for (final (n, r) in reps.indexed) {
              await repo.insertSet(SetEntry(
                  id: 'past-$i-$n',
                  sessionId: 'past-$i',
                  exerciseId: exercise,
                  actualReps: r,
                  actualWeight: kg,
                  setNumber: n + 1,
                  loggedAt: past.add(Duration(minutes: n))));
            }
          }
          await repo.insertSession(WorkoutSession(
              id: 'open', date: now.subtract(const Duration(minutes: 20)), durationSeconds: 0, routineId: testRoutine.id));
          for (final e in sets) {
            await repo.insertSet(e);
          }
        };

    SetEntry logged(String exercise, int n, int reps, double kg, int minutesAgo) => SetEntry(
        id: 'open-$exercise-$n',
        sessionId: 'open',
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: kg,
        setNumber: n,
        loggedAt: now.subtract(Duration(minutes: minutesAgo)));

    Future<ActiveSessionController> resume(WidgetTester tester, AppHarness app) async {
      unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
      await tester.pumpAndSettle();
      return tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
    }

    testWidgets("a Beginner's Complete set after Replace exercise logs the suggestion of the one that took over, "
        'not the closed card', (tester) async {
      await FakeClock().run(() async {
        // The switched card's plan is read after the workout opens: held
        // back here until the screen is up, so the replay has to wait.
        final plansRead = Completer<void>();
        late _SlowPlans repo;
        // Back Squat at the top of its range last time: 10 × 105 kg next,
        // applied by itself, once its plan is read.
        const next = 'Back Squat · Set 1 · 10 × 105 kg';
        final app = await pumpApp(tester,
            prefs: left(
                next,
                const SessionPlan([
                  PlannedExercise(
                      exerciseId: 'seed-leg-press', itemId: 'item-leg-press', rows: [SetType.normal], restSeconds: 90),
                  PlannedExercise(
                      exerciseId: 'seed-back-squat',
                      replaces: 'item-leg-press',
                      rows: [SetType.normal, SetType.normal],
                      restSeconds: 90),
                  PlannedExercise(
                      exerciseId: 'seed-bench-press',
                      itemId: 'item-bench',
                      rows: [SetType.normal, SetType.normal, SetType.normal],
                      restSeconds: 90),
                ])),
            seed: seed([
              logged('seed-leg-press', 1, 12, 40, 4)
            ], [
              ('seed-leg-press', 40, [12, 12, 12]),
              ('seed-back-squat', 100, [12, 12, 12]),
            ]),
            sessionRepository: (db) => repo = _SlowPlans(db, plansRead.future));
        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
        SessionExercise of(String id) => c.exercises.firstWhere((e) => e.exercise.id == id);
        final squat = of('seed-back-squat');
        expect(repo.held, isTrue, reason: "the squat's plan is still being read");
        expect(squat.sets, isEmpty, reason: 'the kept tap waits for it');
        plansRead.complete();
        await tester.pumpAndSettle();
        expect([for (final e in squat.sets) (e.setNumber, e.actualReps, e.actualWeight, e.loggedAt)],
            [(1, 10, 105.0, tapped)], reason: 'the set the countdown named');
        expect(of('seed-leg-press').sets, hasLength(1));
        expect(of('seed-leg-press').rowCount, 1, reason: 'the closed card got no rows back from its plan');
        expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);
        tester
            .element(find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scaffold)).first)
            .read<RestTimerController>()
            .skip();
      });
    });

    testWidgets("a Beginner's Undo is kept: the Complete set logs last time's weight, not the suggestion",
        (tester) async {
      await FakeClock().run(() async {
        // The leg press done; bench at 60 × 5 last time, linear: 62.5
        // applied, then Undo after set 1 (at 62.5): set 2 is last time's
        // 60, set 1's 62.5 not carried.
        const next = 'Barbell Bench Press · Set 2 · 5 × 60 kg';
        final app = await pumpApp(tester,
            prefs: left(
                next,
                const SessionPlan([
                  PlannedExercise(
                      exerciseId: 'seed-leg-press',
                      itemId: 'item-leg-press',
                      rows: [SetType.normal, SetType.normal, SetType.normal],
                      restSeconds: 90),
                  PlannedExercise(
                      exerciseId: 'seed-bench-press',
                      itemId: 'item-bench',
                      rows: [SetType.normal, SetType.normal, SetType.normal],
                      restSeconds: 90,
                      // Undo after the workout's 4th set (bench set 1).
                      choice: PlanChoice(applied: false, logsBefore: 4)),
                ])),
            seed: seed([
              for (var n = 1; n <= 3; n++) logged('seed-leg-press', n, 12, 40, 12 - 2 * n),
              logged('seed-bench-press', 1, 5, 62.5, 3),
            ], [
              ('seed-bench-press', 60, [5, 5, 5]),
            ]));
        final c = await resume(tester, app);
        final bench = c.exercises.firstWhere((e) => e.exercise.id == 'seed-bench-press');
        expect(bench.progression!.applied, isFalse, reason: 'Undo, as the lifter left it');
        expect([for (final e in bench.sets) (e.setNumber, e.actualReps, e.actualWeight)], [(1, 5, 62.5), (2, 5, 60.0)]);
        tester
            .element(find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scaffold)).first)
            .read<RestTimerController>()
            .skip();
      });
    });
  });
}

/// Holds back the history read of the plan of the exercise switched in
/// (Back Squat's alone), as a slow phone would: [held] while it waits.
class _SlowPlans extends SessionRepository {
  _SlowPlans(super.db, this._gate);

  final Future<void> _gate;
  bool held = false;

  @override
  Future<Map<String, List<SetEntry>>> recentSetsFor(Set<String> exerciseIds,
      {int maxSessions = 6, String? routineId, Set<String> skipRoutines = const {}}) async {
    if (exerciseIds.length == 1 && exerciseIds.single == 'seed-back-squat') {
      held = true;
      await _gate;
      held = false;
    }
    return super.recentSetsFor(exerciseIds,
        maxSessions: maxSessions, routineId: routineId, skipRoutines: skipRoutines);
  }
}
