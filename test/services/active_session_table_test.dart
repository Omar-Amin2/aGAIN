import 'dart:async';

import 'package:clock/clock.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';

import '../support/harness.dart' show FlakySessionRepository;

/// The set table's rules in the controller (H1–H3): pre-allocated rows, ✓
/// on any pending row, the focus that follows a log, removing and putting
/// back a set, and set types on any row.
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
  const curlItem = RoutineExercise(
    id: 'i2',
    routineId: 'r1',
    exerciseId: 'seed-bicep-curl',
    targetSets: 2,
    targetReps: 10,
    targetWeight: 12,
    orderInRoutine: 1,
    restSeconds: 60,
  );

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });

  tearDown(() => helper.close());

  Future<ActiveSessionController> start({
    List<RoutineExercise> items = const [squatItem],
    PreviousPerformance previous = PreviousPerformance.empty,
    PreviousLookup? lookup,
  }) =>
      ActiveSessionController.start(
        repo: repo,
        routine: routine,
        items: items,
        library: library,
        previous: previous,
        lookupPrevious: lookup,
      );

  SetRowKey row(int n, [Side? side]) => (setNumber: n, side: side);

  Future<void> logRow(ActiveSessionController c, SessionExercise e, int n) async {
    final outcome = c.logRow(e, row(n));
    expect(outcome, isNotNull, reason: 'row $n should log');
    expect(await outcome!.saved, isNull);
  }

  Future<List<(int, String)>> stored() async =>
      [for (final s in await repo.getAllSets()) (s.setNumber, s.exerciseId)];

  test('rows are the plan; ✓ on row 3 while row 2 is pending logs only row 3', () async {
    final c = await start();
    final squat = c.exercises.single;
    expect(squat.rowKeys(unilateral: false), [row(1), row(2), row(3)]);
    expect(c.focusedExercise, same(squat));
    expect(c.currentRowOf(squat), row(1));

    await logRow(c, squat, 1);
    expect(c.currentRowOf(squat), row(2), reason: 'the focus moves on');
    await logRow(c, squat, 3);
    expect(await stored(), [(1, 'seed-back-squat'), (3, 'seed-back-squat')]);
    expect(squat.isLogged(row(2)), isFalse);
    expect(c.currentRowOf(squat), row(2), reason: 'nothing after row 3: back to row 2');
    expect(squat.completedSets, 2);
  });

  test('a logged row is not a toggle: ticking it again logs and deletes nothing', () async {
    final c = await start();
    final squat = c.exercises.single;
    await logRow(c, squat, 1);
    expect(c.logRow(squat, row(1)), isNull);
    expect(c.logRow(squat, row(1)), isNull);
    expect(squat.sets, hasLength(1));
    expect(await repo.getAllSets(), hasLength(1));
  });

  test('a row ticked without changes logs the values it shows', () async {
    await _finishedWorkout(repo, 'last', [(100.0, 5), (102.5, 5), (105.0, 3)], routineId: 'r1');
    final c = await start(
      previous: await PreviousPerformance.load(repo, exerciseIds: {'seed-back-squat'}, routineId: 'r1'),
    );
    final squat = c.exercises.single;
    expect(c.rowValues(squat, row(3)), const DraftSeed(reps: 3, weightKg: 105, source: PrefillSource.previous));
    await logRow(c, squat, 3);
    final logged = squat.entryFor(row(3))!;
    expect((logged.actualReps, logged.actualWeight), (3, 105.0));
  });

  test('a row out of order lines up with its own place: row 3 follows logged row 2, not row 1',
      () async {
    await _finishedWorkout(repo, 'last', [(100.0, 5), (100.0, 5), (100.0, 5)], routineId: 'r1');
    final c = await start(
      previous: await PreviousPerformance.load(repo, exerciseIds: {'seed-back-squat'}, routineId: 'r1'),
    );
    final squat = c.exercises.single;
    // Row 2 first, 5 kg heavier than last time; row 1 still to do.
    c.focusRow(squat, row(2));
    c.updateDraft(squat, weight: 105);
    await logRow(c, squat, 2);
    expect(c.rowValues(squat, row(3)).weightKg, 105, reason: 'Δ from the row before row 3');
    expect(c.rowValues(squat, row(1)).weightKg, 100, reason: 'row 1 has no row before it');
  });

  test('after an exercise\'s last row the focus moves to the next exercise with rows to do',
      () async {
    final c = await start(items: const [squatItem, curlItem]);
    final squat = c.exercises.first;
    final curl = c.exercises.last;
    for (var n = 1; n <= 3; n++) {
      await logRow(c, squat, n);
    }
    expect(c.focusedExercise, same(curl));
    expect(c.currentRowOf(curl), row(1));
    expect(curl.draftWeight, 12, reason: 'its draft is filled in for row 1');

    for (var n = 1; n <= 2; n++) {
      await logRow(c, curl, n);
    }
    expect(c.focusedExercise, same(curl), reason: 'everything done: the focus stays');
    expect(c.currentRowOf(curl), row(3), reason: 'on a set after the last');
    expect(c.logNext(curl), isNotNull, reason: 'Log still logs an extra set');
  });

  test('tapping a row makes it current; its values are kept when the focus moves', () async {
    final c = await start(items: const [squatItem, curlItem]);
    final squat = c.exercises.first;
    final curl = c.exercises.last;
    final before = (squat.revision, curl.revision);

    c.focusRow(curl, row(2));
    expect(c.focusedExercise, same(curl));
    expect(c.isCurrent(curl, row(2)), isTrue);
    expect(squat.revision, greaterThan(before.$1), reason: 'its current row is no longer shown');
    expect(curl.revision, greaterThan(before.$2));

    c.updateDraft(curl, weight: 14);
    c.focusRow(squat, row(1));
    expect(curl.editOf(row(2)), (reps: 10, weightKg: 14.0, seconds: 0, metres: 0.0), reason: 'kept on the row');
    expect(c.rowValues(curl, row(2)).source, PrefillSource.userEdit);
    await logRow(c, curl, 2);
    expect(curl.entryFor(row(2))!.actualWeight, 14);
  });

  test('PREVIOUS copies into its row and makes it current', () async {
    final c = await start();
    final squat = c.exercises.single;
    final prev = SetEntry(
      id: 'p',
      sessionId: 'x',
      exerciseId: 'seed-back-squat',
      actualReps: 8,
      actualWeight: 62.5,
      setNumber: 2,
    );
    c.copyToRow(squat, row(2), prev);
    expect(c.currentRowOf(squat), row(2));
    expect((squat.draftReps, squat.draftWeight, squat.draftDirty), (8, 62.5, true));
  });

  test('an exercise with no target or history gets 3 rows; last time replaces them', () async {
    await _finishedWorkout(repo, 'curls', [(10.0, 12), (10.0, 10)], exercise: 'seed-bicep-curl');
    final reading = Completer<void>();
    final c = await start(
      lookup: (ids) async {
        await reading.future;
        return PreviousPerformance.load(repo, exerciseIds: ids);
      },
    );
    c.addExercise(library['seed-bicep-curl']!);
    final curl = c.exercises.last;
    expect(curl.plan, [SetType.normal, SetType.normal, SetType.normal], reason: 'the fallback');
    reading.complete();
    await pumpEventQueue();
    expect(curl.plan, [SetType.normal, SetType.normal], reason: "last time's set count");

    c.addExercise(library['seed-leg-press']!);
    await pumpEventQueue();
    expect(c.exercises.last.plan, hasLength(SessionExercise.fallbackSets), reason: 'no history');
  });

  test('an added exercise takes the focus only when nothing else has rows to do', () async {
    final c = await start();
    final squat = c.exercises.single;
    c.addExercise(library['seed-bicep-curl']!);
    expect(c.focusedExercise, same(squat));
    for (var n = 1; n <= 3; n++) {
      await logRow(c, squat, n);
    }
    // The curl had rows to do: the focus went there.
    expect(c.focusedExercise, same(c.exercises.last));

    final freeform = await ActiveSessionController.start(repo: repo, library: library);
    expect(freeform.focusedExercise, isNull);
    freeform.addExercise(library['seed-bench-press']!);
    expect(freeform.focusedExercise, same(freeform.exercises.single));
  });

  test('Add set adds a normal row at the end and makes it current', () async {
    final c = await start(items: [squatItem.copyWith(warmupSets: 1)]);
    final squat = c.exercises.single;
    c.addSet(squat);
    expect(squat.plan, [SetType.warmup, SetType.normal, SetType.normal, SetType.normal, SetType.normal]);
    expect(c.currentRowOf(squat), row(5));
    expect(squat.labelFor(5), '4');
  });

  group('removeSet and restoreSet', () {
    test('a logged set goes and comes back with its id; later rows follow', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      await logRow(c, squat, 2);
      await c.rateLastSet(squat, 8);
      final second = squat.entryFor(row(2))!;

      final removed = c.removeSet(squat, 1)!;
      expect(removed.wasLogged, isTrue);
      expect(squat.rowCount, 2, reason: 'its planned row went too');
      expect(squat.entryFor(row(1))!.id, second.id, reason: 'set 2 moved up');
      expect(await removed.saved, isNull);
      expect([for (final s in await repo.getAllSets()) (s.id, s.setNumber)], [(second.id, 1)]);

      expect(await c.restoreSet(removed), isNull);
      expect(squat.rowCount, 3);
      expect(squat.entryFor(row(1))!.id, removed.entries.single.id);
      expect(squat.entryFor(row(2))!.id, second.id);
      final back = await repo.getAllSets();
      expect([for (final s in back) (s.setNumber, s.rpe)], [(1, null), (2, 8)]);
    });

    test('a pending row can go too, and Undo brings back its values', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      await logRow(c, squat, 3);
      c.focusRow(squat, row(2));
      c.updateDraft(squat, reps: 7);

      final removed = c.removeSet(squat, 2)!;
      expect(removed.wasLogged, isFalse);
      expect(await removed.saved, isNull);
      expect(await stored(), [(1, 'seed-back-squat'), (2, 'seed-back-squat')],
          reason: 'set 3 renumbered in the database');
      expect(squat.rowCount, 2);

      expect(await c.restoreSet(removed), isNull);
      expect(squat.isLogged(row(2)), isFalse);
      expect(squat.editOf(row(2)), (reps: 7, weightKg: 100.0, seconds: 0, metres: 0.0));
      expect(await stored(), [(1, 'seed-back-squat'), (3, 'seed-back-squat')]);
    });

    test('a set put back keeps its place in the log order: the set logged last stays last', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      await logRow(c, squat, 2);
      await logRow(c, squat, 3);
      final third = squat.entryFor(row(3))!;

      final removed = c.removeSet(squat, 1)!;
      expect(await c.restoreSet(removed), isNull);
      expect(c.lastLogged!.entry.id, third.id, reason: 'the effort row still rates set 3');
      final undone = c.undoLastLog()!;
      expect(undone.entry.id, third.id, reason: 'Undo takes back set 3, not the set put back');
      expect(await undone.saved, isNull);

      // A delete that fails puts the set back the same way.
      final again = c.removeSet(squat, 1)!;
      repo.failDeleteSets = true;
      expect(await again.saved, isNotNull);
      expect(c.lastLogged!.entry.id, squat.entryFor(row(2))!.id);
    });

    test('a set whose delete reached the account comes back under a new id, here as in the database', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      await logRow(c, squat, 2);
      final second = squat.entryFor(row(2))!;
      final removed = c.removeSet(squat, 1)!;
      expect(await removed.saved, isNull);
      // Sync: the delete went up before the Undo, so it can't be forgotten.
      repo.forgetDeletes = (ids) async => false;

      expect(await c.restoreSet(removed), isNull);
      final back = squat.entryFor(row(1))!;
      expect(back.id, isNot(removed.entries.single.id));
      expect([for (final s in await repo.getAllSets()) (s.id, s.setNumber)], [(back.id, 1), (second.id, 2)]);
      expect(c.lastLogged!.entry.id, second.id, reason: 'the set put back is still not the one logged last');

      // The table and the database name it alike: deleting it again deletes it.
      expect(await c.removeSet(squat, 1)!.saved, isNull);
      expect([for (final s in await repo.getAllSets()) s.id], [second.id]);
    });

    // Undo while a sync is under way (it may be sending the delete): the
    // set shows again only once sync has said under which id, and what is
    // done to it while it is being written reaches its row.
    group('while a sync runs', () {
      late ActiveSessionController c;
      late SessionExercise squat;
      late RemovedSet removed;
      late Completer<bool> sync;

      Future<Future<String?>> undoDuringSync() async {
        c = await start();
        squat = c.exercises.single;
        await logRow(c, squat, 1);
        await logRow(c, squat, 2);
        removed = c.removeSet(squat, 1)!;
        expect(await removed.saved, isNull);
        sync = Completer<bool>();
        repo.forgetDeletes = (ids) => sync.future;
        repo.restoreGate = Completer<void>();
        final undo = c.restoreSet(removed);
        await pumpEventQueue();
        expect(squat.sets, hasLength(1), reason: 'not back before its id is known');
        return undo;
      }

      Future<void> expectStoredAsShown() async {
        List<(String, int, int, double?)> rows(Iterable<SetEntry> sets) =>
            [for (final s in sets) (s.id, s.setNumber, s.actualReps, s.rpe)]..sort((a, b) => a.$2.compareTo(b.$2));
        expect(rows(await repo.getAllSets()), rows(squat.sets));
      }

      for (final reached in [false, true]) {
        final how = reached ? 'its delete in the account: back under a new id' : 'its delete unsent: back as it was';
        test('$how, rated while it is written', () async {
          final undo = await undoDuringSync();
          sync.complete(!reached);
          await pumpEventQueue();
          final back = squat.entryFor(row(1))!;
          expect(back.id == removed.entries.single.id, !reached);
          // Being written: the rating waits for its row.
          final rated = c.rateEntry(squat, back.id, rpe: 8);
          await pumpEventQueue();
          repo.restoreGate!.complete();
          expect(await undo, isNull);
          expect(await rated, isNull);
          expect(squat.entryFor(row(1))!.rpe, 8);
          await expectStoredAsShown();
        });
      }

      test('its delete in the account: corrected while it is written, the change reaches its row', () async {
        final undo = await undoDuringSync();
        sync.complete(false);
        await pumpEventQueue();
        final corrected = c.correctSet(squat, squat.entryFor(row(1))!.id, reps: 8);
        await pumpEventQueue();
        repo.restoreGate!.complete();
        expect(await undo, isNull);
        expect(await corrected, isNull);
        expect(squat.entryFor(row(1))!.actualReps, 8);
        await expectStoredAsShown();
      });

      test('its delete in the account: deleted again, it leaves no copy behind', () async {
        final undo = await undoDuringSync();
        sync.complete(false);
        await pumpEventQueue();
        expect(squat.sets, hasLength(2));
        final again = c.removeSet(squat, 1)!;
        await pumpEventQueue();
        repo.restoreGate!.complete();
        expect(await undo, isNull);
        expect(await again.saved, isNull);
        expect(squat.sets, hasLength(1));
        await expectStoredAsShown();
      });

      // The exercise taken out meanwhile, and that made real before the sync
      // ends (its snackbar gone, the workout minimised): the delete waits for
      // the set to be written, and takes it too, even when it was the only one.
      for (final reached in [false, true]) {
        for (final logged in [2, 1]) {
          final how = reached ? 'its delete in the account' : 'its delete unsent';
          test('$how: the exercise taken out with $logged logged leaves none of its sets', () async {
            c = await start(items: const [squatItem, curlItem]);
            squat = c.exercises.first;
            for (var n = 1; n <= logged; n++) {
              await logRow(c, squat, n);
            }
            await logRow(c, c.exercises.last, 1);
            removed = c.removeSet(squat, 1)!;
            expect(await removed.saved, isNull);
            sync = Completer<bool>();
            repo.forgetDeletes = (ids) => sync.future;
            final undo = c.restoreSet(removed);
            await pumpEventQueue();
            final commit = c.commitRemoval(c.takeOutExercise(squat)!);
            await pumpEventQueue();
            sync.complete(!reached);
            expect(await undo, isNull);
            expect(await commit, isNull);
            expect(c.exercises.contains(squat), isFalse);
            Future<List<String>> squatRows() async =>
                [for (final s in await repo.getAllSets()) if (s.exerciseId == squatItem.exerciseId) s.id];
            expect(await squatRows(), isEmpty, reason: 'taken out: none of its sets stays');
            expect(await c.finish(), isTrue);
            expect(await squatRows(), isEmpty, reason: 'the workout saved without them');
          });
        }
      }

      // A second set deleted and undone meanwhile, its Undo still waiting for
      // its delete (queued behind the first Undo) when the exercise goes for
      // good: there is nothing to put it back in, so it writes nothing, quietly.
      for (final reached in [false, true]) {
        final how = reached ? 'its delete in the account' : 'its delete unsent';
        test('$how: a second Undo still waiting when the exercise goes for good writes nothing', () async {
          c = await start(items: const [squatItem, curlItem]);
          squat = c.exercises.first;
          for (var n = 1; n <= 3; n++) {
            await logRow(c, squat, n);
          }
          await logRow(c, c.exercises.last, 1);
          removed = c.removeSet(squat, 1)!;
          expect(await removed.saved, isNull);
          sync = Completer<bool>();
          repo.forgetDeletes = (ids) => sync.future;
          final undo = c.restoreSet(removed);
          await pumpEventQueue();
          final second = c.removeSet(squat, 1)!;
          final undoSecond = c.restoreSet(second);
          await pumpEventQueue();
          final commit = c.commitRemoval(c.takeOutExercise(squat)!);
          await pumpEventQueue();
          sync.complete(!reached);
          expect(await undo, isNull);
          expect(await undoSecond, isNull, reason: 'no message: the lifter took the exercise out after it');
          expect(await commit, isNull);
          expect(c.exercises.contains(squat), isFalse);
          Future<List<String>> squatRows() async =>
              [for (final s in await repo.getAllSets()) if (s.exerciseId == squatItem.exerciseId) s.id];
          expect(await squatRows(), isEmpty, reason: 'taken out: none of its sets stays');
          expect(await c.finish(), isTrue);
          expect(await squatRows(), isEmpty, reason: 'the workout saved without them');
          expect(squat.sets, hasLength(2), reason: 'the second set not put back in it');
        });
      }
    });

    test('a failed delete puts the set back and says so', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      repo.failDeleteSets = true;
      final removed = c.removeSet(squat, 1)!;
      expect(squat.sets, isEmpty, reason: 'gone at once');
      expect(await removed.saved, isNotNull);
      expect(squat.isLogged(row(1)), isTrue, reason: 'back, as the database has it');
      expect(await c.restoreSet(removed), isNull, reason: 'nothing left to undo');
      expect(squat.sets, hasLength(1));
      expect(await repo.getAllSets(), hasLength(1));
    });

    test('a failed Undo takes the set back out, as the database has it', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      await logRow(c, squat, 2);
      final removed = c.removeSet(squat, 1)!;
      repo.failRestore = true;
      expect(await c.restoreSet(removed), isNotNull);
      expect(squat.sets, hasLength(1));
      expect(squat.entryFor(row(1)), isNotNull, reason: 'set 2, now set 1');
      expect([for (final s in await repo.getAllSets()) s.setNumber], [1]);
    });

    test('a set removed while it is still being written is deleted after the write', () async {
      final c = await start();
      final squat = c.exercises.single;
      repo.insertGate = Completer<void>();
      final logged = c.logRow(squat, row(1))!;
      final removed = c.removeSet(squat, 1)!;
      repo.insertGate!.complete();
      expect(await logged.saved, isNull);
      expect(await removed.saved, isNull);
      expect(await repo.getAllSets(), isEmpty, reason: 'no orphan row');
    });
  });

  group('setSetType', () {
    test('a pending row changes its plan; labels and counts follow', () async {
      final c = await start();
      final squat = c.exercises.single;
      expect(await c.setSetType(squat, 3, SetType.drop), isNull);
      expect(squat.plan, [SetType.normal, SetType.normal, SetType.drop]);
      expect([for (var n = 1; n <= 3; n++) squat.labelFor(n)], ['1', '2', 'D']);
      await logRow(c, squat, 3);
      expect(squat.entryFor(row(3))!.setType, SetType.drop);
    });

    test('a logged set changes in place: as a warm-up it leaves volume and the badge', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      expect((squat.completedSets, c.totalSets, c.totalVolume), (1, 1, 500.0));

      expect(await c.setSetType(squat, 1, SetType.warmup), isNull);
      expect((squat.completedSets, c.totalSets, c.totalVolume), (0, 0, 0.0));
      expect(squat.labelFor(1), 'W');
      expect(squat.labelFor(2), '1', reason: 'normal sets are numbered among themselves');
      expect((await repo.getAllSets()).single.setType, SetType.warmup);
    });

    test('a failed write puts the old type back', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      repo.failUpdate = true;
      expect(await c.setSetType(squat, 1, SetType.failure), isNotNull);
      expect(squat.entryFor(row(1))!.setType, SetType.normal);
      expect(squat.plan.first, SetType.normal);
    });
  });

  group('rating before Log (owner, 12 Oct)', () {
    test('the pick goes in with its row, and only that row', () async {
      final c = await start();
      final squat = c.exercises.single;
      c.ratePending(squat, row(1), rpe: 8);
      expect(c.pendingRating(squat, row(1)), (rpe: 8.0, effort: null));
      expect(c.pendingRating(squat, row(2)), isNull);
      // ✓ on another row leaves the pick with its own.
      await logRow(c, squat, 2);
      expect((await repo.getAllSets()).single.rpe, isNull);
      await logRow(c, squat, 1);
      final first = (await repo.getAllSets()).firstWhere((s) => s.setNumber == 1);
      expect(first.rpe, 8);
      expect(c.pendingRating(squat, row(1)), isNull, reason: 'used once');
    });

    test('both null clears the pick; Easy/Good/Hard goes in as effort', () async {
      final c = await start();
      final squat = c.exercises.single;
      c.ratePending(squat, row(1), rpe: 8);
      c.ratePending(squat, row(1));
      expect(c.pendingRating(squat, row(1)), isNull);
      c.ratePending(squat, row(1), effort: Effort.hard);
      await logRow(c, squat, 1);
      final set = (await repo.getAllSets()).single;
      expect((set.rpe, set.effort), (null, Effort.hard));
    });
  });

  group('undoLastLog', () {
    test('takes back the set logged last: its row is to do again, with its values', () async {
      final c = await start();
      final squat = c.exercises.single;
      expect(c.undoLastLog(), isNull, reason: 'nothing logged yet');
      await logRow(c, squat, 1);
      c.updateDraft(squat, weight: 105);
      await logRow(c, squat, 2);
      await c.rateLastSet(squat, 9);

      final undone = c.undoLastLog()!;
      expect(undone.entry.setNumber, 2);
      expect(squat.isLogged(row(2)), isFalse, reason: 'at once');
      expect(c.currentRowOf(squat), row(2), reason: 'the focus is back where it was');
      expect(c.rowValues(squat, row(2)), const DraftSeed(reps: 5, weightKg: 105, source: PrefillSource.userEdit),
          reason: 'the values it was logged with');
      expect(c.lastLogged!.entry.setNumber, 1);
      expect(c.pendingRating(squat, row(2)), (rpe: 9.0, effort: null),
          reason: 'its rating comes back with its values (owner, 12 Oct)');
      expect(await undone.saved, isNull);
      expect(await stored(), [(1, 'seed-back-squat')]);
      expect(squat.completedSets, 1);

      // Logged again, it is a new set with the same rating.
      await logRow(c, squat, 2);
      final again = (await repo.getAllSets()).last;
      expect((again.setNumber, again.actualWeight, again.rpe), (2, 105.0, 9.0));
      expect(c.pendingRating(squat, row(3)), isNull);
    });

    test('after a stray ✓ the focus goes back to the row that was current', () async {
      final c = await start(items: [squatItem.copyWith(targetSets: 4)]);
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      expect(c.currentRowOf(squat), row(2));
      await logRow(c, squat, 3);
      expect(c.currentRowOf(squat), row(4), reason: 'a ✓ moves on to the next row');

      await c.undoLastLog()!.saved;
      expect(c.currentRowOf(squat), row(2));
      expect(squat.isLogged(row(3)), isFalse);
      expect(squat.editOf(row(3)), isNull, reason: 'it logged what the row showed, so nothing sticks');
      expect(await stored(), [(1, 'seed-back-squat')]);
    });

    test('a stray ✓ on another exercise gives the focus back, and leaves no pick behind', () async {
      final c = await start(items: const [squatItem, curlItem]);
      final squat = c.exercises.first;
      final curl = c.exercises.last;
      await logRow(c, squat, 1);
      await logRow(c, curl, 1);
      expect(c.focusedExercise, same(curl));

      await c.undoLastLog()!.saved;
      expect(c.focusedExercise, same(squat));
      expect(c.currentRowOf(squat), row(2));
      expect(c.currentRowOf(curl), row(1), reason: 'its first row again, not the row after');
    });

    test('an undo during a slow insert deletes the row once it is written', () async {
      final c = await start();
      final squat = c.exercises.single;
      repo.insertGate = Completer<void>();
      final logged = c.logRow(squat, row(1))!;
      final undone = c.undoLastLog()!;
      repo.insertGate!.complete();
      expect(await logged.saved, isNull);
      expect(await undone.saved, isNull);
      expect(await repo.getAllSets(), isEmpty, reason: 'no orphan row');
      expect(c.logRow(squat, row(1)), isNotNull, reason: 'free again once saved');
    });

    test('nothing logs on the exercise until the undo is saved', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      final undone = c.undoLastLog()!;
      expect(c.logRow(squat, row(1)), isNull);
      expect(c.undoLastLog(), isNull, reason: 'one undo at a time on an exercise');
      await undone.saved;
      expect(c.logRow(squat, row(1)), isNotNull);
    });

    test('a failed delete logs the set again, as the database has it', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      await c.rateLastSet(squat, 8);
      final id = squat.entryFor(row(1))!.id;
      repo.failDeleteSets = true;
      final undone = c.undoLastLog()!;
      expect(squat.isLogged(row(1)), isFalse);
      expect(await undone.saved, isNotNull);
      expect(squat.entryFor(row(1))!.id, id);
      expect(squat.entryFor(row(1))!.rpe, 8);
      expect(c.lastLogged!.entry.id, id);
      expect(await repo.getAllSets(), hasLength(1));
    });
  });

  group('a single-side set is rated as one set (F242)', () {
    final right = row(1, Side.right);
    final left = row(1, Side.left);

    Future<ActiveSessionController> oneSide() {
      library['seed-back-squat'] =
          library['seed-back-squat']!.copyWith(isUnilateral: true, weakerSide: () => Side.right);
      return start();
    }

    Future<void> log(ActiveSessionController c, SessionExercise e, SetRowKey r) async {
      final outcome = c.logRow(e, r);
      expect(outcome, isNotNull);
      expect(await outcome!.saved, isNull);
    }

    List<double?> rpes(SessionExercise e) => [e.entryFor(right)!.rpe, e.entryFor(left)!.rpe];

    test('pick, Log, Log: the second side takes the first side\'s rating', () async {
      final c = await oneSide();
      final squat = c.exercises.single;
      expect(c.ratesBothSides(squat, right), isTrue);
      c.ratePending(squat, right, rpe: 8);
      await log(c, squat, right);
      expect(c.pendingRating(squat, left), (rpe: 8.0, effort: null));
      expect(c.ratesBothSides(squat, left), isFalse, reason: 'a pick there rates that side only');
      await log(c, squat, left);
      expect(rpes(squat), [8, 8]);
      expect((await repo.getAllSets()).map((s) => s.rpe), [8, 8]);
    });

    test('a second side cleared stays cleared', () async {
      final c = await oneSide();
      final squat = c.exercises.single;
      c.ratePending(squat, right, rpe: 8);
      await log(c, squat, right);
      c.ratePending(squat, left);
      expect(c.pendingRating(squat, left), isNull);
      await log(c, squat, left);
      expect(rpes(squat), [8, null]);
    });

    test('rating a side follows to the other, logged side; a change or a clear moves both', () async {
      final c = await oneSide();
      final squat = c.exercises.single;
      await log(c, squat, right);
      await log(c, squat, left);
      final id = squat.entryFor(left)!.id;
      expect(c.ratesBothSides(squat, left), isTrue);
      expect(await c.rateSet(squat, id, rpe: 8), isNull);
      expect(rpes(squat), [8, 8]);
      expect(await c.rateSet(squat, id, rpe: 9), isNull);
      expect(rpes(squat), [9, 9]);
      expect(await c.rateSet(squat, id), isNull);
      expect(rpes(squat), [null, null]);
      expect((await repo.getAllSets()).map((s) => s.rpe), [null, null]);
    });

    test('a side rated on its own keeps its rating', () async {
      final c = await oneSide();
      final squat = c.exercises.single;
      await log(c, squat, right);
      await log(c, squat, left);
      await c.rateEntry(squat, squat.entryFor(right)!.id, rpe: 7);
      expect(c.ratesBothSides(squat, left), isFalse);
      await c.rateSet(squat, squat.entryFor(left)!.id, rpe: 9);
      expect(rpes(squat), [7, 9]);
    });

    test("undoing the side rated takes back the rating it gave the other", () async {
      final c = await oneSide();
      final squat = c.exercises.single;
      await log(c, squat, right);
      await log(c, squat, left);
      await c.rateSet(squat, squat.entryFor(left)!.id, rpe: 8);
      expect(await c.undoLastLog()!.saved, isNull);
      await c.idle;
      expect(squat.entryFor(right)!.rpe, isNull);
      expect(c.pendingRating(squat, left), (rpe: 8.0, effort: null), reason: 'the undone side keeps its pick');
    });
  });

  test('a single-side set goes to its other side next, whichever side came first', () async {
    library['seed-back-squat'] =
        library['seed-back-squat']!.copyWith(isUnilateral: true, weakerSide: () => Side.right);
    final c = await start();
    final squat = c.exercises.single;
    expect(c.currentRowOf(squat), row(1, Side.right), reason: 'the weaker side first');
    final outcome = c.logRow(squat, row(1, Side.left))!;
    expect(outcome.restSeconds, isNull, reason: 'no rest between the sides');
    await outcome.saved;
    expect(c.currentRowOf(squat), row(1, Side.right), reason: 'not set 2');
  });

  test('a value typed for a row that is no longer current still goes to that row', () async {
    final c = await start();
    final squat = c.exercises.single;
    c.updateDraft(squat, reps: 3, row: row(2));
    expect(c.currentRowOf(squat), row(1));
    expect(squat.editOf(row(2)), (reps: 3, weightKg: 100.0, seconds: 0, metres: 0.0));
    expect(squat.editOf(row(1)), isNull);
    await logRow(c, squat, 1);
    c.updateDraft(squat, weight: 90, row: row(1));
    expect(squat.entryFor(row(1))!.actualWeight, 100, reason: 'a logged row is corrected, not edited');
  });

  test('correctSet fixes a logged set, and rolls back when the write fails', () async {
    final c = await start();
    final squat = c.exercises.single;
    await logRow(c, squat, 1);
    final id = squat.entryFor(row(1))!.id;
    expect(await c.correctSet(squat, id, reps: 4, weightKg: 97.5), isNull);
    expect(((await repo.getAllSets()).single.actualReps, squat.entryFor(row(1))!.actualWeight),
        (4, 97.5));

    repo.failUpdate = true;
    expect(await c.correctSet(squat, id, reps: 9), isNotNull);
    expect(squat.entryFor(row(1))!.actualReps, 4);
    expect(await c.correctSet(squat, id, reps: 0), isNotNull, reason: 'at least 1 rep');
  });

  test('finishing renumbers sets logged around a row that never was', () async {
    final c = await start();
    final squat = c.exercises.single;
    await logRow(c, squat, 1);
    await logRow(c, squat, 3);
    expect(await c.finish(), isTrue);
    expect([for (final s in await repo.getAllSets()) s.setNumber], [1, 2]);
  });

  group('effort', () {
    test('the effort row rates the set logged last, across exercises', () async {
      final c = await start(items: const [squatItem, curlItem]);
      final squat = c.exercises.first;
      final curl = c.exercises.last;
      expect(c.lastLogged, isNull);
      await logRow(c, curl, 1);
      await logRow(c, squat, 2);
      expect(c.lastLogged!.entry.id, squat.entryFor(row(2))!.id);
      await c.removeSet(squat, 2)!.saved;
      expect(c.lastLogged!.entry.id, curl.entryFor(row(1))!.id, reason: 'back to the one before');
    });

    test('a simple rating writes effort, not RPE, and replaces an RPE', () async {
      final c = await start();
      final squat = c.exercises.single;
      await logRow(c, squat, 1);
      final id = squat.entryFor(row(1))!.id;
      expect(await c.rateEntry(squat, id, rpe: 8), isNull);
      expect(await c.rateEntry(squat, id, effort: Effort.hard), isNull);
      final s = (await repo.getAllSets()).single;
      expect((s.rpe, s.effort), (null, Effort.hard));
      expect(await c.rateEntry(squat, id), isNull, reason: 'cleared');
      expect((await repo.getAllSets()).single.effort, isNull);
    });

    test('a rating lands on the last logged set even during a slow insert', () async {
      final c = await start();
      final squat = c.exercises.single;
      repo.insertGate = Completer<void>();
      final logged = c.logRow(squat, row(2))!;
      final last = c.lastLogged!;
      final rated = c.rateEntry(last.exercise, last.entry.id, effort: Effort.good);
      repo.insertGate!.complete();
      expect(await logged.saved, isNull);
      expect(await rated, isNull);
      final s = (await repo.getAllSets()).single;
      expect((s.setNumber, s.effort), (2, Effort.good));
    });

    test('a resumed workout rates the set logged last before it closed', () async {
      // A second between reads of the clock: two logs never share a
      // millisecond, as on a phone, so the order they were logged in is
      // in the data.
      var t = DateTime(2026, 1, 5, 18);
      final c = await withClock(Clock(() => t = t.add(const Duration(seconds: 1))), () async {
        final c = await start();
        final squat = c.exercises.single;
        await logRow(c, squat, 2);
        await logRow(c, squat, 1);
        return c;
      });
      expect(c.exercises.single.sets.map((s) => s.setNumber), [2, 1]);
      final history = HistoryStore(repo);
      await history.load();
      final open = history.inProgress.single;
      final resumed = ActiveSessionController.resume(
        repo: repo,
        session: open,
        sets: history.setsFor(open.id),
        routine: routine,
        items: const [squatItem],
        library: library,
      );
      expect(resumed.lastLogged!.entry.setNumber, 1);
      expect(resumed.currentRowOf(resumed.exercises.single), row(3));
    });
  });
}

/// A finished workout with [sets] of [exercise] as `(kg, reps)`.
Future<void> _finishedWorkout(
  FlakySessionRepository repo,
  String id,
  List<(double, int)> sets, {
  String? routineId,
  String exercise = 'seed-back-squat',
}) async {
  final date = DateTime(2026, 9, 1, 18);
  await repo.insertSession(WorkoutSession(
    id: id,
    date: date,
    durationSeconds: 3600,
    routineId: routineId,
    finishedAt: date.add(const Duration(hours: 1)),
  ));
  for (var i = 0; i < sets.length; i++) {
    await repo.insertSet(SetEntry(
      id: '$id-$i',
      sessionId: id,
      exerciseId: exercise,
      actualReps: sets[i].$2,
      actualWeight: sets[i].$1,
      setNumber: i + 1,
      loggedAt: date.add(Duration(minutes: i)),
    ));
  }
}
