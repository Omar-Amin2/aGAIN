import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/experience_level.dart';
import '../models/rest_plan.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_plan.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import 'training_defaults.dart';
import '../l10n/l10n.dart';

/// What an exercise added in the routine builder starts at: the targets of
/// [level] for it (`TrainingDefaults.newItem`, roadmap §4.4), no warm-ups,
/// resting [restSeconds] (the routine's "Rest for new exercises", or
/// Settings' rest for its kind, which follows the level until the lifter
/// sets one).
///
/// - Sets and reps: 3 × 10 for a Beginner; from Intermediate a range, 6–10
///   for a big lift and 8–12 for the rest, and 5–8 @ RPE 8 for an Advanced
///   lifter's big lift (the target RPE progression goes by; the card's
///   Progression row shows it with `builderAdvanced`).
/// - [advancedTargets] is the lifter's `Feature.builderAdvanced`: the flag,
///   not the level, decides the shape, as everywhere in P4's builder.
///   Without it the builder can't set or clear a range, so a range starts
///   as its bottom, a fixed count, with no target RPE (3 × 6, 3 × 8, 3 × 5).
/// - Weight: [lastTopSet]'s (the heaviest working set of the exercise's
///   last workout, `TrainingDefaults.lastTopSet`), else a Beginner's
///   equipment start weight in [unit] (45 lb for a bar in pounds; none for
///   bodyweight reps, holds and cardio by the exercise's v6 tracking), else
///   0, which the KG cell shows and its dialog opens on, selected, for the
///   lifter to type over.
/// - No progression rule: NULL resolves by level when it runs (§4.1.4).
/// - A hold or a run (schema v6's tracking) aims at a time (and a
///   distance) with 0 reps instead (`TrainingDefaults.newItem`). No set
///   plan or training max.
///
/// The one place new-item targets come from (P4 left it for this).
RoutineExercise newRoutineItem(
  Exercise exercise, {
  required int restSeconds,
  required ExperienceLevel level,
  required bool advancedTargets,
  SetEntry? lastTopSet,
  WeightUnit unit = WeightUnit.kg,
}) {
  final d = TrainingDefaults.newItem(
      level: level,
      exercise: exercise,
      advancedTargets: advancedTargets,
      lastTopSet: lastTopSet,
      unit: unit);
  return RoutineExercise(
    id: '',
    routineId: '',
    exerciseId: exercise.id,
    targetSets: d.sets,
    targetReps: d.reps,
    targetRepsMax: d.repsMax,
    targetRpe: d.targetRpe,
    targetWeight: d.weightKg ?? 0,
    targetDurationSeconds: d.durationSeconds,
    targetDistanceM: d.distanceM,
    orderInRoutine: 0,
    restSeconds: RestLimits.clamp(restSeconds),
  );
}

/// [item] with [to] in place of its exercise (the builder's ⋮ "Replace
/// exercise"): its id, sets, warm-ups, rest plan, superset, rule and target
/// RPE kept, its weight [fresh]'s, the new exercise's own as Add gives it
/// ([newRoutineItem]; never the old exercise's 160 kg on a goblet squat,
/// p5b3). Planned the way [to] is logged, as the workout's switch does: a
/// reps item to a hold or a run aims at [fresh]'s time (and distance), a
/// timed one keeps its own; a timed item to an exercise done by reps gets
/// [fresh]'s reps. Reps to reps keep the reps, range and set plan. The
/// training max goes: a barbell's max says nothing about the dumbbell's.
RoutineExercise replacedRoutineItem(RoutineExercise item, Exercise to, {required RoutineExercise fresh}) {
  final target = item.copyWith(
    exerciseId: to.id,
    targetWeight: fresh.targetWeight,
    trainingMaxKg: () => null,
  );
  final timedSlot = item.targetReps <= 0;
  if (!to.tracking.usesReps) {
    final hold = to.tracking == ExerciseTracking.duration;
    final seconds = timedSlot ? item.targetDurationSeconds : null;
    final metres = timedSlot && !hold ? item.targetDistanceM : null;
    final kept = seconds != null || metres != null;
    return target.copyWith(
      targetReps: 0,
      targetRepsMax: () => null,
      targetDurationSeconds: () => kept ? seconds : fresh.targetDurationSeconds,
      targetDistanceM: () => kept ? metres : fresh.targetDistanceM,
      // A plan is reps set by set.
      setPlan: () => null,
    );
  }
  if (timedSlot) {
    return target.copyWith(
      targetReps: math.max(1, fresh.targetReps),
      targetRepsMax: () => fresh.targetRepsMax,
      targetDurationSeconds: () => null,
      targetDistanceM: () => null,
    );
  }
  return target;
}

