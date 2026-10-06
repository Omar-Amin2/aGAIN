import '../config/rest_limits.dart';
import 'experience_level.dart';
import 'rest_plan.dart';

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
    this.targetRepsMax,
    this.targetRpe,
    this.progression,
    this.warmupSets = 0,
    this.setRestOverrides = const [],
    this.nextRestSeconds,
    this.supersetGroup,
  });

  static const defaultRestSeconds = RestLimits.fallback;

  final String id;
  final String routineId;
  final String exerciseId;
  final int targetSets;

  /// Reps per set, or the bottom of the range when [targetRepsMax] is set.
  final int targetReps;
  final double targetWeight;
  final int orderInRoutine;

  /// Rest after each working set of this exercise (the "after 1" box of
  /// [rest]).
  final int restSeconds;

  /// Top of a rep range ("8–12"); null for a fixed rep target.
  final int? targetRepsMax;

  /// Planned effort, RPE 5–10.
  final double? targetRpe;

  /// How the targets move; null follows the lifter's level.
  final ProgressionRule? progression;

  /// Warm-up sets before the working sets (their rest comes from Settings).
  final int warmupSets;

  /// Per-set rest, see [RestPlan.overrides].
  final List<int?> setRestOverrides;

  /// Rest after the last working set; null follows Settings.
  final int? nextRestSeconds;

  /// Items sharing a group are a superset (0, 1, 2… within the routine,
  /// members next to each other); null for a straight exercise.
  final int? supersetGroup;

  RestPlan get rest => RestPlan(
        defaultSeconds: restSeconds,
        overrides: setRestOverrides,
        nextSeconds: nextRestSeconds,
      );

  /// The most reps a set aims for: the top of the range, or the target.
  int get repsMax => targetRepsMax ?? targetReps;

  bool get hasRange => targetRepsMax != null && targetRepsMax! > targetReps;

  /// "10", or "8–12" for a range.
  String get targetRepsLabel => hasRange ? '$targetReps–$targetRepsMax' : '$targetReps';

  /// A copy with the given fields replaced. Nullable fields take a function,
  /// so they can be set to null: `copyWith(targetRpe: () => null)`.
  RoutineExercise copyWith({
    String? id,
    String? routineId,
    String? exerciseId,
    int? targetSets,
    int? targetReps,
    double? targetWeight,
    int? orderInRoutine,
    int? restSeconds,
    int? Function()? targetRepsMax,
    double? Function()? targetRpe,
    ProgressionRule? Function()? progression,
    int? warmupSets,
    List<int?>? setRestOverrides,
    int? Function()? nextRestSeconds,
    int? Function()? supersetGroup,
  }) =>
      RoutineExercise(
        id: id ?? this.id,
        routineId: routineId ?? this.routineId,
        exerciseId: exerciseId ?? this.exerciseId,
        targetSets: targetSets ?? this.targetSets,
        targetReps: targetReps ?? this.targetReps,
        targetWeight: targetWeight ?? this.targetWeight,
        orderInRoutine: orderInRoutine ?? this.orderInRoutine,
        restSeconds: restSeconds ?? this.restSeconds,
        targetRepsMax: targetRepsMax != null ? targetRepsMax() : this.targetRepsMax,
        targetRpe: targetRpe != null ? targetRpe() : this.targetRpe,
        progression: progression != null ? progression() : this.progression,
        warmupSets: warmupSets ?? this.warmupSets,
        setRestOverrides: setRestOverrides ?? this.setRestOverrides,
        nextRestSeconds: nextRestSeconds != null ? nextRestSeconds() : this.nextRestSeconds,
        supersetGroup: supersetGroup != null ? supersetGroup() : this.supersetGroup,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'routine_id': routineId,
        'exercise_id': exerciseId,
        'target_sets': targetSets,
        'target_reps': targetReps,
        'target_weight': targetWeight,
        'order_in_routine': orderInRoutine,
        'rest_seconds': restSeconds,
        'target_reps_max': targetRepsMax,
        'target_rpe': targetRpe,
        'progression': progression?.dbName,
        'warmup_sets': warmupSets,
        // Normalized for this set count, whatever the caller passed.
        'set_rest_seconds': rest.encodeOverrides(targetSets),
        'next_rest_seconds': nextRestSeconds,
        'superset_group': supersetGroup,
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
        targetRepsMax: m['target_reps_max'] as int?,
        targetRpe: (m['target_rpe'] as num?)?.toDouble(),
        progression: ProgressionRule.fromDbName(m['progression']),
        warmupSets: m['warmup_sets'] as int? ?? 0,
        setRestOverrides: RestPlan.decodeOverrides(m['set_rest_seconds']),
        nextRestSeconds: m['next_rest_seconds'] as int?,
        supersetGroup: m['superset_group'] as int?,
      );
}
