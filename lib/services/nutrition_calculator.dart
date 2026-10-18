import 'dart:math' as math;

/// Sex for the energy equations (they differ by it).
enum NutritionSex {
  male('Male'),
  female('Female');

  const NutritionSex(this.label);

  /// English; shown through `tr`.
  final String label;

  static NutritionSex? fromName(Object? name) => values.where((v) => v.name == name).firstOrNull;
}

/// How active the lifter's days are, outside and including training: the
/// multiplier on resting energy (the usual Harris–Benedict factors).
enum ActivityLevel {
  sedentary('Mostly sitting', 'Desk job, little walking', 1.2),
  light('Lightly active', 'On your feet some of the day', 1.375),
  moderate('Active', 'Training 3–5 days and moving most days', 1.55),
  high('Very active', 'Hard training most days, or a physical job', 1.725);

  const ActivityLevel(this.label, this.detail, this.factor);

  /// English; shown through `tr`.
  final String label;
  final String detail;
  final double factor;

  static ActivityLevel? fromName(Object? name) => values.where((v) => v.name == name).firstOrNull;
}

/// What the lifter is eating for.
enum NutritionGoal {
  lose('Lose fat', 0.80, 2.2),
  maintain('Maintain', 1.00, 1.8),
  gain('Build muscle', 1.10, 1.8);

  const NutritionGoal(this.label, this.calorieFactor, this.proteinPerKg);

  /// English; shown through `tr`.
  final String label;

  /// On maintenance calories: a 20% deficit, none, or a 10% surplus.
  final double calorieFactor;

  /// Protein in g per kg of [NutritionCalculator.referenceWeightKg]: the
  /// top of the 1.6–2.2 g/kg range while cutting, to keep muscle.
  final double proteinPerKg;

  static NutritionGoal? fromName(Object? name) => values.where((v) => v.name == name).firstOrNull;
}

/// What the targets are worked out from.
class NutritionInputs {
  const NutritionInputs({
    required this.sex,
    required this.age,
    required this.heightCm,
    required this.weightKg,
    required this.activity,
    required this.goal,
    this.bodyFatPercent,
  });

  final NutritionSex sex;
  final int age;
  final double heightCm;
  final double weightKg;
  final ActivityLevel activity;
  final NutritionGoal goal;

  /// A recent body fat reading, when there is one: resting energy then
  /// comes from lean mass (Katch–McArdle), which suits lifters better.
  final double? bodyFatPercent;
}

/// Daily targets: energy in kcal, macros in grams.
class NutritionTargets {
  const NutritionTargets({
    required this.calories,
    required this.proteinG,
    required this.carbsG,
    required this.fatG,
    required this.maintenanceCalories,
    required this.usedBodyFat,
    this.atMinimum = false,
  });

  final int calories;
  final int proteinG;
  final int carbsG;
  final int fatG;

  /// The calories that keep the weight where it is ([calories] before the
  /// goal's deficit or surplus).
  final int maintenanceCalories;

  /// Whether resting energy came from lean mass (a body fat reading).
  final bool usedBodyFat;

  /// Whether the goal's deficit fell under [NutritionCalculator.minCalories]
  /// and [calories] is that floor instead (never for calories set by hand):
  /// the results screen says so rather than "20% under".
  final bool atMinimum;
}

/// Estimated daily calories and macros. An estimate: the screen says so,
/// and the lifter can set their own calories and protein instead.
///
/// 1. Resting energy: Mifflin–St Jeor from sex, age, height and weight; or
///    Katch–McArdle (370 + 21.6 × lean kg) with a body fat reading.
/// 2. × [ActivityLevel.factor] = maintenance; × [NutritionGoal.calorieFactor]
///    = the target, never under [minCalories].
/// 3. Protein: [NutritionGoal.proteinPerKg] × [referenceWeightKg].
///    Fat: [fatShare] of the calories, at least [minFatPerKg] g/kg.
///    Carbs: what is left, never below 0.
/// Calories round to 10 kcal, grams to 5 g.
abstract final class NutritionCalculator {
  static const kcalPerGProtein = 4;
  static const kcalPerGCarbs = 4;
  static const kcalPerGFat = 9;

  static const fatShare = 0.25;
  static const minFatPerKg = 0.6;

  /// The lowest target set without a professional's advice.
  static int minCalories(NutritionSex sex) => sex == NutritionSex.male ? 1500 : 1200;

  /// Ages the equations are made for.
  static const minAge = 16;
  static const maxAge = 100;

  /// Heights and weights accepted (cm, kg).
  static const minHeightCm = 120.0;
  static const maxHeightCm = 250.0;
  static const minWeightKg = 30.0;
  static const maxWeightKg = 300.0;

  /// The weight protein is counted on: the body weight, or with a BMI over
  /// 30 the weight at a BMI of 25 (grams per kg of body weight overshoot
  /// for a heavy lifter carrying fat).
  static double referenceWeightKg(double weightKg, double heightCm) {
    final m = heightCm / 100;
    final bmi = weightKg / (m * m);
    return bmi > 30 ? 25 * m * m : weightKg;
  }

  static double restingEnergy(NutritionInputs i) {
    final bf = i.bodyFatPercent;
    if (bf != null && bf > 0 && bf < 75) {
      final lean = i.weightKg * (1 - bf / 100);
      return 370 + 21.6 * lean;
    }
    final base = 10 * i.weightKg + 6.25 * i.heightCm - 5 * i.age;
    return i.sex == NutritionSex.male ? base + 5 : base - 161;
  }

  static NutritionTargets targets(NutritionInputs i, {int? customCalories, int? customProteinG}) {
    final maintenance = restingEnergy(i) * i.activity.factor;
    final floor = minCalories(i.sex).toDouble();
    final atMinimum = customCalories == null && maintenance * i.goal.calorieFactor < floor;
    final calories = customCalories ?? _round(math.max(maintenance * i.goal.calorieFactor, floor), 10);
    final protein = customProteinG ?? _round(i.goal.proteinPerKg * referenceWeightKg(i.weightKg, i.heightCm), 5);
    final fat = _round(math.max(calories * fatShare / kcalPerGFat, minFatPerKg * i.weightKg), 5);
    final left = calories - protein * kcalPerGProtein - fat * kcalPerGFat;
    final carbs = left <= 0 ? 0 : _round(left / kcalPerGCarbs, 5);
    final bf = i.bodyFatPercent;
    return NutritionTargets(
      calories: calories,
      proteinG: protein,
      carbsG: carbs,
      fatG: fat,
      maintenanceCalories: _round(maintenance, 10),
      usedBodyFat: bf != null && bf > 0 && bf < 75,
      atMinimum: atMinimum,
    );
  }

  static int _round(double v, int step) => (v / step).round() * step;
}
