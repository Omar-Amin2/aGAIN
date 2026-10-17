import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/state/active_session_controller.dart';

import '../support/harness.dart' show FlakySessionRepository;

/// PRs during the workout (roadmap P3 item 5): today's sets are measured
/// against the records before today, and measured again after every edit.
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
    restSeconds: 120,
  );

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    await helper.db.insert('routines', routine.toMap());
  });
  tearDown(() => helper.close());

  /// A finished squat workout a week before [DateTime(2026, 3, 8)].
  Future<void> history(List<(double, int)> sets, {String id = 'past', int day = 1}) async {
    final date = DateTime(2026, 3, day, 18);
    await repo.insertSession(WorkoutSession(
      id: id,
      date: date,
      durationSeconds: 3600,
      routineId: 'r1',
      finishedAt: date.add(const Duration(hours: 1)),
    ));
    var n = 1;
    for (final (kg, reps) in sets) {
      await repo.insertSet(SetEntry(
        id: '$id-$n',
        sessionId: id,
        exerciseId: 'seed-back-squat',
        actualReps: reps,
        actualWeight: kg,
        setNumber: n++,
        loggedAt: date,
      ));
    }
  }

  Future<ActiveSessionController> start() async => ActiveSessionController.start(
        repo: repo,
        routine: routine,
        items: const [squatItem],
        library: library,
        records: await PrBaseline.load(repo, exerciseIds: {'seed-back-squat'}),
      );

  /// Logs [kg] × [reps] on [e]'s current row.
  Future<LogOutcome> log(ActiveSessionController c, double kg, int reps) async {
    final e = c.exercises.single;
    c.updateDraft(e, weight: kg, reps: reps);
    final outcome = c.logNext(e)!;
    expect(await outcome.saved, isNull);
    return outcome;
  }

  Set<String> medals(ActiveSessionController c) => c.exercises.single.prEntryIds;

  test('a set heavier than ever gets the medal, its records named e1RM first', () async {
    await history([(100, 5), (100, 5)]);
    final c = await start();
    final same = await log(c, 100, 5);
    expect(same.records, isEmpty);
    final heavier = await log(c, 105, 5);
    expect(heavier.records.map((h) => h.kind), [PrKind.e1rm, PrKind.weight, PrKind.setVolume]);
    expect(medals(c), {heavier.entry!.id});
    expect(c.exercises.single.prHits[heavier.entry!.id]!.map((h) => h.kind), contains(PrKind.repMax),
        reason: 'the quiet rep max is kept too');
  });

  test("with no history, the first workout is the baseline: none of its sets is a record (F266)", () async {
    final c = await start();
    expect((await log(c, 60, 5)).records, isEmpty);
    expect((await log(c, 70, 5)).records, isEmpty, reason: "it beat today's 60, but this is the squat's first workout");
    expect(medals(c), isEmpty);
    expect(c.exercises.single.prHits, isEmpty, reason: 'no quiet rep max either');
  });

  test("a first workout's slip of the keypad is still asked about, though it is no record (F266, F267)", () async {
    final c = await start();
    expect((await log(c, 60, 5)).recordCheck, isNull);
    expect((await log(c, 70, 5)).recordCheck, isNull, reason: 'a real step up');
    // A doubled 0: saved, it would be the best every later squat is measured against.
    final slip = await log(c, 600, 5);
    expect(slip.records, isEmpty, reason: "still the squat's first workout");
    expect(slip.recordCheck, 'Typo? Check the weight.', reason: "today's earlier sets are no best to name");
    expect(medals(c), isEmpty);
    expect(c.exercises.single.prHits, isEmpty);
  });

  test('beside an exercise in its first workout, one done before still has its records (F266)', () async {
    await history([(100, 5)]);
    const benchItem = RoutineExercise(
      id: 'i2',
      routineId: 'r1',
      exerciseId: 'seed-bench-press',
      targetSets: 3,
      targetReps: 5,
      targetWeight: 60,
      orderInRoutine: 1,
      restSeconds: 120,
    );
    final c = await ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: const [squatItem, benchItem],
      library: library,
      records: await PrBaseline.load(repo, exerciseIds: {'seed-back-squat', 'seed-bench-press'}),
    );
    final [squat, bench] = c.exercises;
    Future<LogOutcome> on(SessionExercise e, double kg) async {
      c.updateDraft(e, weight: kg, reps: 5);
      final outcome = c.logNext(e)!;
      expect(await outcome.saved, isNull);
      return outcome;
    }

    await on(bench, 60);
    expect((await on(bench, 70)).records, isEmpty, reason: "the bench's first workout");
    expect((await on(squat, 105)).records, isNotEmpty, reason: 'it beat last week');
    expect(squat.prEntryIds, hasLength(1));
    expect(bench.prEntryIds, isEmpty);
  });

  test('a rep max alone is kept quietly: no medal, nothing to celebrate', () async {
    await history([(100, 5), (60, 12)]);
    final c = await start();
    final outcome = await log(c, 65, 8);
    expect(outcome.records, isEmpty);
    expect(medals(c), isEmpty);
    expect(c.exercises.single.prHits[outcome.entry!.id]!.single.kind, PrKind.repMax);
  });

  test('editing, retyping, deleting and undoing sets measure them again', () async {
    await history([(100, 5)]);
    final c = await start();
    final e = c.exercises.single;
    final first = (await log(c, 110, 5)).entry!;
    final second = (await log(c, 105, 5)).entry!;
    expect(medals(c), {first.id}, reason: '105 is below today\'s 110');

    // Corrected down: the 105 becomes today's best.
    expect(await c.correctSet(e, first.id, weightKg: 100), isNull);
    expect(medals(c), {second.id});

    // A warm-up never counts.
    expect(await c.setSetType(e, second.setNumber, SetType.warmup), isNull);
    expect(medals(c), isEmpty);
    expect(await c.setSetType(e, second.setNumber, SetType.normal), isNull);
    expect(medals(c), {second.id});

    // Deleting it clears its medal; Undo puts it back.
    final removed = c.removeSet(e, second.setNumber)!;
    expect(await removed.saved, isNull);
    expect(medals(c), isEmpty);
    expect(await c.restoreSet(removed), isNull);
    expect(medals(c), {second.id});

    // The dock's Undo takes back the set logged last, and its medal.
    final third = (await log(c, 112.5, 5)).entry!;
    expect(medals(c), {second.id, third.id});
    final undone = c.undoLastLog()!;
    expect(await undone.saved, isNull);
    expect(medals(c), {second.id});
  });

  test('a failed write takes the medal back with the set', () async {
    await history([(100, 5)]);
    final c = await start();
    repo.failInsert = true;
    final e = c.exercises.single;
    c.updateDraft(e, weight: 110);
    final outcome = c.logNext(e)!;
    expect(outcome.records, isNotEmpty, reason: 'celebrated at once, as Hevy does on ✓');
    expect(await outcome.saved, isNotNull);
    expect(medals(c), isEmpty);
  });

  test('a resumed workout shows its medals again, measured against finished workouts only', () async {
    await history([(100, 5)]);
    final date = DateTime(2026, 3, 8, 18);
    await repo.insertSession(WorkoutSession(id: 'open', date: date, durationSeconds: 0, routineId: 'r1'));
    final sets = [
      SetEntry(
        id: 'open-1',
        sessionId: 'open',
        exerciseId: 'seed-back-squat',
        actualReps: 5,
        actualWeight: 110,
        setNumber: 1,
        loggedAt: date,
      ),
    ];
    for (final s in sets) {
      await repo.insertSet(s);
    }
    final records = await PrBaseline.load(repo, exerciseIds: {'seed-back-squat'});
    expect(records.forExercise('seed-back-squat')!.heaviest(), 100, reason: 'not its own 110');
    final c = ActiveSessionController.resume(
      repo: repo,
      session: (await repo.getSession('open'))!,
      sets: sets,
      routine: routine,
      items: const [squatItem],
      library: library,
      records: records,
    );
    expect(medals(c), {'open-1'});
  });

  test("records that couldn't be read call no set a record", () async {
    await history([(100, 5)]);
    final c = await ActiveSessionController.start(
      repo: repo,
      routine: routine,
      items: const [squatItem],
      library: library,
      records: PrBaseline.unavailable,
    );
    expect((await log(c, 60, 5)).records, isEmpty);
    expect((await log(c, 70, 5)).records, isEmpty, reason: 'not measured against nothing');
    expect(medals(c), isEmpty);
    expect(c.bestSet(c.exercises.single, minReps: 5), isNull);
  });

  test('an exercise added mid-workout has no records until they arrive, and none if the read fails',
      () async {
    final bench = library['seed-bench-press']!;
    final squat = library['seed-back-squat']!;
    final arrived = Completer<PrBaseline>();
    final c = await ActiveSessionController.start(
      repo: repo,
      library: library,
      lookupRecords: (ids) => ids.contains(bench.id) ? arrived.future : Future.error(StateError('read failed')),
    );
    c.addExercise(bench);
    final e = c.exercises.single;
    for (final kg in [60.0, 70.0]) {
      c.updateDraft(e, weight: kg, reps: 5);
      final outcome = c.logNext(e)!;
      expect(outcome.records, isEmpty, reason: 'its records are still being read');
      await outcome.saved;
    }
    arrived.complete(PrBaseline({
      bench.id: PrRecords()
        ..add(
            const SetEntry(
              id: 'x',
              sessionId: 'x',
              exerciseId: 'seed-bench-press',
              actualReps: 5,
              actualWeight: 65,
              setNumber: 1,
            ),
            DateTime(2026, 2, 1)),
    }));
    await Future<void>.delayed(Duration.zero);
    expect(e.prEntryIds, {e.sets.last.id}, reason: 'once they arrive, the 70 beats the 65 (silently)');

    c.addExercise(squat);
    await Future<void>.delayed(Duration.zero);
    final s = c.exercises.last;
    for (final kg in [60.0, 70.0]) {
      c.updateDraft(s, weight: kg, reps: 5);
      final outcome = c.logNext(s)!;
      expect(outcome.records, isEmpty, reason: 'its read failed: unknown, not nothing');
      await outcome.saved;
    }
    expect(s.prEntryIds, isEmpty);
  });

  test('an exercise added mid-workout is measured once its records arrive', () async {
    final lookups = <Set<String>>[];
    final bench = library['seed-bench-press']!;
    final c = await ActiveSessionController.start(
      repo: repo,
      library: library,
      lookupRecords: (ids) async {
        lookups.add(ids);
        return PrBaseline({
          bench.id: PrRecords()..add(
              const SetEntry(
                id: 'x',
                sessionId: 'x',
                exerciseId: 'seed-bench-press',
                actualReps: 5,
                actualWeight: 80,
                setNumber: 1,
              ),
              DateTime(2026, 2, 1)),
        });
      },
    );
    c.addExercise(bench);
    await Future<void>.delayed(Duration.zero);
    expect(lookups, [
      {bench.id},
    ]);
    final e = c.exercises.single;
    expect(c.bestSet(e, minReps: 5)!.weightKg, 80);
    c.updateDraft(e, weight: 82.5, reps: 5);
    final outcome = c.logNext(e)!;
    expect(outcome.records.first.kind, PrKind.e1rm);
    await outcome.saved;
  });
}
