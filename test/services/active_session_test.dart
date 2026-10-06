import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';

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

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  tearDown(() => helper.close());

  Future<ActiveSessionController> start() => ActiveSessionController.start(
        repo: repo,
        routine: routine,
        items: const [squatItem],
        library: library,
      );

  /// Logs [e]'s draft and waits for the write. [unilateral] and [weaker]
  /// edit the exercise as the details sheet would mid-workout.
  Future<void> logNext(ActiveSessionController c, SessionExercise e,
      {bool unilateral = false, Side? weaker}) async {
    final outcome = c.logNext(e,
        exercise: e.exercise
            .withDetails(notes: e.exercise.notes, isUnilateral: unilateral, weakerSide: weaker));
    expect(outcome, isNotNull);
    expect(await outcome!.saved, isNull);
  }

  Future<List<double?>> storedRpes() async =>
      [for (final s in await repo.getAllSets()) s.rpe];

  test('logs pre-filled sets, validates input, renumbers on delete', () async {
    final c = await start();
    final squat = c.exercises.single;
    expect(squat.draftReps, 5);
    expect(squat.draftWeight, 100);
    expect(squat.restSeconds, 150, reason: 'rest comes from the routine item');

    await logNext(c, squat);
    c.updateDraft(squat, reps: 4);
    await logNext(c, squat);
    // Rated right after set 2, as the help text says.
    expect(await c.rateLastSet(squat, 9), isNull);
    await logNext(c, squat);
    expect(squat.targetMet, isTrue);
    expect(squat.sets.map((s) => s.setNumber), [1, 2, 3]);
    expect(squat.sets[1].rpe, 9);
    expect(squat.sets[2].rpe, isNull, reason: 'RPE is per set');
    expect(await storedRpes(), [null, 9, null]);

    c.updateDraft(squat, weight: -10);
    final invalid = c.logNext(squat)!;
    expect(invalid.entry, isNull);
    expect(await invalid.saved, isNotNull);
    expect(squat.sets, hasLength(3));

    await c.deleteSet(squat, 1);
    final stored = await repo.getAllSets();
    expect(stored.map((s) => s.setNumber).toList()..sort(), [1, 2]);

    expect(await c.finish(), isTrue);
    final session = (await repo.getSessions()).single;
    expect(session.routineId, 'r1');
    expect(session.isFinished, isTrue);
  });

  test('single-side sets alternate sides, starting with the weaker one', () async {
    final c = await start();
    final e = c.exercises.single;
    // Weaker side right: right then left make one set.
    await logNext(c, e, unilateral: true, weaker: Side.right);
    expect(e.sets.single.side, Side.right);
    expect(e.completedSets, 0, reason: 'half a set until both sides are done');
    await logNext(c, e, unilateral: true, weaker: Side.right);
    expect(e.sets.map((s) => (s.setNumber, s.side)), [(1, Side.right), (1, Side.left)]);
    expect(e.completedSets, 1);
    await logNext(c, e, unilateral: true, weaker: Side.right);
    expect(e.sets.last.setNumber, 2);
    expect(e.sets.last.side, Side.right);

    // Deleting set 1 removes both sides and renumbers set 2 -> 1.
    await c.deleteSet(e, 1);
    expect(e.sets.map((s) => (s.setNumber, s.side)), [(1, Side.right)]);
  });

  test('finishing with no sets discards the session', () async {
    final c = await start();
    expect(await c.finish(), isFalse);
    expect(await repo.getSessions(), isEmpty);
  });

  test('an interrupted workout can be resumed from the history store', () async {
    final c = await start();
    await logNext(c, c.exercises.single);
    // App closed here: no finish().
    final history = HistoryStore(repo);
    await history.load();
    expect(history.sessions, isEmpty, reason: 'unfinished workouts are not history');
    final open = history.inProgress.single;

    final resumed = ActiveSessionController.resume(
      repo: repo,
      session: open,
      sets: history.setsFor(open.id),
      routine: routine,
      items: const [squatItem],
      library: library,
    );
    final squat = resumed.exercises.single;
    expect(squat.sets, hasLength(1));
    expect(squat.nextSlot(unilateral: false).setNumber, 2);
    await logNext(resumed, squat);
    expect(await resumed.finish(), isTrue);
    await history.load();
    expect(history.inProgress, isEmpty);
    expect(history.setsFor(open.id), hasLength(2));
  });

  test('finished workouts can be corrected; deleting the last set removes it', () async {
    final c = await start();
    final squat = c.exercises.single;
    await logNext(c, squat);
    await logNext(c, squat);
    await c.finish();
    final history = HistoryStore(repo);
    await history.load();
    final id = history.sessions.single.id;

    final first = history.setsFor(id).first;
    await history.updateSet(first.copyWith(actualReps: 3, actualWeight: 110, rpe: () => 8));
    final fixed = history.setsFor(id).firstWhere((s) => s.id == first.id);
    expect((fixed.actualReps, fixed.actualWeight, fixed.rpe), (3, 110, 8));

    await history.deleteSet(fixed);
    expect(history.setsFor(id).single.setNumber, 1, reason: 'set 2 renumbered to 1');
    await history.deleteSet(history.setsFor(id).single);
    expect(history.sessions, isEmpty);
  });

  group('rateLastSet', () {
    test('rates the set just logged, never the next one', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logNext(c, squat);
      await logNext(c, squat);
      expect(await c.rateLastSet(squat, 8), isNull);
      expect(squat.sets.map((s) => s.rpe), [null, 8]);
      expect(await storedRpes(), [null, 8]);

      await logNext(c, squat);
      expect(squat.sets.last.rpe, isNull, reason: 'the next set starts unrated');

      // Tapping the selected rating again clears it.
      await c.rateLastSet(squat, 8);
      expect(await c.rateLastSet(squat, null), isNull);
      expect(await storedRpes(), [null, 8, null]);
    });

    test('a rating during a slow insert waits for the row, then persists', () async {
      final c = await start();
      final squat = c.exercises.single;
      repo.insertGate = Completer<void>();
      final logged = c.logNext(squat)!;
      final rated = c.rateLastSet(squat, 8);
      expect(squat.sets.single.rpe, 8, reason: 'shown at once');
      expect(await repo.getAllSets(), isEmpty, reason: 'the insert is still running');

      repo.insertGate!.complete();
      expect(await logged.saved, isNull);
      expect(await rated, isNull);
      expect(await storedRpes(), [8]);
    });

    test('a failed update rolls the rating back', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logNext(c, squat);
      await c.rateLastSet(squat, 7);

      repo.failUpdate = true;
      expect(await c.rateLastSet(squat, 9), isNotNull);
      expect(squat.sets.single.rpe, 7, reason: 'back to the stored rating');
      expect(await storedRpes(), [7]);
    });

    test('two quick ratings that both fail go back to the stored rating', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logNext(c, squat);

      repo.failUpdate = true;
      final first = c.rateLastSet(squat, 8);
      final second = c.rateLastSet(squat, 9);
      expect(await first, isNull, reason: 'replaced; the newer rating reports');
      expect(await second, isNotNull);
      expect(squat.sets.single.rpe, isNull, reason: 'neither 8 nor 9 was saved');
      expect(await storedRpes(), [null]);
    });

    test('an older rating that fails never undoes a newer one', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logNext(c, squat);

      repo.updateGate = Completer<void>();
      repo.failUpdate = true;
      final first = c.rateLastSet(squat, 8);
      await pumpEventQueue();
      repo.failUpdate = false;
      final second = c.rateLastSet(squat, 9);
      await pumpEventQueue();
      repo.updateGate!.complete();

      expect(await first, isNull, reason: 'the newer rating was saved');
      expect(await second, isNull);
      expect(squat.sets.single.rpe, 9);
      expect(await storedRpes(), [9]);
    });

    test('only 1–10 is accepted, and only once a set exists', () async {
      final c = await start();
      final squat = c.exercises.single;
      expect(await c.rateLastSet(squat, 8), isNotNull);
      await logNext(c, squat);
      expect(await c.rateLastSet(squat, 11), isNotNull);
      expect(squat.sets.single.rpe, isNull);
    });
  });

  group('logNext', () {
    test('two calls in the same microtask write one row', () async {
      final c = await start();
      final squat = c.exercises.single;
      final first = c.logNext(squat);
      final second = c.logNext(squat);
      expect(first, isNotNull);
      expect(second, isNull, reason: 'the first set is still being written');
      expect(squat.sets, hasLength(1));
      expect(await first!.saved, isNull);
      expect(await repo.getAllSets(), hasLength(1));

      // No time-based debounce: once the write is done, the next tap logs.
      expect(await c.logNext(squat)!.saved, isNull);
      expect((await repo.getAllSets()).map((s) => s.setNumber), [1, 2]);
    });

    test('a single-side double tap never logs the same side twice', () async {
      final c = await start();
      final squat = c.exercises.single;
      final sided = squat.exercise.withDetails(isUnilateral: true, weakerSide: Side.right);
      final first = c.logNext(squat, exercise: sided)!;
      expect(c.logNext(squat, exercise: sided), isNull);
      expect(first.restSeconds, isNull, reason: 'the other side comes straight after');
      await first.saved;

      final second = c.logNext(squat, exercise: sided)!;
      expect(second.restSeconds, 150, reason: 'rest once both sides are done');
      await second.saved;
      expect(squat.sets.map((s) => (s.setNumber, s.side)), [(1, Side.right), (1, Side.left)]);
    });

    test('a failed insert takes the set back off and frees the exercise', () async {
      final c = await start();
      final squat = c.exercises.single;
      repo.failInsert = true;
      expect(await c.logNext(squat)!.saved, isNotNull);
      expect(squat.sets, isEmpty);

      repo.failInsert = false;
      await logNext(c, squat);
      expect(squat.sets.single.setNumber, 1);
    });
  });

  group('finish', () {
    test('a throwing repository keeps Finish usable', () async {
      final c = await start();
      await logNext(c, c.exercises.single);

      repo.failFinish = true;
      await expectLater(c.finish(), throwsStateError);
      expect((await repo.getSessions()).single.isFinished, isFalse);

      repo.failFinish = false;
      expect(await c.finish(), isTrue, reason: 'a failed save leaves the workout open');
      expect((await repo.getSessions()).single.isFinished, isTrue);
      expect(await c.finish(), isFalse, reason: 'but it is only saved once');
    });

    test('waits for a set still being written', () async {
      final c = await start();
      repo.insertGate = Completer<void>();
      c.logNext(c.exercises.single);
      final finished = c.finish();
      repo.insertGate!.complete();
      expect(await finished, isTrue);
      expect(await repo.getAllSets(), hasLength(1));
      expect((await repo.getSessions()).single.isFinished, isTrue);
    });

    test('a set whose insert failed doesn\'t count', () async {
      final c = await start();
      repo
        ..insertGate = Completer<void>()
        ..failInsert = true;
      c.logNext(c.exercises.single);
      final finished = c.finish();
      repo.insertGate!.complete();
      expect(await finished, isFalse, reason: 'nothing was stored, so nothing is saved');
      expect(await repo.getSessions(), isEmpty);
    });
  });

  test('a workout keeps its routine name, and each set when it was logged', () async {
    final started = DateTime(2026, 9, 1, 18);
    final logged = started.add(const Duration(minutes: 4));
    final c = await withClock(Clock.fixed(started), start);
    expect(c.session.name, 'Legs');
    await withClock(Clock.fixed(logged), () => logNext(c, c.exercises.single));
    expect(c.exercises.single.sets.single.loggedAt, logged);

    final stored = (await repo.getSessions()).single;
    expect((stored.name, stored.lastActiveAt), ('Legs', logged));
    expect((await repo.getAllSets()).single.loggedAt, logged);
  });

  test('an exercise with no target rests by restFor: added, freeform, or found on resume',
      () async {
    int restFor(Exercise e) => e.isCompound ? 120 : 75;
    final freeform = await ActiveSessionController.start(repo: repo, library: library, restFor: restFor);
    freeform
      ..addExercise(library['seed-back-squat']!)
      ..addExercise(library['seed-bicep-curl']!);
    expect(freeform.exercises.map((e) => e.restSeconds), [120, 75]);

    final c = await ActiveSessionController.start(
        repo: repo, routine: routine, items: const [squatItem], library: library, restFor: restFor);
    expect(c.exercises.single.restSeconds, 150, reason: "the routine's own rest wins");
    c.addExercise(library['seed-bicep-curl']!);
    await logNext(c, c.exercises.last);

    final history = HistoryStore(repo);
    await history.load();
    final open = history.inProgress.firstWhere((s) => s.id == c.session.id);
    final resumed = ActiveSessionController.resume(
      repo: repo,
      session: open,
      sets: history.setsFor(open.id),
      routine: routine,
      items: const [squatItem],
      library: library,
      restFor: restFor,
    );
    expect(resumed.exercises.map((e) => (e.exercise.id, e.restSeconds)),
        [('seed-back-squat', 150), ('seed-bicep-curl', 75)]);
  });
}
