import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../config/rest_limits.dart';
import '../config/timed_sets.dart';
import '../models/rest_plan.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import '../state/history_store.dart';
import '../state/routine_store.dart';
import 'pr_service.dart';
import 'previous_performance.dart';

/// One exercise of a workout as its set table stood at the finish: what
/// the stored sets alone can't tell (rows the lifter added, removed or
/// retyped without logging them, rest changed for this workout). The
/// workout screen hands it to the summary with the session id.
class PlannedExercise {
  const PlannedExercise({
    required this.exerciseId,
    this.itemId,
    required this.rows,
    required this.restSeconds,
    this.rest,
  });

  final String exerciseId;

  /// The routine item it was planned from; null for an exercise added
  /// during the workout.
  final String? itemId;

  /// The type of every row of its table, logged or not, by set number.
  final List<SetType> rows;

  /// Its rest in the workout, as last set on its card.
  final int restSeconds;

  /// Its whole rest plan in the workout (per-set values and "→ Next"
  /// too), at the finish. Not kept in the layout JSON: the workout's rest
  /// edits have their own prefs (`rest.sessionPlan.<id>`). Null means
  /// [restSeconds] with the routine's other values.
  final RestPlan? rest;

  /// Rows that count toward the target ([SetType.countsTowardTarget]).
  int get workingRows => rows.where((t) => t.countsTowardTarget).length;
  int get warmupRows => rows.where((t) => t == SetType.warmup).length;

  Map<String, Object?> toJson() => {
        'exercise': exerciseId,
        'item': itemId,
        'rows': [for (final t in rows) t.dbName],
        'rest': restSeconds,
      };

  /// Null when [json] isn't one (a newer build's format).
  static PlannedExercise? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['exercise'];
    final rows = json['rows'];
    final rest = json['rest'];
    final item = json['item'];
    if (id is! String || rows is! List || rest is! int || (item != null && item is! String)) return null;
    return PlannedExercise(
      exerciseId: id,
      itemId: item as String?,
      rows: [for (final r in rows) SetType.fromDbName(r)],
      restSeconds: rest,
    );
  }
}

/// The workout's tables, in card order: at the finish (for the change
/// set), or as the workout stands (kept in prefs while it is open, see
/// `SessionLayoutStore`).
class SessionPlan {
  const SessionPlan(this.exercises);

  final List<PlannedExercise> exercises;

  Map<String, Object?> toJson() => {
        'v': 1,
        'exercises': [for (final e in exercises) e.toJson()],
      };

  /// Null when [json] isn't one.
  static SessionPlan? fromJson(Object? json) {
    if (json is! Map || json['v'] != 1) return null;
    final list = json['exercises'];
    if (list is! List) return null;
    final exercises = <PlannedExercise>[];
    for (final e in list) {
      final planned = PlannedExercise.fromJson(e);
      if (planned == null) return null;
      exercises.add(planned);
    }
    return SessionPlan(exercises);
  }

  PlannedExercise? forItem(String itemId) =>
      exercises.where((e) => e.itemId == itemId).firstOrNull;

  PlannedExercise? forExercise(String exerciseId) =>
      exercises.where((e) => e.exerciseId == exerciseId).firstOrNull;
}

/// What a change does to its routine item.
enum RoutineChangeKind {
  /// An exercise done in the workout that the routine doesn't have:
  /// appended, planned as it was done.
  added,

  /// Working sets planned (rows added or removed, or sets logged past the
  /// plan).
  setCount,

  /// Warm-up sets planned.
  warmups,

  /// Weight × reps: the most frequent working set of the day.
  target,

  /// The exercise's rest plan: the rest after each set, per-set values and
  /// "→ Next" (roadmap §3.9, the workout's own rest edits).
  rest,

  /// The routine's exercises in the order the workout had them (Reorder,
  /// or "Add exercise below", H10 and H11). One change for the whole
  /// routine, not an item.
  order,
}

/// One proposed change to the routine.
class RoutineChange {
  const RoutineChange._({
    required this.kind,
    required this.exerciseId,
    required this.explicit,
    this.itemId,
    this.from,
    this.to,
    this.fromReps,
    this.toReps,
    this.fromWeightKg,
    this.toWeightKg,
    this.added,
    this.order,
    this.fromRest,
    this.toRest,
  });

  final RoutineChangeKind kind;
  final String exerciseId;

