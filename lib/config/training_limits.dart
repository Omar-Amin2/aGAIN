import '../models/exercise.dart';
import '../utils/units.dart';

/// Library exercises filed under equipment whose weight step doesn't fit
/// how they are done, keyed by exercise id: the equipment whose step they
/// use instead. An exercise's step is its own `weightStepKg`, else the step
/// of the equipment here, else that of its own equipment
/// (`Exercise.stepEquipment`, [TrainingLimits.stepFor]).
///
/// The free-exercise-db tags that only change the name (an EZ bar curl
/// filed under Barbell) are left out: both bars move in the same step for
/// the upper body.
const kStepOverrides = <String, String>{
  // Filed under Kettlebell, but usually done holding one dumbbell; a 4 kg
  // kettlebell jump from the 8 kg start is half as much again.
  'fedb-Goblet_Squat': 'Dumbbell',
};

/// The lifter's own weight steps (Training settings, roadmap §4.2), in kg.
/// They only apply in kg: in lb a dumbbell moves 5 lb and a stack 10 lb
/// whatever is set here ([TrainingLimits.stepFor]).
class StepPrefs {
  const StepPrefs({this.dumbbellKg = defaultDumbbellKg, this.machineKg = defaultMachineKg});

  /// The pair of dumbbells after this one: 2.5 kg, or 2 kg on the racks
  /// common in Egypt (2, 4, 6, 8…).
  final double dumbbellKg;

  /// One pin on a weight stack: 5 kg, or 2.5 kg on stacks with half plates.
  final double machineKg;

  static const defaultDumbbellKg = 2.5;
  static const defaultMachineKg = 5.0;

  /// What each step can be set to; the first is the default.
  static const dumbbellOptions = [2.5, 2.0];
  static const machineOptions = [5.0, 2.5];

  @override
  bool operator ==(Object other) =>
      other is StepPrefs && other.dumbbellKg == dumbbellKg && other.machineKg == machineKg;

  @override
  int get hashCode => Object.hash(dumbbellKg, machineKg);

  @override
  String toString() => 'StepPrefs(dumbbell $dumbbellKg kg, machine $machineKg kg)';
}

/// Start weights and weight steps by equipment (roadmap §4.4): the one
/// place that says what an exercise starts at with nothing to go by, how
/// far its weight moves when progression adds some, and how fine the
/// workout's ± is.
abstract final class TrainingLimits {
  /// What an exercise of each equipment starts at in kg, for a Beginner's
  /// new routine item with no history and the plate maths' empty bar. A
  /// dumbbell is per hand. Anything not listed (bodyweight, band, other)
  /// starts at 0.
  static const startWeightsKg = <String, double>{
    'Barbell': 20,
    'EZ bar': 10,
    'Dumbbell': 5,
    'Kettlebell': 8,
    'Machine': 10,
    'Cable': 10,
  };

  /// Start weights in lb that aren't [startWeightsKg] rounded down to 5 lb:
  /// a pound gym's bar is 45 lb (20.4 kg), not 40.
  static const _startWeightsLb = <String, double>{'Barbell': 45};

  /// What [equipment] starts at, in [unit]: [startWeightsKg], in lb rounded
  /// down to 5 lb (8 kg is 15 lb) except the 45 lb bar. 0 for equipment
  /// with no start weight.
  static double startWeight(String equipment, WeightUnit unit) {
    final kg = startWeightsKg[equipment] ?? 0;
    if (unit == WeightUnit.kg) return kg;
    return _startWeightsLb[equipment] ?? (unit.fromKg(kg) / 5).floor() * 5.0;
  }

  /// [startWeight] in kg, the unit everything is stored in: 45 lb is
  /// 20.41 kg, which shows as 45 lb again.
  static double startWeightKg(String equipment, WeightUnit unit) =>
      unit.toKg(startWeight(equipment, unit));

  /// Whether [exercise]'s logged weight is the load its progression moves
  /// (schema v6's `tracking`, logging.md §2.6): weight × reps, and the
  /// assistance of assisted work. A bodyweight move or a hold only has
  /// optional added weight ("+ Add weight"), and cardio has none, so they
  /// start at no weight and progress by reps or time, whatever equipment
  /// the library files them under (a treadmill is a Machine, plyo push-ups
  /// a Kettlebell).
  ///
  /// Assisted work moves the other way. Its weight is help taken off the
  /// body, so less of it is progress (its record is the least assistance,
  /// `leastAssistance` in logging.md §8.1, shown as "−20 × 8"). Progression
  /// takes [stepFor] off it rather than adding it, down to 0, and a deload
  /// adds help back; its [startWeightFor] is the help it starts with, not
  /// a floor a deload stops at. A reader of this or [stepFor] that moves
  /// weight must check `ExerciseTracking.assisted` for the direction.
  static bool movesByWeight(Exercise exercise) =>
      exercise.tracking.usesWeight && !exercise.tracking.weightIsOptional;

