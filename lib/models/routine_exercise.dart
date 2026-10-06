import '../config/rest_limits.dart';

/// One exercise slot inside a routine, with its targets.
///
/// Weights are always stored in kilograms; the UI converts for display.
class RoutineExercise {
  const RoutineExercise({
    required this.id,
    required this.routineId,
    required this.exerciseId,
    required this.targetSets,
    required this.targetReps,
    required this.targetWeight,
    required this.orderInRoutine,
    this.restSeconds = defaultRestSeconds,
  });

  static const defaultRestSeconds = RestLimits.fallback;

  final String id;
  final String routineId;
  final String exerciseId;
  final int targetSets;
  final int targetReps;
  final double targetWeight;
  final int orderInRoutine;

  /// Rest after each set of this exercise.
  final int restSeconds;

  Map<String, Object?> toMap() => {
        'id': id,
        'routine_id': routineId,
        'exercise_id': exerciseId,
        'target_sets': targetSets,
        'target_reps': targetReps,
        'target_weight': targetWeight,
        'order_in_routine': orderInRoutine,
        'rest_seconds': restSeconds,
      };

  factory RoutineExercise.fromMap(Map<String, Object?> m) => RoutineExercise(
        id: m['id'] as String,
        routineId: m['routine_id'] as String,
        exerciseId: m['exercise_id'] as String,
        targetSets: m['target_sets'] as int,
        targetReps: m['target_reps'] as int,
        targetWeight: (m['target_weight'] as num).toDouble(),
        orderInRoutine: m['order_in_routine'] as int,
        restSeconds: m['rest_seconds'] as int? ?? defaultRestSeconds,
      );
}