/// The rows of a [RoutineItemDraft] (and its set plan), kept to undo a
/// removed set.
typedef DraftRows = ({List<Object> warmups, List<Object> work, List<PlannedSet>? plan});

/// One exercise of a routine while the builder edits it (roadmap §3.8,
/// hevy-reference H16): its warm-up and working rows, the target every
/// working set shares, and its rest plan.
///
/// The table shows one row per set, as the workout will, but a routine
/// item has one target (`target_reps`, `target_weight`) for all its
/// working sets, so a value typed on any working row is every working
/// row's. Warm-ups are the first [warmupSets] rows; their weights are the
/// workout's 40–80% ramp of the target, so they have no values of their
/// own.
///
/// The rest plan keeps its full length while the sets go down and up
/// again (4 → 2 → 4 brings an override back); [toItem] drops what is past
/// the last set ([RestPlan.normalizedFor]).
///
/// The progression rule and the target RPE (roadmap §4.7, the card's
/// Progression row behind `builderAdvanced`) are always loaded from the
/// item and always saved, shown or not: hidden is not deleted (§4.1).
///
/// Every edit notifies, so the card, the rest sheet and the screen's
/// "unsaved changes" follow it.
class RoutineItemDraft extends ChangeNotifier {
  /// [item] as saved, or [newRoutineItem]'s targets with [isNew].
  RoutineItemDraft(RoutineExercise item, {this.isNew = false})
      : base = item,
        _reps = item.targetReps,
        _repsMax = item.targetRepsMax,
        _weightKg = item.targetWeight,
        _seconds = item.targetDurationSeconds,
        _metres = item.targetDistanceM,
        _plan = item.setPlan?.sets.toList(),
        _trainingMaxKg = item.trainingMaxKg,
        _rule = item.progression,
        _targetRpe = item.targetRpe,
        _rest = item.rest,
        _supersetGroup = item.supersetGroup,
        _warmups = [for (var i = 0; i < item.warmupSets; i++) Object()],
        _work = [for (var i = 0; i < item.targetSets; i++) Object()];

  /// The most working sets a card takes (the old Sets field's limit).
  static const maxSets = Validators.maxCount;

  /// The list item's key, stable through reorders.
  final Key key = UniqueKey();

  /// On the card, so save can scroll to it.
  final GlobalKey cardKey = GlobalKey();

  /// What the card started from: the saved item, whose other columns
  /// saving keeps, or a new item's targets.
  final RoutineExercise base;

  /// Added since the builder opened: saved under a new id.
  final bool isNew;

  /// Whether a Beginner chose to see this exercise's custom rest (hidden
  /// doesn't mean deleted, roadmap §3.8). Not an edit.
  final restShown = ValueNotifier<bool>(false);

  int _reps;
  int? _repsMax;
  double _weightKg;
  int? _seconds;
  double? _metres;
  List<PlannedSet>? _plan;
  double? _trainingMaxKg;

  /// The plan or its training max was changed here: [toItem] writes them.
  /// Untouched, the item's own are kept as stored (a newer build's plan
  /// keeps the keys this one doesn't read, `RoutineExercise.toMap`).
  bool _planEdited = false;
  bool _maxEdited = false;
  RestPlan _rest;
  ProgressionRule? _rule;
  double? _targetRpe;
  int? _supersetGroup;

  // One identity per row, so a swiped row is the one that goes.
  List<Object> _warmups;
  List<Object> _work;

  String get exerciseId => base.exerciseId;

  /// Working sets, n.
  int get sets => _work.length;

  /// Warm-up rows before them (`warmup_sets`).
  int get warmupSets => _warmups.length;