  /// What [exercise] starts at with nothing to go by, in kg for [unit]:
  /// its equipment's [startWeightKg] when it [movesByWeight], else 0.
  ///
  /// [Exercise.loadCount] changes nothing here: a weight is logged per
  /// dumbbell either way (it only counts twice in volume), so the start
  /// weight stays per hand, like [startWeightsKg]' dumbbell.
  static double startWeightFor(Exercise exercise, WeightUnit unit) =>
      movesByWeight(exercise) ? startWeightKg(exercise.equipmentType, unit) : 0;

  /// The bar the plate maths loads and warm-ups never go below: a
  /// barbell's [startWeight] (20 kg, 45 lb).
  static double barWeight(WeightUnit unit) => startWeight('Barbell', unit);

  /// A starter program's start weight for [exercise], [kg] as the program
  /// lists it, in what a lifter on [unit] can load, returned in kg (the
  /// unit everything is stored in).
  ///
  /// In kg it is the program's own number. In lb it is rounded down to the
  /// exercise's lb step ([stepFor]: 40 kg on a leg press is 88 lb, so 80
  /// lb), at least one step for anything above 0, and never under the 45 lb
  /// bar for a barbell (20 kg is 45 lb, not 40). Bodyweight work (0, or
  /// reps mode with no step) stays 0.
  static double programStartKg(double kg, Exercise exercise, WeightUnit unit) {
    if (kg <= 0) return 0;
    if (unit == WeightUnit.kg) return kg;
    final step = stepFor(exercise, unit) ?? fineStep(unit);
    var lb = (unit.fromKg(kg) / step + 1e-9).floor() * step;
    if (lb < step) lb = step;
    if (exercise.equipmentType == 'Barbell' && lb < barWeight(unit)) lb = barWeight(unit);
    return unit.toKg(lb);
  }

  /// What a moved prefill snaps to, and the workout's ± on a bar: 2.5 kg or
  /// 5 lb, the smallest pair of plates. Progression moves by the
  /// equipment's step instead ([stepFor]), and the ± on a rack, a stack or
  /// a shelf by the weights it has ([workoutStep]).
  static double fineStep(WeightUnit unit) => unit == WeightUnit.kg ? 2.5 : 5;

  /// Whether [typed] reads as [from] with a slip of the keypad (F267): ten
  /// times it (100 as 1000), or one of its digits typed twice (5 as 55,
  /// 62.5 as 622.5). Both in the unit the lifter types in.
  static bool isKeypadSlip(double typed, double from) {
    if (from <= 0 || typed <= from) return false;
    if ((typed - from * 10).abs() < 0.01) return true;
    String digits(double v) {
      final r = (v * 100).round() / 100;
      return r == r.roundToDouble() ? '${r.round()}' : '$r';
    }

    final a = digits(typed), b = digits(from);
    if (a.length != b.length + 1) return false;
    for (var i = 0; i < b.length; i++) {
      if (b[i] != '.' && a == '${b.substring(0, i + 1)}${b.substring(i)}') return true;
    }
    return false;
  }

  /// The workout's ± on [exercise]'s weight (the set dock's steppers, the
  /// keypad's −/+), in [unit]: the smallest real change on its equipment
  /// (owner, 16 Oct; it was the [fineStep] for every exercise).
  /// - Its own step ([Exercise.weightStepKg]), exactly.
  /// - On a bar, or where [stepFor] is null (added weight on a bodyweight
  ///   move or a hold), the [fineStep]: a pair of the smallest plates is
  ///   finer than the bar's progression step (5 kg on a squat).
  /// - On dumbbells, a stack or kettlebells, which come in fixed sizes, the
  ///   equipment's [stepFor] with the lifter's [prefs] (a 2 kg rack, 5 kg
  ///   pins, 4 kg bells). In lb a stack and a kettlebell keep 5 lb: pounds
  ///   have no step setting, and stacks take 5 lb add-ons.
  static double workoutStep(Exercise exercise, WeightUnit unit, {StepPrefs prefs = const StepPrefs()}) {
    final own = exercise.weightStepKg;
    if (own != null && own > 0) return _inUnit(own, unit);
    if (!_onRack(exercise) || unit == WeightUnit.lb) return fineStep(unit);
    return stepFor(exercise, unit, prefs: prefs) ?? fineStep(unit);
  }

