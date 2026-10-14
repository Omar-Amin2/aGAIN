// Nutrition targets (owner, 13 Oct): Mifflin–St Jeor, or Katch–McArdle with
// body fat; the goal's deficit or surplus; protein per kg (on a BMI-25
// weight when the BMI is over 30); fat a quarter of calories; carbs the rest.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/services/nutrition_calculator.dart';

NutritionInputs _inputs({
  NutritionSex sex = NutritionSex.male,
  int age = 30,
  double heightCm = 180,
  double weightKg = 80,
  ActivityLevel activity = ActivityLevel.moderate,
  NutritionGoal goal = NutritionGoal.maintain,
  double? bodyFatPercent,
}) => NutritionInputs(
  sex: sex,
  age: age,
  heightCm: heightCm,
  weightKg: weightKg,
  activity: activity,
  goal: goal,
  bodyFatPercent: bodyFatPercent,
);

void main() {
  test('maintenance: 1,780 kcal resting × 1.55, protein 1.8 g/kg, fat 25%, carbs the rest', () {
    final t = NutritionCalculator.targets(_inputs());
    expect(t.maintenanceCalories, 2760);
    expect(t.calories, 2760);
    expect(t.proteinG, 145);
    expect(t.fatG, 75);
    expect(t.carbsG, 375);
    expect(t.usedBodyFat, isFalse);
  });

  test('losing fat: 20% under maintenance, protein 2.2 g/kg', () {
    final t = NutritionCalculator.targets(_inputs(goal: NutritionGoal.lose));
    expect(t.calories, 2210);
    expect(t.proteinG, 175);
    expect(t.fatG, 60);
    expect(t.carbsG, 245);
  });

  test('building muscle: 10% over maintenance', () {
    expect(NutritionCalculator.targets(_inputs(goal: NutritionGoal.gain)).calories, 3030);
  });

  test('a body fat reading counts lean mass (Katch–McArdle)', () {
    final t = NutritionCalculator.targets(_inputs(bodyFatPercent: 20));
    expect(t.usedBodyFat, isTrue);
    // 370 + 21.6 × 64 kg lean = 1,752 kcal, × 1.55.
    expect(t.maintenanceCalories, 2720);
  });

  test('never under the floor: 1,200 kcal for women, 1,500 for men', () {
    final small = _inputs(
      sex: NutritionSex.female,
      age: 70,
      heightCm: 150,
      weightKg: 45,
      activity: ActivityLevel.sedentary,
      goal: NutritionGoal.lose,
    );
    expect(NutritionCalculator.targets(small).calories, 1200);
    expect(
      NutritionCalculator.targets(
        _inputs(weightKg: 40, heightCm: 150, age: 90, activity: ActivityLevel.sedentary, goal: NutritionGoal.lose),
      ).calories,
      1500,
    );
  });

  test('a BMI over 30 counts protein on the weight at a BMI of 25', () {
    expect(NutritionCalculator.referenceWeightKg(120, 180), closeTo(81, 0.01));
    expect(NutritionCalculator.referenceWeightKg(80, 180), 80);
    expect(NutritionCalculator.targets(_inputs(weightKg: 120)).proteinG, 145);
  });

  test('calories and protein set by hand win; carbs never go negative', () {
    final t = NutritionCalculator.targets(_inputs(), customCalories: 2000, customProteinG: 200);
    expect(t.calories, 2000);
    expect(t.proteinG, 200);
    expect(t.fatG, 55);
    expect(t.carbsG, 175);
    final tight = NutritionCalculator.targets(_inputs(), customCalories: 900, customProteinG: 250);
    expect(tight.carbsG, 0);
  });
}