  /// The rows' identities, warm-ups first.
  List<Object> get warmupTokens => List.unmodifiable(_warmups);
  List<Object> get workTokens => List.unmodifiable(_work);

  /// Reps per working set, or the bottom of the range.
  int get reps => _reps;

  /// The top of the range, as stored (null for a fixed count).
  int? get repsMax => _repsMax;

  /// Whether the reps are a range ("8–12").
  bool get hasRange => _repsMax != null && _repsMax! > _reps;

  /// "10", or "8–12".
  String get repsLabel => hasRange ? '$_reps–$_repsMax' : '$_reps';

  /// Kilograms per working set, exactly as stored until the lifter types
  /// another value (a weight shown rounded in pounds doesn't drift).
  double get weightKg => _weightKg;

  /// A hold's or a run's time per working set (`target_duration_seconds`);
  /// null without one. With it, or [metres], the reps are 0.
  int? get seconds => _seconds;

  /// A run's distance per working set in meters; null without one.
  double? get metres => _metres;

  /// Its working sets one by one (P8's set plan: 5/3/1, GZCLP); null for
  /// one target for every set. Kept as long as the working rows.
  SetPlan? get plan => _plan == null ? null : SetPlan(_plan!);

  /// What [plan]'s percentages are of, in kg; null without one.
  double? get trainingMaxKg => _trainingMaxKg;

  /// Plans set by set from the targets as they are: each working set the
  /// reps, at the item's weight (the builder's ⋮ "Plan set by set").
  void startPlan() {
    if (_plan != null) return;
    _plan = [for (var i = 0; i < sets; i++) PlannedSet(reps: math.max(1, _reps))];
    _planEdited = true;
    notifyListeners();
  }

  /// Back to one target for every set: the plan's first reps, and its
  /// training max goes with it.
  void clearPlan() {
    final plan = _plan;
    if (plan == null) return;
    _reps = plan.first.reps;
    _repsMax = null;
    _plan = null;
    _trainingMaxKg = null;
    _planEdited = _maxEdited = true;
    notifyListeners();
  }

  /// Working set [index] (0-based) of the plan becomes [set].
  void setPlannedSet(int index, PlannedSet set) {
    final plan = _plan;
    if (plan == null || index < 0 || index >= plan.length || plan[index] == set) return;
    plan[index] = set;
    _planEdited = true;
    notifyListeners();
  }

  /// The training max the plan's percentages are of; null clears it.
  void setTrainingMax(double? kg) {
    final value = kg == null || kg <= 0 ? null : kg;
    if (value == _trainingMaxKg) return;
    _trainingMaxKg = value;
    _maxEdited = true;
    notifyListeners();
  }

  RestPlan get rest => _rest;

  /// How the targets move (`progression`); null is Auto, the lifter's
  /// level's rule when it runs (§4.1 rule 4).
  ProgressionRule? get rule => _rule;

  /// The planned effort, RPE 5 to 10 in half steps; null for none (RPE
  /// then aims for 8, and the rep range's effort gate is 9).
  double? get targetRpe => _targetRpe;

  /// The lowest and highest target RPE (the column's CHECK).
  static const minTargetRpe = 5.0;
  static const maxTargetRpe = 10.0;

  /// The superset it is in, by the builder's own group id (equal ids next
  /// to each other are one group, logging.md §15.2); null for none. Saved
  /// renumbered 0, 1, 2… (`RoutineExercise.withSupersets`).
  int? get supersetGroup => _supersetGroup;

  void setSupersetGroup(int? group) {
    if (group == _supersetGroup) return;
    _supersetGroup = group;
    notifyListeners();
  }

  /// Auto (null) or one of the rules.
  void setRule(ProgressionRule? rule) {
    if (rule == _rule) return;
    _rule = rule;
    notifyListeners();
  }

  /// [rpe] to the nearest half step within [minTargetRpe]–[maxTargetRpe],
  /// or none.
  void setTargetRpe(double? rpe) {
    final value = rpe == null ? null : ((rpe * 2).round() / 2).clamp(minTargetRpe, maxTargetRpe).toDouble();
    if (value == _targetRpe) return;
    _targetRpe = value;
    notifyListeners();
  }

