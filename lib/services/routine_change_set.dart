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
import '../models/set_plan.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import '../state/history_store.dart';
import '../state/routine_store.dart';
import 'pr_service.dart';
import 'supersets.dart';
import '../l10n/l10n.dart';

/// One exercise of a workout as its set table stood at the finish: what
/// the stored sets alone can't tell (rows the lifter added, removed or
/// retyped without logging them, rest changed for this workout). The
/// workout screen hands it to the summary with the session id.
class PlannedExercise {
  const PlannedExercise({
    required this.exerciseId,
    this.occurrence = 0,
    this.itemId,
    this.replaces,
    required this.rows,
    required this.restSeconds,
    this.rest,
    this.choice,
    this.supersetGroup,
    this.plannedAtStart = false,
    this.suggestionUsed,
  });

  final String exerciseId;

  /// Which card of [exerciseId] it is in the workout (`SetEntry.occurrence`):
  /// 0 for the first, 1 for the same exercise again (P7). Its sets carry it.
  final int occurrence;

  /// Its card ([CardKey]): what its sets are found by.
  CardKey get card => (exerciseId: exerciseId, occurrence: occurrence);

  /// The routine item it was planned from; null for an exercise added
  /// during the workout. An item switched before its first set ("Replace
  /// exercise", roadmap §4.9) keeps its card, so [exerciseId] is then
  /// another exercise than the item's.
  final String? itemId;

  /// The routine item this exercise took over from after some of its sets
  /// were logged on the item's own card (§4.9: the replacement inserted
  /// below with the sets left); null otherwise. [itemId] is then null: the
  /// item's own card is still the one with [itemId].
  final String? replaces;

  /// The type of every row of its table, logged or not, by set number.
  final List<SetType> rows;

  /// Its rest in the workout, as last set on its card.
  final int restSeconds;

  /// Its whole rest plan in the workout (per-set values and "→ Next"
  /// too), at the finish. Not kept in the layout JSON: the workout's rest
  /// edits have their own prefs (`rest.sessionPlan.<id>`). Null means
  /// [restSeconds] with the routine's other values.
  final RestPlan? rest;

  /// What the lifter chose about its progression plan in the workout (Use
  /// or Undo, the plan's extra rows taken out), so a
  /// workout reopened after the app was closed follows the plan the lifter
  /// left it on: the one the lock screen's countdown named. Null when they
  /// chose nothing.
  final PlanChoice? choice;

  /// The superset it was in (the workout's group id: equal ids next to
  /// each other are one group, logging.md §15); null for none. Kept as
  /// `ss` only when set, so a layout without one reads as before.
  final int? supersetGroup;

  /// A Repeat workout's card, its rows planned from the start
  /// (`SessionExercise.plannedAtStart`, F164). Kept as `start` only when
  /// set; older builds ignore it.
  final bool plannedAtStart;

  /// Whether the lifter took its suggestion with the chip's Use (F234):
  /// null when it offered none to take (a hold, a first time) or none of
  /// its working sets was logged. The summary's offer to use suggestions
  /// automatically counts it. Not kept in the layout JSON.
  final bool? suggestionUsed;

  /// Rows that count toward the target ([SetType.countsTowardTarget]).
  int get workingRows => rows.where((t) => t.countsTowardTarget).length;
  int get warmupRows => rows.where((t) => t == SetType.warmup).length;

  Map<String, Object?> toJson() => {
        'exercise': exerciseId,
        // Only for a second card, so a layout without one reads as before.
        if (occurrence > 0) 'occ': occurrence,
        'item': itemId,
        // Only when set, so a layout without a switch reads as before.
        'replaces': ?replaces,
        'rows': [for (final t in rows) t.dbName],
        'rest': restSeconds,
        // Only when the lifter chose something; older builds ignore it.
        if (choice case final c?) 'plan': c.toJson(),
        // Only in a superset; older builds ignore it.
        'ss': ?supersetGroup,
        if (plannedAtStart) 'start': true,
      };

  /// Null when [json] isn't one (a newer build's format).
  static PlannedExercise? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['exercise'];
    final rows = json['rows'];
    final rest = json['rest'];
    final item = json['item'];
    final replaces = json['replaces'];
    final occurrence = json['occ'];
    if (id is! String ||
        rows is! List ||
        rest is! int ||
        (item != null && item is! String) ||
        (replaces != null && replaces is! String) ||
        (occurrence != null && (occurrence is! int || occurrence < 0))) {
      return null;
    }
    return PlannedExercise(
      exerciseId: id,
      occurrence: occurrence as int? ?? 0,
      itemId: item as String?,
      replaces: replaces as String?,
      rows: [for (final r in rows) SetType.fromDbName(r)],
      restSeconds: rest,
      // One it can't read is no choice: the plan it opens with.
      choice: PlanChoice.fromJson(json['plan']),
      // One it can't read is no superset: the card is kept, on its own.
      supersetGroup: switch (json['ss']) {
        final int g when g >= 0 => g,
        _ => null,
      },
      plannedAtStart: json['start'] == true,
    );
  }
}

