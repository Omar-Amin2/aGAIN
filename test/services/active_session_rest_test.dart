import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/rest_plan.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/rest_resolver.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/session_layout_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart' show FakeClock, FlakySessionRepository;

/// Rest in the workout (roadmap §3.9, tests §3.17): the resolver through
/// the controller, the workout's own rest plan, "Keep", and saving rest
/// back to the routine.
void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;
  late RestStore rests;
  final routine = Routine(id: 'r1', name: 'Push', createdAt: DateTime(2026));

  /// Squat 4 × 5: 2:00 after each set, 3:00 after set 3, → Next 2:30, with
  /// 2 warm-ups.
  const squat = RoutineExercise(
    id: 'i1',
    routineId: 'r1',
    exerciseId: 'seed-back-squat',
    targetSets: 4,
    targetReps: 5,
    targetWeight: 100,
    orderInRoutine: 0,
    restSeconds: 120,
    setRestOverrides: [null, null, 180],
    nextRestSeconds: 150,
    warmupSets: 2,
  );

  /// Curls 3 × 12 at 1:00.
  const curls = RoutineExercise(
    id: 'i2',
    routineId: 'r1',
    exerciseId: 'seed-bicep-curl',
    targetSets: 3,
    targetReps: 12,
    targetWeight: 12,
    orderInRoutine: 1,
    restSeconds: 60,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    rests = RestStore(await SharedPreferences.getInstance());
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await RoutineRepository(helper.db).save(routine, const [squat, curls]);
  });

  tearDown(() => helper.close());

  RestSettings Function() settingsOf({bool timers = true, int warmup = 60, int? beforeNext}) =>
      () => RestSettings(
            timersEnabled: timers,
            warmupSeconds: warmup,
            beforeNextSeconds: beforeNext,
            restFor: (e) => e != null && e.isBigLift ? 120 : 75,
          );

  Future<ActiveSessionController> start({
    List<RoutineExercise> items = const [squat, curls],
    RestSettings Function()? settings,
  }) =>
      ActiveSessionController.start(
        repo: repo,
        routine: routine,
        items: items,
        library: library,
        restFor: (e) => e.isBigLift ? 120 : 75,
        restSettings: settings ?? settingsOf(),
        rests: rests,
      );

  /// Logs [e]'s current row; returns the rest it starts (seconds, rule).
  Future<(int, RestSource)> log(ActiveSessionController c, SessionExercise e, {Exercise? exercise}) async {
    final preview = c.previewRest(e, exercise: exercise);
    final row = c.currentRowOf(e, exercise: exercise);
    final after = c.restAfter(e, row, exercise: exercise);
    final outcome = c.logNext(e, exercise: exercise)!;
    expect(await outcome.saved, isNull);
    final d = outcome.decision!;
    expect(after, d, reason: 'restAfter is what logging does');
    if (row.side == null) expect(preview, d, reason: 'previewRest is what logging does');
    return (d.seconds, d.source);
  }

  test("the routine's per-set plan, the last set of an exercise, the last set of the workout", () async {
    final c = await start();
    final (sq, cu) = (c.exercises[0], c.exercises[1]);
    expect(await log(c, sq), (60, RestSource.warmup), reason: 'W1: min(60, 2:00)');
    expect(await log(c, sq), (60, RestSource.warmup));
    expect(await log(c, sq), (120, RestSource.exerciseDefault), reason: 'set 1');
    expect(await log(c, sq), (120, RestSource.exerciseDefault), reason: 'set 2');
    expect(await log(c, sq), (180, RestSource.setOverride), reason: 'set 3: the per-set value');
    expect(await log(c, sq), (150, RestSource.beforeNext), reason: 'set 4: → Next');
    expect(identical(c.focus, cu), isTrue, reason: 'on to the curls');
    expect(await log(c, sq), (150, RestSource.beforeNext), reason: 'an extra set rests as → Next');
    expect(await log(c, cu), (60, RestSource.exerciseDefault));
    expect(await log(c, cu), (60, RestSource.exerciseDefault));
    expect(c.workoutComplete, isFalse);
    expect(await log(c, cu), (0, RestSource.workoutComplete), reason: 'no rest after the final set');
    expect(c.workoutComplete, isTrue);
  });

  test("Settings' before-next rest and the global switch apply when nothing more specific does", () async {
    final noNext = squat.copyWith(nextRestSeconds: () => null, warmupSets: 0, targetSets: 1);
    final c = await start(items: [noNext, curls], settings: settingsOf(beforeNext: 45));
    expect(await log(c, c.exercises.first), (45, RestSource.beforeNext));

    final off = await start(settings: settingsOf(timers: false));
    final outcome = off.logNext(off.exercises.first)!;
    expect(outcome.decision!.source, RestSource.timersOff);
    expect(outcome.restSeconds, isNull);
  });

  test('a freeform or added exercise rests by restFor (rule 8)', () async {
    final c = await ActiveSessionController.start(
      repo: repo,
      library: library,
      restFor: (e) => e.isBigLift ? 120 : 75,
      restSettings: settingsOf(),
    );
    c
      ..addExercise(library['seed-back-squat']!)
      ..addExercise(library['seed-bicep-curl']!);
    expect(await log(c, c.exercises[0]), (120, RestSource.exerciseDefault));
    expect(await log(c, c.exercises[1]), (75, RestSource.exerciseDefault));
    for (var i = 0; i < 4; i++) {
      await log(c, c.exercises[1]);
    }
    expect(c.workoutComplete, isFalse, reason: 'a freeform workout is never done');
    expect(c.allRowsLogged, isFalse, reason: "the squat's sets 2 and 3");
  });

  group("Repeat workout: the repeated workout's sets are its plan (F164)", () {
    Future<ActiveSessionController> repeat({SessionLayoutStore? layouts}) {
      final past = DateTime(2026, 9, 28, 18);
      SetEntry set(String exerciseId, int n, {SetType type = SetType.normal}) => SetEntry(
          id: '$exerciseId-$n', sessionId: 'past', exerciseId: exerciseId, actualReps: 5, actualWeight: 60,
          setNumber: n, setType: type, loggedAt: past);
      return ActiveSessionController.start(
        repo: repo,
        freeExercises: const ['seed-back-squat', 'seed-bicep-curl'],
        library: library,
        previous: PreviousPerformance(routine: {
          'seed-back-squat': [set('seed-back-squat', 1, type: SetType.warmup), set('seed-back-squat', 2)],
          'seed-bicep-curl': [set('seed-bicep-curl', 1), set('seed-bicep-curl', 2)],
        }),
        restFor: (e) => e.isBigLift ? 120 : 75,
        restSettings: settingsOf(),
        layouts: layouts,
      );
    }

    test('it ends as a routine does: no rest after the final set, a warm-up skipped holding nothing up', () async {
      final c = await repeat();
      final (sq, cu) = (c.exercises[0], c.exercises[1]);
      expect(sq.plannedAtStart && cu.plannedAtStart, isTrue);
      c.focusRow(sq, (setNumber: 2, side: null)); // the warm-up skipped
      await log(c, sq);
      await log(c, cu);
      expect(c.workoutComplete, isFalse);
      expect(await log(c, cu), (0, RestSource.workoutComplete), reason: 'no rest after the final set');
      expect(c.workoutComplete, isTrue);

      // An exercise added afterwards turns it off again.
      c.addExercise(library['seed-leg-press']!);
      expect(c.workoutComplete, isFalse);
      expect(c.exercises.last.plannedAtStart, isFalse);
    });

    test('a workout reopened keeps its cards planned', () async {
      final layouts = SessionLayoutStore(await SharedPreferences.getInstance());
      final c = await repeat(layouts: layouts);
      await Future<void>.delayed(Duration.zero);
      final layout = layouts.load(c.session.id);
      expect([for (final p in layout!.exercises) p.plannedAtStart], [true, true]);
      expect(SessionPlan.fromJson(layout.toJson())!.exercises.first.plannedAtStart, isTrue);
      final back = ActiveSessionController.resume(
          repo: repo, session: c.session, sets: const [], library: library, layout: layout);
      expect([for (final e in back.exercises) e.plannedAtStart], [true, true]);
    });
  });

  test('the first side of a single-side set rests none; the second side rests as the set', () async {
    final c = await start(items: [squat.copyWith(warmupSets: 0)]);
    final e = c.exercises.single;
    final sided = e.exercise.withDetails(isUnilateral: true, weakerSide: Side.left);
    expect(c.previewRest(e, exercise: sided).seconds, 120, reason: 'the chip shows the rest after both sides');
    expect(await log(c, e, exercise: sided), (0, RestSource.firstSide));
    expect(await log(c, e, exercise: sided), (120, RestSource.exerciseDefault));
  });

  test('H8: a drop row planned next starts no rest; logging the drop starts the parent set\'s rest again', () async {
    final c = await start(items: [squat.copyWith(warmupSets: 0), curls]);
    final e = c.exercises.first;
    await c.setSetType(e, 4, SetType.drop); // 1 2 3 D
    c.addSet(e); // 1 2 3 D 4
    c.focusRow(e, (setNumber: 1, side: null));
    expect(await log(c, e), (120, RestSource.exerciseDefault));
    expect(await log(c, e), (120, RestSource.exerciseDefault));
    expect(await log(c, e), (0, RestSource.dropNext), reason: 'set 3, a drop set next');
    expect(e.typeOf(4), SetType.drop);
    expect(await log(c, e), (180, RestSource.setOverride), reason: "the drop: set 3's 3:00, again");
    expect(await log(c, e), (150, RestSource.beforeNext));
  });

  test('turning the current row into a drop set skips the rest under way', () async {
    final c = await start(items: [squat.copyWith(warmupSets: 0)]);
    final e = c.exercises.single;
    await log(c, e);
    expect(c.typeChangeSkipsRest(e, 2, SetType.drop), isTrue, reason: 'row 2 is current');
    expect(c.typeChangeSkipsRest(e, 3, SetType.drop), isFalse, reason: 'not the current row');
    expect(c.typeChangeSkipsRest(e, 2, SetType.warmup), isFalse);
    expect(c.typeChangeSkipsRest(e, 1, SetType.drop), isFalse, reason: 'logged already');
  });

  test('an exercise added after everything else was done makes the workout not done again', () async {
    final c = await start(items: [squat.copyWith(warmupSets: 0, targetSets: 1)]);
    await log(c, c.exercises.single);
    expect(c.workoutComplete, isTrue);
    c.addExercise(library['seed-leg-press']!);
    expect(c.workoutComplete, isFalse);
    expect(c.previewRest(c.exercises.last).source, RestSource.exerciseDefault);
  });

  test('nextUpLabel names the focused row and the values it would log', () async {
    final c = await start(items: [squat.copyWith(warmupSets: 0), curls]);
    expect(c.nextUpLabel(WeightUnit.kg), 'Back Squat · Set 1 · 5 × 100 kg');
    for (var i = 0; i < 4; i++) {
      await log(c, c.exercises.first);
    }
    expect(c.nextUpLabel(WeightUnit.kg), 'Dumbbell Bicep Curl · Set 1 · 12 × 12 kg');
  });

  group("the workout's own rest plan", () {
    test('edits apply to this workout and become rest changes for the routine', () async {
      final c = await start(items: [squat.copyWith(warmupSets: 0), curls]);
      final (sq, cu) = (c.exercises[0], c.exercises[1]);
      expect(c.restChanges, isEmpty);

      c
        ..setSetRest(sq, 2, 100)
        ..setNextRest(sq, 200);
      expect(await log(c, sq), (120, RestSource.exerciseDefault));
      expect(await log(c, sq), (100, RestSource.setOverride), reason: "this workout's value after set 2");
      expect(c.restChanges.single.itemId, 'i1');
      expect(c.restChanges.single.session, const RestPlan(defaultSeconds: 120, overrides: [null, 100, 180], nextSeconds: 200));

      // Back to what the routine says: no change to offer.
      c
        ..setSetRest(sq, 2, null)
        ..setNextRest(sq, 150);
      expect(c.restChanges, isEmpty);
      c.setRest(cu, 90);
      expect(c.restChanges.map((r) => r.itemId), ['i2']);
    });

    test('±15 without Keep changes nothing; Keep writes the field that produced the rest', () async {
      final c = await start(items: [squat, curls]);
      final sq = c.exercises.first;
      final timer = RestTimerController();
      addTearDown(timer.dispose);
      FakeClock().run(() {
        final d = c.previewRest(sq);
        timer.start(d.seconds, decision: d, subject: sq);
        timer
          ..adjust(15)
          ..adjust(15);
      });
      expect(c.restChanges, isEmpty, reason: 'an adjusted rest is this rest only');
      expect(c.warmupRestEdit, isNull);

      expect(c.keepAdjusted(sq, timer.decision!, timer.totalSeconds), 'Warm-up rest is 1:30 for this workout.');
      expect(c.warmupRestEdit, 90);
      expect(c.previewRest(sq).seconds, 90, reason: 'min(1:30, 2:00)');

      expect(c.keepAdjusted(sq, const RestDecision(165, RestSource.setOverride, setIndex: 3), 165),
          'Back Squat rest after set 3 is 2:45 for this workout.');
      expect(sq.rest.overrideFor(3), 165);
      expect(c.keepAdjusted(sq, const RestDecision(105, RestSource.exerciseDefault, setIndex: 1), 105),
          'Back Squat rest is 1:45 for this workout.');
      expect(sq.rest.defaultSeconds, 105);
      expect(c.keepAdjusted(sq, const RestDecision(135, RestSource.beforeNext, setIndex: 4), 135),
          'Back Squat rest before the next exercise is 2:15 for this workout.');
      expect(sq.rest.nextSeconds, 135);
      expect(c.keepAdjusted(sq, const RestDecision.none(RestSource.workoutComplete), 60), isNull);
      expect(c.restChanges.single.session,
          const RestPlan(defaultSeconds: 105, overrides: [null, null, 165], nextSeconds: 135));
    });

    test('kept in prefs, it survives the app being killed and comes back on resume', () async {
      final c = await start();
      final sq = c.exercises.first;
      await log(c, sq);
      c
        ..setSetRest(sq, 2, 100)
        ..setWarmupRest(45)
        ..setRest(c.exercises[1], 90);
      await Future<void>.delayed(Duration.zero);
      final saved = rests.loadSessionPlan(c.session.id)!;
      expect(saved.warmupSeconds, 45);
      expect(saved.plans.keys, {'item:i1', 'item:i2'});

      final resumed = ActiveSessionController.resume(
        repo: repo,
        session: (await repo.getSession(c.session.id))!,
        sets: await repo.getAllSets(),
        routine: routine,
        items: const [squat, curls],
        library: library,
        restSettings: settingsOf(),
        restPlan: rests.loadSessionPlan(c.session.id),
        rests: rests,
      );
      expect(resumed.exercises.first.rest.overrideFor(2), 100);
      expect(resumed.exercises[1].restSeconds, 90);
      expect(resumed.warmupRestEdit, 45);
      expect(resumed.previewRest(resumed.exercises.first).seconds, 45, reason: 'W2 rests the edited 0:45');

      expect(await resumed.finish(), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(rests.loadSessionPlan(c.session.id), isNull, reason: 'cleared at the finish');
    });

    test('discarding clears it too', () async {
      final c = await start();
      c.setRest(c.exercises.first, 90);
      await Future<void>.delayed(Duration.zero);
      expect(rests.loadSessionPlan(c.session.id), isNotNull);
      await c.discard();
      await Future<void>.delayed(Duration.zero);
      expect(rests.loadSessionPlan(c.session.id), isNull);
    });
  });

  group('saving rest back to the routine', () {
    test('ticked by default, applied by item id with per-set values and → Next', () async {
      final store = RoutineStore(RoutineRepository(helper.db));
      await store.load();
      final c = await start(items: [squat.copyWith(warmupSets: 0), curls]);
      final sq = c.exercises.first;
      for (var i = 0; i < 4; i++) {
        await log(c, sq);
      }
      c
        ..setSetRest(sq, 2, 100)
        ..setNextRest(sq, 200);
      final changes = RoutineChangeSet.compute(
        routine: routine,
        items: store.itemsFor('r1'),
        sets: await repo.getAllSets(),
        plan: c.finalPlan,
        restFor: (_) => 90,
      );
      final rest = changes.changes.singleWhere((ch) => ch.kind == RoutineChangeKind.rest);
      expect(rest.explicit, isTrue);
      expect(changes.defaultSelection, contains(rest.id));

      expect(await changes.save(store, {rest.id}), isNull);
      final saved = store.itemsFor('r1').firstWhere((i) => i.id == 'i1');
      expect(saved.rest, const RestPlan(defaultSeconds: 120, overrides: [null, 100, 180], nextSeconds: 200));
      expect(store.itemsFor('r1').map((i) => i.id), ['i1', 'i2'], reason: 'stable ids');
    });

    test("an exercise added in the workout is never written back; a routine edited meanwhile gets the note", () async {
      final store = RoutineStore(RoutineRepository(helper.db));
      await store.load();
      final c = await start(items: [squat.copyWith(warmupSets: 0), curls]);
      c.addExercise(library['seed-leg-press']!);
      final press = c.exercises.last;
      c.setRest(press, 200);
      expect(c.restChanges, isEmpty);
      final sq = c.exercises.first;
      await log(c, sq);
      c.setRest(sq, 75);

      final changes = RoutineChangeSet.compute(
        routine: routine,
        items: store.itemsFor('r1'),
        sets: await repo.getAllSets(),
        plan: c.finalPlan,
        restFor: (_) => 90,
      );
      final rest = changes.changes.singleWhere((ch) => ch.kind == RoutineChangeKind.rest);
      // The squat was taken out of the routine in the builder meanwhile.
      await store.save(routine, [curls]);
      expect(await changes.save(store, {rest.id}), RoutineChangeSet.restNotSaved);
      expect(store.itemsFor('r1').single.restSeconds, 60);

      await store.delete('r1');
      expect(await changes.save(store, {rest.id}), RoutineChangeSet.restNotSaved,
          reason: 'a deleted routine: only rest was ticked');
    });
  });

  test('a failed write still reports the decision it was logged under', () async {
    final c = await start(items: [squat.copyWith(warmupSets: 0)]);
    repo.failInsert = true;
    final outcome = withClock(Clock.fixed(DateTime(2026, 1, 5, 18)), () => c.logNext(c.exercises.single)!);
    expect(outcome.decision!.seconds, 120);
    expect(outcome.entry!.loggedAt, DateTime(2026, 1, 5, 18), reason: 'rest is timed from the tap');
    expect(await outcome.saved, isNotNull);
    expect(c.exercises.single.sets, isEmpty);
  });
}
