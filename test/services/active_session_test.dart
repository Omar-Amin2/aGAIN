import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';

void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late SessionRepository repo;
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
    repo = SessionRepository(helper.db);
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

  Future<void> logNext(ActiveSessionController c, SessionExercise e,
      {bool unilateral = false, Side? weaker}) async {
    final slot = e.nextSlot(unilateral: unilateral, weakerSide: weaker);
    expect(await c.logSet(e, setNumber: slot.setNumber, side: slot.side), isNull);
  }

  test('logs pre-filled sets, validates input, renumbers on delete', () async {
    final c = await start();
    final squat = c.exercises.single;
    expect(squat.draftReps, 5);
    expect(squat.draftWeight, 100);
    expect(squat.restSeconds, 150, reason: 'rest comes from the routine item');

    await logNext(c, squat);
    c.updateDraft(squat, reps: 4, rpe: 9);
    await logNext(c, squat);
    await logNext(c, squat);
    expect(squat.targetMet, isTrue);
    expect(squat.sets.map((s) => s.setNumber), [1, 2, 3]);
    expect(squat.sets[1].rpe, 9);
    expect(squat.sets[2].rpe, isNull, reason: 'RPE is per set');

    c.updateDraft(squat, weight: -10);
    expect(await c.logSet(squat, setNumber: 4), isNotNull);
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
}