  /// The routine item it changes; null for [RoutineChangeKind.added].
  final String? itemId;

  /// Made by the lifter during the workout (rows added or removed, a type
  /// changed, rest changed, an exercise added): selected by default.
  /// Derived changes (today's most frequent weight × reps) start unticked,
  /// so a light day never quietly rewrites the routine.
  final bool explicit;

  /// Set counts or rest seconds, before and after.
  final int? from;
  final int? to;

  /// [RoutineChangeKind.target]'s values, before and after (kg).
  final int? fromReps;
  final int? toReps;
  final double? fromWeightKg;
  final double? toWeightKg;

  /// [RoutineChangeKind.added]'s new item.
  final RoutineExercise? added;

  /// [RoutineChangeKind.order]'s exercises (ids), in the workout's order.
  final List<String>? order;

  /// [RoutineChangeKind.rest]'s plans, the routine's and the workout's
  /// ([from] and [to] are their rest after each set).
  final RestPlan? fromRest;
  final RestPlan? toRest;

  /// Stable within a change set: what the summary's checkboxes key on.
  String get id => '${kind.name}:${itemId ?? exerciseId}';

  /// [item] with this change made. Ids, order and everything else stay.
  RoutineExercise applyTo(RoutineExercise item) => switch (kind) {
        RoutineChangeKind.setCount => item.copyWith(targetSets: to),
        RoutineChangeKind.warmups => item.copyWith(warmupSets: to),
        RoutineChangeKind.rest => toRest == null
            ? item.copyWith(restSeconds: to)
            : item.copyWith(
                restSeconds: toRest!.defaultSeconds,
                setRestOverrides: toRest!.overrides,
                nextRestSeconds: () => toRest!.nextSeconds,
              ),
        RoutineChangeKind.target => item.copyWith(targetReps: toReps, targetWeight: toWeightKg),
        RoutineChangeKind.added || RoutineChangeKind.order => item,
      };
}

/// "Update Push Day? 3 changes" (roadmap P3 item 8): how a finished
/// workout differs from its routine, worked out once for the summary.
///
/// It covers set counts, warm-ups, targets (the most frequent working
/// weight × reps), rest, and exercises added. **Skipped exercises are
/// always kept**, untouched: an exercise with no working set logged is
/// listed in [skipped] and nothing about it changes.
///
/// Applied in one transaction ([RoutineStore.save], which keeps every item
/// id), against the routine as it is when applied.
class RoutineChangeSet {
  const RoutineChangeSet._({required this.routine, required this.changes, required this.skipped});

  static const _uuid = Uuid();
  static String _newId() => _uuid.v4();

  final Routine routine;
  final List<RoutineChange> changes;

  /// Items with nothing logged: they stay in the routine as they are.
  final List<RoutineExercise> skipped;

  bool get isEmpty => changes.isEmpty;

  /// What starts ticked: the lifter's own edits.
  Set<String> get defaultSelection => {
        for (final c in changes)
          if (c.explicit) c.id,
      };

