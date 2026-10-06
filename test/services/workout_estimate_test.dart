// Home's "5 exercises · about 45 min" (roadmap §4.9): sets × (work + the
// rest the workout would start), from the rest resolver.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/rest_resolver.dart';
import 'package:workout_tracker/services/workout_estimate.dart';

Exercise? find(String id) {
  for (final e in seedExercises) {
    if (e.id == id) return e;
  }
  if (id == 'one-arm-row') {
    return const Exercise(
        id: 'one-arm-row', name: 'One-Arm Row', muscleGroup: 'Back', equipmentType: 'Dumbbell',
        isUnilateral: true);
  }
  return null;
}

RoutineExercise item(String exerciseId, int sets,
        {int rest = 90, int warmups = 0, List<int?> overrides = const [], int? next, int order = 0}) =>
    RoutineExercise(
      id: '$exerciseId-$order',
      routineId: 'r',
      exerciseId: exerciseId,
      targetSets: sets,
      targetReps: 8,
      targetWeight: 60,
      orderInRoutine: order,
      restSeconds: rest,
      warmupSets: warmups,
      setRestOverrides: overrides,
      nextRestSeconds: next,
    );

Duration estimate(List<RoutineExercise> items, {RestSettings settings = const RestSettings()}) =>
    WorkoutEstimate.of(items, findExercise: find, settings: settings);

void main() {
  test('each set is 40 s of work and its rest; nothing after the last set', () {
    // 3 × (40 + 90) − 90.
    expect(estimate([item('seed-back-squat', 3)]), const Duration(seconds: 300));
    expect(estimate(const []), Duration.zero);
  });

  test('between exercises the last set rests, before the next one', () {
    final two = [item('seed-back-squat', 3, rest: 180), item('seed-leg-press', 2, order: 1)];
    // Squat: 3 × 40 + 3 × 180 (its last set rests before the leg press).
    // Leg press: 2 × 40 + 90.
    expect(estimate(two), const Duration(seconds: 120 + 540 + 80 + 90));
  });

  test("Settings' rest before the next exercise and the per-set plan apply", () {
    final two = [
      item('seed-back-squat', 3, overrides: [null, 150]),
      item('seed-leg-press', 1, order: 1),
    ];
    // Squat: after set 1 90, after set 2 150 (its own), after set 3 the
    // "before next" 60. Then the leg press, one set, nothing after.
    expect(estimate(two, settings: const RestSettings(beforeNextSeconds: 60)),
        const Duration(seconds: 40 * 4 + 90 + 150 + 60));
    // The item's own "→ Next" wins over Settings'.
    final own = [item('seed-back-squat', 1, next: 120), item('seed-leg-press', 1, order: 1)];
    expect(estimate(own, settings: const RestSettings(beforeNextSeconds: 60)),
        const Duration(seconds: 40 * 2 + 120));
  });

  test('warm-ups rest the warm-up time, at most the exercise rest', () {
    // 2 warm-ups × (40 + 60), then 3 × 40 + 2 × 90.
    expect(estimate([item('seed-back-squat', 3, warmups: 2)]),
        const Duration(seconds: 200 + 300));
    expect(estimate([item('seed-back-squat', 1, rest: 30, warmups: 1)]),
        const Duration(seconds: 40 + 30 + 40));
  });

  test('a single-side exercise works each side; rest timers off still count', () {
    expect(estimate([item('one-arm-row', 2)]), const Duration(seconds: 80 * 2 + 90));
    expect(estimate([item('seed-back-squat', 3)], settings: const RestSettings(timersEnabled: false)),
        const Duration(seconds: 300));
  });

  test('a rest set to Off adds nothing; an exercise not in the library is left out', () {
    expect(estimate([item('seed-back-squat', 3, rest: 0)]), const Duration(seconds: 120));
    expect(estimate([item('gone', 5), item('seed-back-squat', 3, order: 1)]),
        const Duration(seconds: 300));
  });

  test('minutes round to 5, at least 5; the label', () {
    expect(WorkoutEstimate.minutes(Duration.zero), isNull);
    expect(WorkoutEstimate.minutes(const Duration(seconds: 50)), 5);
    expect(WorkoutEstimate.minutes(const Duration(minutes: 42)), 40);
    expect(WorkoutEstimate.minutes(const Duration(minutes: 43)), 45);
    expect(WorkoutEstimate.label(const Duration(minutes: 44)), 'about 45 min');
    expect(WorkoutEstimate.label(Duration.zero), isNull);
  });
}