/// The lifter's choices about one exercise's progression plan in a workout
/// (`ExercisePlan`), as `ActiveSessionController` keeps them with its
/// tables ([PlannedExercise.choice]). Only the choices: the plan itself is
/// worked out again from finished workouts, so it is the same one.
@immutable
class PlanChoice {
  const PlanChoice({this.applied, this.logsBefore, this.calibrationStopped = false, this.calibrationKg, this.planRows});

  /// The chip's Use (true) or Undo (false), the newest; null for neither.
  final bool? applied;

  /// How many of the workout's sets were logged before that Use or Undo:
  /// they were done under the other plan (the first so many by log time).
  final int? logsBefore;

  /// A value set by hand on a working row stopped calibration (§4.8), at
  /// [calibrationKg], the weight it had found (null: none yet). Only
  /// builds before F227 write it: an edit no longer stops calibration, so
  /// a workout reopened calibrates again whatever it says.
  final bool calibrationStopped;
  final double? calibrationKg;

  /// The rows the applied plan added (reps mode's "one more set") still in
  /// the table, when the lifter took some out; null when they are all there
  /// or the plan adds none.
  final int? planRows;

  bool get isEmpty => applied == null && !calibrationStopped && planRows == null;

  Map<String, Object?> toJson() => {
        'applied': ?applied,
        'before': ?logsBefore,
        if (calibrationStopped) 'stopped': true,
        'kg': ?calibrationKg,
        'rows': ?planRows,
      };

  /// Null when [json] isn't one, or says nothing.
  static PlanChoice? fromJson(Object? json) {
    if (json is! Map) return null;
    final applied = json['applied'];
    final before = json['before'];
    final stopped = json['stopped'];
    final kg = json['kg'];
    final rows = json['rows'];
    if ((applied != null && applied is! bool) ||
        (before != null && (before is! int || before < 0)) ||
        (stopped != null && stopped is! bool) ||
        (kg != null && (kg is! num || !kg.isFinite || kg < 0)) ||
        (rows != null && (rows is! int || rows < 0))) {
      return null;
    }
    final choice = PlanChoice(
      applied: applied as bool?,
      logsBefore: before as int?,
      calibrationStopped: stopped == true,
      calibrationKg: (kg as num?)?.toDouble(),
      planRows: rows as int?,
    );
    return choice.isEmpty ? null : choice;
  }

  @override
  bool operator ==(Object other) =>
      other is PlanChoice &&
      other.applied == applied &&
      other.logsBefore == logsBefore &&
      other.calibrationStopped == calibrationStopped &&
      other.calibrationKg == calibrationKg &&
      other.planRows == planRows;

  @override
  int get hashCode => Object.hash(applied, logsBefore, calibrationStopped, calibrationKg, planRows);

  @override
  String toString() => 'PlanChoice(applied: $applied, before: $logsBefore, stopped: $calibrationStopped, '
      'kg: $calibrationKg, rows: $planRows)';
}

/// The workout's tables, in card order: at the finish (for the change
/// set), or as the workout stands (kept in prefs while it is open, see
/// `SessionLayoutStore`).
class SessionPlan {
  const SessionPlan(this.exercises, {this.loggedFor});

  final List<PlannedExercise> exercises;

  /// The past day the workout is logged for (History's calendar, "Log a
  /// past workout", H19): it is moved there when it is finished
  /// (`ActiveSessionController.finish`). Null for a workout done now.
  final DateTime? loggedFor;

  Map<String, Object?> toJson() => {
        'v': 1,
        'exercises': [for (final e in exercises) e.toJson()],
        // Only when set; older builds ignore it.
        if (loggedFor case final day?) 'for': '${day.year}-${day.month}-${day.day}',
      };