  /// How [routine] (its [items]) differs from the workout whose [sets]
  /// these are. [plan] is the workout's tables at the finish; without it
  /// only the sets count, so a planned set never logged reads as skipped,
  /// not removed. [restFor] is the rest of an exercise added without one.
  static RoutineChangeSet compute({
    required Routine routine,
    required List<RoutineExercise> items,
    required List<SetEntry> sets,
    SessionPlan? plan,
    required int Function(String exerciseId) restFor,
    String Function()? newId,
  }) {
    final byExercise = <String, List<SetEntry>>{};
    for (final s in sets) {
      byExercise.putIfAbsent(s.exerciseId, () => []).add(s);
    }
    final ordered = [...items]..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
    final changes = <RoutineChange>[];
    final skipped = <RoutineExercise>[];
    final claimed = <String>{};
    for (final item in ordered) {
      // The same exercise twice: its sets are the first one's (sets carry
      // no item until P7's `occurrence`), and the copy is left as it is.
      if (!claimed.add(item.exerciseId)) continue;
      final mine = byExercise[item.exerciseId] ?? const <SetEntry>[];
      final working = setsOf(mine, (t) => t.countsTowardTarget);
      if (working == 0) {
        skipped.add(item);
        continue;
      }
      final warmups = setsOf(mine, (t) => t == SetType.warmup);
      final planned = plan?.forItem(item.id);

      // Without the tables, a planned set not logged is a set skipped
      // today, not one taken out of the routine: only more can show.
      final todayWorking = math.max(planned?.workingRows ?? item.targetSets, working);
      if (todayWorking != item.targetSets) {
        changes.add(RoutineChange._(
          kind: RoutineChangeKind.setCount,
          exerciseId: item.exerciseId,
          itemId: item.id,
          explicit: true,
          from: item.targetSets,
          to: todayWorking,
        ));
      }
      final todayWarmups = math.min(
          math.max(planned?.warmupRows ?? item.warmupSets, warmups), RoutineExercise.maxWarmupSets);
      if (todayWarmups != item.warmupSets) {
        changes.add(RoutineChange._(
          kind: RoutineChangeKind.warmups,
          exerciseId: item.exerciseId,
          itemId: item.id,
          explicit: true,
          from: item.warmupSets,
          to: todayWarmups,
        ));
      }
      final target = todaysTarget(mine);
      // A day of holds or runs (no reps) has no weight × reps to propose;
      // 0 reps on a reps target would break the item's metric CHECK.
      if (target != null && target.reps > 0) {
        // A rep range keeps its reps; only the weight can move.
        final reps = item.hasRange ? item.targetReps : target.reps;
        final moved = (target.weightKg - item.targetWeight).abs() > PrService.epsilonKg;
        if (reps != item.targetReps || moved) {
          changes.add(RoutineChange._(
            kind: RoutineChangeKind.target,
            exerciseId: item.exerciseId,
            itemId: item.id,
            explicit: false,
            fromReps: item.targetReps,
            toReps: reps,
            fromWeightKg: item.targetWeight,
            toWeightKg: moved ? target.weightKg : item.targetWeight,
          ));
        }
      }
      if (planned != null) {
        // The workout's whole plan, or its rest after each set over the
        // routine's other values.
        final today = planned.rest ?? item.rest.withSet(1, RestLimits.clamp(planned.restSeconds));
        if (restDiffers(item, today, todayWorking)) {
          changes.add(RoutineChange._(
            kind: RoutineChangeKind.rest,
            exerciseId: item.exerciseId,
            itemId: item.id,
            explicit: true,
            from: item.restSeconds,
            to: today.defaultSeconds,
            fromRest: item.rest,
            toRest: today,
          ));
        }
      }
    }

    // Exercises the routine doesn't have, in the order the workout had
    // them; only those with a working set logged.
    final inRoutine = {for (final i in items) i.exerciseId};
    final order = <String>[
      ...?plan?.exercises.map((e) => e.exerciseId),
      ...exercisesInOrder(sets),
    ];
    final seen = <String>{};
    var position = items.fold(-1, (m, i) => math.max(m, i.orderInRoutine)) + 1;
    for (final id in order) {
      if (inRoutine.contains(id) || !seen.add(id)) continue;
      final mine = byExercise[id] ?? const <SetEntry>[];
      final item = _itemFrom(
        id: (newId ?? _newId)(),
        routineId: routine.id,
        exerciseId: id,
        sets: mine,
        order: position,
        restSeconds: plan?.forExercise(id)?.restSeconds ?? restFor(id),
        needsWorkingSet: true,
      );
      if (item == null) continue;
      position++;
      changes.add(RoutineChange._(
        kind: RoutineChangeKind.added,
        exerciseId: id,
        explicit: true,
        added: item,
      ));
    }

    // The order the workout had them in, when the lifter changed it: the
    // routine's exercises and those it would add, as the tables stood.
    if (plan != null) {
      final added = {
        for (final c in changes)
          if (c.kind == RoutineChangeKind.added) c.exerciseId,
      };
      final firstOf = <String, RoutineExercise>{};
      for (final item in ordered) {
        firstOf.putIfAbsent(item.exerciseId, () => item);
      }
      final workout = <String>[
        for (final e in plan.exercises)
          if ((e.itemId != null && firstOf[e.exerciseId]?.id == e.itemId) ||
              (e.itemId == null && added.contains(e.exerciseId)))
            e.exerciseId,
      ];
      // As it would be without the change: the routine's order, the
      // added exercises at the end.
      final kept = workout.toSet();
      final asIs = [
        for (final item in ordered)
          if (identical(firstOf[item.exerciseId], item) && kept.contains(item.exerciseId)) item.exerciseId,
        for (final id in workout)
          if (added.contains(id)) id,
      ];
      if (!listEquals(workout, asIs)) {
        changes.add(RoutineChange._(
          kind: RoutineChangeKind.order,
          exerciseId: '',
          explicit: true,
          order: workout,
        ));
      }
    }
    return RoutineChangeSet._(routine: routine, changes: changes, skipped: skipped);
  }

