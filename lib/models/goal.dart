enum GoalType {
  /// Reach an estimated one-rep max (kg) on a specific exercise.
  targetOneRepMax,

  /// Train at least N sessions per calendar week.
  weeklySessionCount;

  static GoalType fromName(String name) =>
      GoalType.values.firstWhere((t) => t.name == name);
}

/// A goal. Progress is *not* stored — it is computed on read from session
/// history (see `StatsService.goalProgress`).
class Goal {
  const Goal({
    required this.id,
    required this.type,
    required this.targetValue,
    this.targetExerciseId,
  });

  final String id;
  final GoalType type;
  final double targetValue;

  /// Required for [GoalType.targetOneRepMax], null otherwise.
  final String? targetExerciseId;

  Map<String, Object?> toMap() => {
        'id': id,
        'type': type.name,
        'target_value': targetValue,
        'target_exercise_id': targetExerciseId,
      };

  factory Goal.fromMap(Map<String, Object?> m) => Goal(
        id: m['id'] as String,
        type: GoalType.fromName(m['type'] as String),
        targetValue: (m['target_value'] as num).toDouble(),
        targetExerciseId: m['target_exercise_id'] as String?,
      );
}
