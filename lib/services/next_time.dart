/// The summary's "Next time" (roadmap §4.7 "UI", §4.4 "Targets at
/// finish", levels doc §9.3): each lift of the workout with what its next
/// workout suggests, worked out by `SessionPlanner.load` once the workout
/// is saved, and the routine targets that follow it when progression
/// applies itself (`Feature.autoApplyProgression`, Beginners). Pure, but
/// for [NextTime.save], which writes through [RoutineStore].
library;

import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../state/routine_store.dart';
import 'progression_service.dart';
import 'session_planner.dart';

/// One lift of the workout and its next workout.
class NextTimeEntry {
  const NextTimeEntry({required this.item, required this.suggestion});

  /// The routine exercise, as it was when the summary opened.
  final RoutineExercise item;
  final ProgressionSuggestion suggestion;

  String get exerciseId => item.exerciseId;

  /// Whether the next workout's weight isn't the routine's target: what
  /// [NextTime.targetUpdates] moves. Never in reps mode (no weight).
  bool get movesTarget =>
      suggestion.stepKg != null && (suggestion.weightKg - item.targetWeight).abs() > NextTime.epsilonKg;
}

/// A routine target weight moved to the next workout's.
class TargetUpdate {
  const TargetUpdate({
    required this.itemId,
    required this.exerciseId,
    required this.fromKg,
    required this.toKg,
  });

  final String itemId;
  final String exerciseId;
  final double fromKg;
  final double toKg;

  @override
  bool operator ==(Object other) =>
      other is TargetUpdate &&
      other.itemId == itemId &&
      other.exerciseId == exerciseId &&
      other.fromKg == fromKg &&
      other.toKg == toKg;

  @override
  int get hashCode => Object.hash(itemId, exerciseId, fromKg, toKg);

  @override
  String toString() => 'TargetUpdate($exerciseId $fromKg → $toKg kg)';
}

/// Builds the summary's "Next time" and applies (or undoes) its targets.
abstract final class NextTime {
  /// Weights in kilograms below 1 g apart are the same weight.
  static const epsilonKg = 1e-6;

  /// The lifts of workout [sessionId] with their next workout, in routine
  /// order: the [items] whose [plans] (`SessionPlanner.load` after the
  /// save) read that workout as their newest. An item not done in it
  /// (skipped, or switched for another exercise before its first set) has
  /// nothing new to say and isn't listed; nor is a second copy of an
  /// exercise (its sets are the first copy's).
  static List<NextTimeEntry> entries({
    required List<RoutineExercise> items,
    required Map<String, ExercisePlan> plans,
    required String sessionId,
  }) {
    final ordered = [...items]..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
    final seen = <String>{};
    return [
      for (final item in ordered)
        if (plans[item.id] case final plan?
            when plan.suggestion.basis.firstOrNull?.sessionId == sessionId && seen.add(item.exerciseId))
          NextTimeEntry(item: item, suggestion: plan.suggestion),
    ];
  }

  /// The routine targets [entries] move: each lift whose next weight isn't
  /// its target, to that weight. Reps stay (§4.4: weights are applied; a
  /// range is the routine's).
  static List<TargetUpdate> targetUpdates(Iterable<NextTimeEntry> entries) => [
        for (final e in entries)
          if (e.movesTarget)
            TargetUpdate(
              itemId: e.item.id,
              exerciseId: e.exerciseId,
              fromKg: e.item.targetWeight,
              toKg: e.suggestion.weightKg,
            ),
      ];

  /// [current] (the routine's items now) with [updates] made: an item
  /// still there with the same exercise takes the new weight. Ids, order
  /// and everything else stay, and an item already at it is handed back as
  /// it was.
  static List<RoutineExercise> apply(List<RoutineExercise> current, Iterable<TargetUpdate> updates) {
    final byItem = {for (final u in updates) u.itemId: u};
    return [
      for (final item in current)
        if (byItem[item.id] case final u?
            when u.exerciseId == item.exerciseId && (item.targetWeight - u.toKg).abs() > epsilonKg)
          item.copyWith(targetWeight: u.toKg)
        else
          item,
    ];
  }

  /// [current] with [updates] taken back: an item still at the new weight
  /// goes back to the old one; one changed since (the builder, the change
  /// set) keeps what it has.
  static List<RoutineExercise> undo(List<RoutineExercise> current, Iterable<TargetUpdate> updates) {
    final byItem = {for (final u in updates) u.itemId: u};
    return [
      for (final item in current)
        if (byItem[item.id] case final u?
            when u.exerciseId == item.exerciseId && (item.targetWeight - u.toKg).abs() <= epsilonKg)
          item.copyWith(targetWeight: u.fromKg)
        else
          item,
    ];
  }

  /// Writes [updates] to [routine] as it is now (or, with [undoing], takes
  /// them back), all in one transaction ([RoutineStore.save]). Returns the
  /// updates that applied to an item still there; nothing is written when
  /// none does, or when the routine is gone. Throws if the write fails.
  static Future<List<TargetUpdate>> save(
    RoutineStore store,
    Routine routine,
    List<TargetUpdate> updates, {
    bool undoing = false,
  }) async {
    final now = store.find(routine.id);
    if (now == null || updates.isEmpty) return const [];
    final current = store.itemsFor(routine.id);
    final changed = undoing ? undo(current, updates) : apply(current, updates);
    // [apply] and [undo] keep the list's order, and hand back an item they
    // didn't change as it was.
    final moved = {
      for (var i = 0; i < current.length; i++)
        if (!identical(current[i], changed[i])) current[i].id,
    };
    final applied = [
      for (final u in updates)
        if (moved.contains(u.itemId)) u,
    ];
    if (applied.isEmpty) return const [];
    await store.save(now, changed);
    return applied;
  }
}