  /// [current] (the routine's items now) with the [selected] changes made.
  /// Items keep their ids and order; skipped and unselected ones are
  /// unchanged. Added exercises go at the end. A change for an item that
  /// is gone (edited in the builder meanwhile) is dropped.
  List<RoutineExercise> apply(List<RoutineExercise> current, Set<String> selected) {
    final chosen = [
      for (final c in changes)
        if (selected.contains(c.id)) c,
    ];
    final out = [
      for (final item in current)
        chosen.where((c) => c.itemId == item.id).fold(item, (i, c) => c.applyTo(i)),
    ];
    final have = {for (final i in current) i.exerciseId};
    var next = current.fold(-1, (m, i) => math.max(m, i.orderInRoutine)) + 1;
    for (final c in chosen) {
      final added = c.added;
      if (c.kind != RoutineChangeKind.added || added == null || !have.add(added.exerciseId)) continue;
      out.add(added.copyWith(routineId: routine.id, orderInRoutine: next++));
    }
    final order = chosen.where((c) => c.kind == RoutineChangeKind.order).firstOrNull?.order;
    return order == null ? out : _reordered(out, order);
  }

  /// [items] with those in [order] (exercise ids) in that order. The
  /// others (skipped, or a second copy of an exercise) keep their place
  /// after the item they followed. Positions are 0..n-1 again.
  static List<RoutineExercise> _reordered(List<RoutineExercise> items, List<String> order) {
    final sorted = [...items]..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
    final rank = <String, int>{};
    for (final (i, id) in order.indexed) {
      rank.putIfAbsent(id, () => i);
    }
    final placed = <String>{};
    final keys = <RoutineExercise, double>{};
    var last = -1.0;
    for (final item in sorted) {
      final r = rank[item.exerciseId];
      if (r != null && placed.add(item.exerciseId)) {
        last = r.toDouble();
        keys[item] = last;
      } else {
        // Just after the one before it, in its old place.
        last += 1e-3;
        keys[item] = last;
      }
    }
    final out = [...sorted]..sort((a, b) => keys[a]!.compareTo(keys[b]!));
    return [for (final (i, item) in out.indexed) item.copyWith(orderInRoutine: i)];
  }

  /// Whether the workout's rest plan [today] for [item] saves differently
  /// from the item's own: compared as stored, for the larger of the item's
  /// sets and today's [workingSets] (the set count the change set may also
  /// save).
  static bool restDiffers(RoutineExercise item, RestPlan today, int workingSets) {
    final n = math.max(item.targetSets, workingSets);
    return today.normalizedFor(n) != item.rest.normalizedFor(n);
  }

  /// What [save] says when the rest times ticked had no item left to go
  /// to: the routine was edited or deleted since the workout started.
  static const restNotSaved = 'Routine changed; rest times not saved.';

  /// Saves the [selected] changes to the routine in one transaction, each
  /// item by its id. Returns [restNotSaved] when rest changes were ticked
  /// and none of their items is in the routine any more (they were applied
  /// to nothing), else null. Throws if the write fails, or if the routine
  /// is gone and something other than rest was ticked.
  Future<String?> save(RoutineStore store, Set<String> selected) async {
    final rest = {
      for (final c in changes)
        if (c.kind == RoutineChangeKind.rest && selected.contains(c.id)) c.itemId,
    };
    final now = store.find(routine.id);
    if (now == null) {
      final onlyRest = changes.where((c) => selected.contains(c.id)).every((c) => c.kind == RoutineChangeKind.rest);
      if (rest.isNotEmpty && onlyRest) return restNotSaved;
      throw StateError('The routine ${routine.id} was deleted');
    }
    final current = store.itemsFor(routine.id);
    await store.save(now, apply(current, selected));
    final matched = current.where((i) => rest.contains(i.id)).length;
    return rest.isNotEmpty && matched == 0 ? restNotSaved : null;
  }

  /// How many sets of [sets] (one exercise's) are of a type [test]
  /// accepts; the two sides of a single-side set count once.
  static int setsOf(Iterable<SetEntry> sets, bool Function(SetType) test) =>
      {for (final s in sets) if (test(s.setType)) s.setNumber}.length;