  /// Whether a Beginner, whose builder has only the routine's rest, has
  /// something on this exercise to be shown: a rest after each set other
  /// than the routine's [routineRest], a per-set value or a "→ Next".
  bool hasCustomRest(int routineRest) =>
      _rest.defaultSeconds != routineRest || _rest.customCount(sets) > 0 || _rest.nextSeconds != null;

  /// The rows as they are, for [restoreRows].
  DraftRows get rows => (warmups: [..._warmups], work: [..._work], plan: _plan == null ? null : [..._plan!]);

  /// Puts back [rows] taken before a removal (Undo), and the plan as it
  /// was then.
  void restoreRows(DraftRows rows) {
    _warmups = [...rows.warmups];
    _work = [...rows.work];
    if (rows.plan != null) _plan = [...rows.plan!];
    notifyListeners();
  }

  /// "+ Add set": one more working set. False at [maxSets].
  bool addSet() {
    if (sets >= maxSets || (_plan?.length ?? 0) >= SetPlan.maxSets) return false;
    _work.add(Object());
    // A plan's new set repeats its last.
    final plan = _plan;
    if (plan != null) {
      plan.add(plan.isEmpty ? PlannedSet(reps: math.max(1, _reps)) : plan.last);
      _planEdited = true;
    }
    notifyListeners();
    return true;
  }

  /// [n] working sets (1 to [maxSets]): rows added at the end repeat the
  /// last one, rows taken off come off the end. Warm-ups stay.
  void setWorkingSets(int n) {
    final target = n.clamp(1, maxSets);
    while (sets < target) {
      if (!addSet()) break;
    }
    while (sets > target) {
      if (removeSet(sets - 1) != null) break;
    }
  }

  /// A preset's sets and reps (the reps sheet's "Sets and reps", owner,
  /// 12 Oct): [sets] working sets of [reps] (to [repsMax]), or [perSet],
  /// each working set its own reps. A plan set by set goes unless
  /// [perSet] makes a new one.
  void applyScheme({required int sets, required int reps, int? repsMax, List<int>? perSet}) {
    clearPlan();
    if (perSet != null && perSet.isNotEmpty) {
      setWorkingSets(perSet.length);
      setRange(perSet.first, null);
      startPlan();
      for (final (i, r) in perSet.indexed) {
        setPlannedSet(i, PlannedSet(reps: r));
      }
      return;
    }
    setWorkingSets(sets);
    setRange(reps, repsMax);
  }

  /// Takes out working set [index] (0-based among the working rows), or
  /// says why not.
  String? removeSet(int index) {
    if (sets <= 1) return tr(lastSetMessage);
    _work.removeAt(index);
    _dropPlanned(index);
    notifyListeners();
    return null;
  }

  void _dropPlanned(int index) {
    if (_plan case final plan? when index < plan.length) {
      plan.removeAt(index);
      _planEdited = true;
    }
  }

  /// Takes out warm-up [index].
  void removeWarmup(int index) {
    _warmups.removeAt(index);
    notifyListeners();
  }

  /// Working set [index] becomes a warm-up (the last of them), or says why
  /// not.
  String? toWarmup(int index) {
    if (sets <= 1) return tr(lastSetMessage);
    if (warmupSets >= RoutineExercise.maxWarmupSets) return tr(maxWarmupsMessage, [RoutineExercise.maxWarmupSets]);
    _warmups.add(_work.removeAt(index));
    _dropPlanned(index);
    notifyListeners();
    return null;
  }

  /// Warm-up [index] becomes a working set (the first of them).
  String? toWorking(int index) {
    if (sets >= maxSets) return tr('At most {0} sets.', [maxSets]);
    _work.insert(0, _warmups.removeAt(index));
    if (_plan case final plan?) {
      plan.insert(0, plan.isEmpty ? PlannedSet(reps: math.max(1, _reps)) : plan.first);
      _planEdited = true;
    }
    notifyListeners();
    return null;
  }

  static const lastSetMessage = 'Keep at least one working set.';
  static const maxWarmupsMessage = 'At most {0} warm-up sets.';

  void setWeight(double kg) {
    if (kg == _weightKg) return;
    _weightKg = kg;
    notifyListeners();
  }

