import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/body_measurement.dart';
import '../models/experience_level.dart';
import '../models/goal.dart';
import '../models/import_batch.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import '../services/import/imported_workout.dart';
import '../services/import/workout_csv_parser.dart';
import '../services/prefill_policy.dart';
import '../state/favorites_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../utils/units.dart';
import 'repositories/body_measurement_repository.dart';
import 'repositories/exercise_repository.dart';
import 'repositories/goal_repository.dart';
import 'repositories/routine_repository.dart';
import 'repositories/session_repository.dart';
import 'sync_triggers.dart';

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

  /// What the demo lifter has starred: the Favorites card and the ★ in the
  /// library have something to show, and the viva's "star syncs" step
  /// starts from a list. Ids missing from the library are skipped.
  static const favoriteIds = ['seed-bench-press', 'seed-back-squat', 'fedb-Dumbbell_Lunges'];

  /// The folder Push Day and Pull Day are filed in.
  static const upperFolder = 'Upper body';

  /// The demo lifter's answers in Training settings: four days a week (the
  /// weekly goal, which the days slider then moves) at a gym.
  static const daysPerWeek = 4;
  static const equipment = EquipmentAccess.gym;

  /// The demo lifter's body weight (kg), oldest first, two weeks apart; the
  /// last is this morning's.
  static const weighIns = [82.4, 82.0, 81.6, 81.1];

  /// The demo lifter's waist (cm), measured with the first weigh-in, so
  /// Measures shows a second kind.
  static const waistCm = 86.5;

  /// Pull Day's bodyweight lift (the library's, tracked by bodyweight at
  /// 1.0 of the body weight): its sets add the weigh-in of their day to
  /// volume (logging.md §17), and its page shows bodyweight records.
  static const pullUpId = 'fedb-Pullups';

  /// The pull-ups of set [n] (1–3) in the workout [week] weeks back
  /// (7 is the first): 6 reps the first fortnight up to 9 the last, one
  /// fewer on the third set. No random calls, so the demo's other numbers
  /// are the same as before they were added.
  static int pullUpReps(int week, int n) => 6 + (7 - week) ~/ 2 - (n == 3 ? 1 : 0);

  /// Seeds an empty database and returns true; returns false, changing
  /// nothing, once there are routines. With [settings] and [training], the
  /// lifter is also named [displayName] and onboarded at [level], training
  /// [daysPerWeek] at a gym, and has said yes to weight suggestions on
  /// their own routines (roadmap §4.7's question), so the demo's workouts
  /// show the suggestion chip, Use and "Why?", and its summaries "Next
  /// time", from the eight weeks below; with [favorites], [favoriteIds]
  /// are starred.
  ///
  /// No program runs: the course demo starts Push Day from Up next, and a
  /// program's days would lead it. The Routines tab's Create › Starter plan
  /// starts one live.
  ///
  /// The sync triggers are off while it writes (thousands of rows, and a
  /// soft delete): its rows then get the versions an upgraded install's get
  /// (`SyncTriggers.backfills`: each workout its own dates), so signing in
  /// uploads the demo history like any other, but seeding queues nothing.
  Future<bool> seedIfEmpty({
    DateTime? now,
    SettingsController? settings,
    TrainingProfile? training,
    FavoritesStore? favorites,
  }) async {
    final hasRoutines =
        Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM routines'))! > 0;
    if (hasRoutines) return false;
    await SyncTracking.pausedWhile(_db, () async {
      await _seed(now ?? DateTime.now(), favorites);
      final stamps = _db.batch();
      for (final sql in SyncTriggers.backfills) {
        stamps.execute(sql);
      }
      await stamps.commit(noResult: true);
    });
    await settings?.setDisplayName(displayName);
    await training?.setDaysPerWeek(daysPerWeek);
    await training?.setEquipment(equipment);
    await training?.completeOnboarding(level: level);
    // Their routines name no rule, so at Intermediate they follow this
    // answer (double progression); the summary doesn't ask again.
    await training?.setSuggestOwnRoutines(true);
    return true;
  }

  Future<void> _seed(DateTime today, FavoritesStore? favorites) async {

    final routines = RoutineRepository(_db);
    final sessions = SessionRepository(_db);

    RoutineExercise item(String routineId, String exerciseId, int order, int sets,
            int reps, double kg,
            {int rest = 120, int warmups = 0, List<int?> setRest = const [], int? nextRest}) =>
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
          setRestOverrides: setRest,
          nextRestSeconds: nextRest,
        );

    // Push and Pull filed in a folder, so the Routines tab shows a folder
    // section (hevy-reference H15) beside "My routines". Folders change no
    // order: Up next still rotates Push, Leg, Pull.
    final push = Routine(id: _uuid.v4(), name: 'Push Day', createdAt: today, folder: upperFolder);
    final legs = Routine(
        id: _uuid.v4(), name: 'Leg Day', createdAt: today.subtract(const Duration(days: 1)));
    final pull = Routine(
        id: _uuid.v4(),
        name: 'Pull Day',
        createdAt: today.subtract(const Duration(days: 2)),
        folder: upperFolder);
    final plans = {
      push: [
        // P4's per-set rest: 3:00 after each set, 3:30 after the heavy
        // third, and 2:30 before the next exercise. The card reads "Rest
        // 3:00 · 1 custom", then "Rest 3:30 · next set" before set 3, and
        // the rest sheet's strip shows a custom box and → Next.
        item(push.id, 'seed-bench-press', 0, 4, 6, 80,
            rest: 180, warmups: 2, setRest: [null, null, 210], nextRest: 150),
        item(push.id, 'seed-overhead-press', 1, 3, 8, 45),
        item(push.id, 'seed-tricep-pushdown', 2, 3, 12, 30, rest: 90),
      ],
      legs: [
        item(legs.id, 'seed-back-squat', 0, 5, 5, 100, rest: 180),
        item(legs.id, 'seed-leg-press', 1, 3, 10, 160),
        item(legs.id, 'fedb-Dumbbell_Lunges', 2, 3, 10, 16, rest: 90),
        // A hold, planned and logged by its time (p8b): the card's TIME
        // column, the dock's "Start 0:45 hold".
        item(legs.id, 'fedb-Plank', 3, 3, 0, 0, rest: 60).copyWith(targetDurationSeconds: () => 45),
      ],
      pull: [
        item(pull.id, 'seed-lat-pulldown', 0, 4, 10, 55),
        item(pull.id, 'seed-seated-cable-row', 1, 3, 10, 50),
        item(pull.id, 'seed-bicep-curl', 2, 3, 12, 12, rest: 60),
        // Last, at body weight: no warm-ups, no added weight.
        item(pull.id, pullUpId, 3, 3, 8, 0, rest: 150),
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
        // A set every two minutes; the longest session has 17 entries.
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
          final pullUps = it.exerciseId == pullUpId;
          // A hold: 3 s longer each week (0:25 to 0:46), with no random calls, so the
          // demo's other numbers stay as they were.
          final hold = it.targetReps == 0;
          for (var n = 1; n <= it.targetSets; n++) {
            for (final side in sided ? ['left', 'right'] : [null]) {
              loggedAt = loggedAt.add(const Duration(minutes: 2));
              await sessions.insertSet(SetEntry.fromMap({
                'id': _uuid.v4(),
                'session_id': session.id,
                'exercise_id': it.exerciseId,
                // Pull-ups make no random calls (see [pullUpReps]).
                'actual_reps': hold
                    ? 0
                    : pullUps
                        ? pullUpReps(week, n)
                        : math.max(1, it.targetReps - (n > 2 ? rnd.nextInt(2) : 0)),
                'actual_weight': kg,
                if (hold) 'duration_seconds': 25 + (7 - week) * 3,
                'rpe': !pullUps && !hold && n == it.targetSets ? 8.0 + rnd.nextInt(2) : null,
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

    // The first week came over from Strong, so Settings › Data › Import
    // lists an earlier import (with Undo), and one workout has notes.
    final strong = ImportSource.strong.dbName;
    final batch = ImportBatch(
      id: _uuid.v4(),
      source: strong,
      importedAt: today.subtract(const Duration(days: 50)),
      fileName: 'strong_workouts.csv',
    );
    await _db.insert('import_batches', batch.toMap());
    final firstWeek = await _db.query('workout_sessions', orderBy: 'date', limit: 3);
    for (final (i, row) in firstWeek.indexed) {
      final start = DateTime.fromMillisecondsSinceEpoch(row['date'] as int);
      await _db.update(
        'workout_sessions',
        {
          'import_source': strong,
          'import_key': '$strong:${WorkoutCsvParser.localIso(start)}|${row['name']}',
          'import_batch': batch.id,
          if (i == 0) 'notes': 'First week back. Kept it light.',
        },
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }

    // One workout in Recently deleted: a short duplicate, deleted an hour
    // after it was logged.
    if (known.contains('seed-bench-press')) {
      final start = DateTime(today.year, today.month, today.day - 1, 7, 30);
      final duplicate = WorkoutSession(
          id: _uuid.v4(), date: start, durationSeconds: 0, routineId: push.id, name: push.name);
      await sessions.insertSession(duplicate);
      for (var n = 1; n <= 2; n++) {
        await sessions.insertSet(SetEntry(
          id: _uuid.v4(),
          sessionId: duplicate.id,
          exerciseId: 'seed-bench-press',
          actualReps: 6,
          actualWeight: 80,
          setNumber: n,
          loggedAt: start.add(Duration(minutes: 3 * n)),
        ));
      }
      await sessions.finishSession(duplicate.id, 600, start.add(const Duration(minutes: 10)));
      await sessions.softDeleteSession(duplicate.id, at: start.add(const Duration(hours: 1)));
    }

    final goals = GoalRepository(_db);
    await goals.insert(Goal(
        id: _uuid.v4(), type: GoalType.weeklySessionCount, targetValue: daysPerWeek.toDouble()));
    await goals.insert(Goal(
        id: _uuid.v4(),
        type: GoalType.targetOneRepMax,
        targetValue: 140,
        targetExerciseId: 'seed-back-squat'));

    // A weigh-in every other week, drifting down, and one waist, so
    // Measures (and bodyweight volume, logging.md §17) has something to
    // show. No random calls, so the demo's numbers stay the same.
    final body = BodyMeasurementRepository(_db);
    for (final (i, kg) in weighIns.indexed) {
      final day = today.subtract(Duration(days: (weighIns.length - 1 - i) * 14));
      await body.insert(BodyMeasurement(
        id: _uuid.v4(),
        kind: MeasurementKind.weight,
        value: kg,
        measuredAt: DateTime(day.year, day.month, day.day, 7, 30),
      ));
    }
    final firstWeighIn = today.subtract(Duration(days: (weighIns.length - 1) * 14));
    await body.insert(BodyMeasurement(
      id: _uuid.v4(),
      kind: MeasurementKind.waist,
      value: waistCm,
      measuredAt: DateTime(firstWeighIn.year, firstWeighIn.month, firstWeighIn.day, 7, 35),
    ));

    if (favorites != null) {
      for (final id in favoriteIds) {
        if (known.contains(id) && !favorites.contains(id)) await favorites.toggle(id);
      }
    }
  }
}