  /// The day's target for an exercise: its most frequent working weight ×
  /// reps; on a tie the heavier, then the more reps. Null with no working
  /// set.
  static ({int reps, double weightKg})? todaysTarget(Iterable<SetEntry> sets) {
    final counts = <(int, int), int>{};
    final weights = <(int, int), double>{};
    for (final s in sets) {
      if (!s.setType.countsTowardTarget) continue;
      final key = (s.actualReps, (s.actualWeight * 100).round());
      counts[key] = (counts[key] ?? 0) + 1;
      weights.putIfAbsent(key, () => s.actualWeight);
    }
    (int, int)? best;
    for (final MapEntry(:key, value: n) in counts.entries) {
      final b = best;
      if (b == null) {
        best = key;
        continue;
      }
      final bn = counts[b]!;
      final better = n > bn || (n == bn && (key.$2 > b.$2 || (key.$2 == b.$2 && key.$1 > b.$1)));
      if (better) best = key;
    }
    final b = best;
    return b == null ? null : (reps: b.$1, weightKg: weights[b]!);
  }

  /// The exercises of [sets] in the order they were first logged (in list
  /// order where a set has no log time).
  static List<String> exercisesInOrder(Iterable<SetEntry> sets) {
    final firstAt = <String, DateTime>{};
    final firstIndex = <String, int>{};
    var i = 0;
    for (final s in sets) {
      firstIndex.putIfAbsent(s.exerciseId, () => i++);
      final at = s.loggedAt;
      final old = firstAt[s.exerciseId];
      if (at != null && (old == null || at.isBefore(old))) firstAt[s.exerciseId] = at;
    }
    return firstIndex.keys.toList()
      ..sort((a, b) {
        final ta = firstAt[a];
        final tb = firstAt[b];
        if (ta != null && tb != null && ta != tb) return ta.compareTo(tb);
        return firstIndex[a]!.compareTo(firstIndex[b]!);
      });
  }

  /// A routine item planned as [sets] (one exercise's) were done: its
  /// working sets, warm-ups and most frequent weight × reps. Null when
  /// nothing was logged (or, with [needsWorkingSet], no working set).
  static RoutineExercise? _itemFrom({
    required String id,
    required String routineId,
    required String exerciseId,
    required List<SetEntry> sets,
    required int order,
    required int restSeconds,
    bool needsWorkingSet = false,
  }) {
    if (sets.isEmpty) return null;
    final working = setsOf(sets, (t) => t.countsTowardTarget);
    if (working == 0 && needsWorkingSet) return null;
    // Only warm-ups or drops: one set, as the last of them was done.
    final target = todaysTarget(sets) ??
        (reps: sets.last.actualReps, weightKg: sets.last.actualWeight);
    // A hold or a run (no reps): planned by its time and distance instead,
    // once the builder and the workout screen can take such an item
    // ([TimedSets]); until then by reps, as before v6.
    final timed = target.reps > 0 || !TimedSets.enabled ? null : todaysTimedTarget(sets);
    return RoutineExercise(
      id: id,
      routineId: routineId,
      exerciseId: exerciseId,
      targetSets: math.max(1, working),
      targetReps: timed != null ? 0 : math.max(1, target.reps),
      targetWeight: math.max(0, target.weightKg),
      orderInRoutine: order,
      restSeconds: RestLimits.clamp(restSeconds),
      warmupSets: math.min(setsOf(sets, (t) => t == SetType.warmup), RoutineExercise.maxWarmupSets),
      targetDurationSeconds: timed?.durationSeconds,
      targetDistanceM: timed?.distanceM,
    );
  }

