// The "Why?" sheet's words in Arabic (F176): every progression reason and
// rule, with help (assisted work) and without, has no English fragment left
// in it ("twice", "Down", "the next move" were).
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/suggestion_chip.dart';

/// English words of two letters or more, but the units and RPE.
List<String> _english(String text) => [
      for (final m in RegExp(r'[A-Za-z]{2,}').allMatches(text))
        if (!{'kg', 'lb', 'RPE'}.contains(m[0])) m[0]!,
    ];

const _reasons = <ProgressionReason>[
  FirstTimeReason(reps: 8, weighted: true),
  FirstTimeReason(reps: 8, weighted: false),
  CalibratingReason(startKg: 20, reps: 8),
  CalibratedReason(weightKg: 40),
  LongBreakReason(days: 7, factor: 0.9, fromKg: 60, toKg: 55),
  LongBreakReason(days: 28, factor: 0.8, fromKg: 60, toKg: 50),
  IncompleteReason(done: 2, target: 3, weightKg: 60),
  IncompleteReason(done: 2, target: 3, weightKg: 0),
  HitTargetReason(reps: [5, 5, 5], fromKg: 60, toKg: 62.5),
  TopOfRangeReason(reps: 12, fromKg: 20, toKg: 22.5),
  HardHoldReason(weightKg: 60),
  TooHardReason(rpe: 9.5, limit: 8, weightKg: 60),
  AddRepsReason(from: [8, 8, 8], to: [9, 9, 9], weightKg: 20),
  MissedReason(misses: 1, weightKg: 60),
  MissedReason(misses: 2, weightKg: 60),
  MissedReason(misses: 3, weightKg: 60),
  DeloadReason(misses: 3, fromKg: 60, toKg: 54),
  DeloadReason(misses: 3, fromKg: 20, toKg: 20),
  EffortReason(topRpe: 7, targetRpe: 8, steps: 1, fromKg: 60, toKg: 62.5),
  EffortReason(topRpe: 8, targetRpe: 8, steps: 0, fromKg: 60, toKg: 60),
  EffortReason(topRpe: 10, targetRpe: 8, steps: -1, fromKg: 60, toKg: 57.5),
  MoreRepsReason(from: [10, 10], to: [11, 11]),
  AddSetReason(sets: 4, reps: 12),
  HarderVariantReason(exerciseId: 'x', reps: 12),
  MaxedOutReason(sets: 5, reps: 15),
  MaxedOutReason(sets: 5, reps: 15, weightKg: 10),
];

void main() {
  setUp(() => L10n.apply(AppLanguage.arabic));
  tearDown(L10n.reset);

  test('every reason, with and without help, is Arabic', () {
    final left = <String>[];
    for (final r in _reasons) {
      for (final assisted in [false, true]) {
        final text = progressionReasonText(r, WeightUnit.kg, assisted: assisted);
        if (_english(text).isNotEmpty) left.add('$r (assisted: $assisted): $text');
      }
    }
    expect(left, isEmpty, reason: left.join('\n'));
  });

  test('every rule, with and without help, is Arabic', () {
    const item = RoutineExercise(
      id: 'i',
      routineId: 'r',
      exerciseId: 'e',
      targetSets: 3,
      targetReps: 8,
      targetWeight: 60,
      orderInRoutine: 0,
      targetRepsMax: 12,
    );
    final left = <String>[];
    for (final rule in ProgressionRule.values) {
      for (final assisted in [false, true]) {
        for (final step in [null, 2.5]) {
          final s = ProgressionSuggestion(
            rule: rule,
            applied: rule,
            action: ProgressionAction.increase,
            weightKg: 62.5,
            reps: const [8, 8, 8],
            reason: const HardHoldReason(weightKg: 60),
            stepKg: step,
            assisted: assisted,
          );
          for (final level in ExperienceLevel.values) {
            final text = progressionRuleText(s, item, WeightUnit.kg, level: level);
            if (_english(text).isNotEmpty) left.add('$rule $level (assisted: $assisted, step: $step): $text');
          }
        }
      }
    }
    expect(left, isEmpty, reason: left.join('\n'));
  });
}