  /// Null when [json] isn't one. A day it can't read is no day: the
  /// workout is saved as done now.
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
    return SessionPlan(exercises, loggedFor: _day(json['for']));
  }

  /// "2026-10-3" as that local day; null for anything else.
  static DateTime? _day(Object? raw) {
    if (raw is! String) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final [y, m, d] = [for (final p in parts) int.tryParse(p)];
    if (y == null || m == null || d == null || m < 1 || m > 12 || d < 1 || d > 31) return null;
    final day = DateTime(y, m, d);
    return day.month == m && day.day == d ? day : null;
  }

  /// The item's own card ([PlannedExercise.itemId]), whatever exercise it
  /// shows now.
  PlannedExercise? forItem(String itemId) =>
      exercises.where((e) => e.itemId == itemId).firstOrNull;

  /// Each of [items]' own card (its exercise and which card of it), by
  /// item id, in the workout whose tables are [plan]: the card the workout
  /// kept for it ([forItem], while it still shows the item's exercise), so
  /// an item keeps its sets when the routine gained a copy of its exercise
  /// in the builder while the workout was open; else its place among the
  /// routine's items of that exercise ([RoutineExercise.occurrences]),
  /// unless the workout has that card for another item (its own, switched
  /// or a stand-in): null then, an item with no card of its own today.
  /// Without [plan], routine order.
  static Map<String, CardKey?> itemCards(List<RoutineExercise> items, SessionPlan? plan) {
    final occurrences = RoutineExercise.occurrences(items);
    final out = <String, CardKey?>{};
    final reserved = <CardKey>{
      if (plan != null)
        for (final p in plan.exercises)
          if (p.itemId != null || p.replaces != null) p.card,
    };
    final kept = <CardKey>{};
    if (plan != null) {
      for (final item in items) {
        final p = plan.forItem(item.id);
        if (p != null && p.exerciseId == item.exerciseId && kept.add(p.card)) out[item.id] = p.card;
      }
    }
    for (final item in items) {
      if (out.containsKey(item.id)) continue;
      final card = (exerciseId: item.exerciseId, occurrence: occurrences[item.id] ?? 0);
      out[item.id] = reserved.contains(card) ? null : card;
    }
    return out;
  }

  /// The first card of [exerciseId].
  PlannedExercise? forExercise(String exerciseId) =>
      exercises.where((e) => e.exerciseId == exerciseId).firstOrNull;

  /// The card [card] (an exercise and its occurrence).
  PlannedExercise? forCard(CardKey card) => exercises.where((e) => e.card == card).firstOrNull;

  /// The exercises that took over item [itemId] after sets on its own card
  /// ([PlannedExercise.replaces]), in card order.
  List<PlannedExercise> standInsFor(String itemId) => [
        for (final e in exercises)
          if (e.replaces == itemId) e,
      ];

  /// Every exercise done for item [itemId] today: its own card's (switched
  /// or not), then the ones that took over from it. Empty when the item
  /// has no card.
  List<String> exercisesFor(String itemId) => {for (final c in cardsFor(itemId)) c.exerciseId}.toList();

  /// [exercisesFor]'s cards: the item's own (switched or not), then those
  /// that took over from it. Their sets are the item's.
  List<CardKey> cardsFor(String itemId) => {
        ?forItem(itemId)?.card,
        for (final e in standInsFor(itemId)) e.card,
      }.toList();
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

  /// Another exercise in the item's place ("Replace exercise", H10 and
  /// roadmap §4.9), at the weight × reps it was done at today: the old
  /// exercise's weight says nothing about the new one's.
  replace,

  /// The routine's supersets and circuits as the workout had them
  /// (logging.md §10.2's `superset`, §15): one change for the whole
  /// routine, like [order]. A group's members sit together in the routine,
  /// so saving it brings them next to each other too.
  superset,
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
    this.orderIds,
    this.fromRest,
    this.toRest,
    this.replacedBy,
    this.toDurationSeconds,
    this.toDistanceM,
    this.toTrainingMaxKg,
    this.occurrence = 0,
    this.groups,
    this.fromSupersets,
    this.toSupersets,
  });

  final RoutineChangeKind kind;

  /// The exercise it is about: the item's, as the routine has it.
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

  /// [RoutineChangeKind.target]'s and [RoutineChangeKind.replace]'s
  /// values, before and after (kg).
  final int? fromReps;
  final int? toReps;
  final double? fromWeightKg;
  final double? toWeightKg;

  /// [RoutineChangeKind.added]'s new item.
  final RoutineExercise? added;

  /// [RoutineChangeKind.order]'s exercises (ids), in the workout's order,
  /// as they were done (a switched item by the exercise done).
  final List<String>? order;

  /// [order] by item: the routine items' ids and the added items' ids,
  /// what [RoutineChangeSet.apply] places them by (an item keeps its id
  /// whatever exercise it ends up with).
  final List<String>? orderIds;

  /// [RoutineChangeKind.rest]'s plans, the routine's and the workout's
  /// ([from] and [to] are their rest after each set).
  final RestPlan? fromRest;
  final RestPlan? toRest;

  /// [RoutineChangeKind.replace]'s new exercise (id).
  final String? replacedBy;

  /// [RoutineChangeKind.replace]'s time and distance targets (schema v6):
  /// a hold or a run done without reps on the new exercise ([TimedSets]),
  /// with [toReps] 0; null for one planned by reps, which every workout
  /// logs today. The item's own time, distance and training max were the
  /// old exercise's, like its weight, so a replace never keeps them; its
  /// set plan (the slot's sets, reps and AMRAPs) stays.
  final int? toDurationSeconds;
  final double? toDistanceM;

  /// [RoutineChangeKind.replace]'s training max for the item's set plan on
  /// the new exercise, when the plan's loads are percentages of one (P8's
  /// 5/3/1): today's heaviest working set on it as the plan's top
  /// percentage ([RoutineChangeSet.trainingMaxOn]). Null otherwise; with
  /// no weight done on it (a bodyweight move) the plan keeps its sets and
  /// reps and loses its percentages ([applyTo]).
  final double? toTrainingMaxKg;

  /// [RoutineChangeKind.added]'s card of [exerciseId] in the workout
  /// (`SetEntry.occurrence`): a second card of an exercise is a second
  /// item.
  final int occurrence;

  /// The workout's card [added] plans.
  CardKey get card => (exerciseId: exerciseId, occurrence: occurrence);

  /// [RoutineChangeKind.superset]'s groups by item (the routine items' ids
  /// and the added items', as [orderIds] has them): equal ids are one
  /// group, null is none. Items it doesn't name keep theirs.
  final Map<String, int?>? groups;

  /// [RoutineChangeKind.superset]'s groups before and after, each as its
  /// exercises (ids) in order: what the summary names.
  final List<List<String>>? fromSupersets;
  final List<List<String>>? toSupersets;

  /// Stable within a change set: what the summary's checkboxes key on.
  String get id => '${kind.name}:${itemId ?? exerciseId}${occurrence > 0 ? '#$occurrence' : ''}';

  /// [item] with this change made. Ids, order and everything else stay
  /// (a replaced exercise keeps the item's sets, rest, rule, target RPE
  /// and set plan; its time and distance are [toDurationSeconds] and
  /// [toDistanceM], and its training max is [toTrainingMaxKg]: the old one
  /// was the old exercise's weight). A plan whose percentages have no
  /// training max to be of keeps its sets, reps and AMRAPs at the item's
  /// weight, so no set is left without a load.
  ///
  /// New reps on an item without a range (a stored top no higher than its
  /// reps is none) clear that top, so the row keeps `target_reps_max >=
  /// target_reps`.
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
        RoutineChangeKind.target => item.copyWith(
            targetReps: toReps,
            targetWeight: toWeightKg,
            targetRepsMax: item.hasRange ? null : () => null,
          ),
        RoutineChangeKind.replace => item.copyWith(
            exerciseId: replacedBy,
            targetReps: toReps,
            targetWeight: toWeightKg,
            // A time target has no rep range.
            targetRepsMax: toReps == 0 || !item.hasRange ? () => null : null,
            targetDurationSeconds: () => toDurationSeconds,
            targetDistanceM: () => toDistanceM,
            trainingMaxKg: () => toTrainingMaxKg,
            setPlan: switch (item.setPlan) {
              final plan? when plan.usesTrainingMax && toTrainingMaxKg == null => () => SetPlan([
                    for (final s in plan.sets) PlannedSet(reps: s.reps, amrap: s.amrap),
                  ]),
              _ => null,
            },
          ),
        RoutineChangeKind.added || RoutineChangeKind.order || RoutineChangeKind.superset => item,
      };
}

