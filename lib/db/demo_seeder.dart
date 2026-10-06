import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/experience_level.dart';
import '../models/goal.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import '../services/prefill_policy.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../utils/units.dart';
import 'repositories/exercise_repository.dart';
import 'repositories/goal_repository.dart';
import 'repositories/routine_repository.dart';
import 'repositories/session_repository.dart';

/// Fills an empty database with realistic sample data for demos and
/// screenshots. Only runs when the app is launched with
/// `--dart-define=DEMO_DATA=true`, and only if there's no workout data yet.
class DemoSeeder {
  DemoSeeder(this._db);
  final Database _db;

  static const enabled = bool.fromEnvironment('DEMO_DATA');
  static const _uuid = Uuid();

  /// The demo lifter, who is past Welcome at Intermediate. There is no
  /// account to sign in to.
  static const displayName = 'Alex Demo';
  static const level = ExperienceLevel.intermediate;

  /// Seeds an empty database and returns true; returns false, changing
  /// nothing, once there are routines. With [settings] and [training], the
  /// lifter is also named [displayName] and onboarded at [level].
  Future<bool> seedIfEmpty({
    DateTime? now,
    SettingsController? settings,
    TrainingProfile? training,
  }) async {
    final hasRoutines =
        Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM routines'))! > 0;
    if (hasRoutines) return false;
    final today = now ?? DateTime.now();

    final routines = RoutineRepository(_db);
    final sessions = SessionRepository(_db);

    RoutineExercise item(String routineId, String exerciseId, int order, int sets,
            int reps, double kg, {int rest = 120, int warmups = 0}) =>
        RoutineExercise(
          id: _uuid.v4(),
          routineId: routineId,
          exerciseId: exerciseId,
          targetSets: sets,
          targetReps: reps,
          targetWeight: kg,
          orderInRoutine: order,
          restSeconds: rest,
          warmupSets: warmups,
        );

    final push = Routine(id: _uuid.v4(), name: 'Push Day', createdAt: today);
    final legs = Routine(
        id: _uuid.v4(), name: 'Leg Day', createdAt: today.subtract(const Duration(days: 1)));
    final pull = Routine(
        id: _uuid.v4(), name: 'Pull Day', createdAt: today.subtract(const Duration(days: 2)));
    final plans = {
      push: [
        item(push.id, 'seed-bench-press', 0, 4, 6, 80, rest: 180, warmups: 2),
        item(push.id, 'seed-overhead-press', 1, 3, 8, 45),
        item(push.id, 'seed-tricep-pushdown', 2, 3, 12, 30, rest: 90),
      ],
      legs: [
        item(legs.id, 'seed-back-squat', 0, 5, 5, 100, rest: 180),
        item(legs.id, 'seed-leg-press', 1, 3, 10, 160),
        item(legs.id, 'fedb-Dumbbell_Lunges', 2, 3, 10, 16, rest: 90),
      ],
      pull: [
        item(pull.id, 'seed-lat-pulldown', 0, 4, 10, 55),
        item(pull.id, 'seed-seated-cable-row', 1, 3, 10, 50),
        item(pull.id, 'seed-bicep-curl', 2, 3, 12, 12, rest: 60),
      ],
    };
    // Library exercises are optional (tests seed without the asset).
    final known = {for (final e in await ExerciseRepository(_db).getAll()) e.id};
    // Saved oldest first, as they were created: each new routine goes to the
    // top, so the list reads Push, Leg, Pull, the order they are trained.
    for (final entry in plans.entries.toList().reversed) {
      await routines.save(
          entry.key, entry.value.where((i) => known.contains(i.exerciseId)).toList());
    }
    await _db.update(
      'exercises',
      {
        'is_unilateral': 1,
        'weaker_side': 'left',
        'notes': 'Start with the weaker side\nStuck? Slow, controlled reps before adding weight',
      },
      where: 'id = ?',
      whereArgs: ['fedb-Dumbbell_Lunges'],
    );

    // Eight weeks of 3 sessions/week with gradual progression.
    final rnd = math.Random(1114);
    final order = [push, legs, pull];
    for (var week = 7; week >= 0; week--) {
      for (var d = 0; d < 3; d++) {
        final day = today.subtract(Duration(days: week * 7 + (2 - d) * 2 + 1));
        final start = DateTime(day.year, day.month, day.day, 18, rnd.nextInt(40));
        final routine = order[d];
        final session = WorkoutSession(
          id: _uuid.v4(),
          date: start,
          durationSeconds: 0,
          routineId: routine.id,
          name: routine.name,
        );
        await sessions.insertSession(session);
        final progress = 1 + (7 - week) * 0.025;
        // A set every two minutes; the longest session has 14 entries.
        var loggedAt = start;
        for (final it in plans[routine]!.where((i) => known.contains(i.exerciseId))) {
          final sided = it.exerciseId == 'fedb-Dumbbell_Lunges';
          final kg = (it.targetWeight * progress / 2.5).round() * 2.5;
          // Warm-ups as the workout pre-fills them, before the working sets.
          // They make no random calls, so the demo's numbers stay the same.
          final ramp = PrefillPolicy.warmupRamp(it.warmupSets);
          for (var w = 0; w < ramp.length; w++) {
            loggedAt = loggedAt.add(const Duration(minutes: 2));
            await sessions.insertSet(SetEntry(
              id: _uuid.v4(),
              sessionId: session.id,
              exerciseId: it.exerciseId,
              actualReps: PrefillPolicy.warmupReps(ramp[w]),
              actualWeight: math.max(20, PrefillPolicy.snap(kg * ramp[w], WeightUnit.kg)),
              setNumber: w + 1,
              setType: SetType.warmup,
              loggedAt: loggedAt,
            ));
          }
          for (var n = 1; n <= it.targetSets; n++) {
            for (final side in sided ? ['left', 'right'] : [null]) {
              loggedAt = loggedAt.add(const Duration(minutes: 2));
              await sessions.insertSet(SetEntry.fromMap({
                'id': _uuid.v4(),
                'session_id': session.id,
                'exercise_id': it.exerciseId,
                'actual_reps': math.max(1, it.targetReps - (n > 2 ? rnd.nextInt(2) : 0)),
                'actual_weight': kg,
                'rpe': n == it.targetSets ? 8.0 + rnd.nextInt(2) : null,
                'set_number': ramp.length + n,
                'side': side,
                'logged_at': loggedAt.millisecondsSinceEpoch,
              }));
            }
          }
        }
        final minutes = 45 + rnd.nextInt(25);
        await sessions.finishSession(
            session.id, minutes * 60, start.add(Duration(minutes: minutes)));
      }
    }

    final goals = GoalRepository(_db);
    await goals.insert(
        Goal(id: _uuid.v4(), type: GoalType.weeklySessionCount, targetValue: 4));
    await goals.insert(Goal(
        id: _uuid.v4(),
        type: GoalType.targetOneRepMax,
        targetValue: 140,
        targetExerciseId: 'seed-back-squat'));

    await settings?.setDisplayName(displayName);
    await training?.completeOnboarding(level: level);
    return true;
  }
}
