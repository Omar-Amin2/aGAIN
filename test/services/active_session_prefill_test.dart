import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart' show FlakySessionRepository;

void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;
  final routine = Routine(id: 'r1', name: 'Legs', createdAt: DateTime(2026));
  const squatItem = RoutineExercise(
    id: 'i1',
    routineId: 'r1',
    exerciseId: 'seed-back-squat',
    targetSets: 3,
    targetReps: 5,
    targetWeight: 100,
    orderInRoutine: 0,
    restSeconds: 150,
  );
  final warmedUp = squatItem.copyWith(warmupSets: 2);

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  tearDown(() => helper.close());

  /// A finished workout on 2026-09-[day] with [sets] of [exercise] as
  /// `(type, kg, reps)`, one set number each.
  Future<void> finished(
    String id,
    int day,
    List<(SetType, double, int)> sets, {
    String? routineId,
    String exercise = 'seed-back-squat',
  }) async {
    final date = DateTime(2026, 9, day, 18);
    await repo.insertSession(
      WorkoutSession(
        id: id,
        date: date,
        durationSeconds: 3600,
        routineId: routineId,
        finishedAt: date.add(const Duration(hours: 1)),
      ),
    );
    for (var i = 0; i < sets.length; i++) {
      final (type, kg, reps) = sets[i];
      await repo.insertSet(
        SetEntry(
          id: '$id-$i',
          sessionId: id,
          exerciseId: exercise,
          actualReps: reps,
          actualWeight: kg,
          setNumber: i + 1,
          setType: type,
          loggedAt: date.add(Duration(minutes: i)),
        ),
      );
    }
  }

  Future<ActiveSessionController> start({
    RoutineExercise item = squatItem,
    PreviousLookup? lookup,
  }) async {
    final previous = await PreviousPerformance.load(
      repo,
      exerciseIds: {item.exerciseId},
      routineId: routine.id,
    );
    return ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: [item],
      library: library,
      previous: previous,
      lookupPrevious: lookup,
    );
  }

  /// Logs [e]'s draft and waits for the write; returns the rest it started.
  Future<int?> logNext(ActiveSessionController c, SessionExercise e) async {
    final outcome = c.logNext(e)!;
    expect(await outcome.saved, isNull);
    return outcome.restSeconds;
  }

  (int, double, PrefillSource) draftOf(SessionExercise e) =>
      (e.draftReps, e.draftWeight, e.draftSource);

  test('drafts start from this routine\'s last workout and carry today\'s change', () async {
    await finished('last', 1, [
      (SetType.normal, 105, 5),
      (SetType.normal, 105, 5),
      (SetType.normal, 105, 4),
    ], routineId: 'r1');
    await finished('newer-freeform', 3, [(SetType.normal, 60, 12)]);
    final c = await start();
    final squat = c.exercises.single;
    expect(draftOf(squat), (5, 105.0, PrefillSource.previous), reason: 'the routine beats newer');

    c.updateDraft(squat, weight: 107.5);
    expect(draftOf(squat), (5, 107.5, PrefillSource.userEdit));
    await logNext(c, squat);
    expect(squat.draftDirty, isFalse, reason: 'logging clears the edit');
    expect(draftOf(squat), (5, 107.5, PrefillSource.previousPlusDelta));
    await logNext(c, squat);
    expect(draftOf(squat), (
      4,
      107.5,
      PrefillSource.previousPlusDelta,
    ), reason: 'last time\'s reps');
    await logNext(c, squat);
    expect(draftOf(squat), (4, 107.5, PrefillSource.today), reason: 'an extra set repeats today');
  });

  test('planned warm-ups are ramped, logged as warm-ups and left out of the counts', () async {
    final c = await start(item: warmedUp);
    final squat = c.exercises.single;
    expect(squat.plan, [
      SetType.warmup,
      SetType.warmup,
      SetType.normal,
      SetType.normal,
      SetType.normal,
    ]);
    expect(draftOf(squat), (10, 40.0, PrefillSource.warmupRamp), reason: '40% of 100 kg');
    expect([for (var n = 1; n <= 5; n++) squat.labelFor(n)], ['W', 'W', '1', '2', '3']);

    expect(await logNext(c, squat), RestLimits.warmup, reason: 'warm-up rest, under the 2:30');
    expect(draftOf(squat), (3, 80.0, PrefillSource.warmupRamp), reason: '80% of 100 kg');
    await logNext(c, squat);
    expect(draftOf(squat), (5, 100.0, PrefillSource.target));
    expect(
      (squat.completedSets, c.totalSets, c.totalVolume),
      (0, 0, 0.0),
      reason: 'warm-ups count toward nothing',
    );

    expect(await logNext(c, squat), 150, reason: 'the exercise\'s own rest after a working set');
    expect((squat.completedSets, c.totalSets, c.totalVolume), (1, 1, 500.0));
    expect(squat.targetMet, isFalse, reason: '1 of 3 working sets');
    expect(
      [for (final s in await repo.getAllSets()) s.setType],
      [SetType.warmup, SetType.warmup, SetType.normal],
    );
  });

  test('next time, warm-ups line up with warm-ups and working sets with working sets', () async {
    await finished('last', 1, [
      (SetType.warmup, 45, 8),
      (SetType.warmup, 85, 3),
      (SetType.normal, 110, 5),
    ], routineId: 'r1');
    final c = await start(item: warmedUp);
    final squat = c.exercises.single;
    expect(draftOf(squat), (8, 45.0, PrefillSource.previous));
    await logNext(c, squat);
    await logNext(c, squat);
    expect(draftOf(squat), (5, 110.0, PrefillSource.previous), reason: 'working set 1 last time');
  });

  test('an exercise added mid-workout fills in last time once it is read', () async {
    await finished('curls', 2, [
      (SetType.warmup, 6, 12),
      (SetType.normal, 12, 10),
      (SetType.normal, 12, 9),
    ], exercise: 'seed-bicep-curl');
    final reading = Completer<void>();
    final c = await start(
      lookup: (ids) async {
        await reading.future;
        return PreviousPerformance.load(repo, exerciseIds: ids);
      },
    );
    var notified = 0;
    c.addListener(() => notified++);

    c.addExercise(library['seed-bicep-curl']!);
    final curl = c.exercises.last;
    expect(draftOf(curl), (10, 0.0, PrefillSource.defaults), reason: 'nothing known yet');

    reading.complete();
    await pumpEventQueue();
    expect(curl.previous!.sessionId, 'curls');
    expect(curl.plan, [
      SetType.warmup,
      SetType.normal,
      SetType.normal,
    ], reason: 'last time\'s sets');
    expect(draftOf(curl), (12, 6.0, PrefillSource.previous));
    expect(notified, 2, reason: 'once when added, once when last time arrives');
  });

  test('a draft edited before last time arrives is kept', () async {
    await finished('curls', 2, [(SetType.normal, 12, 10)], exercise: 'seed-bicep-curl');
    final reading = Completer<void>();
    final c = await start(
      lookup: (ids) async {
        await reading.future;
        return PreviousPerformance.load(repo, exerciseIds: ids);
      },
    );
    c.addExercise(library['seed-bicep-curl']!);
    final curl = c.exercises.last;
    c.updateDraft(curl, weight: 14);

    reading.complete();
    await pumpEventQueue();
    expect(curl.lastAnywhere!.actualWeight, 12);
    expect(draftOf(curl), (10, 14.0, PrefillSource.userEdit));
  });

  test('a lookup that fails or finishes after the screen closed changes nothing', () async {
    final failing = await start(lookup: (_) => Future.error(StateError('disk')));
    failing.addExercise(library['seed-bicep-curl']!);
    await pumpEventQueue();
    expect(draftOf(failing.exercises.last), (10, 0.0, PrefillSource.defaults));

    final reading = Completer<PreviousPerformance>();
    final closed = await start(lookup: (_) => reading.future);
    closed.addExercise(library['seed-bicep-curl']!);
    closed.dispose();
    reading.complete(PreviousPerformance.empty);
    await pumpEventQueue(); // A notify after dispose would throw here.
  });

  test('deleting a set takes its planned row with it', () async {
    final c = await start(item: warmedUp);
    final squat = c.exercises.single;
    await logNext(c, squat);
    await logNext(c, squat);
    await c.deleteSet(squat, 1);
    expect(squat.plan, [SetType.warmup, SetType.normal, SetType.normal, SetType.normal]);
    final next = squat.nextSetSlot(unilateral: false);
    expect((next.setNumber, next.type, next.ordinal), (2, SetType.normal, 1));
    expect(draftOf(squat), (5, 100.0, PrefillSource.target));
  });

  test('a failed insert puts the set\'s values back in the draft', () async {
    final c = await start(item: warmedUp);
    final squat = c.exercises.single;
    repo.failInsert = true;
    expect(await c.logNext(squat)!.saved, isNotNull);
    expect(squat.sets, isEmpty);
    expect(draftOf(squat).$1, 10);
    expect(squat.draftWeight, 40, reason: 'ready to try warm-up 1 again');
    expect(squat.nextSetSlot(unilateral: false).type, SetType.warmup);
  });

  test('a drop set counts toward volume but not the target', () async {
    final c = await start();
    final squat = c.exercises.single;
    squat.plan
      ..clear()
      ..addAll([SetType.normal, SetType.drop]);
    await logNext(c, squat);
    c.updateDraft(squat, weight: 80, reps: 8);
    await logNext(c, squat);
    expect(squat.sets.map((s) => s.setType), [SetType.normal, SetType.drop]);
    expect((squat.completedSets, c.totalSets, c.totalVolume), (1, 2, 500.0 + 640.0));
    expect(squat.labelFor(2), 'D');
  });

  test('a resumed workout carries on from its logged warm-ups', () async {
    final c = await start(item: warmedUp);
    await logNext(c, c.exercises.single);
    final history = HistoryStore(repo);
    await history.load();
    final open = history.inProgress.single;

    final resumed = ActiveSessionController.resume(
      repo: repo,
      session: open,
      sets: history.setsFor(open.id),
      routine: routine,
      items: [warmedUp],
      library: library,
      previous: await PreviousPerformance.load(
        repo,
        exerciseIds: {'seed-back-squat'},
        routineId: 'r1',
      ),
    );
    final squat = resumed.exercises.single;
    expect(squat.sets.single.setType, SetType.warmup);
    expect(squat.previous, isNull, reason: 'the open workout is not its own last time');
    expect(draftOf(squat), (3, 80.0, PrefillSource.warmupRamp), reason: 'warm-up 2 next');
  });

  test('target mode and pounds reach the drafts', () async {
    await finished('last', 1, [(SetType.normal, 120, 3)], routineId: 'r1');
    final c = await ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: [warmedUp],
      library: library,
      previous: await PreviousPerformance.load(
        repo,
        exerciseIds: {'seed-back-squat'},
        routineId: 'r1',
      ),
      prefillFrom: PrefillFrom.routineTarget,
      unit: WeightUnit.lb,
    );
    final squat = c.exercises.single;
    // 40% of the 100 kg target is 88.2 lb: 90 lb.
    expect(WeightUnit.lb.fromKg(squat.draftWeight), closeTo(90, 0.001));
    await logNext(c, squat);
    await logNext(c, squat);
    expect(draftOf(squat), (5, 100.0, PrefillSource.target), reason: 'the target, not last time');
  });
}