/// "Update Push Day? 3 changes" (roadmap P3 item 8): how a finished
/// workout differs from its routine, worked out once for the summary.
///
/// It covers set counts, warm-ups, targets (the most frequent working
/// weight × reps), rest, exercises added, the order, and an exercise
/// switched for another ("Replace exercise", roadmap §4.9). **Skipped
/// exercises are always kept**, untouched: an exercise with no working set
/// logged is listed in [skipped] and nothing about it changes.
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

  /// This change set without the derived target changes
  /// ([RoutineChangeKind.target]) of [itemIds]: the summary applies those
  /// items' targets itself when progression applies itself
  /// (`Feature.autoApplyProgression`, roadmap §4.4), so a second, older
  /// weight isn't offered beside it.
  RoutineChangeSet withoutTargets(Set<String> itemIds) => RoutineChangeSet._(
        routine: routine,
        changes: [
          for (final c in changes)
            if (c.kind != RoutineChangeKind.target || !itemIds.contains(c.itemId)) c,
        ],
        skipped: skipped,
      );

  /// What starts ticked: the lifter's own edits.
  Set<String> get defaultSelection => {
        for (final c in changes)
          if (c.explicit) c.id,
      };

  /// How [routine] (its [items]) differs from the workout whose [sets]
  /// these are. [plan] is the workout's tables at the finish; without it
  /// only the sets count, so a planned set never logged reads as skipped,
  /// not removed. [restFor] is the rest of an exercise added without one.
  ///
  /// Each item goes by its card ([CardKey]): its exercise and which card of
  /// that exercise it is, so a routine with Bench Press twice compares each
  /// Bench item with its own card's sets ([RoutineExercise.occurrences],
  /// `SetEntry.occurrence`). A card the routine has no item for (the
  /// exercise added, or added again: a second card) is offered as an
  /// addition.
  ///
  /// An item switched for another exercise ([plan]'s cards for it: its own,
  /// switched before its first set, and those that took over after sets,
  /// [SessionPlan.standInsFor]) is one item: the working sets of all its
  /// cards count toward its set count, and the exercise it ended on is
  /// offered in its place ([RoutineChangeKind.replace], ticked: the lifter
  /// chose it) at today's weight × reps on it, with no target change of
  /// its own. Not when that exercise is another item's already: a routine
  /// doesn't get an exercise twice that way.
  static RoutineChangeSet compute({
    required Routine routine,
    required List<RoutineExercise> items,
    required List<SetEntry> sets,
    SessionPlan? plan,
    required int Function(String exerciseId) restFor,
    String Function()? newId,
  }) {
    final byCard = <CardKey, List<SetEntry>>{};
    for (final s in sets) {
      byCard.putIfAbsent(s.card, () => []).add(s);
    }
    List<SetEntry> setsOn(CardKey? card) => byCard[card] ?? const <SetEntry>[];
    int workingOn(CardKey card) => setsOf(setsOn(card), (t) => t.countsTowardTarget);

    final ordered = [...items]..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
    final ownCards = SessionPlan.itemCards(items, plan);
    final inRoutine = {for (final i in items) i.exerciseId};
    final changes = <RoutineChange>[];
    final skipped = <RoutineExercise>[];
    // Cards whose sets an item has taken: its own, and those switched in
    // for it.
    final claimed = <CardKey>{};
    for (final item in ordered) {
      final own = ownCards[item.id];
      // An item whose card an earlier one's switch took.
      if (own != null && claimed.contains(own)) continue;
      final planned = plan?.forItem(item.id);
      // Its cards today, in order: its own, then those that took over. A
      // card switched to one an earlier item has is that item's.
      final cards = [
        for (final p in [?planned, ...?plan?.standInsFor(item.id)])
          if (p.card == own || !claimed.contains(p.card)) p,
      ];
      final keys = {?own, for (final p in cards) p.card};
      claimed.addAll(keys);
      final working = keys.fold(0, (n, k) => n + workingOn(k));
      if (working == 0) {
        skipped.add(item);
        continue;
      }
      final ownPlanned = cards.where((p) => identical(p, planned)).firstOrNull;
      final warmups = setsOf(setsOn(ownPlanned?.card ?? own), (t) => t == SetType.warmup);

      // Without the tables, a planned set not logged is a set skipped
      // today, not one taken out of the routine: only more can show. With
      // them, each card's rows (the item's own card closed when another
      // took over, so its rows left are the replacement's).
      final todayWorking = cards.isEmpty
          ? math.max(item.targetSets, working)
          : cards.fold(0, (n, p) => n + math.max(p.workingRows, workingOn(p.card)));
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
          math.max(ownPlanned?.warmupRows ?? item.warmupSets, warmups), RoutineExercise.maxWarmupSets);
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
      // The exercise the item ended on, when another: in its place, at
      // today's numbers on it (once done; a rep range keeps its reps). A
      // day without reps on it (a hold or a run, schema v6) is planned by
      // its time and distance once the workout can log them ([TimedSets]);
      // until then it isn't offered, as 0 reps on a reps target would break
      // the item's metric CHECK.
      final last = cards.lastOrNull?.exerciseId;
      final switchedTo = last != null && last != item.exerciseId && !inRoutine.contains(last) ? last : null;
      final onSwitched = [
        if (switchedTo != null)
          for (final p in cards)
            if (p.exerciseId == switchedTo) ...setsOn(p.card),
      ];
      final onIt = switchedTo == null ? null : todaysTarget(onSwitched);
      final timedOnIt =
          onIt == null || onIt.reps > 0 || !TimedSets.enabled ? null : todaysTimedTarget(onSwitched);
      if (switchedTo != null && onIt != null && (onIt.reps > 0 || timedOnIt != null)) {
        changes.add(RoutineChange._(
          kind: RoutineChangeKind.replace,
          exerciseId: item.exerciseId,
          itemId: item.id,
          explicit: true,
          replacedBy: switchedTo,
          fromReps: item.targetReps,
          toReps: timedOnIt != null
              ? 0
              : item.hasRange
                  ? item.targetReps
                  : onIt.reps,
          fromWeightKg: item.targetWeight,
          toWeightKg: onIt.weightKg,
          toDurationSeconds: timedOnIt?.durationSeconds,
          toDistanceM: timedOnIt?.distanceM,
          toTrainingMaxKg: trainingMaxOn(item, onSwitched),
        ));
      } else if (todaysTarget(setsOn(own)) case final target?
          when target.reps > 0 && !(item.setPlan?.usesTrainingMax ?? false)) {
        // (A day of holds or runs, no reps, has no weight × reps to
        // propose: 0 reps on a reps target would break the metric CHECK.
        // Nor has a set plan whose loads are shares of the training max: the
        // weights followed it, P8's 5/3/1.)
        // A rep range keeps its reps, and a set plan its own (GZCLP); only
        // the weight can move.
        final reps = item.hasRange || item.setPlan != null ? item.targetReps : target.reps;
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
        // routine's other values: the item's own card's.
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

    // Cards the routine has no item for, in the order the workout had
    // them; only those with a working set logged. One switched in for an
    // item is that item's, not an addition; a second card of an exercise
    // the routine has once is one.
    final order = <CardKey>[
      ...?plan?.exercises.map((e) => e.card),
      ...cardsInOrder(sets),
    ];
    final seen = <CardKey>{};
    final addedIds = <CardKey, String>{};
    var position = items.fold(-1, (m, i) => math.max(m, i.orderInRoutine)) + 1;
    for (final card in order) {
      if (claimed.contains(card) || !seen.add(card)) continue;
      final item = _itemFrom(
        id: (newId ?? _newId)(),
        routineId: routine.id,
        exerciseId: card.exerciseId,
        sets: setsOn(card),
        order: position,
        restSeconds: plan?.forCard(card)?.restSeconds ?? restFor(card.exerciseId),
        needsWorkingSet: true,
      );
      if (item == null) continue;
      position++;
      addedIds[card] = item.id;
      changes.add(RoutineChange._(
        kind: RoutineChangeKind.added,
        exerciseId: card.exerciseId,
        occurrence: card.occurrence,
        explicit: true,
        added: item,
      ));
    }

    // The order the workout had them in, when the lifter changed it: the
    // routine's exercises and those it would add, as the tables stood. By
    // item, so a switched item keeps its place whichever exercise it ends
    // up with.
    if (plan != null) {
      final byId = {for (final i in items) i.id: i};
      // A card's place: its item's, none for a card that took over from an
      // item (the item's own card has the place), or the item it would add.
      String? placeOf(PlannedExercise e) {
        final item = byId[e.itemId];
        if (item != null) return item.id;
        if (byId.containsKey(e.replaces)) return null;
        return addedIds[e.card];
      }

      final workout = <({String id, String exerciseId})>[];
      final placed = <String>{};
      for (final e in plan.exercises) {
        final id = placeOf(e);
        if (id != null && placed.add(id)) workout.add((id: id, exerciseId: e.exerciseId));
      }
      // As it would be without the change: the routine's order, the
      // added exercises at the end.
      final added = addedIds.values.toSet();
      final asIs = [
        for (final item in ordered)
          if (placed.contains(item.id)) item.id,
        for (final w in workout)
          if (added.contains(w.id)) w.id,
      ];
      final ids = [for (final w in workout) w.id];
      if (!listEquals(ids, asIs)) {
        changes.add(RoutineChange._(
          kind: RoutineChangeKind.order,
          exerciseId: '',
          explicit: true,
          order: [for (final w in workout) w.exerciseId],
          orderIds: ids,
        ));
      }

      // The supersets the workout ended with, when they aren't the
      // routine's: compared over the items done today (an item taken out
      // of the workout isn't taken out of its superset), with the additions.
      final today = <String, int?>{};
      final todayGroups = Supersets.normalize([
        for (final e in plan.exercises)
          if (placeOf(e) != null) e.supersetGroup,
      ]);
      var i = 0;
      for (final e in plan.exercises) {
        final id = placeOf(e);
        if (id == null) continue;
        today.putIfAbsent(id, () => todayGroups[i]);
        i++;
      }
      final routineGroups = Supersets.normalize([for (final item in ordered) item.supersetGroup]);
      final asSaved = {for (final (k, item) in ordered.indexed) item.id: routineGroups[k]};
      Set<Set<String>> partition(Map<String, int?> groups, Set<String> among) {
        final byGroup = <int, Set<String>>{};
        for (final MapEntry(key: id, value: g) in groups.entries) {
          if (g != null && among.contains(id)) byGroup.putIfAbsent(g, () => {}).add(id);
        }
        return {
          for (final members in byGroup.values)
            if (members.length >= 2) members,
        };
      }

      bool same(Set<Set<String>> a, Set<Set<String>> b) =>
          a.length == b.length && a.every((x) => b.any((y) => setEquals(x, y)));
      final done = today.keys.toSet();
      if (!same(partition(today, done), partition(asSaved, done))) {
        List<List<String>> named(List<({String id, String exerciseId})> inOrder, Map<String, int?> groups) {
          final byGroup = <int, List<String>>{};
          for (final w in inOrder) {
            if (groups[w.id] case final g?) byGroup.putIfAbsent(g, () => []).add(w.exerciseId);
          }
          return [
            for (final members in byGroup.values)
              if (members.length >= 2) members,
          ];
        }

        changes.add(RoutineChange._(
          kind: RoutineChangeKind.superset,
          exerciseId: '',
          explicit: true,
          groups: today,
          orderIds: ids,
          fromSupersets: named([for (final item in ordered) (id: item.id, exerciseId: item.exerciseId)], asSaved),
          toSupersets: named(workout, today),
        ));
      }
    }
    return RoutineChangeSet._(routine: routine, changes: changes, skipped: skipped);
  }

  /// [current] (the routine's items now) with the [selected] changes made.
  /// Items keep their ids and order; skipped and unselected ones are
  /// unchanged. Added exercises go at the end. A change for an item that
  /// is gone (edited in the builder meanwhile) is dropped, and so is a
  /// replacement by an exercise the routine has in another item by now,
  /// and an addition of a card the routine has an item for by now (its
  /// exercise added in the builder meanwhile, as many times).
  List<RoutineExercise> apply(List<RoutineExercise> current, Set<String> selected) {
    final chosen = [
      for (final c in changes)
        if (selected.contains(c.id)) c,
    ];
    final have = {for (final i in current) i.exerciseId};
    bool applies(RoutineChange c, RoutineExercise item) =>
        c.itemId == item.id &&
        (c.kind != RoutineChangeKind.replace || c.replacedBy == item.exerciseId || !have.contains(c.replacedBy));
    final out = [
      for (final item in current) chosen.where((c) => applies(c, item)).fold(item, (i, c) => c.applyTo(i)),
    ];
    final occurrences = RoutineExercise.occurrences(out);
    final cards = {for (final i in out) (exerciseId: i.exerciseId, occurrence: occurrences[i.id] ?? 0)};
    var next = current.fold(-1, (m, i) => math.max(m, i.orderInRoutine)) + 1;
    for (final c in chosen) {
      final added = c.added;
      if (c.kind != RoutineChangeKind.added || added == null || !cards.add(c.card)) continue;
      out.add(added.copyWith(routineId: routine.id, orderInRoutine: next++));
    }
    final order = chosen.where((c) => c.kind == RoutineChangeKind.order).firstOrNull?.orderIds;
    final ordered = order == null ? out : _reordered(out, order);
    final superset = chosen.where((c) => c.kind == RoutineChangeKind.superset).firstOrNull;
    return _withSupersets(ordered, superset);
  }

  /// [items] (in routine order) with [superset]'s groups when it is
  /// chosen: each group's members brought together at its first member's
  /// place, in the order the workout had them ([RoutineChange.orderIds]);
  /// then, chosen or not, only groups whose members are next to each other
  /// stay ([RoutineExercise.withSupersets]): an order saved without the
  /// supersets never leaves a group's members apart. Positions are 0..n-1
  /// again.
  static List<RoutineExercise> _withSupersets(List<RoutineExercise> items, RoutineChange? superset) {
    final sorted = [...items]..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine));
    final groups = superset?.groups;
    // Nothing to do: the routine's groups are whole as they stand.
    final asIs = [for (final item in sorted) item.supersetGroup];
    if (groups == null && listEquals(Supersets.normalize(asIs), asIs)) return items;
    // The workout's group ids name its own groups, not the routine's: each
    // is given the routine's id of the group it is (the same members among
    // the items done today, so one left out of the workout stays in it),
    // or one the routine doesn't use. Never two groups merged by an id
    // that happened to match.
    final today = groups == null ? null : _routineGroupIds(sorted, groups);
    int? groupOf(RoutineExercise item) =>
        today != null && today.containsKey(item.id) ? today[item.id] : item.supersetGroup;
    var placed = sorted;
    if (groups != null) {
      // Each group's members together, at its first member's place, in
      // the order the workout had them.
      final order = {for (final (i, id) in (superset!.orderIds ?? const <String>[]).indexed) id: i};
      // One the workout didn't have (left out of it, or edited in since)
      // stays just after the one it followed.
      final rank = <String, double>{};
      var last = -1.0;
      for (final item in sorted) {
        last = order[item.id]?.toDouble() ?? last + 1e-3;
        rank[item.id] = last;
      }
      double rankOf(RoutineExercise item) => rank[item.id]!;
      final grouped = Supersets.inGroupOrder(sorted, groupOf);
      placed = [];
      var i = 0;
      while (i < grouped.length) {
        final g = groupOf(grouped[i]);
        var end = i + 1;
        while (end < grouped.length && g != null && groupOf(grouped[end]) == g) {
          end++;
        }
        placed.addAll(grouped.sublist(i, end)..sort((a, b) => rankOf(a).compareTo(rankOf(b))));
        i = end;
      }
    }
    final bare = [for (final item in placed) item.copyWith(supersetGroup: () => null)];
    final kept = RoutineExercise.withSupersets(bare, [for (final item in placed) groupOf(item)]);
    return [for (final (i, item) in kept.indexed) item.copyWith(orderInRoutine: i)];
  }

  /// [groups] (item id → the workout's group id, null for none: the items
  /// done today) with each group under a routine id: the id of the routine's
  /// group with the same members among those items, when [items] (the
  /// routine, in order) has one, else one no group of [items] has.
  static Map<String, int?> _routineGroupIds(List<RoutineExercise> items, Map<String, int?> groups) {
    final present = {for (final i in items) i.id};
    final done = {
      for (final id in groups.keys)
        if (present.contains(id)) id,
    };
    final routineGroups = <int, Set<String>>{};
    for (final item in items) {
      if (item.supersetGroup case final g?) routineGroups.putIfAbsent(g, () => {}).add(item.id);
    }
    final todayGroups = <int, Set<String>>{};
    for (final id in done) {
      if (groups[id] case final g?) todayGroups.putIfAbsent(g, () => {}).add(id);
    }
    var fresh = routineGroups.keys.fold(-1, (m, g) => math.max(m, g)) + 1;
    final taken = <int>{};
    final idOf = <int, int>{};
    for (final MapEntry(key: g, value: members) in todayGroups.entries) {
      final same = routineGroups.entries
          .where((r) => !taken.contains(r.key) && setEquals(r.value.intersection(done), members))
          .firstOrNull;
      if (same != null) {
        taken.add(same.key);
        idOf[g] = same.key;
      } else {
        idOf[g] = fresh++;
      }
    }
    return {
      for (final id in done) id: switch (groups[id]) { final g? => idOf[g], null => null },
    };
  }

  /// [items] with those in [order] (item ids) in that order. The others
  /// (skipped, or edited in since) keep their place after the item they
  /// followed. Positions are 0..n-1 again.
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
      final r = rank[item.id];
      if (r != null && placed.add(item.id)) {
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
      if (rest.isNotEmpty && onlyRest) return tr(restNotSaved);
      throw StateError('The routine ${routine.id} was deleted');
    }
    final current = store.itemsFor(routine.id);
    await store.save(now, apply(current, selected));
    final matched = current.where((i) => rest.contains(i.id)).length;
    return rest.isNotEmpty && matched == 0 ? tr(restNotSaved) : null;
  }

  /// Undoes a [save] (the summary card's Undo): [before] and [after] are
  /// the routine's items just before and just after it. Only what the save
  /// wrote goes back: each field it changed returns to [before]'s value
  /// while the item still holds [after]'s, so anything changed since (a
  /// target the targets line moved) stays, as `NextTime.save`'s undo
  /// leaves it. Items the save added go. Throws if the routine is gone or
  /// the write fails.
  Future<void> undo(RoutineStore store, List<RoutineExercise> before, List<RoutineExercise> after) async {
    final now = store.find(routine.id);
    if (now == null) throw StateError('The routine ${routine.id} was deleted');
    final was = {for (final i in before) i.id: i.toMap()};
    final wrote = {for (final i in after) i.id: i.toMap()};
    final items = <RoutineExercise>[];
    for (final item in store.itemsFor(routine.id)) {
      final b = was[item.id];
      final a = wrote[item.id];
      if (b == null && a != null) continue; // added by the save
      if (b == null || a == null) {
        items.add(item);
        continue;
      }
      final m = item.toMap();
      for (final MapEntry(:key, :value) in a.entries) {
        if (value != b[key] && m[key] == value) m[key] = b[key];
      }
      items.add(RoutineExercise.fromMap(m));
    }
    await store.save(now, items);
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
  static List<String> exercisesInOrder(Iterable<SetEntry> sets) => _inOrder(sets, (s) => s.exerciseId);

  /// The cards of [sets] ([CardKey]) in the order they were first logged:
  /// the same exercise twice is two cards.
  static List<CardKey> cardsInOrder(Iterable<SetEntry> sets) => _inOrder(sets, (s) => s.card);

  /// [cardsInOrder], each superset's cards together at its first card's
  /// place ([Supersets.inGroupOrder], by [supersetsByCard]): how a
  /// finished workout is listed (History's bracket), repeated and saved as
  /// a routine, so a superset stays one block even when another
  /// exercise's set came between its first sets.
  static List<CardKey> cardsInGroupOrder(Iterable<SetEntry> sets) {
    final groups = supersetsByCard(sets);
    return Supersets.inGroupOrder(cardsInOrder(sets), (c) => groups[c]);
  }

  /// The superset each card of [sets] was in (`SetEntry.supersetGroup`;
  /// the finish writes one group on every set of a card), null for none.
  static Map<CardKey, int?> supersetsByCard(Iterable<SetEntry> sets) {
    final out = <CardKey, int?>{};
    for (final s in sets) {
      out[s.card] ??= s.supersetGroup;
    }
    return out;
  }

  static List<K> _inOrder<K>(Iterable<SetEntry> sets, K Function(SetEntry s) keyOf) {
    final firstAt = <K, DateTime>{};
    final firstIndex = <K, int>{};
    var i = 0;
    for (final s in sets) {
      final k = keyOf(s);
      firstIndex.putIfAbsent(k, () => i++);
      final at = s.loggedAt;
      final old = firstAt[k];
      if (at != null && (old == null || at.isBefore(old))) firstAt[k] = at;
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

  /// A training max for [item]'s set plan on another exercise, from
  /// [sets] (today's on it): the heaviest working set done, as the plan's
  /// top percentage (5/3/1's 85% set), to the hundredth of a kilogram. Null
  /// for an item whose plan has no percentages, and with no weight done.
  static double? trainingMaxOn(RoutineExercise item, Iterable<SetEntry> sets) {
    final plan = item.setPlan;
    if (plan == null || !plan.usesTrainingMax) return null;
    final top = plan.sets.fold(0.0, (p, s) => math.max(p, s.percent ?? 0));
    final heaviest = sets
        .where((s) => s.setType.countsTowardTarget)
        .fold(0.0, (w, s) => math.max(w, s.actualWeight));
    if (top <= 0 || heaviest <= 0) return null;
    return (heaviest * 100 / top * 100).round() / 100;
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
  /// cards in the order they were done (a superset's together,
  /// [RoutineChangeSet.cardsInGroupOrder]), each with its working sets,
  /// warm-ups and most frequent weight × reps, and the supersets an
  /// imported workout had (as main's importer plans them,
  /// [RoutineExercise.withSupersets]). An exercise done on two cards (the
  /// same exercise twice, P7, or an import's) is two items, as the
  /// importer's routines have it, so the routine's workout has both cards
  /// again. [restFor] gives each its rest.
  static List<RoutineExercise> items({
    required String routineId,
    required List<SetEntry> sets,
    required int Function(String exerciseId) restFor,
    String Function()? newId,
  }) {
    final byCard = <CardKey, List<SetEntry>>{};
    for (final s in sets) {
      byCard.putIfAbsent(s.card, () => []).add(s);
    }
    final out = <RoutineExercise>[];
    final groups = <int?>[];
    final supersets = RoutineChangeSet.supersetsByCard(sets);
    for (final card in RoutineChangeSet.cardsInGroupOrder(sets)) {
      final mine = [...byCard[card]!]..sort((a, b) => a.setNumber.compareTo(b.setNumber));
      final item = RoutineChangeSet._itemFrom(
        id: (newId ?? _newId)(),
        routineId: routineId,
        exerciseId: card.exerciseId,
        sets: mine,
        order: out.length,
        restSeconds: restFor(card.exerciseId),
      );
      if (item == null) continue;
      out.add(item);
      groups.add(supersets[card]);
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
    final name = base.trim().isEmpty ? tr('Workout') : base.trim();
    if (!names.contains(name.toLowerCase())) return name;
    for (var n = 2;; n++) {
      final candidate = '$name ($n)';
      if (!names.contains(candidate.toLowerCase())) return candidate;
    }
  }
}
