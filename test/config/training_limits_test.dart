import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/training_limits.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/barbell.dart';

/// Start weights and steps by equipment (roadmap §4.4).
void main() {
  final library = LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());
  final byId = {for (final e in [...seedExercises, ...library.exercises]) e.id: e};

  const kg = WeightUnit.kg;
  const lb = WeightUnit.lb;

  Exercise lift(String name, String equipment, {String muscle = MuscleGroups.chest}) =>
      Exercise(id: 'x-$name', name: name, muscleGroup: muscle, equipmentType: equipment);

  test('every step override is a bundled exercise moved to other known equipment', () {
    expect(kStepOverrides, isNotEmpty);
    for (final MapEntry(key: id, value: equipment) in kStepOverrides.entries) {
      final exercise = byId[id];
      expect(exercise, isNotNull, reason: '$id is in the bundled library');
      expect(EquipmentTypes.all, contains(equipment), reason: id);
      expect(equipment, isNot(exercise!.equipmentType), reason: '$id: the override changes nothing');
      expect(exercise.stepEquipment, equipment);
    }
    // The roadmap's example: filed under Kettlebell, done with a dumbbell.
    expect(byId['fedb-Goblet_Squat']!.equipmentType, 'Kettlebell');
    expect(kStepOverrides['fedb-Goblet_Squat'], 'Dumbbell');
  });

  group('start weights', () {
    test('in kg: Barbell 20, EZ bar 10, Dumbbell 5, Kettlebell 8, Machine and Cable 10, else 0', () {
      expect({for (final e in EquipmentTypes.all) e: TrainingLimits.startWeight(e, kg)}, {
        'Barbell': 20,
        'Dumbbell': 5,
        'Machine': 10,
        'Cable': 10,
        'Bodyweight': 0,
        'Kettlebell': 8,
        'EZ bar': 10,
        'Band': 0,
        'Medicine ball': 0,
        'Exercise ball': 0,
        'Foam roller': 0,
        'Other': 0,
      });
      expect(TrainingLimits.startWeight('Something new', kg), 0, reason: 'unknown equipment');
    });

    test('in lb they round down to 5 lb, but the bar is 45 lb', () {
      expect(TrainingLimits.startWeight('Barbell', lb), 45, reason: '20 kg is 44.1 lb: a 45 lb bar');
      expect(TrainingLimits.startWeight('Kettlebell', lb), 15, reason: '8 kg is 17.6 lb');
      expect(TrainingLimits.startWeight('Dumbbell', lb), 10, reason: '5 kg is 11 lb');
      expect(TrainingLimits.startWeight('EZ bar', lb), 20);
      expect(TrainingLimits.startWeight('Machine', lb), 20);
      expect(TrainingLimits.startWeight('Cable', lb), 20);
      expect(TrainingLimits.startWeight('Bodyweight', lb), 0);
      for (final e in EquipmentTypes.all) {
        expect(TrainingLimits.startWeight(e, lb) % 5, 0, reason: e);
      }
    });

    test('stored in kg, they show as the same round number again', () {
      expect(TrainingLimits.startWeightKg('Barbell', kg), 20);
      final bar = TrainingLimits.startWeightKg('Barbell', lb);
      expect(bar, closeTo(20.41, 0.01));
      expect(lb.format(bar, withUnit: false), '45');
      expect(lb.format(TrainingLimits.startWeightKg('Kettlebell', lb), withUnit: false), '15');
    });

    test('the plate maths and the warm-up floor load the same bar', () {
      expect(TrainingLimits.barWeight(kg), 20);
      expect(TrainingLimits.barWeight(lb), 45);
      expect(PlateMath.load(20, kg).barWeight, 20);
      expect(PlateMath.load(lb.toKg(135), lb).barWeight, 45);
      expect(plateSummary(lb.toKg(135), lb), '45 + 2×45');
    });
  });

  group('steps', () {
    test("the workout's ± on a bar stays 2.5 kg / 5 lb, upper or lower body", () {
      expect(TrainingLimits.fineStep(kg), 2.5);
      expect(TrainingLimits.fineStep(lb), 5);
      expect(kg.step, TrainingLimits.fineStep(kg));
      expect(lb.step, TrainingLimits.fineStep(lb));
      final squat = lift('Back Squat', 'Barbell', muscle: MuscleGroups.legs);
      final curl = lift('EZ Bar Curl', 'EZ bar', muscle: MuscleGroups.arms);
      for (final bar in [squat, curl]) {
        expect(TrainingLimits.workoutStep(bar, kg), 2.5, reason: bar.name);
        expect(TrainingLimits.workoutStep(bar, lb), 5, reason: bar.name);
      }
      expect(TrainingLimits.nudge(squat, kg, 100, 1), 102.5, reason: 'microloading, not the 5 kg jump');
      expect(TrainingLimits.nudge(squat, kg, 101, -1), 98.5, reason: 'no snapping on a bar');
      expect(lb.fromKg(TrainingLimits.nudge(squat, lb, lb.toKg(225), 1)), closeTo(230, 1e-9));
    });

    group("the workout's ± on a rack, a stack or a shelf goes to the next weight there", () {
      const egypt = StepPrefs(dumbbellKg: 2.0);
      final dumbbell = lift('Dumbbell Bench Press', 'Dumbbell');
      final cable = lift('Cable Row', 'Cable', muscle: MuscleGroups.back);
      final kettlebell = lift('Kettlebell Swing', 'Kettlebell', muscle: MuscleGroups.legs);

      test('a 2 kg dumbbell rack: 12 to 14 or 10; an off-grid 13 to 14 or 12', () {
        expect(TrainingLimits.workoutStep(dumbbell, kg, prefs: egypt), 2);
        expect(TrainingLimits.nudge(dumbbell, kg, 12, 1, prefs: egypt), 14);
        expect(TrainingLimits.nudge(dumbbell, kg, 12, -1, prefs: egypt), 10);
        expect(TrainingLimits.nudge(dumbbell, kg, 13, 1, prefs: egypt), 14);
        expect(TrainingLimits.nudge(dumbbell, kg, 13, -1, prefs: egypt), 12);
        expect(TrainingLimits.nudge(dumbbell, kg, 2, -1, prefs: egypt), 0, reason: 'never below 0');
        expect(TrainingLimits.nudge(dumbbell, kg, 12, 1), 12.5, reason: 'the default 2.5 kg rack');
      });

      test('a 5 kg stack: 40 to 45 or 35; a kettlebell shelf: 16 to 20', () {
        expect(TrainingLimits.nudge(cable, kg, 40, 1), 45);
        expect(TrainingLimits.nudge(cable, kg, 40, -1), 35);
        expect(TrainingLimits.nudge(cable, kg, 42.5, 1), 45);
        expect(TrainingLimits.nudge(cable, kg, 40, 1, prefs: const StepPrefs(machineKg: 2.5)), 42.5);
        expect(TrainingLimits.nudge(kettlebell, kg, 16, 1), 20);
        expect(TrainingLimits.nudge(kettlebell, kg, 16, -1), 12);
      });

      test('in lb a stack and a kettlebell keep 5 lb, as dumbbells do', () {
        for (final ex in [dumbbell, cable, kettlebell]) {
          expect(TrainingLimits.workoutStep(ex, lb, prefs: egypt), 5, reason: ex.name);
        }
        expect(lb.fromKg(TrainingLimits.nudge(cable, lb, lb.toKg(100), 1)), closeTo(105, 1e-9));
        expect(lb.fromKg(TrainingLimits.nudge(cable, lb, lb.toKg(102), -1)), closeTo(100, 1e-9));
      });

      test("an exercise's own step moves exactly that, and added weight the fine step", () {
        final own = dumbbell.copyWith(weightStepKg: () => 1.0);
        expect(TrainingLimits.workoutStep(own, kg, prefs: egypt), 1);
        expect(TrainingLimits.nudge(own, kg, 12.5, 1, prefs: egypt), 13.5, reason: 'no snapping');
        final dip = Exercise(
            id: 'x-dip', name: 'Dip', muscleGroup: MuscleGroups.chest, equipmentType: 'Bodyweight',
            tracking: ExerciseTracking.bodyweight);
        expect(TrainingLimits.workoutStep(dip, kg), 2.5);
        expect(TrainingLimits.nudge(dip, kg, 10, 1), 12.5);
      });
    });

    test('the table by equipment, in kg and lb', () {
      final squat = lift('Back Squat', 'Barbell', muscle: MuscleGroups.legs);
      final bench = lift('Bench Press', 'Barbell');
      final ez = lift('EZ Bar Curl', 'EZ bar', muscle: MuscleGroups.arms);
      final dumbbell = lift('Dumbbell Press', 'Dumbbell');
      final kettlebell = lift('Kettlebell Swing', 'Kettlebell', muscle: MuscleGroups.legs);
      final machine = lift('Leg Press', 'Machine', muscle: MuscleGroups.legs);
      final cable = lift('Cable Row', 'Cable', muscle: MuscleGroups.back);
      expect([for (final e in [squat, bench, ez, dumbbell, kettlebell, machine, cable]) TrainingLimits.stepFor(e, kg)],
          [5, 2.5, 2.5, 2.5, 4, 5, 5]);
      expect([for (final e in [squat, bench, ez, dumbbell, kettlebell, machine, cable]) TrainingLimits.stepFor(e, lb)],
          [10, 5, 5, 5, 10, 10, 10]);
    });

    test('bodyweight, band and other progress by reps (no step)', () {
      for (final equipment in ['Bodyweight', 'Band', 'Other', 'Medicine ball', 'Exercise ball', 'Foam roller']) {
        expect(TrainingLimits.stepFor(lift('Push-up', equipment), kg), isNull, reason: equipment);
        expect(TrainingLimits.stepFor(lift('Push-up', equipment), lb), isNull, reason: equipment);
      }
    });

    test('a deadlift is lower body (5 kg) though the library files it under Back', () {
      final deadlift = byId['fedb-Barbell_Deadlift']!;
      expect(deadlift.muscleGroup, MuscleGroups.back);
      expect(deadlift.isLowerBody, isTrue);
      expect(TrainingLimits.stepFor(deadlift, kg), 5);
      expect(TrainingLimits.stepFor(deadlift, lb), 10);
      // The other hip hinges filed under Back load the same way.
      expect(TrainingLimits.stepFor(byId['fedb-Rack_Pulls']!, kg), 5);
      expect(TrainingLimits.stepFor(byId['fedb-Stiff_Leg_Barbell_Good_Morning']!, kg), 5);
      // Rows and shrugs are filed under Back too, and stay upper body.
      expect(TrainingLimits.stepFor(byId['fedb-Bent_Over_Barbell_Row']!, kg), 2.5);
      expect(TrainingLimits.stepFor(byId['fedb-Clean_Shrug']!, kg), 2.5);
      expect(TrainingLimits.stepFor(byId['seed-back-squat']!, kg), 5);
      expect(TrainingLimits.stepFor(byId['seed-bench-press']!, kg), 2.5);
    });

    test('the dumbbell 2.0 and machine 2.5 preferences apply in kg only', () {
      final dumbbell = byId['fedb-Dumbbell_Bench_Press']!;
      final machine = lift('Chest Press', 'Machine');
      const egypt = StepPrefs(dumbbellKg: 2.0, machineKg: 2.5);
      expect(TrainingLimits.stepFor(dumbbell, kg, prefs: egypt), 2.0);
      expect(TrainingLimits.stepFor(machine, kg, prefs: egypt), 2.5);
      expect(TrainingLimits.stepFor(dumbbell, kg), 2.5, reason: 'the default');
      expect(TrainingLimits.stepFor(machine, kg), 5);
      expect(TrainingLimits.stepFor(dumbbell, lb, prefs: egypt), 5, reason: 'lb is fixed');
      expect(TrainingLimits.stepFor(machine, lb, prefs: egypt), 10);
      // The goblet squat is filed under Kettlebell, done with a dumbbell.
      expect(TrainingLimits.stepFor(byId['fedb-Goblet_Squat']!, kg, prefs: egypt), 2.0);
    });

    test("an exercise's own step wins over the table, rounded to 2.5 lb in pounds", () {
      final bench = byId['seed-bench-press']!.copyWith(weightStepKg: () => 1.25);
      expect(TrainingLimits.stepFor(bench, kg), 1.25);
      expect(TrainingLimits.stepFor(bench, lb), 2.5, reason: '1.25 kg is 2.76 lb');
      final pushUp = lift('Weighted Push-up', 'Bodyweight').copyWith(weightStepKg: () => 5);
      expect(TrainingLimits.stepFor(pushUp, kg), 5, reason: 'even where the table has none');
      expect(TrainingLimits.stepFor(pushUp, lb), 10);
      final tiny = bench.copyWith(weightStepKg: () => 0.25);
      expect(TrainingLimits.stepFor(tiny, lb), 2.5, reason: 'at least the smallest pair of plates');
    });

    test('every bundled exercise has a step or is in reps mode', () {
      for (final e in byId.values) {
        final step = TrainingLimits.stepFor(e, kg);
        if (step == null) {
          // Equipment with no load, or (schema v6) a tracking whose weight
          // isn't the load: bodyweight reps, a hold, cardio.
          expect(
              ['Bodyweight', 'Band', 'Other', 'Medicine ball', 'Exercise ball', 'Foam roller']
                      .contains(e.stepEquipment) ||
                  !TrainingLimits.movesByWeight(e),
              isTrue,
              reason: e.id);
        } else {
          expect([2.5, 4, 5], contains(step), reason: e.id);
          expect(TrainingLimits.movesByWeight(e), isTrue, reason: e.id);
        }
      }
    });
  });

  // The merge of main into p8: P5a's table meets P8's tracking and load
  // count (logging.md §2.6, §17.3).
  group('v6 tracking and load count', () {
    test('bodyweight reps, holds and cardio start at no weight and progress by reps or time, '
        'whatever their equipment', () {
      final treadmill = byId['fedb-Running_Treadmill']!;
      final rower = byId['fedb-Rowing_Stationary']!;
      final plyo = byId['fedb-Plyo_Kettlebell_Pushups']!;
      final plank = byId['fedb-Plank']!;
      expect([treadmill.tracking, rower.tracking, plyo.tracking, plank.tracking], [
        ExerciseTracking.cardio,
        ExerciseTracking.cardio,
        ExerciseTracking.bodyweight,
        ExerciseTracking.duration,
      ]);
      expect([treadmill.equipmentType, plyo.equipmentType], ['Machine', 'Kettlebell'],
          reason: 'equipment the table loads');
      for (final e in [treadmill, rower, plyo, plank]) {
        expect(TrainingLimits.movesByWeight(e), isFalse, reason: e.id);
        expect(TrainingLimits.stepFor(e, kg), isNull, reason: e.id);
        expect(TrainingLimits.stepFor(e, lb), isNull, reason: e.id);
        expect(TrainingLimits.startWeightFor(e, kg), 0, reason: e.id);
        expect(TrainingLimits.startWeightFor(e, lb), 0, reason: e.id);
      }
      // The same row tracked by weight × reps gets the table again.
      final machineRun = treadmill.copyWith(tracking: ExerciseTracking.weightReps);
      expect(TrainingLimits.stepFor(machineRun, kg), 5);
      expect(TrainingLimits.startWeightFor(machineRun, kg), 10);
    });

    test('assisted work moves its assistance by the equipment; an own step still wins on '
        'bodyweight work but never on cardio', () {
      final assisted = lift('Assisted Pull-up', 'Machine', muscle: MuscleGroups.back)
          .copyWith(tracking: ExerciseTracking.assisted);
      expect(TrainingLimits.movesByWeight(assisted), isTrue);
      expect(TrainingLimits.stepFor(assisted, kg), 5,
          reason: 'a size: progression takes the assistance off by it (P5b)');
      expect(TrainingLimits.startWeightFor(assisted, kg), 10,
          reason: 'the help it starts with, not a deload floor');
      // A belt on a dip: the lifter said how far its added weight moves.
      final dip = byId['fedb-Dips_-_Triceps_Version']!.copyWith(weightStepKg: () => 2.5);
      expect(dip.tracking, ExerciseTracking.bodyweight);
      expect(TrainingLimits.stepFor(dip, kg), 2.5);
      expect(TrainingLimits.startWeightFor(dip, kg), 0, reason: 'added weight starts at none');
      final run = byId['fedb-Running_Treadmill']!.copyWith(weightStepKg: () => 2.5);
      expect(TrainingLimits.stepFor(run, kg), isNull, reason: 'cardio has no weight');
    });

    test('weight × reps exercises are as before: the equipment table and start weight', () {
      var checked = 0;
      for (final e in byId.values.where((e) => e.tracking == ExerciseTracking.weightReps)) {
        for (final unit in WeightUnit.values) {
          expect(TrainingLimits.startWeightFor(e, unit),
              TrainingLimits.startWeightKg(e.equipmentType, unit), reason: e.id);
          expect(TrainingLimits.stepFor(e, unit),
              TrainingLimits.equipmentStep(e.stepEquipment, unit, lowerBody: e.isLowerBody),
              reason: e.id);
        }
        checked++;
      }
      expect(checked, greaterThan(600));
    });

    test('a load count of 2 changes neither: weights and steps are per dumbbell', () {
      final press = byId['fedb-Dumbbell_Bench_Press']!;
      final both = press.copyWith(loadCount: 2);
      for (final unit in WeightUnit.values) {
        expect(TrainingLimits.startWeightFor(both, unit), TrainingLimits.startWeightFor(press, unit));
        expect(TrainingLimits.stepFor(both, unit), TrainingLimits.stepFor(press, unit));
      }
      expect(TrainingLimits.startWeightFor(both, kg), 5, reason: 'per hand');
      expect(TrainingLimits.stepFor(both, kg), 2.5);
    });
  });

  test('a keypad slip: ten times, or a digit typed twice (F267)', () {
    for (final (typed, from) in [(1000.0, 100.0), (55.0, 5.0), (622.5, 62.5), (88.0, 8.0), (122.0, 12.0), (25.0, 2.5)]) {
      expect(TrainingLimits.isKeypadSlip(typed, from), isTrue, reason: '$from as $typed');
    }
    for (final (typed, from) in [(105.0, 100.0), (8.0, 5.0), (100.0, 1000.0), (15.0, 5.0), (65.0, 62.5), (5.0, 0.0)]) {
      expect(TrainingLimits.isKeypadSlip(typed, from), isFalse, reason: '$from as $typed');
    }
  });
}