  /// The day's timed target for an exercise logged without reps (a hold, a
  /// run): the most frequent time and distance of its working sets (of all
  /// its sets when none is a working set), the longer on a tie. Null when no
  /// set has a time or a distance.
  static ({int? durationSeconds, double? distanceM})? todaysTimedTarget(Iterable<SetEntry> sets) {
    final timed = [
      for (final s in sets)
        if (s.actualReps == 0 && ((s.durationSeconds ?? 0) > 0 || (s.distanceM ?? 0) > 0)) s,
    ];
    final working = [for (final s in timed) if (s.setType.countsTowardTarget) s];
    final pool = working.isEmpty ? timed : working;
    if (pool.isEmpty) return null;
    final counts = <(int, int), int>{};
    for (final s in pool) {
      final key = (s.durationSeconds ?? 0, ((s.distanceM ?? 0) * 100).round());
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final best = (counts.entries.toList()
          ..sort((a, b) {
            final byCount = b.value.compareTo(a.value);
            if (byCount != 0) return byCount;
            final byDistance = b.key.$2.compareTo(a.key.$2);
            return byDistance != 0 ? byDistance : b.key.$1.compareTo(a.key.$1);
          }))
        .first
        .key;
    final s = pool.firstWhere(
        (s) => (s.durationSeconds ?? 0) == best.$1 && ((s.distanceM ?? 0) * 100).round() == best.$2);
    return (
      durationSeconds: (s.durationSeconds ?? 0) > 0 ? s.durationSeconds : null,
      distanceM: (s.distanceM ?? 0) > 0 ? s.distanceM : null,
    );
  }
}

/// "Save as routine" (roadmap P3 items 7 and 13): a new routine planned as
/// a finished workout was done.
class RoutineFromSession {
  RoutineFromSession._();

  static const _uuid = Uuid();
  static String _newId() => _uuid.v4();

  /// The items of a new routine [routineId] from a workout's [sets]: its
  /// exercises in the order they were done, each with its working sets,
  /// warm-ups and most frequent weight × reps, and the supersets an
  /// imported workout had (as main's importer plans them,
  /// [RoutineExercise.withSupersets]). An exercise an import has on two
  /// cards is one item, its cards' sets in a row ([numberedAsOneCard]).
  /// [restFor] gives each its rest.
  static List<RoutineExercise> items({
    required String routineId,
    required List<SetEntry> sets,
    required int Function(String exerciseId) restFor,
    String Function()? newId,
  }) {
    final byExercise = <String, List<SetEntry>>{};
    for (final s in numberedAsOneCard(sets)) {
      byExercise.putIfAbsent(s.exerciseId, () => []).add(s);
    }
    final out = <RoutineExercise>[];
    final groups = <int?>[];
    for (final id in RoutineChangeSet.exercisesInOrder(sets)) {
      final mine = [...byExercise[id]!]..sort((a, b) => a.setNumber.compareTo(b.setNumber));
      final item = RoutineChangeSet._itemFrom(
        id: (newId ?? _newId)(),
        routineId: routineId,
        exerciseId: id,
        sets: mine,
        order: out.length,
        restSeconds: restFor(id),
      );
      if (item == null) continue;
      out.add(item);
      groups.add(mine.map((s) => s.supersetGroup).nonNulls.firstOrNull);
    }
    return RoutineExercise.withSupersets(out, groups);
  }

  /// Saves [session] ([sets] are its sets) as a new routine named [name]
  /// (made unique among [routines]' names), at the top of the list. A
  /// freeform workout then becomes that routine's first workout, so "last
  /// done" and prefill find it. Returns the routine; throws if the write
  /// fails.
  static Future<Routine> save({
    required RoutineStore routines,
    required HistoryStore history,
    required WorkoutSession session,
    required List<SetEntry> sets,
    required String name,
    required int Function(String exerciseId) restFor,
    DateTime? now,
  }) async {
    final routine = Routine(
      id: _newId(),
      name: uniqueName(name, routines.routines.map((r) => r.name)),
      createdAt: now ?? clock.now(),
    );
    final made = items(routineId: routine.id, sets: sets, restFor: restFor);
    if (made.isEmpty) throw StateError('Nothing logged to plan a routine from');
    await routines.save(routine, made);
    if (session.routineId == null) {
      try {
        await history.linkRoutine(session.id, routine.id, name: routine.name);
      } catch (e) {
        // The routine is saved; the workout just stays freeform.
        debugPrint('Couldn\'t link ${session.id} to ${routine.id}: $e');
      }
    }
    return routine;
  }

  /// [base], or "[base] (2)", "(3)"… if a routine in [taken] already has
  /// that name (ignoring case and spaces at the ends).
  static String uniqueName(String base, Iterable<String> taken) {
    final names = {for (final t in taken) t.trim().toLowerCase()};
    final name = base.trim().isEmpty ? 'Workout' : base.trim();
    if (!names.contains(name.toLowerCase())) return name;
    for (var n = 2;; n++) {
      final candidate = '$name ($n)';
      if (!names.contains(candidate.toLowerCase())) return candidate;
    }
  }
}
