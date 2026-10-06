import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/previous_performance.dart';

const _bench = 'seed-bench-press';
const _squat = 'seed-back-squat';

void main() {
  sqfliteFfiInit();

  late DatabaseHelper helper;
  late SessionRepository repo;

  setUp(() async {
    helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    repo = SessionRepository(helper.db);
    for (final id in ['heavy', 'light']) {
      await helper.db.insert(
        'routines',
        Routine(id: id, name: id, createdAt: DateTime(2026)).toMap(),
      );
    }
  });

  tearDown(() => helper.close());

  /// A workout on 2026-09-[day] with [sets] of [exercise] as
  /// `(type, kg, reps, side)`, logged in that order and numbered by set
  /// (both sides of a set share its number).
  Future<void> workout(
    String id,
    int day, {
    String? routineId,
    String exercise = _bench,
    List<(SetType, double, int, Side?)> sets = const [(SetType.normal, 100, 5, null)],
    bool finished = true,
    bool deleted = false,
  }) async {
    final date = DateTime(2026, 9, day, 18);
    await repo.insertSession(
      WorkoutSession(
        id: id,
        date: date,
        durationSeconds: finished ? 3600 : 0,
        routineId: routineId,
        finishedAt: finished ? date.add(const Duration(hours: 1)) : null,
        deletedAt: deleted ? date.add(const Duration(days: 1)) : null,
      ),
    );
    var number = 0;
    final sidesOfSet = <Side>{};
    for (var i = 0; i < sets.length; i++) {
      final (type, kg, reps, side) = sets[i];
      // The second side of a single-side set shares the first side's number.
      if (side == null || sidesOfSet.isEmpty || sidesOfSet.contains(side)) {
        number++;
        sidesOfSet.clear();
      }
      if (side != null) sidesOfSet.add(side);
      await repo.insertSet(
        SetEntry(
          id: '$id-$exercise-$i',
          sessionId: id,
          exerciseId: exercise,
          actualReps: reps,
          actualWeight: kg,
          setNumber: number,
          side: side,
          setType: type,
          loggedAt: date.add(Duration(minutes: 2 * i)),
        ),
      );
    }
  }

  Future<PreviousPerformance> load({String? routineId, Set<String> ids = const {_bench}}) =>
      PreviousPerformance.load(repo, exerciseIds: ids, routineId: routineId);

  test('a routine-scoped session beats a newer global one', () async {
    await workout('heavy-day', 1, routineId: 'heavy', sets: [(SetType.normal, 100, 5, null)]);
    await workout('light-day', 3, routineId: 'light', sets: [(SetType.normal, 70, 12, null)]);
    await workout('freeform', 5, sets: [(SetType.normal, 80, 8, null)]);

    final heavy = (await load(routineId: 'heavy')).forExercise(_bench)!;
    expect((heavy.sessionId, heavy.fromRoutine), ('heavy-day', true));
    expect(heavy.slot(SetClass.work, 1)!.actualWeight, 100);

    final light = (await load(routineId: 'light')).forExercise(_bench)!;
    expect(light.sessionId, 'light-day', reason: 'the light day never shows heavy numbers');
  });

  test('without a routine session it falls back to the newest anywhere', () async {
    await workout('light-day', 3, routineId: 'light');
    await workout('freeform', 5, sets: [(SetType.normal, 80, 8, null)]);

    final heavy = (await load(routineId: 'heavy')).forExercise(_bench)!;
    expect((heavy.sessionId, heavy.fromRoutine), ('freeform', false));
    final freeform = (await load()).forExercise(_bench)!;
    expect(freeform.sessionId, 'freeform');
    expect(freeform.date, DateTime(2026, 9, 5, 18));
    expect((await load(ids: {_squat})).forExercise(_squat), isNull, reason: 'never done');
  });

  test('a workout in progress never counts, so a resumed one is not its own last time', () async {
    await workout('done', 1, routineId: 'heavy', sets: [(SetType.normal, 100, 5, null)]);
    await workout(
      'open',
      2,
      routineId: 'heavy',
      sets: [(SetType.normal, 120, 1, null)],
      finished: false,
    );

    final p = await load(routineId: 'heavy');
    expect(p.forExercise(_bench)!.sessionId, 'done');
    expect(p.lastAnywhere(_bench)!.sessionId, 'done');
  });

  test('deleted sessions are excluded', () async {
    await workout('kept', 1, routineId: 'heavy', sets: [(SetType.normal, 100, 5, null)]);
    await workout(
      'binned',
      2,
      routineId: 'heavy',
      sets: [(SetType.normal, 140, 5, null)],
      deleted: true,
    );
    await workout('binned-freeform', 3, deleted: true);

    final p = await load(routineId: 'heavy');
    expect(p.forExercise(_bench)!.sessionId, 'kept');
    expect(p.lastAnywhere(_bench)!.sessionId, 'kept');
  });

  test('warm-up ordinals are separate, so warm-ups never shift working sets', () async {
    await workout(
      'w',
      1,
      routineId: 'heavy',
      sets: [
        (SetType.warmup, 40, 10, null),
        (SetType.warmup, 80, 3, null),
        (SetType.normal, 100, 5, null),
        (SetType.failure, 100, 4, null),
        (SetType.drop, 80, 8, null),
      ],
    );
    final prev = (await load(routineId: 'heavy')).forExercise(_bench)!;
    expect(prev.slot(SetClass.warmup, 2)!.actualWeight, 80);
    expect(prev.slot(SetClass.work, 1)!.actualReps, 5);
    expect(
      prev.slot(SetClass.work, 2)!.setType,
      SetType.failure,
      reason: 'failure sets are numbered with the working sets',
    );
    expect(prev.slot(SetClass.drop, 1)!.actualWeight, 80);
    expect(prev.slot(SetClass.work, 3), isNull);
    expect(prev.structure, [
      SetType.warmup,
      SetType.warmup,
      SetType.normal,
      SetType.failure,
      SetType.drop,
    ]);
  });

  test('sides line up by side, and fall back to any side when they don\'t match', () async {
    await workout(
      'lunges',
      1,
      sets: [
        (SetType.normal, 16, 10, Side.left),
        (SetType.normal, 16, 8, Side.right),
        (SetType.normal, 18, 9, Side.left),
        (SetType.normal, 18, 7, Side.right),
      ],
    );
    final prev = (await load()).forExercise(_bench)!;
    expect(prev.slot(SetClass.work, 1, side: Side.right)!.actualReps, 8);
    expect(prev.slot(SetClass.work, 2, side: Side.left)!.actualReps, 9);
    expect(
      prev.slot(SetClass.work, 2)!.actualWeight,
      18,
      reason: 'done two-sided now: either side of set 2 stands in',
    );

    await workout('two-sided', 2, sets: [(SetType.normal, 40, 10, null)]);
    final now = (await load()).forExercise(_bench)!;
    expect(
      now.slot(SetClass.work, 1, side: Side.left)!.actualWeight,
      40,
      reason: 'done one-sided now, two-sided then',
    );
  });

  test('the last value anywhere is the newest working set', () async {
    await workout('older', 1, sets: [(SetType.normal, 90, 6, null)]);
    await workout(
      'newer',
      2,
      routineId: 'light',
      sets: [
        (SetType.normal, 95, 5, null),
        (SetType.normal, 97.5, 4, null),
        (SetType.drop, 70, 10, null),
      ],
    );
    await workout('warm-ups only', 3, sets: [(SetType.warmup, 40, 10, null)]);

    final p = await load(routineId: 'heavy');
    expect(
      p.lastAnywhere(_bench)!.actualWeight,
      97.5,
      reason: 'skips the drop set and a workout of warm-ups only',
    );
    expect(p.forExercise(_bench)!.sessionId, 'warm-ups only', reason: 'still the newest workout');
  });

  test('built straight from recentSetsFor results; merge adds exercises', () {
    SetEntry s(String session, String exercise, double kg, int n) => SetEntry(
      id: '$session-$n',
      sessionId: session,
      exerciseId: exercise,
      actualReps: 5,
      actualWeight: kg,
      setNumber: n,
    );
    final bench = PreviousPerformance(
      global: {
        _bench: [s('b2', _bench, 100, 2), s('b2', _bench, 95, 1), s('b1', _bench, 90, 1)],
      },
    );
    expect(bench.forExercise(_bench)!.sets.map((e) => e.setNumber), [
      1,
      2,
    ], reason: 'only the newest workout, in set order');
    expect(bench.lastAnywhere(_bench)!.actualWeight, 95, reason: 'the last one logged');

    final both = bench.merge(
      PreviousPerformance(
        routine: {
          _squat: [s('q', _squat, 140, 1)],
        },
      ),
    );
    expect(both.exerciseIds, {_bench, _squat});
    expect(both.forExercise(_squat)!.fromRoutine, isTrue);
    expect(PreviousPerformance.empty.forExercise(_bench), isNull);
  });

  test("an imported exercise's second card follows its first: PREVIOUS lines up both", () {
    // Strong and Hevy number each card from 1 (SetEntry.occurrence).
    SetEntry s(int card, int n, double kg, {SetType type = SetType.normal}) => SetEntry(
      id: 'c$card-$n',
      sessionId: 'hevy',
      exerciseId: _bench,
      actualReps: 5,
      actualWeight: kg,
      setNumber: n,
      setType: type,
      occurrence: card,
    );
    final last = PreviousPerformance(
      global: {
        _bench: [s(0, 1, 40, type: SetType.warmup), s(0, 2, 100), s(0, 3, 100), s(1, 1, 60), s(1, 2, 60)],
      },
    ).forExercise(_bench)!;
    expect(last.sets.map((e) => (e.setNumber, e.actualWeight)),
        [(1, 40.0), (2, 100.0), (3, 100.0), (4, 60.0), (5, 60.0)]);
    expect(last.structure, [SetType.warmup, ...List.filled(4, SetType.normal)]);
    expect(last.slot(SetClass.work, 3)!.actualWeight, 60, reason: 'the second card');
    // A workout with one card per exercise is left as it is.
    final plain = [s(0, 1, 100), s(0, 2, 100)];
    expect(numberedAsOneCard(plain), plain);
  });
}
