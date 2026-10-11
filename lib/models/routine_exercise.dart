import '../config/rest_limits.dart';
import 'experience_level.dart';
import 'rest_plan.dart';
import 'set_plan.dart';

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
    this.targetDurationSeconds,
    this.targetDistanceM,
    this.setPlan,
    this.trainingMaxKg,
  });

  static const defaultRestSeconds = RestLimits.fallback;

  /// The most warm-up sets an item can plan (the column's CHECK).
  static const maxWarmupSets = 10;

  final String id;
  final String routineId;
  final String exerciseId;
  final int targetSets;

  /// Reps per set, or the bottom of the range when [targetRepsMax] is set.
  /// 0 for a timed or distance target ([targetDurationSeconds],
  /// [targetDistanceM]): an item aims at reps, a time or a distance (the
  /// table's metric CHECK).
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

  /// How the targets move; null follows the lifter's level. A stored value
  /// this build doesn't know reads as [ProgressionRule.none]
  /// (`ProgressionRule.fromStored`).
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

  /// A hold's or a cardio set's target time, in seconds (logging.md
  /// §14.3); null for a reps target. [toMap] writes 0 as null: the column
  /// holds a time above 0 or none.
  final int? targetDurationSeconds;

  /// A cardio set's target distance, in meters (0 is written as null).
  final double? targetDistanceM;

  /// Reps, AMRAP sets and loads set by set (5/3/1, GZCLP); null plans every
  /// working set as [targetReps] × [targetWeight].
  final SetPlan? setPlan;

  /// The `set_plan` text of each item [fromMap] read, while its [setPlan]
  /// is the one read from it (copies by [copyWith] keep it unless they
  /// replace the plan). [toMap] writes it back as it was, so saving an item
  /// never loses a plan this build reads only in part (a newer build's
  /// keys) or not at all (one [SetPlan.decode] refuses, read as no plan).
  /// An Expando rather than a field, so the constructor stays as it is.
  static final _storedPlans = Expando<String>('set_plan');

  /// The weight [setPlan]'s percentages are of, in kilograms; null without
  /// one.
  final double? trainingMaxKg;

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

  /// Which card of its exercise each of [items] is in a workout, by item
  /// id (`SetEntry.occurrence`): the items in routine order
  /// ([orderInRoutine], then list order), counted per routine and exercise
  /// from 0. A routine with Bench Press twice has its first Bench item on
  /// card 0 and the second on card 1, so each item's sets, "last time" and
  /// change set stay its own. Items of several routines (the exercise
  /// page's "Next time") are counted each in its own routine.
  static Map<String, int> occurrences(Iterable<RoutineExercise> items) {
    final ordered = [...items.indexed]
      ..sort((a, b) {
        final byOrder = a.$2.orderInRoutine.compareTo(b.$2.orderInRoutine);
        return byOrder != 0 ? byOrder : a.$1.compareTo(b.$1);
      });
    final seen = <(String, String), int>{};
    return {
      for (final (_, item) in ordered)
        item.id: seen.update((item.routineId, item.exerciseId), (n) => n + 1, ifAbsent: () => 0),
    };
  }

  /// [items] (in routine order) with their superset groups: [groups] holds
  /// each item's group as its source had it (a file's superset key, a
  /// workout's `SetEntry.supersetGroup`), or null. A superset needs 2 or
  /// more members next to each other; groups are renumbered 0, 1, 2… in
  /// routine order. Main's importer and P3's "Save as routine" both use it,
  /// so a workout saved as a routine keeps the supersets an import's
  /// routine would.
  static List<RoutineExercise> withSupersets(List<RoutineExercise> items, List<int?> groups) {
    assert(items.length == groups.length);
    final renumbered = <int, int>{};
    return [
      for (var i = 0; i < items.length; i++)
        if (groups[i] case final g?
            when (i > 0 && groups[i - 1] == g) || (i + 1 < items.length && groups[i + 1] == g))
          items[i].copyWith(supersetGroup: () => renumbered.putIfAbsent(g, () => renumbered.length))
        else
          items[i],
    ];
  }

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
    int? Function()? targetDurationSeconds,
    double? Function()? targetDistanceM,
    SetPlan? Function()? setPlan,
    double? Function()? trainingMaxKg,
  }) {
    final copy = RoutineExercise(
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
        targetDurationSeconds:
            targetDurationSeconds != null ? targetDurationSeconds() : this.targetDurationSeconds,
        targetDistanceM: targetDistanceM != null ? targetDistanceM() : this.targetDistanceM,
        setPlan: setPlan != null ? setPlan() : this.setPlan,
        trainingMaxKg: trainingMaxKg != null ? trainingMaxKg() : this.trainingMaxKg,
      );
    // A plan set here (even to null) is written as it is now.
    if (setPlan == null) _storedPlans[copy] = _storedPlans[this];
    return copy;
  }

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
        'target_duration_seconds': targetDurationSeconds == 0 ? null : targetDurationSeconds,
        'target_distance_m': targetDistanceM == 0 ? null : targetDistanceM,
        // As read, while the plan is the one read; an empty plan is no plan.
        'set_plan': _storedPlans[this] ??
            (setPlan == null || setPlan!.isEmpty ? null : setPlan!.encode()),
        'training_max_kg': trainingMaxKg,
      };

  /// Reads a row. Rows from before v6 have no timed target, plan or
  /// training max; a `set_plan` that isn't one reads as none, and is kept
  /// as it is by [toMap] ([_storedPlans]).
  factory RoutineExercise.fromMap(Map<String, Object?> m) {
    final item = RoutineExercise(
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
        progression: ProgressionRule.fromStored(m['progression']),
        warmupSets: m['warmup_sets'] as int? ?? 0,
        setRestOverrides: RestPlan.decodeOverrides(m['set_rest_seconds']),
        nextRestSeconds: m['next_rest_seconds'] as int?,
        supersetGroup: m['superset_group'] as int?,
        targetDurationSeconds: (m['target_duration_seconds'] as num?)?.toInt(),
        targetDistanceM: (m['target_distance_m'] as num?)?.toDouble(),
        setPlan: SetPlan.decode(m['set_plan']),
        trainingMaxKg: (m['training_max_kg'] as num?)?.toDouble(),
      );
    if (m['set_plan'] case final String text when text.isNotEmpty) _storedPlans[item] = text;
    return item;
  }
}
