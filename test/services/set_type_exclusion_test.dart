// Warm-ups count toward nothing, drop sets toward volume only: StatsService,
// the workout's totals and the target badge all go by the SetType getters.

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/history_store.dart';

void main() {
  WorkoutSession session(String id, int day) =>
      WorkoutSession(id: id, date: DateTime(2026, 9, day, 18), durationSeconds: 1800);
  SetEntry set(String session, int n, double kg, int reps, [SetType type = SetType.normal]) =>
      SetEntry(
        id: '$session-$n',
        sessionId: session,
        exerciseId: 'bench',
        actualReps: reps,
        actualWeight: kg,
        setNumber: n,
        setType: type,
      );

  final sessions = [session('a', 1), session('b', 8)];
  // A heavy warm-up single and a high-rep drop set would both be "records"
  // if they counted.
  final sets = {
    'a': [set('a', 1, 60, 5, SetType.warmup), set('a', 2, 100, 5), set('a', 3, 100, 5)],
    'b': [
      set('b', 1, 140, 1, SetType.warmup),
      set('b', 2, 100, 6, SetType.failure),
      set('b', 3, 80, 20, SetType.drop),
    ],
  };
  const bench = Exercise(
    id: 'bench',
    name: 'Bench',
    muscleGroup: 'Chest',
    equipmentType: 'Barbell',
  );

  test('warm-ups are excluded from set counts and volume; drop sets are not', () {
    expect(StatsService.setCount(sets['a']!), 2);
    expect(StatsService.setCount(sets['b']!), 2);
    expect(StatsService.totalVolume(sets['a']!), 1000);
    expect(StatsService.totalVolume(sets['b']!), 600 + 1600);
    final weeks = StatsService.weeklyVolume(
      sessions: sessions,
      setsBySession: sets,
      now: DateTime(2026, 9, 9),
      weeks: 2,
    );
    expect(weeks.map((w) => w.volume), [1000, 2200]);
    final groups = StatsService.volumeByMuscleGroup(sets.values.expand((s) => s), {'bench': bench});
    expect(groups.single.value, 3200);
  });

  test('warm-ups and drop sets never set a record, an e1RM or a goal', () {
    final prs = StatsService.personalRecords(sessions: sessions, setsBySession: sets);
    final record = prs.records.single;
    expect(record.heaviestWeight, 100, reason: 'not the 140 kg warm-up single');
    expect(record.bestOneRepMax, closeTo(120, 0.01), reason: '100 × 6 to failure; not 80 × 20');
    expect(prs.prEvents, 1, reason: 'the failure set beat working set 1');

    final e1rm = StatsService.oneRepMaxProgression(
      exerciseId: 'bench',
      sessions: sessions,
      setsBySession: sets,
    );
    expect(e1rm.map((p) => p.value.round()), [117, 120]);

    final goal = StatsService.goalProgress(
      goal: const Goal(
        id: 'g',
        type: GoalType.targetOneRepMax,
        targetValue: 150,
        targetExerciseId: 'bench',
      ),
      sessions: sessions,
      setsBySession: sets,
      now: DateTime(2026, 9, 9),
    );
    expect(goal.current, closeTo(120, 0.01));
  });

  test('an exercise whose first sets are warm-ups gets its baseline from a working set', () {
    final prs = StatsService.personalRecords(
      sessions: [session('a', 1)],
      setsBySession: {
        'a': [set('a', 1, 40, 10, SetType.warmup), set('a', 2, 100, 5)],
      },
    );
    expect(prs.prEvents, 0, reason: 'the first working set is the baseline');
    expect(prs.records.single.heaviestWeight, 100);
  });

  test('a set changed to a warm-up in History leaves volume and PRs, and keeps its type', () async {
    sqfliteFfiInit();
    final helper = await DatabaseHelper.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(helper.close);
    final repo = SessionRepository(helper.db);
    final date = DateTime(2026, 9, 1, 18);
    await repo.insertSession(
      WorkoutSession(
        id: 's',
        date: date,
        durationSeconds: 1800,
        finishedAt: date.add(const Duration(hours: 1)),
      ),
    );
    for (final (n, kg) in [(1, 60.0), (2, 100.0)]) {
      await repo.insertSet(
        SetEntry(
          id: 's-$n',
          sessionId: 's',
          exerciseId: 'seed-bench-press',
          actualReps: 5,
          actualWeight: kg,
          setNumber: n,
        ),
      );
    }
    final history = HistoryStore(repo);
    await history.load();
    expect(StatsService.totalVolume(history.setsFor('s')), 800);

    await history.updateSet(history.setsFor('s').first.copyWith(setType: SetType.warmup));
    expect(history.setsFor('s').first.setType, SetType.warmup, reason: 'survives updateSet');
    expect(StatsService.totalVolume(history.setsFor('s')), 500);
    expect(StatsService.setCount(history.setsFor('s')), 1);
    final prs = StatsService.personalRecords(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
    );
    expect(prs.records.single.heaviestWeight, 100);
  });
}