  /// A time target (a hold, a run), or none: the item aims at reps,
  /// a time or a distance (the row's metric CHECK), so taking the last one
  /// away is refused by the card.
  void setSeconds(int? seconds) {
    final value = seconds == null || seconds <= 0 ? null : seconds;
    if (value == _seconds) return;
    _seconds = value;
    notifyListeners();
  }

  /// A distance target in meters, or none.
  void setMetres(double? metres) {
    final value = metres == null || metres <= 0 ? null : metres;
    if (value == _metres) return;
    _metres = value;
    notifyListeners();
  }

  /// A fixed count, or a new bottom of the range shown read-only (no
  /// `builderAdvanced`): reps at or past the top of the range make it a
  /// fixed count again (the column's CHECK, max ≥ reps; a top equal to the
  /// reps is no range, and new reps on it would break the CHECK).
  void setReps(int reps) {
    final max = _repsMax;
    // A top no higher than the bottom was no range to keep.
    final keptMax = max != null && hasRange && max > reps ? max : null;
    if (reps == _reps && keptMax == max) return;
    _reps = reps;
    _repsMax = keptMax;
    notifyListeners();
  }

  /// [from] to [to] reps, or a fixed count of [from] when [to] is null.
  void setRange(int from, int? to) {
    final max = to != null && to > from ? to : null;
    if (from == _reps && max == _repsMax) return;
    _reps = from;
    _repsMax = max;
    notifyListeners();
  }

  /// The rest after each set (box 1): every box without its own value
  /// follows. The per-set values stay.
  void setDefaultRest(int seconds) => _setRest(_rest.withSet(1, seconds));

  /// Box [k] ≥ 2 alone; null makes it follow box 1 again. A value equal
  /// to box 1's stays the box's own.
  void setSetRest(int k, int? seconds) => _setRest(_rest.withSet(k, seconds));

  /// "→ Next"; null follows Settings again.
  void setNextRest(int? seconds) => _setRest(_rest.withNext(seconds));

  void _setRest(RestPlan plan) {
    // Not ==, which compares normalised lists: a box going back to null
    // and a trailing null are both changes to keep.
    if (plan.defaultSeconds == _rest.defaultSeconds &&
        plan.nextSeconds == _rest.nextSeconds &&
        listEquals(plan.overrides, _rest.overrides)) {
      return;
    }
    _rest = plan;
    notifyListeners();
  }

  /// The item this card saves as, at [order] in [routineId]: the per-set
  /// rest normalised for its sets ([RestPlan.encodeOverrides]'s rules).
  RoutineExercise toItem({
    required String routineId,
    required int order,
    required String Function() newId,
  }) {
    final plan = _rest.normalizedFor(sets);
    final setPlan = this.plan;
    return base.copyWith(
      id: isNew ? newId() : null,
      routineId: routineId,
      targetSets: sets,
      // A plan's first set's reps stand for it where one number is read.
      targetReps: _planEdited && setPlan != null ? setPlan.sets.first.reps : _reps,
      targetRepsMax: () => _repsMax,
      targetWeight: _weightKg,
      targetDurationSeconds: () => _seconds,
      targetDistanceM: () => _metres,
      setPlan: _planEdited ? () => setPlan : null,
      trainingMaxKg: _planEdited || _maxEdited ? () => _trainingMaxKg : null,
      orderInRoutine: order,
      restSeconds: plan.defaultSeconds,
      setRestOverrides: plan.overrides,
      nextRestSeconds: () => plan.nextSeconds,
      warmupSets: warmupSets,
      progression: () => _rule,
      targetRpe: () => _targetRpe,
      supersetGroup: () => _supersetGroup,
    );
  }

  /// The item as the workout would plan it now (for the warm-up ramp).
  RoutineExercise get target => base.copyWith(
        targetSets: sets,
        targetReps: _reps,
        targetRepsMax: () => _repsMax,
        targetWeight: _weightKg,
        targetDurationSeconds: () => _seconds,
        targetDistanceM: () => _metres,
        setPlan: () => plan,
        trainingMaxKg: () => _trainingMaxKg,
        warmupSets: warmupSets,
        progression: () => _rule,
        targetRpe: () => _targetRpe,
      );

  @override
  void dispose() {
    restShown.dispose();
    super.dispose();
  }
}