  /// Whether the workout's ± lands on the weights [exercise]'s equipment
  /// has ([nudge]): a dumbbell rack, a stack, a kettlebell shelf; not a
  /// bar, an own step or added weight.
  static bool _onRack(Exercise exercise) {
    final own = exercise.weightStepKg;
    if (own != null && own > 0) return false;
    if (stepFor(exercise, WeightUnit.kg) == null) return false;
    return switch (exercise.stepEquipment) {
      'Dumbbell' || 'Kettlebell' || 'Machine' || 'Cable' => true,
      _ => false,
    };
  }

  /// [kg] moved one [workoutStep] up ([direction] 1) or down (−1), in kg
  /// for [unit]. On a rack, a stack or a shelf it goes to the next weight
  /// there, strictly above or below (12 → 14 on a 2 kg rack, an off-grid
  /// 13 → 14 or 12); elsewhere exactly a step. Never below 0.
  static double nudge(Exercise exercise, WeightUnit unit, double kg, int direction,
      {StepPrefs prefs = const StepPrefs()}) {
    final step = workoutStep(exercise, unit, prefs: prefs);
    final w = unit.fromKg(kg);
    final double next;
    if (_onRack(exercise)) {
      next = direction > 0 ? ((w + 1e-6) / step).ceil() * step : ((w - 1e-6) / step).floor() * step;
    } else {
      next = w + direction.sign * step;
    }
    return next <= 0 ? 0 : unit.toKg(next);
  }

  /// How far [exercise]'s weight moves when progression adds or takes off
  /// weight, in [unit]; null for reps mode (bodyweight, band, other), where
  /// progression adds reps (or, for a hold, time) instead.
  ///
  /// In order: none for cardio (no weight); the exercise's own
  /// [Exercise.weightStepKg] (the lifter's added weight on a dip moves by
  /// it); none for an exercise that doesn't [movesByWeight] (bodyweight
  /// reps or a hold, by its v6 tracking); then the step of
  /// [kStepOverrides]' equipment for it, then its own equipment's. A
  /// weight × reps exercise gets exactly the table. [Exercise.loadCount]
  /// changes nothing: the step is per dumbbell, as the weight is logged.
  ///
  /// The step is a size, not a direction. Progression adds it, except for
  /// `ExerciseTracking.assisted`, whose weight is the assistance: there it
  /// takes the step off, since less help is progress ([movesByWeight]).
  ///
  /// | Equipment | kg | lb |
  /// |---|---|---|
  /// | Barbell, lower body ([Exercise.isLowerBody]) | 5 | 10 |
  /// | Barbell, upper body; EZ bar | 2.5 | 5 |
  /// | Dumbbell (per hand) | [StepPrefs.dumbbellKg] | 5 |
  /// | Kettlebell | 4 | 10 |
  /// | Machine, Cable | [StepPrefs.machineKg] | 10 |
  /// | Bodyweight, Band, Other | reps mode | reps mode |
  static double? stepFor(Exercise exercise, WeightUnit unit, {StepPrefs prefs = const StepPrefs()}) {
    if (!exercise.tracking.usesWeight) return null;
    final own = exercise.weightStepKg;
    if (own != null && own > 0) return _inUnit(own, unit);
    if (!movesByWeight(exercise)) return null;
    return equipmentStep(exercise.stepEquipment, unit,
        lowerBody: exercise.isLowerBody, prefs: prefs);
  }

  /// The table of [stepFor] for [equipment]; [lowerBody] only matters for a
  /// barbell.
  static double? equipmentStep(String equipment, WeightUnit unit,
      {bool lowerBody = false, StepPrefs prefs = const StepPrefs()}) {
    final kg = unit == WeightUnit.kg;
    return switch (equipment) {
      'Barbell' when lowerBody => kg ? 5 : 10,
      'Barbell' || 'EZ bar' => kg ? 2.5 : 5,
      'Dumbbell' => kg ? prefs.dumbbellKg : 5,
      'Kettlebell' => kg ? 4 : 10,
      'Machine' || 'Cable' => kg ? prefs.machineKg : 10,
      _ => null,
    };
  }

  /// An exercise's own step in kg, in [unit]: as it is in kg, and in lb the
  /// nearest 2.5 lb (at least 2.5), the smallest pair of pound plates.
  static double _inUnit(double stepKg, WeightUnit unit) {
    if (unit == WeightUnit.kg) return stepKg;
    final lb = (unit.fromKg(stepKg) / 2.5).round() * 2.5;
    return lb < 2.5 ? 2.5 : lb;
  }
}
