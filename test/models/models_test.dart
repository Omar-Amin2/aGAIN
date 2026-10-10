import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/utils/units.dart';

void main() {
  group('SetType', () {
    test('policy: what counts toward targets, volume, records and hard sets', () {
      Map<SetType, List<bool>> policy() => {
            for (final t in SetType.values)
              t: [t.countsTowardTarget, t.countsForVolume, t.countsForPr, t.countsAsHardSet],
          };
      expect(policy(), {
        SetType.normal: [true, true, true, true],
        SetType.warmup: [false, false, false, false],
        SetType.drop: [false, true, false, false],
        SetType.failure: [true, true, true, true],
      });
      expect(SetType.values.map((t) => t.badge), [null, 'W', 'D', 'F']);
      expect(SetType.values.map((t) => t.setClass),
          [SetClass.work, SetClass.warmup, SetClass.drop, SetClass.work],
          reason: 'failure sets share the working sets\' numbering');
    });

    test('a warm-up adds nothing to volume; a drop set does', () {
      SetEntry set(SetType type) => SetEntry(
          id: type.name,
          sessionId: 's',
          exerciseId: 'e',
          actualReps: 5,
          actualWeight: 60,
          setNumber: 1,
          setType: type);
      expect([for (final t in SetType.values) set(t).countedVolume], [300, 0, 300, 300]);
      expect(set(SetType.warmup).volume, 300, reason: 'the raw product stays available');
    });

    test('stored names are the CHECK vocabulary; anything else reads as normal', () {
      expect(SetType.values.map((t) => t.dbName), ['normal', 'warmup', 'drop', 'failure']);
      expect(SetType.fromDbName('drop'), SetType.drop);
      expect(SetType.fromDbName(null), SetType.normal);
      expect(SetType.fromDbName('working'), SetType.normal);
    });
  });

  test('experience enums read unknown values as null', () {
    expect(ExperienceLevel.fromName('advanced'), ExperienceLevel.advanced);
    expect(ExperienceLevel.fromName('expert'), isNull);
    expect(ExperienceLevel.values.map((l) => l.label), ['Beginner', 'Intermediate', 'Advanced']);
    expect(EffortScale.fromName('rir'), EffortScale.rir);
    expect(Effort.fromName('meh'), isNull);
    expect(EquipmentAccess.fromName('none'), EquipmentAccess.none);
    expect(EquipmentAccess.fromName(null), isNull);
    expect(ProgressionRule.values.map((r) => r.dbName),
        ['none', 'linear', 'double', 'rpe', 'top_set']);
    expect(ProgressionRule.fromDbName('double'), ProgressionRule.doubleProgression);
    expect(ProgressionRule.fromDbName('doubleProgression'), isNull);
    // Roadmap §4.11: a stored rule this build doesn't know is none; no
    // value follows the level.
    expect(ProgressionRule.fromStored('top_set'), ProgressionRule.topSet);
    expect(ProgressionRule.fromStored('wave'), ProgressionRule.none);
    expect(ProgressionRule.fromStored(3), ProgressionRule.none);
    expect(ProgressionRule.fromStored(null), isNull);
  });

  group('Exercise', () {
    const squat = Exercise(
        id: 'x', name: 'Back Squat', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell');

    test('compound, lower body and bodyweight', () {
      expect(squat.isCompound, isTrue, reason: 'barbell without metadata');
      expect(squat.copyWith(mechanic: () => 'isolation').isCompound, isFalse);
      const curl = Exercise(
          id: 'c', name: 'Cable Curl', muscleGroup: MuscleGroups.arms, equipmentType: 'Cable');
      expect(curl.isCompound, isFalse);
      expect(curl.copyWith(mechanic: () => 'compound').isCompound, isTrue);
      expect(squat.isLowerBody, isTrue);
      const deadlift = Exercise(
          id: 'd', name: 'Barbell Deadlift', muscleGroup: MuscleGroups.back, equipmentType: 'Barbell');
      expect(deadlift.isLowerBody, isTrue, reason: 'filed under Back');
      expect(curl.isLowerBody, isFalse);
      expect(curl.copyWith(equipmentType: 'Bodyweight').isBodyweight, isTrue);
    });

    test('getters: metadata wins over equipment, deadlifts by name, the step equipment', () {
      const press = Exercise(
          id: 'm', name: 'Chest Press', muscleGroup: MuscleGroups.chest, equipmentType: 'Machine');
      expect(press.isCompound, isFalse, reason: 'only barbells are assumed compound');
      expect(press.copyWith(mechanic: () => 'compound').isCompound, isTrue);
      expect(press.copyWith(equipmentType: 'EZ bar').isCompound, isFalse);
      expect(squat.copyWith(mechanic: () => 'compound').isCompound, isTrue);

      expect(press.copyWith(name: 'Romanian DEADLIFT').isLowerBody, isTrue,
          reason: 'any case, any muscle group');
      expect(press.copyWith(muscleGroup: MuscleGroups.legs).isLowerBody, isTrue);
      expect(press.copyWith(name: 'Dead Bug', muscleGroup: MuscleGroups.core).isLowerBody, isFalse);

      expect(squat.isBodyweight, isFalse);
      for (final equipment in ['Other', 'Band', 'Exercise ball']) {
        expect(press.copyWith(equipmentType: equipment).isBodyweight, isFalse, reason: equipment);
      }

      expect(squat.stepEquipment, 'Barbell', reason: 'its own equipment');
      const goblet = Exercise(
          id: 'fedb-Goblet_Squat',
          name: 'Goblet Squat',
          muscleGroup: MuscleGroups.legs,
          equipmentType: 'Kettlebell');
      expect(goblet.stepEquipment, 'Dumbbell', reason: 'kStepOverrides');
      expect(goblet.copyWith(id: 'custom').stepEquipment, 'Kettlebell',
          reason: 'the quirk table is keyed by library id, not name');
    });

    test('big lifts: compound, trained for load, and not core', () {
      final bench = squat.copyWith(
          name: 'Bench Press', muscleGroup: MuscleGroups.chest, mechanic: () => 'compound',
          category: () => 'strength');
      expect(bench.isBigLift, isTrue);
      expect(squat.isBigLift, isTrue, reason: 'custom: no category, a barbell lift');
      for (final category in ['powerlifting', 'olympic weightlifting', 'strongman']) {
        expect(bench.copyWith(category: () => category).isBigLift, isTrue, reason: category);
      }
      for (final category in ['stretching', 'plyometrics', 'cardio']) {
        expect(bench.copyWith(category: () => category).isBigLift, isFalse, reason: category);
      }
      expect(bench.copyWith(muscleGroup: MuscleGroups.core).isBigLift, isFalse,
          reason: 'a compound crunch is still a crunch');
      expect(bench.copyWith(mechanic: () => 'isolation').isBigLift, isFalse);
    });

    test('copyWith keeps everything else and can set a field to null', () {
      final custom = squat.copyWith(
          notes: () => 'Brace', isCustom: true, weightStepKg: () => 1.25, level: () => 'expert');
      expect(custom.toMap(), {
        ...squat.toMap(),
        'notes': 'Brace',
        'is_custom': 1,
        'weight_step_kg': 1.25,
        'level': 'expert',
      });
      expect(custom.copyWith(notes: () => null).notes, isNull);
      expect(custom.copyWith().toMap(), custom.toMap());
      expect(custom.withDetails(isUnilateral: true, weakerSide: Side.left).weightStepKg, 1.25,
          reason: 'the older helpers keep the new fields');
    });

    test('reads rows from before v4', () {
      final e = Exercise.fromMap(
          {'id': 'x', 'name': 'Squat', 'muscle_group': 'Legs', 'equipment_type': 'Barbell'});
      expect((e.isCustom, e.level, e.archivedAt, e.isArchived), (false, null, null, false));
    });

    test('v6 fields: defaults, a row round trip and copyWith', () {
      expect((squat.tracking, squat.bodyweightFactor, squat.loadCount, squat.unitOverride),
          (ExerciseTracking.weightReps, 0.0, 1, null));
      expect([squat.primaryMuscles, squat.secondaryMuscles], [isEmpty, isEmpty]);
      final row = squat.toMap();
      expect((row['tracking'], row['bodyweight_factor'], row['load_count'], row['primary_muscles'],
          row['secondary_muscles'], row['unit_override']), ('weightReps', 0.0, 1, null, null, null),
          reason: "the columns' defaults, written out");

      final dips = squat.copyWith(
        tracking: ExerciseTracking.bodyweight,
        bodyweightFactor: 1,
        loadCount: 2,
        primaryMuscles: const ['triceps'],
        secondaryMuscles: const ['chest', 'shoulders'],
        unitOverride: () => WeightUnit.lb,
      );
      expect(dips.toMap(), {
        ...row,
        'tracking': 'bodyweight',
        'bodyweight_factor': 1.0,
        'load_count': 2,
        'primary_muscles': '["triceps"]',
        'secondary_muscles': '["chest","shoulders"]',
        'unit_override': 'lb',
      });
      final back = Exercise.fromMap(dips.toMap());
      expect(back.toMap(), dips.toMap());
      expect(back.primaryMuscles, ['triceps']);
      expect(back.secondaryMuscles, ['chest', 'shoulders']);
      expect(dips.copyWith(unitOverride: () => null).unitOverride, isNull);
      expect(dips.copyWith(name: 'Ring Dips').tracking, ExerciseTracking.bodyweight,
          reason: 'copyWith keeps the v6 fields');
    });

    test('v6 columns read leniently: a bad value is the default, never a crash', () {
      final base = squat.toMap();
      final e = Exercise.fromMap({
        ...base,
        'tracking': 'juggling',
        'bodyweight_factor': 3,
        'load_count': 7,
        'primary_muscles': '[chest',
        'secondary_muscles': '{"a":1}',
        'unit_override': 'stone',
      });
      expect((e.tracking, e.bodyweightFactor, e.loadCount, e.unitOverride),
          (ExerciseTracking.weightReps, 1.0, 1, null));
      expect([e.primaryMuscles, e.secondaryMuscles], [isEmpty, isEmpty]);
      expect(Exercise.fromMap({...base, 'primary_muscles': '["lats", 3]'}).primaryMuscles, ['lats']);
    });
  });

  group('ExerciseTracking', () {
    test('stored names are the CHECK vocabulary; anything else is null', () {
      expect(ExerciseTracking.values.map((t) => t.dbName),
          ['weightReps', 'bodyweight', 'assisted', 'duration', 'cardio']);
      expect(ExerciseTracking.fromDbName('cardio'), ExerciseTracking.cardio);
      expect(ExerciseTracking.fromDbName('weight_reps'), isNull);
      expect(ExerciseTracking.fromDbName(null), isNull);
    });

    test('what each one logs and counts (logging.md §2.6, §14, §17)', () {
      Map<ExerciseTracking, List<Object?>> table() => {
            for (final t in ExerciseTracking.values)
              t: [t.usesReps, t.usesWeight, t.weightIsOptional, t.weightLabel, t.usesDuration,
                t.usesDistance, t.usesBodyweight, t.countsForVolume, t.countsAsHardSet],
          };
      expect(table(), {
        ExerciseTracking.weightReps: [true, true, false, 'Weight', false, false, false, true, true],
        ExerciseTracking.bodyweight: [true, true, true, 'Added', false, false, true, true, true],
        ExerciseTracking.assisted: [true, true, false, 'Assistance', false, false, true, true, true],
        ExerciseTracking.duration: [false, true, true, 'Added', true, false, false, false, true],
        ExerciseTracking.cardio: [false, false, false, null, true, true, false, false, false],
      });
      expect(ExerciseTracking.values.map((t) => t.label).toSet(), hasLength(5));
    });
  });

  group('RoutineExercise', () {
    const item = RoutineExercise(
      id: 'i',
      routineId: 'r',
      exerciseId: 'x',
      targetSets: 3,
      targetReps: 8,
      targetWeight: 60,
      orderInRoutine: 0,
    );

    test('rep range helpers', () {
      expect((item.repsMax, item.hasRange, item.targetRepsLabel), (8, false, '8'));
      final range = item.copyWith(targetRepsMax: () => 12);
      expect((range.repsMax, range.hasRange, range.targetRepsLabel), (12, true, '8–12'));
      expect(item.copyWith(targetRepsMax: () => 8).hasRange, isFalse);
    });

    test('copyWith changes only what it is given', () {
      final full = item.copyWith(
        targetRpe: () => 8,
        progression: () => ProgressionRule.linear,
        warmupSets: 2,
        setRestOverrides: const [null, 150],
        nextRestSeconds: () => 0,
      );
      expect(full.copyWith(targetWeight: 62.5).toMap(), {...full.toMap(), 'target_weight': 62.5});
      final cleared = full.copyWith(targetRpe: () => null, progression: () => null);
      expect((cleared.targetRpe, cleared.progression, cleared.warmupSets), (null, null, 2));
    });

    test('v6 targets: a timed and a distance target round trip and copyWith keeps them', () {
      final hold = item.copyWith(targetReps: 0, targetDurationSeconds: () => 60);
      final run = item.copyWith(
          targetReps: 0, targetDurationSeconds: () => 1500, targetDistanceM: () => 5000);
      for (final i in [hold, run]) {
        expect(RoutineExercise.fromMap(i.toMap()).toMap(), i.toMap());
      }
      expect((run.toMap()['target_duration_seconds'], run.toMap()['target_distance_m']),
          (1500, 5000.0));
      expect(run.copyWith(targetSets: 2).targetDistanceM, 5000);
      expect(run.copyWith(targetDistanceM: () => null).targetDistanceM, isNull);
      final old = RoutineExercise.fromMap({...item.toMap()}
        ..remove('target_duration_seconds')
        ..remove('target_distance_m')
        ..remove('set_plan')
        ..remove('training_max_kg'));
      expect((old.targetDurationSeconds, old.targetDistanceM, old.setPlan, old.trainingMaxKg),
          (null, null, null, null));
    });

    test('a time or distance of 0 is written as none: the columns hold above 0 or NULL', () {
      final zero = item.copyWith(targetDurationSeconds: () => 0, targetDistanceM: () => 0);
      expect((zero.toMap()['target_duration_seconds'], zero.toMap()['target_distance_m']),
          (null, null));
    });

    test('a stored set plan is written back as it was until it is replaced', () {
      // A newer build's plan: a key this build doesn't know, and one it
      // refuses (more sets than it allows).
      const newer = '[{"reps":5,"pct":85,"amrap":true,"tempo":"31X1"}]';
      final tooLong = '[${List.filled(SetPlan.maxSets + 1, '{"reps":3}').join(',')}]';
      for (final text in [newer, tooLong]) {
        final read = RoutineExercise.fromMap({...item.toMap(), 'set_plan': text});
        expect(read.toMap()['set_plan'], text);
        final edited = read.copyWith(targetSets: 5, supersetGroup: () => 0);
        expect(edited.toMap()['set_plan'], text, reason: 'an edit of something else keeps it');
        final grouped = RoutineExercise.withSupersets([edited, item], [7, 7]).first;
        expect((grouped.supersetGroup, grouped.toMap()['set_plan']), (0, text));
        expect(read.copyWith(setPlan: () => null).toMap()['set_plan'], isNull,
            reason: 'cleared on purpose');
      }
      final read = RoutineExercise.fromMap({...item.toMap(), 'set_plan': newer});
      expect(read.setPlan, SetPlan(const [PlannedSet(reps: 5, percent: 85, amrap: true)]));
      final replaced = read.copyWith(setPlan: () => SetPlan(const [PlannedSet(reps: 3)]));
      expect(replaced.toMap()['set_plan'], '[{"reps":3}]');
      expect(RoutineExercise.fromMap(item.toMap()).toMap()['set_plan'], isNull);
    });

    test('reads rows from before v4 with neutral values', () {
      final old = RoutineExercise.fromMap({
        'id': 'i', 'routine_id': 'r', 'exercise_id': 'x', 'target_sets': 3, 'target_reps': 5,
        'target_weight': 100, 'order_in_routine': 0, 'rest_seconds': 150,
      });
      expect((old.targetRepsMax, old.progression, old.warmupSets, old.nextRestSeconds),
          (null, null, 0, null));
      expect(old.setRestOverrides, isEmpty);
      // An unknown rule is none (roadmap §4.11), and saves as none.
      final unknown = RoutineExercise.fromMap({...old.toMap(), 'progression': 'mystery'});
      expect(unknown.progression, ProgressionRule.none);
      expect(unknown.toMap()['progression'], 'none');
    });
  });

  group('SetEntry', () {
    const set = SetEntry(
        id: 's', sessionId: 'w', exerciseId: 'x', actualReps: 5, actualWeight: 100, setNumber: 1);

    test('defaults to a normal, first-occurrence set', () {
      expect((set.setType, set.effort, set.loggedAt, set.occurrence),
          (SetType.normal, null, null, 0));
    });

    test('RPE and effort are mutually exclusive', () {
      expect(() => set.copyWith(rpe: () => 8, effort: () => Effort.hard), throwsAssertionError);
      final rated = set.copyWith(effort: () => Effort.good);
      expect(rated.copyWith(effort: () => null, rpe: () => 8).rpe, 8);
      // A hand-written row with both keeps the RPE instead of failing.
      final both = SetEntry.fromMap({...set.toMap(), 'rpe': 8.0, 'effort': 'hard'});
      expect((both.rpe, both.effort), (8.0, null));
    });

    test('copyWith keeps the new fields', () {
      final logged = set.copyWith(
          setType: SetType.drop, loggedAt: () => DateTime(2026, 9, 1), occurrence: 1);
      expect(logged.copyWith(actualReps: 6).toMap(), {...logged.toMap(), 'actual_reps': 6});
      expect(logged.copyWith(loggedAt: () => null).loggedAt, isNull);
    });

    test('a hold and a run: time and distance round trip; older rows have neither', () {
      final hold = set.copyWith(actualReps: 0, actualWeight: 10, durationSeconds: () => 45);
      final run = set.copyWith(
          actualReps: 0, actualWeight: 0, durationSeconds: () => 1530, distanceM: () => 5200);
      expect((hold.toMap()['duration_seconds'], hold.toMap()['distance_m']), (45, null));
      for (final s in [hold, run]) {
        expect(SetEntry.fromMap(s.toMap()).toMap(), s.toMap());
      }
      expect(SetEntry.fromMap({...run.toMap(), 'distance_m': 5200}).distanceM, 5200.0,
          reason: 'an integer distance reads as a double');
      expect(run.copyWith(actualReps: 1).distanceM, 5200, reason: 'copyWith keeps them');
      expect(run.copyWith(distanceM: () => null).distanceM, isNull);
      final old = SetEntry.fromMap({...set.toMap()}..remove('duration_seconds')..remove('distance_m'));
      expect((old.durationSeconds, old.distanceM), (null, null));
      expect([set.hasMetric, hold.hasMetric, run.hasMetric], [true, true, true]);
      expect(set.copyWith(actualReps: 0).hasMetric, isFalse, reason: 'the metric CHECK refuses it');
      expect(hold.volume, 0, reason: 'no reps, no load volume');
      final zero = set.copyWith(durationSeconds: () => 0, distanceM: () => 0);
      expect((zero.toMap()['duration_seconds'], zero.toMap()['distance_m']), (null, null),
          reason: 'not timed is stored one way: NULL');
    });
  });

  test('WorkoutSession: v4 fields, state getters and copyWith', () {
    final s = WorkoutSession(id: 'w', date: DateTime(2026, 9, 1), durationSeconds: 0);
    expect((s.pausedSeconds, s.isPaused, s.isDeleted, s.isFinished), (0, false, false, false));
    final paused = s.copyWith(pausedAt: () => DateTime(2026, 9, 1, 0, 30), name: () => 'Legs');
    expect((paused.isPaused, paused.name), (true, 'Legs'));
    expect(paused.copyWith(pausedAt: () => null, pausedSeconds: 60).toMap(),
        {...paused.toMap(), 'paused_at': null, 'paused_seconds': 60});
    expect(WorkoutSession.fromMap(paused.toMap()).toMap(), paused.toMap());
    expect(s.copyWith(deletedAt: () => DateTime(2026, 9, 2)).isDeleted, isTrue);
  });

  test('Routine and Program copyWith and maps', () {
    final r = Routine(id: 'r', name: 'Push', createdAt: DateTime(2026));
    final day = r.copyWith(programId: () => 'p', programDay: () => 1, position: 3);
    expect(Routine.fromMap(day.toMap()).toMap(), day.toMap());
    expect(day.copyWith(programId: () => null).programId, isNull);
    expect(Routine.fromMap({'id': 'r', 'name': 'Push', 'created_at': 0}).position, 0);
    final filed = r.copyWith(folder: () => 'Summer');
    expect(Routine.fromMap(filed.toMap()).folder, 'Summer');
    expect(filed.copyWith(folder: () => null).folder, isNull);
    expect(Routine.fromMap({...r.toMap(), 'folder': '  '}).folder, isNull, reason: 'blank is none');

    final p = Program(id: 'p', templateId: 'b1', name: 'Starter', startedAt: DateTime(2026));
    expect(p.isActive, isTrue);
    final ended = p.copyWith(archivedAt: () => DateTime(2026, 2));
    expect(ended.isActive, isFalse);
    expect(Program.fromMap(ended.toMap()).toMap(), ended.toMap());
    expect(ended.copyWith(archivedAt: () => null).isActive, isTrue);
  });
}
