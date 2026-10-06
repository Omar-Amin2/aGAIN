import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/pr_service.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/services/workout_summary.dart';
import 'package:workout_tracker/state/history_store.dart';

import '../support/harness.dart';

/// Counts full reloads, so a guard can say they never happen.
class _CountingRepository extends SessionRepository {
  _CountingRepository(super.db);

  int fullReads = 0;

  @override
  Future<List<SetEntry>> getAllSets() {
    fullReads++;
    return super.getAllSets();
  }

  @override
  Future<List<WorkoutSession>> getSessions() {
    fullReads++;
    return super.getSessions();
  }
}

/// The 20k-set guard (roadmap P3 tests, U19): five years of training,
/// 1,000 workouts of 20 sets, and the paths a lifter waits on stay inside
/// the roadmap's budgets: what `startWorkout` reads under 300 ms, a History
/// edit under 100 ms. Each is the fastest of three runs on the in-memory
/// database, so a slow CI moment doesn't fail it but a full scan would.
void main() {
  const workouts = 1000;
  const setsPerWorkout = 20;
  const exercises = [
    'seed-back-squat', 'seed-bench-press', 'seed-lat-pulldown', 'seed-seated-cable-row',
    'seed-leg-press', 'seed-overhead-press', 'seed-bicep-curl', 'seed-tricep-pushdown',
    'seed-cable-crunch', 'seed-chest-press-machine',
  ];
  final first = DateTime(2021, 10, 4, 18);

  late DatabaseHelper db;
  late _CountingRepository repo;

  setUpAll(() async {
    db = await openTestDatabase();
    repo = _CountingRepository(db.db);
    await db.db.insert('routines', {'id': 'legs', 'name': 'Legs', 'created_at': 0});
    await db.db.transaction((txn) async {
      final batch = txn.batch();
      for (var w = 0; w < workouts; w++) {
        final date = first.add(Duration(days: w * 2));
        batch.insert('workout_sessions', WorkoutSession(
          id: 'w$w',
          date: date,
          durationSeconds: 3600,
          routineId: w.isEven ? 'legs' : null,
          finishedAt: date.add(const Duration(hours: 1)),
          lastActiveAt: date.add(const Duration(hours: 1)),
        ).toMap());
        for (var i = 0; i < setsPerWorkout; i++) {
          // Four exercises a workout, five sets each: one warm-up, four working.
          final exercise = exercises[(w + i ~/ 5) % exercises.length];
          batch.insert('set_entries', SetEntry(
            id: 'w$w-$i',
            sessionId: 'w$w',
            exerciseId: exercise,
            actualReps: 5 + (i % 5),
            actualWeight: 40 + (w % 60) + i % 5 * 2.5,
            setNumber: i % 5 + 1,
            setType: i % 5 == 0 ? SetType.warmup : SetType.normal,
            loggedAt: date.add(Duration(minutes: i * 3)),
          ).toMap());
        }
      }
      await batch.commit(noResult: true);
    });
  });

  /// The fastest of [runs] runs of [op].
  Future<Duration> fastest(Future<void> Function() op, {int runs = 3}) async {
    Duration? best;
    for (var i = 0; i < runs; i++) {
      final watch = Stopwatch()..start();
      await op();
      watch.stop();
      if (best == null || watch.elapsed < best) best = watch.elapsed;
    }
    return best!;
  }

  test('the fixture is 20k sets', () async {
    expect((await db.db.rawQuery('SELECT COUNT(*) AS n FROM set_entries')).single['n'], 20000);
  });

  test("startWorkout's reads (last time and records for six exercises) stay under 300 ms", () async {
    final ids = exercises.take(6).toSet();
    final took = await fastest(() async {
      final previous = await PreviousPerformance.load(repo, exerciseIds: ids, routineId: 'legs');
      final records = await PrBaseline.load(repo, exerciseIds: ids);
      expect(previous.forExercise('seed-back-squat'), isNotNull);
      expect(records.forExercise('seed-back-squat')!.isEmpty, isFalse);
    });
    expect(took, lessThan(const Duration(milliseconds: 300)), reason: 'took $took');
  });

  test('a History edit stays under 100 ms and never reloads the history', () async {
    final history = HistoryStore(repo);
    await history.load();
    expect(history.allSets.length, 20000);
    repo.fullReads = 0;

    final set = history.setsFor('w500').firstWhere((s) => s.setNumber == 2);
    var kg = set.actualWeight;
    final edit = await fastest(() => history.updateSet(set.copyWith(actualWeight: kg += 2.5)));
    expect(edit, lessThan(const Duration(milliseconds: 100)), reason: 'took $edit');
    expect(history.setsFor('w500').firstWhere((s) => s.id == set.id).actualWeight, kg);

    // Finishing a workout reads back only that one.
    final today = first.add(const Duration(days: workouts * 2));
    await repo.insertSession(WorkoutSession(id: 'today', date: today, durationSeconds: 0, routineId: 'legs'));
    for (var i = 1; i <= 3; i++) {
      await repo.insertSet(SetEntry(
          id: 'today-$i', sessionId: 'today', exerciseId: 'seed-back-squat', actualReps: 5,
          actualWeight: 120, setNumber: i, loggedAt: today.add(Duration(minutes: i))));
    }
    await repo.finishSession('today', 3000, today.add(const Duration(minutes: 50)));
    final finish = await fastest(() => history.applyFinished('today'));
    expect(finish, lessThan(const Duration(milliseconds: 100)), reason: 'took $finish');
    expect(history.sessions.first.id, 'today');

    final delete = await fastest(() async => history.deleteSet(history.setsFor('w10').last), runs: 1);
    expect(delete, lessThan(const Duration(milliseconds: 100)), reason: 'took $delete');
    expect(repo.fullReads, 0);
  });

  test("the summary (score, last time, one record per exercise, the change set) under 300 ms", () async {
    final history = HistoryStore(repo);
    await history.load();
    final session = history.sessions.first;
    final sets = history.setsFor(session.id);
    final routine = Routine(id: 'legs', name: 'Legs', createdAt: first);
    const items = [
      RoutineExercise(
          id: 'i', routineId: 'legs', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5,
          targetWeight: 100, orderInRoutine: 0),
    ];
    late WorkoutSummary summary;
    final took = await fastest(() async {
      summary = WorkoutSummary.build(
        session: session,
        sets: sets,
        items: items,
        history: history.sessions,
        setsBySession: history.setsBySession,
      );
      RoutineChangeSet.compute(routine: routine, items: items, sets: sets, restFor: (_) => 90);
    });
    expect(took, lessThan(const Duration(milliseconds: 300)), reason: 'took $took');
    expect(summary.workoutNumber, greaterThan(workouts - 5));
    expect(summary.previousVolume, isNotNull);
  });
}
