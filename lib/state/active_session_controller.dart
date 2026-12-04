import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../config/rest_limits.dart';
import '../config/timed_sets.dart';
import '../config/training_limits.dart';
import '../db/repositories/session_repository.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/experience_level.dart';
import '../models/rest_plan.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import '../services/pr_service.dart';
import '../services/prefill_policy.dart';
import '../services/previous_performance.dart';
import '../services/progression_service.dart';
import '../services/rest_resolver.dart';
import '../services/routine_change_set.dart';
import '../services/session_clock.dart';
import '../services/session_planner.dart';
import '../services/stats/volume_rules.dart';
import '../services/supersets.dart';
import '../state/session_layout_store.dart';
import '../utils/date_grouping.dart' show movedSessionStart;
import '../utils/units.dart';
import 'hold_timer.dart';
import 'rest_store.dart';
import 'workout_hooks.dart';
import '../l10n/l10n.dart';

/// A row of the set table: one set, or one side of a single-side set
/// (both sides share the set number).
typedef SetRowKey = ({int setNumber, Side? side});

/// What the lifter set on a row before logging it: reps and weight (kg),
/// and for a hold or a run its time (s) and distance (m), 0 when the row's
/// tracking has none (logging.md §14).
typedef RowValues = ({int reps, double weightKg, int seconds, double metres});

/// [RowValues] the lifter set on a row, and whether its weight was one of
/// them ([weightByHand]): a row whose reps alone were set keeps following a
/// calibration's ratings for its weight (F228), one whose weight was set
/// keeps that (F227).
typedef RowEdit = ({int reps, double weightKg, int seconds, double metres, bool weightByHand});

/// One exercise card in the active session. Its set table is pre-allocated
/// from [plan]; each row not yet logged shows the values it would log, so
/// an unchanged set is a single tap.
class SessionExercise {
  SessionExercise({
    required this.exercise,
    int occurrence = 0,
    this.target,
    RoutineExercise? routineItem,
    this.replaces,
    required this.draftReps,
    required this.draftWeight,
    required int restSeconds,
    RestPlan? rest,
    List<SetType>? plan,
    this.previous,
    this.lastAnywhere,
    this.records,
    this.recordsReady = true,
    this.previousReady = true,
    this.progression,
    this.supersetGroup,
  })  : _occurrence = occurrence,
        routineItem = routineItem ?? target,
        rest = rest ?? RestPlan(defaultSeconds: restSeconds),
        plan = plan ?? _planFor(target, previous) {
    _planIsFallback = plan == null && target == null && (previous?.structure.isEmpty ?? true);
  }

  /// Rows a new exercise gets with no target and no history (H1).
  static const fallbackSets = 3;

  final Exercise exercise;

  /// Which card of [exercise] this is in the workout: 0 for the first, 1
  /// for the same exercise again (P7, `SetEntry.occurrence`). Its sets are
  /// logged with it, and its "last time" ([previous]) is the same card of
  /// the last workout. A routine item's card is the item's place among the
  /// routine's items of that exercise ([RoutineExercise.occurrences]); one
  /// added takes the first its exercise has free. Changed only by the
  /// finish, which closes the gaps a card taken out left
  /// ([ActiveSessionController.finish]).
  int get occurrence => _occurrence;
  int _occurrence;

  /// Its card ([CardKey]): what its sets, its kept table and its rest edits
  /// go by.
  CardKey get card => (exerciseId: exercise.id, occurrence: occurrence);

  /// The superset (or circuit) it is in, by the workout's own group id;
  /// null for a straight exercise (logging.md §15, P7). Members are next to
  /// each other in the workout, two or more of them
  /// ([ActiveSessionController.supersetOf]); a routine item's starts as the
  /// item's. Each set is logged with it (`SetEntry.supersetGroup`), and the
  /// sets already logged follow when it changes.
  int? supersetGroup;

  /// This workout's rest plan for the exercise (roadmap §3.9's session
  /// plan): the routine item's ([routineRest]) with this workout's edits,
  /// or, without a target, the lifter's rest for it. The resolver
  /// (`rest_resolver.dart`) reads it after each set.
  RestPlan rest;

  /// The rest after each set ([rest]'s default, its "after 1" box).
  int get restSeconds => rest.defaultSeconds;

  /// The routine item this card does, as the card does it: the item, or
  /// for an exercise switched in for it ("Replace exercise", roadmap §4.9)
  /// the item's targets for [exercise] at that exercise's own weight
  /// ([ActiveSessionController.switchExercise]). Null for an exercise
  /// added mid-workout or a freeform one.
  RoutineExercise? target;

  /// The routine item as saved, whatever [exercise] the card shows now:
  /// [target] until the card is switched.
  final RoutineExercise? routineItem;

  /// A Repeat workout's card (F164): its rows are the repeated workout's,
  /// a plan known from the start, so its working rows done count toward
  /// [ActiveSessionController.workoutComplete] as a routine item's do.
  /// Kept in the tables ([PlannedExercise.plannedAtStart]), so a workout
  /// reopened keeps it. False for an exercise added mid-workout.
  bool plannedAtStart = false;

  /// The routine item this exercise took over after sets were logged on
  /// the item's own card (its id): it came in right below that card with
  /// the sets left. Null otherwise.
  final String? replaces;

  /// The exercise (id) this card handed its sets left to ("Replace
  /// exercise" after sets): the card keeps its logged sets and has nothing
  /// left to do. Null otherwise.
  String? switchedTo;

  /// The routine item this is the item's own card of, by id: [target]'s,
  /// but for an exercise that took over after sets ([replaces]). The
  /// workout's tables, its rest edits and the rest offered back at the
  /// finish go by it.
  String? get itemId => replaces == null ? target?.id : null;

  /// The routine item's rest plan, as saved; null without a target.
  RestPlan? get routineRest => target?.rest;

  /// Every logged entry, in the order logged. A single-side set is two
  /// entries (left and right) that share a set number.
  final List<SetEntry> sets = [];

  /// The type each row is planned as, by set number (index 0 is set 1):
  /// the routine's warm-ups, then its working sets. Without a target it
  /// repeats last time's sets, or [fallbackSets] normal sets. Rows past the
  /// plan are normal.
  final List<SetType> plan;

  /// Whether [plan] is the [fallbackSets] stand-in, which last time's sets
  /// replace when they arrive.
  bool _planIsFallback = false;

  /// This card as it was last done (the routine's workout first): the same
  /// card of [exercise] ([occurrence]) in the newest workout that had it.
  PreviousSession? previous;

  /// The newest working set of this exercise anywhere.
  SetEntry? lastAnywhere;

  /// Its personal records before this workout (null when it has none):
  /// what today's sets are measured against.
  PrRecords? records;

  /// Whether [records] are known: false until an exercise added
  /// mid-workout has had its read, or for good when the read failed. Until
  /// then no set of it is a record: what it has done is unknown, not
  /// nothing.
  bool recordsReady;

  /// Whether [previous] and [lastAnywhere] are known: false until an
  /// exercise added mid-workout has had its read, or for good when the read
  /// failed. Until then "never done" can't be told from "not read yet" (a
  /// Beginner's "First time?" banner waits for it).
  bool previousReady;

  /// Its progression plan for this workout (roadmap §4.7 "UI", §4.8): the
  /// suggestion, whether the drafts follow it (a Beginner's by itself, Use
  /// otherwise) and a first workout's calibration. Null for an exercise
  /// with none: rule none, a freeform workout, or added mid-workout.
  ExercisePlan? progression;

  /// Whether the lifter opened "+ Add weight" on this card of a bodyweight
  /// exercise or a hold (logging.md §14.2): the weight column and stepper
  /// show from then on, as they do once any row has a weight.
  bool addedWeightShown = false;

  /// The current row's values: what the set dock shows and Log logs.
  int draftReps;

  /// Kilograms.
  double draftWeight;

  /// Which prefill rule filled the current row in.
  PrefillSource draftSource = PrefillSource.defaults;

  /// Bumped on every change to this exercise, so only its card rebuilds
  /// (`Selector<ActiveSessionController, (SessionExercise, int)>`).
  int revision = 0;

  /// Logged entries that broke a headline record ([PrKind.headline]);
  /// their SET cell shows a medal. Worked out again after every change to
  /// the sets ([ActiveSessionController] replays today's sets on
  /// [records]).
  final Set<String> prEntryIds = {};

  /// Every record each logged entry broke, rep maxes included, by entry id.
  final Map<String, List<PrHit>> prHits = {};

  /// In an exercise's first workout, which breaks no records (F266): what
  /// each entry would have broken against that workout's earlier sets, by
  /// entry id. Only [ActiveSessionController.recordCheck] reads it, so a
  /// slip of the keypad there is still asked about before it is the best
  /// the next workout must beat.
  final Map<String, List<PrHit>> _firstWorkoutHits = {};

  /// Values the lifter set on rows not logged yet. A row keeps them until
  /// it is logged, whichever row is current meanwhile.
  final Map<SetRowKey, RowEdit> _edits = {};

  /// The effort picked for a row before it is logged (owner, 12 Oct: rated
  /// like the reps and weight, then logged with them). One at a time, for
  /// the row it names: a row renumbered meanwhile simply goes in unrated.
  ({SetRowKey row, double? rpe, Effort? effort})? _pendingRating;

  /// The row the lifter made current; null follows the first row not
  /// logged.
  SetRowKey? _current;

  /// The row [draftReps] and [draftWeight] were filled in for.
  SetRowKey? _draftRow;

  /// One identity per row, by set number, so a row keeps its widget state
  /// (swipe, focus) when the rows above it are removed.
  final List<Object> _rowTokens = [];

  /// The rows [progression] added past the routine's working sets (reps
  /// mode's "one more set", roadmap §4.7 step 7), by row identity
  /// ([rowToken]): Undo takes them out again while nothing is logged on
  /// them, and until one is logged the routine's set count isn't the
  /// lifter's change ([ActiveSessionController.finalPlan] leaves it out).
  final Set<Object> _planRows = {};

  /// Where in the log order (`ActiveSessionController._logOrder`) the
  /// lifter last chose a plan (Use or Undo): sets logged before it were
  /// done under the other plan, so their change on the set before doesn't
  /// carry to the rows still to do. Null until a Use or Undo.
  int? _toggledAt;

  /// The lifter's choices about [progression] that the tables kept
  /// ([PlannedExercise.choice]), until [progression] is in to take them
  /// (`ActiveSessionController._restoreChoice`): at once on a resume, or
  /// once an exercise switched in has its plan read.
  PlanChoice? _keptChoice;

  static List<SetType> _planFor(RoutineExercise? target, PreviousSession? previous) {
    if (target == null) {
      final structure = previous?.structure ?? const <SetType>[];
      return structure.isEmpty
          ? List.filled(fallbackSets, SetType.normal, growable: true)
          : [...structure];
    }
    return [
      for (var i = 0; i < target.warmupSets; i++) SetType.warmup,
      for (var i = 0; i < target.targetSets; i++) SetType.normal,
    ];
  }

  /// Warm-ups in the plan: the length of the warm-up ramp.
  int get plannedWarmups => plan.where((t) => t == SetType.warmup).length;

  /// Whether the current row's values are the lifter's own.
  bool get draftDirty => _draftRow != null && _edits.containsKey(_draftRow);

  /// Rows in the table: the plan, or as many as the highest set logged.
  int get rowCount => math.max(plan.length, sets.fold(0, (n, s) => math.max(n, s.setNumber)));

  /// A stable identity for row [setNumber] (1..[rowCount]).
  Object rowToken(int setNumber) {
    while (_rowTokens.length < math.max(rowCount, setNumber)) {
      _rowTokens.add(Object());
    }
    return _rowTokens[setNumber - 1];
  }

  /// The sides of a single-side set in the order they are done: the weaker
  /// side first (left when none is set).
  static List<Side> sidesInOrder(Side? weakerSide) {
    final first = weakerSide ?? Side.left;
    return [first, first == Side.left ? Side.right : Side.left];
  }

  /// The table's rows, in order. A single-side exercise has two per set.
  List<SetRowKey> rowKeys({required bool unilateral, Side? weakerSide}) => [
        for (var n = 1; n <= rowCount; n++)
          if (unilateral)
            for (final side in sidesInOrder(weakerSide)) (setNumber: n, side: side)
          else
            (setNumber: n, side: null),
      ];

  /// The entry logged on [row], or null while it is pending. A two-sided
  /// row shows any entry of its set; a side row shows that side's entry,
  /// or a two-sided entry of the set (logged before the exercise became
  /// single-side).
  SetEntry? entryFor(SetRowKey row) {
    SetEntry? any;
    for (final s in sets) {
      if (s.setNumber != row.setNumber) continue;
      if (row.side == null || s.side == row.side) return s;
      if (s.side == null) any = s;
    }
    return any;
  }

  bool isLogged(SetRowKey row) => entryFor(row) != null;

  /// Whether any row is still to be logged.
  bool hasPendingRow({required bool unilateral, Side? weakerSide}) =>
      rowKeys(unilateral: unilateral, weakerSide: weakerSide).any((r) => !isLogged(r));

  /// The row the set dock edits and Log fills: the one the lifter picked,
  /// else the first row not logged, else a new set after the last.
  SetRowKey currentRow({required bool unilateral, Side? weakerSide}) {
    final rows = rowKeys(unilateral: unilateral, weakerSide: weakerSide);
    final picked = _current;
    if (picked != null && rows.contains(picked) && !isLogged(picked)) return picked;
    for (final r in rows) {
      if (!isLogged(r)) return r;
    }
    return (setNumber: rowCount + 1, side: unilateral ? sidesInOrder(weakerSide).first : null);
  }

  /// The values the lifter set on [row], if any.
  RowValues? editOf(SetRowKey row) => switch (_edits[row]) {
        null => null,
        final e => (reps: e.reps, weightKg: e.weightKg, seconds: e.seconds, metres: e.metres),
      };

  /// Entries grouped by set number, in order.
  List<List<SetEntry>> get groups {
    final map = <int, List<SetEntry>>{};
    for (final s in sets) {
      map.putIfAbsent(s.setNumber, () => []).add(s);
    }
    final keys = map.keys.toList()..sort();
    return [for (final k in keys) map[k]!];
  }

  /// A set is done once it has no side, or both sides are logged.
  static bool _isDone(List<SetEntry> g) =>
      g.any((s) => s.side == null) || g.map((s) => s.side).toSet().length == 2;

  /// Working sets done ([SetType.countsTowardTarget]): what the "2/3" badge
  /// and the target count. Warm-ups and drop sets don't count.
  int get completedSets =>
      groups.where((g) => g.first.setType.countsTowardTarget && _isDone(g)).length;

  /// Sets done that count in the workout's totals
  /// ([SetType.countsForVolume]): everything but warm-ups.
  int get countedSets =>
      groups.where((g) => g.first.setType.countsForVolume && _isDone(g)).length;

  /// The working sets planned today: the target's, and the rows
  /// [progression] added that are still in the table (reps mode's "one
  /// more set": the draft is the plan, so "0/4"). Null without a target.
  int? get plannedSets {
    final t = target;
    if (t == null) return null;
    var added = 0;
    for (var n = 1; n <= math.min(rowCount, _rowTokens.length); n++) {
      if (_planRows.contains(_rowTokens[n - 1])) added++;
    }
    return t.targetSets + added;
  }

  bool get targetMet => target != null && completedSets >= plannedSets!;

  /// The working rows of the table, including a set [upTo] past its end: n
  /// for rest. Rows added today count and rows taken out don't, as in
  /// [ActiveSessionController.plannedSetsNotLogged].
  int workingRows({int upTo = 0}) {
    var n = 0;
    for (var i = 1; i <= math.max(rowCount, upTo); i++) {
      if (typeOf(i).countsTowardTarget) n++;
    }
    return n;
  }

  /// Whether a working row is still to do, leaving out set [except].
  bool hasPendingWorkingRow({required bool unilateral, Side? weakerSide, int? except}) =>
      rowKeys(unilateral: unilateral, weakerSide: weakerSide)
          .any((r) => r.setNumber != except && !isLogged(r) && typeOf(r.setNumber).countsTowardTarget);

  /// The type of set [setNumber]: as logged, else as planned, else normal.
  SetType typeOf(int setNumber) {
    for (final s in sets) {
      if (s.setNumber == setNumber) return s.setType;
    }
    return setNumber >= 1 && setNumber <= plan.length ? plan[setNumber - 1] : SetType.normal;
  }

  /// Where set [setNumber] lines up with last time: its type, and its place
  /// among the sets of its kind.
  SetSlot slotFor(int setNumber, {Side? side}) {
    final type = typeOf(setNumber);
    var ordinal = 1;
    for (var n = 1; n < setNumber; n++) {
      if (typeOf(n).setClass == type.setClass) ordinal++;
    }
    return SetSlot(setNumber: setNumber, type: type, ordinal: ordinal, side: side);
  }

  /// Today's logged entry at the [ordinal]-th row of [setClass] on [side]:
  /// rows count whether logged or not, so a row logged out of order lines
  /// up with its own place in the table. Side matching follows [entryAt].
  SetEntry? loggedAtSlot(SetClass setClass, int ordinal, Side? side) {
    if (ordinal < 1) return null;
    var seen = 0;
    for (var n = 1; n <= rowCount; n++) {
      if (typeOf(n).setClass != setClass || ++seen < ordinal) continue;
      final group = [for (final s in sets) if (s.setNumber == n) s];
      return group.where((s) => s.side == side).firstOrNull ??
          group.where((s) => s.side == null).firstOrNull ??
          group.firstOrNull;
    }
    return null;
  }

  /// How set [setNumber] is named in copy (H3): "set 2" counting normal
  /// sets only, as the SET column numbers them, else "warm-up", "drop set",
  /// "failure set", so copy never shows a number the table doesn't.
  String nameOf(int setNumber) => switch (typeOf(setNumber)) {
        SetType.normal => tr('set {0}', [labelFor(setNumber)]),
        SetType.warmup => tr('warm-up'),
        SetType.drop => tr('drop set'),
        SetType.failure => tr('failure set'),
      };

  /// How the set is named on screen: normal sets are numbered among the
  /// normal sets only (W W 1 2 3 F), the others show their letter.
  String labelFor(int setNumber) {
    final type = typeOf(setNumber);
    if (type != SetType.normal) return type.badge!;
    var n = 0;
    for (var i = 1; i <= setNumber; i++) {
      if (typeOf(i) == SetType.normal) n++;
    }
    return '$n';
  }

  /// The row the next log fills ([currentRow]).
  SetRowKey nextSlot({required bool unilateral, Side? weakerSide}) =>
      currentRow(unilateral: unilateral, weakerSide: weakerSide);

  /// [nextSlot] with its type and place: what the draft is for.
  SetSlot nextSetSlot({required bool unilateral, Side? weakerSide}) {
    final next = nextSlot(unilateral: unilateral, weakerSide: weakerSide);
    return slotFor(next.setNumber, side: next.side);
  }

  /// Makes the plan cover every row, so a row can be changed in place.
  void _padPlan() {
    while (plan.length < rowCount) {
      plan.add(typeOf(plan.length + 1));
    }
  }

  /// Whether row [setNumber] is one [progression] added ([_planRows]) and
  /// nothing is logged on it yet.
  bool _isPendingPlanRow(int setNumber) =>
      setNumber >= 1 &&
      setNumber <= _rowTokens.length &&
      _planRows.contains(_rowTokens[setNumber - 1]) &&
      !sets.any((s) => s.setNumber == setNumber);

  bool get _hasPendingPlanRow {
    for (var n = 1; n <= rowCount; n++) {
      if (_isPendingPlanRow(n)) return true;
    }
    return false;
  }

  /// Fits the table to [progression]: an applied plan with more working
  /// sets than the table (reps mode's "one more set") gets the rows it
  /// needs at the end, and the rows it added go again, from the bottom,
  /// once it no longer wants them (Undo), while nothing is logged on or
  /// after them. Run when the plan, or whether it applies, changes: not on
  /// every reseed, so a plan row the lifter took out stays out. A workout
  /// reopened adds back at most [maxAdded] (the plan rows its tables still
  /// had, [PlanChoice.planRows]). A card closed by "Replace exercise" after
  /// sets ([switchedTo]) has nothing left to do: its plan adds no row.
  void _fitPlanRows({int? maxAdded}) {
    final p = progression;
    final want = p != null && p.applied && target != null && switchedTo == null ? p.suggestion.sets : 0;
    var working = workingRows();
    for (var n = rowCount; n >= 1 && working > want && _isPendingPlanRow(n); n--) {
      if (sets.any((s) => s.setNumber > n)) break;
      _padPlan();
      plan.removeAt(n - 1);
      _planRows.remove(_rowTokens.removeAt(n - 1));
      _edits.removeWhere((row, _) => row.setNumber == n);
      if (_current?.setNumber == n) _current = null;
      working--;
    }
    for (var added = 0; working < want && (maxAdded == null || added < maxAdded); added++) {
      _padPlan();
      plan.add(SetType.normal);
      _planIsFallback = false;
      _planRows.add(rowToken(rowCount));
      working++;
    }
  }

  /// The rows [progression] added still to do, when the lifter took some
  /// of them out (fewer than [_fitPlanRows] would add back): what the
  /// tables keep ([PlanChoice.planRows]). Null otherwise.
  int? get _planRowsKept {
    final p = progression;
    if (p == null || !p.applied || target == null || switchedTo != null) return null;
    var pending = 0;
    for (var n = 1; n <= rowCount; n++) {
      if (_isPendingPlanRow(n)) pending++;
    }
    final wanted = math.max(0, p.suggestion.sets - (workingRows() - pending));
    return pending < wanted ? pending : null;
  }
}

/// Reads "last time" for exercises added mid-workout.
typedef PreviousLookup = Future<PreviousPerformance> Function(Set<String> exerciseIds);

/// Reads personal records for exercises added mid-workout.
typedef PrLookup = Future<PrBaseline> Function(Set<String> exerciseIds);

/// Works out the progression plans of [items] (`SessionPlanner.load`), by
/// item id: for an exercise switched in for a routine item mid-workout.
typedef PlanLookup = Future<Map<String, ExercisePlan>> Function(List<RoutineExercise> items);

/// What "Replace exercise" would do to an exercise now
/// ([ActiveSessionController.switchPreviewOf]), for the sheet to say.
class SwitchPreview {
  const SwitchPreview({required this.inPlace, required this.logged, required this.moving});

  /// Nothing is logged on it: the new exercise takes over its card.
  final bool inPlace;

  /// Sets logged on it (warm-ups too), which stay with it.
  final int logged;

  /// Working sets the new exercise gets, below it; 0 [inPlace].
  final int moving;
}

/// A set [ActiveSessionController.logNext] or [ActiveSessionController.logRow]
/// has put on screen, and how its write went.
class LogOutcome {
  const LogOutcome._({
    this.entry,
    this.error,
    this.decision,
    required this.saved,
    this.records = const [],
    this.resumed = false,
    this.recordCheck,
  });

  /// The new entry, or null when the values were invalid and nothing was
  /// logged.
  final SetEntry? entry;

  /// Why nothing was logged (invalid values); null when [entry] was.
  final String? error;

  /// The rest this set starts ([ActiveSessionController.restAfter], worked
  /// out before the set went in); null when nothing was logged.
  final RestDecision? decision;

  /// Seconds of rest to start now, or null for none: the first side of a
  /// single-side set, the last set of the workout, a drop set next, timers
  /// off, or rest set to Off ([decision]).
  int? get restSeconds {
    final d = decision;
    return d != null && d.startsTimer ? d.seconds : null;
  }

  /// Completes with null once the set is stored, or with a message to show
  /// when it wasn't (the set has then been taken back off the screen).
  final Future<String?> saved;

  /// The headline records the set broke, the one to name first first
  /// ([PrService.headline]); empty for most sets.
  final List<PrHit> records;

  /// [records] (roadmap §3.9's name).
  List<PrHit> get prHits => records;

  /// What the toast asks about [records] instead of cheering them, when they
  /// look like a slip of the keypad ([ActiveSessionController.recordCheck]);
  /// in an exercise's first workout, with no [records], about the set.
  final String? recordCheck;

  /// The workout was paused, and logging resumed it.
  final bool resumed;
}

/// A log [ActiveSessionController.undoLastLog] took back.
class UndoneLog {
  const UndoneLog._({required this.exercise, required this.entry, required this.saved});

  final SessionExercise exercise;

  /// The entry as it was logged; its row is to do again.
  final SetEntry entry;

  /// Completes with null once the entry is deleted, or with a message when
  /// the delete failed (the set is then logged again, as the database has
  /// it).
  final Future<String?> saved;
}

/// A set taken out of the table, kept so Undo can put it back.
class RemovedSet {
  RemovedSet._({
    required this.exercise,
    required this.setNumber,
    required this.entries,
    required this.plannedType,
    required this.token,
    required this.edits,
    required this.logOrder,
    required this.saved,
  });

  final SessionExercise exercise;
  final int setNumber;

  /// The logged entries it had (none for a row not logged yet).
  final List<SetEntry> entries;

  /// When each of [entries] was logged among the workout's sets, by id, so
  /// putting them back doesn't make them the set logged last.
  final Map<String, int> logOrder;

  /// Its row in the plan, or null when it was past the plan.
  final SetType? plannedType;
  final Object? token;
  final Map<Side?, RowEdit> edits;

  /// Completes with null once the database agrees, or with a message when
  /// the delete failed (the set is then back in the table).
  final Future<String?> saved;

  bool get wasLogged => entries.isNotEmpty;
}

/// An exercise taken out of the workout
/// ([ActiveSessionController.takeOutExercise]), kept so Undo can put it
/// back exactly. Its sets stay in the database until its Undo has gone
/// ([ActiveSessionController.commitRemoval]).
class RemovedExercise {
  RemovedExercise._({
    required this.exercise,
    required this.index,
    required this.wasFocused,
    required this.logOrder,
    required this.focusBefore,
    required this.partners,
  });

  /// The exercise, its table and its sets as they were.
  final SessionExercise exercise;

  /// The other cards of its superset when it was taken out (the group is
  /// none once one card is left, logging.md §15.5): Undo puts the group
  /// back.
  final List<SessionExercise> partners;

  /// Its place in the workout.
  final int index;

  /// It had the set dock: it gets it back if it has a row to do.
  final bool wasFocused;

  /// When each of its sets was logged among the workout's, by id.
  final Map<String, int> logOrder;
  final Map<String, (SessionExercise, SetRowKey)> focusBefore;

  /// Sets logged on it (both sides of a single-side set count once).
  int get loggedSets => exercise.groups.length;
}

/// A card taken out of its superset ([ActiveSessionController.leaveSuperset],
/// or dragged away from the others), kept so Undo can put the order and the
/// groups back as they were ([ActiveSessionController.restoreSupersets]).
class SupersetChange {
  SupersetChange._({
    required this.exercise,
    required this.tag,
    required List<SessionExercise> order,
    required List<int?> groups,
  })  : _order = order,
        _groups = groups;

  /// The card that left.
  final SessionExercise exercise;

  /// Its superset before ("Bench Press left Superset A").
  final SupersetTag tag;

  /// The cards and their groups before, and after the change: Undo is
  /// refused once anything moved since.
  final List<SessionExercise> _order;
  final List<int?> _groups;
  List<SessionExercise> _afterOrder = const [];
  List<int?> _afterGroups = const [];

  /// "Bench Press left Superset A."
  String get message => tr('{0} left {1}.', [exercise.exercise.displayName, tag.label]);

  SupersetChange _done(ActiveSessionController c) {
    _afterOrder = [...c.exercises];
    _afterGroups = c._groups;
    return this;
  }
}

/// A routine exercise whose rest this workout changed ([session] differs
/// from [routine], the item's as saved): offered at the finish, ticked,
/// to save back to the routine (roadmap §3.9).
class RestChange {
  const RestChange({required this.exercise, required this.itemId, required this.routine, required this.session});

  final SessionExercise exercise;
  final String itemId;
  final RestPlan routine;
  final RestPlan session;
}

/// What an exercise card says about its progression plan
/// ([ActiveSessionController.suggestionOf]): the plan as it stands, and
/// what the card's Use or Undo would do.
class SuggestionState {
  const SuggestionState({
    required this.plan,
    required this.canToggle,
    required this.workDone,
    this.lastWorkKg,
    this.nextSetKg,
    this.nextTimeKg,
  });

  final ExercisePlan plan;

  /// Whether Use (or Undo, once applied) would change a working row still
  /// to do. False once those rows are logged, or when the suggestion is
  /// what the rows show anyway (a hold).
  final bool canToggle;

  /// Every working row is logged: calibration has found its weight.
  final bool workDone;

  /// The newest working set logged today, in kg: where a calibrating
  /// exercise starts next time. Null before one.
  final double? lastWorkKg;

  /// While calibrating, the current working row's weight when the lifter
  /// set it by hand, or once a working set is logged with no calibrated
  /// weight yet (none rated: a weight set by hand and logged unrated leaves
  /// none, F227): the next set's, so the card says what the dock shows.
  /// Null otherwise.
  final double? nextSetKg;

  /// While calibrating, where next time starts from the newest working set
  /// logged: its weight, a step lighter when it was rated Hard and short
  /// of the reps (`ProgressionService.calibratedStart`, F238). Null before
  /// one, or when not calibrating.
  final double? nextTimeKg;

  ProgressionSuggestion get suggestion => plan.suggestion;
}

/// Drives a workout in progress. The session row is written when the workout
/// starts and each set is written as it is logged, so nothing is lost if the
/// app is closed mid-workout; such a session can be resumed later.
///
/// One row is current at a time ([focusedExercise], then its
/// [SessionExercise.currentRow]): the set dock edits and logs it. Logging
/// any row moves the focus to the next row still to do.
class ActiveSessionController extends ChangeNotifier {
  ActiveSessionController._(this._repo, this._session, this.title, this.exercises, {this.loggedFor})
      : _timing = SessionClock.of(_session),
        _notes = _session.notes;

  static const _uuid = Uuid();

  final SessionRepository _repo;
  final WorkoutSession _session;

  /// Start, pauses and the last activity: the honest duration.
  final SessionClock _timing;
  final String title;
  final List<SessionExercise> exercises;

  /// The past day this workout is logged for (History's calendar, "Log a
  /// past workout", H19), as a date; null for a workout done now. It is
  /// done now like any other, and [finish] moves it to that day, at the
  /// time of day it was started (`movedSessionStart`, History's "Change
  /// date"), its sets with it. Kept with the tables, so a workout reopened
  /// after the app was closed still goes to that day.
  ///
  /// It is typed in after the fact, so no rest runs after its sets (as with
  /// the rest timers off: no countdown, alert or lock-screen timer), and it
  /// is saved as long as the lifter says it took ([finish]'s
  /// `lengthSeconds`, offered at [estimatedLength]), not the minutes spent
  /// typing it in.
  final DateTime? loggedFor;

  /// A past workout's length as its sets suggest ([loggedFor]): about
  /// [_secondsPerSet] a set plus its card's rest after each set but the
  /// last, rounded to 5 minutes, between 5 minutes and [maxLength]. What
  /// the finish offers, for the lifter to change.
  Duration get estimatedLength {
    var seconds = 0;
    var lastRest = 0;
    for (final e in exercises) {
      final n = e.groups.length;
      if (n == 0) continue;
      seconds += n * (_secondsPerSet + e.restSeconds);
      lastRest = e.restSeconds;
    }
    seconds -= lastRest;
    final minutes = ((seconds / 60) / 5).round() * 5;
    return Duration(minutes: minutes.clamp(5, maxLength.inMinutes));
  }

  /// A set's own time, in [estimatedLength].
  static const _secondsPerSet = 40;

  /// The workout's own notes (H12: "Add workout note" at the bottom of the
  /// list); null without one.
  String? _notes;

  /// The workout as it is now, its clock and notes included.
  WorkoutSession get session => _session.copyWith(
        date: _timing.start,
        pausedAt: () => _timing.pausedAt,
        pausedSeconds: _timing.pausedSeconds,
        lastActiveAt: () => _timing.lastActiveAt,
        notes: () => _notes,
      );

  /// The exercise as currently edited (single side and weaker side can
  /// change mid-workout), by id; the screen points it at the library.
  Exercise? Function(String exerciseId)? resolveExercise;

  /// Sync's seam ([WorkoutHooks]), set by the launcher: told when a set is
  /// stored and when the workout is finished.
  WorkoutHooks hooks = WorkoutHooks.none;

  /// "Last time" for exercises added mid-workout; null in tests that don't
  /// need history.
  PreviousLookup? _lookup;

  /// Personal records for exercises added mid-workout.
  PrLookup? _lookupRecords;

  /// Progression plans for exercises switched in for a routine item.
  PlanLookup? _lookupPlans;

  /// The unit drafts are snapped to when prefill moves a weight.
  WeightUnit unit = WeightUnit.kg;

  /// The unit [ex]'s weights are entered in: its own (the KG header's
  /// toggle, `unit_override`), else [unit].
  WeightUnit unitFor(Exercise ex) => ex.unitOverride ?? unit;

  /// The holds of duration exercises (logging.md §14.2): one per card,
  /// paused with the workout.
  final HoldTimer<SessionExercise, SetRowKey> holds = HoldTimer();
  PrefillFrom _prefillFrom = PrefillFrom.lastTime;

  /// Where the tables are kept while the workout is open (order, rows,
  /// rest), so a workout reopened comes back as it was left; null in tests
  /// that don't need it.
  SessionLayoutStore? _layouts;

  /// Rest after a warm-up, at most the exercise's own rest.
  int _warmupRest = RestLimits.warmup;

  /// The rest settings now (timers on, warm-up, before next, restFor),
  /// read at each set; null uses [_restFor] and [_warmupRest] alone.
  RestSettings Function()? _restSettings;

  /// The workout's own warm-up rest ("Keep" on a warm-up rest); null
  /// follows Settings.
  int? _warmupEdit;

  /// Where the workout's rest edits are kept while it is open; null in
  /// tests that don't need them.
  RestStore? _rests;
  bool _disposed = false;

  /// Rest for an exercise that has no routine target (freeform, added
  /// mid-workout, or found only in the sets of a resumed workout).
  int Function(Exercise exercise) _restFor = _fallbackRest;

  /// The first set of an exercise with nothing to go by (no target, no
  /// history) in the workout's unit: the lifter's level's
  /// (`TrainingDefaults.freeformDraft`).
  /// Null keeps [PrefillPolicy.defaultReps] at
  /// [PrefillPolicy.defaultWeightKg].
  DraftSeed Function(Exercise exercise, WeightUnit unit)? _freshDraft;

  /// The lifter's progression settings when the workout opened, which its
  /// plans were made with: the steps calibration moves by.
  ProgressionSettings _progression = const ProgressionSettings(level: ExperienceLevel.intermediate);
  bool _closed = false;

  SessionExercise? _focused;

  /// Bumped when exercises are added or removed, so the list rebuilds only
  /// then.
  int listRevision = 0;

  /// Exercises with a set being written; a second tap meanwhile is ignored.
  final Set<SessionExercise> _inFlight = {};

  /// Exercises whose last log is being taken back ([undoLastLog]); nothing
  /// logs on them until the database agrees, so a delete that fails can
  /// always put its set back.
  final Set<SessionExercise> _undoing = {};

  /// Where the focus was before each log, by entry id: undoing that log goes
  /// back there.
  final Map<String, (SessionExercise, SetRowKey)> _focusBefore = {};

  /// Inserts still running, by entry id. Each completes with whether the set
  /// was stored.
  final Map<String, Future<bool>> _pendingSaves = {};

  /// Other writes still running (deletes, restores, corrections), so
  /// finishing waits for them.
  final Set<Future<void>> _writes = {};

  /// The order entries were logged in, by id: the effort row rates the
  /// newest.
  final Map<String, int> _logOrder = {};
  int _nextLog = 0;

  /// The entry the last Log or ✓ logged, and when: what the dock's Undo
  /// takes back ([undoable]).
  String? _undoableId;
  DateTime? _undoableAt;

  /// The entry the last Log or ✓ logged, kept until the lifter moves on
  /// (another row, a set or warm-ups added, a switch, a hold, Undo), never
  /// because time passed: the effort row rates it while the rest its log
  /// started counts down ([justDone]).
  String? _rateTargetId;

  /// Bumped per rating, by entry id, so a failed rating only rolls back if
  /// no newer one has replaced it.
  final Map<String, int> _ratingVersions = {};

  /// Ratings the effort row copied to a single-side set's other side
  /// ([rateSet]), by the entry rated: the side it went to and the rating
  /// that side had before, so undoing the entry rated takes the copy back.
  final Map<String, ({String id, double? rpe, Effort? effort})> _mirrored = {};

  /// The rating last known to be in the database, by entry id, for entries
  /// that have been rated. A failed rating rolls back to it, not to what was
  /// on screen, which may have been another rating still being written.
  final Map<String, (double?, Effort?)> _storedRating = {};

  bool get isFreeform => _session.routineId == null;

  /// Sets done, warm-ups excluded ([SessionExercise.countedSets]).
  int get totalSets => exercises.fold(0, (n, e) => n + e.countedSets);
  bool get hasEntries => exercises.any((e) => e.sets.isNotEmpty);

  /// How the workout's volume is counted (logging.md §17): the screen keeps
  /// it to the app's (`context.watchVolumeRules()`: the library's
  /// tracking and per-dumbbell weights, the Measures body weight, Settings'
  /// "Count body weight in volume"), so the running total is the one the
  /// summary, History, Home and Trends show for the workout. Plain (reps ×
  /// weight) until a screen sets it.
  VolumeRules volumeRules = VolumeRules.plain;

  /// Volume lifted, warm-ups excluded, by [volumeRules], the body weight
  /// taken on the workout's day (its start, the date it is saved under).
  double get totalVolume =>
      volumeRules.totalKg([for (final e in exercises) ...e.sets], on: _timing.start);

  /// Sets the lifter typed values into without logging them (F196): the
  /// keypad's Next walks the table without logging, so a table filled in
  /// that way and then finished had nothing to save. A single-side set
  /// with both sides typed counts once, as [plannedSetsNotLogged] counts.
  /// An exercise taken out (its Undo still up) isn't in [exercises].
  int get draftSetCount => exercises.fold(0, (n, e) => n + {for (final r in _draftRows(e)) r.setNumber}.length);

  /// [e]'s rows not logged that hold values of the lifter's, in table order.
  List<SetRowKey> _draftRows(SessionExercise e) {
    final ex = exerciseOf(e);
    return [
      for (final r in e.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide))
        if (e._edits.containsKey(r) && !e.isLogged(r)) r,
    ];
  }

  /// Logs the rows [draftSetCount] counts, in table order, with what they
  /// show: Finish's "Mark done" (F196). Each once the one before is
  /// written, as [_log] takes one set of an exercise at a time. No rest
  /// starts and no record is celebrated: the workout is finishing. A row
  /// [logRefusal] turns down is left as it is. Returns how many it logged.
  Future<int> logDrafts() async {
    var logged = 0;
    for (final e in [...exercises]) {
      for (final row in _draftRows(e)) {
        if (_disposed || !exercises.contains(e) || e.isLogged(row)) continue;
        final outcome = _log(e, row, exerciseOf(e));
        if (outcome == null || outcome.entry == null) continue;
        if (await outcome.saved == null) logged++;
      }
    }
    return logged;
  }

  /// Working sets the routine planned that aren't logged yet (a
  /// single-side set until both sides are): what the finish dialog warns
  /// about. Rows taken out of the table don't count, rows added do;
  /// exercises without a target (freeform, added) plan nothing.
  int get plannedSetsNotLogged {
    var n = 0;
    for (final e in exercises) {
      if (e.target == null) continue;
      final ex = exerciseOf(e);
      final pending = {
        for (final r in e.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide))
          if (!e.isLogged(r)) r.setNumber,
      };
      n += pending.where((setNumber) => e.typeOf(setNumber).countsTowardTarget).length;
    }
    return n;
  }

  /// Every exercise's table as it stands: its rows' types, its rest, and
  /// the routine item it came from (or took over, after a switch). The
  /// summary needs it for the routine's change set (rows the lifter added,
  /// removed or retyped, an exercise switched), which the stored sets
  /// can't show. A row the progression plan added counts once a set is
  /// logged on it: until then it is the plan's, not the lifter's change
  /// (and a workout reopened adds it again from the plan).
  SessionPlan get finalPlan => SessionPlan(loggedFor: loggedFor, [
        for (final e in exercises)
          PlannedExercise(
            exerciseId: e.exercise.id,
            occurrence: e.occurrence,
            itemId: e.itemId,
            replaces: e.replaces,
            rows: [
              for (var n = 1; n <= e.rowCount; n++)
                if (!e._isPendingPlanRow(n)) e.typeOf(n),
            ],
            restSeconds: e.restSeconds,
            rest: e.rest,
            choice: _choiceOf(e),
            supersetGroup: e.supersetGroup,
            plannedAtStart: e.plannedAtStart,
            suggestionUsed: _suggestionUsed(e),
          ),
      ]);

  /// Whether [e]'s suggestion was taken ([PlannedExercise.suggestionUsed]):
  /// one that moves the numbers from last time's, as the chip offers with
  /// Use (a hold's are last time's own), on a card done. One applied by
  /// itself (`Feature.autoApplyProgression`) counts as taken.
  bool? _suggestionUsed(SessionExercise e) {
    final plan = e.progression;
    if (plan == null || plan.calibrating || !e.sets.any((s) => s.setType.countsTowardTarget)) return null;
    return switch (plan.suggestion.action) {
      ProgressionAction.increase ||
      ProgressionAction.addReps ||
      ProgressionAction.addSet ||
      ProgressionAction.deload ||
      ProgressionAction.returnFromBreak =>
        plan.applied,
      _ => null,
    };
  }

  /// The lifter's choices about [e]'s plan, for the tables
  /// ([PlannedExercise.choice]): Use or Undo, with how many of the
  /// workout's sets came before it, and the plan rows taken out. Those kept
  /// for a plan not read yet stay as they were.
  PlanChoice? _choiceOf(SessionExercise e) {
    final p = e.progression;
    if (p == null) return e._keptChoice;
    final toggledAt = e._toggledAt;
    final choice = PlanChoice(
      applied: toggledAt == null ? null : p.applied,
      logsBefore: toggledAt == null
          ? null
          : [for (final x in exercises) ...x.sets].where((s) => (_logOrder[s.id] ?? toggledAt) < toggledAt).length,
      planRows: e._planRowsKept,
    );
    return choice.isEmpty ? null : choice;
  }

  static int _fallbackRest(Exercise _) => RestLimits.fallback;

  static SessionExercise _fromItem(
    Exercise e,
    RoutineExercise item,
    PreviousPerformance previous,
    PrBaseline records,
    Map<String, ExercisePlan> plans, {
    required int occurrence,
  }) =>
      SessionExercise(
        exercise: e,
        occurrence: occurrence,
        target: item,
        draftReps: item.targetReps,
        draftWeight: item.targetWeight,
        restSeconds: item.restSeconds,
        rest: item.rest,
        previous: previous.forExercise(e.id, occurrence: occurrence),
        lastAnywhere: previous.lastAnywhere(e.id),
        records: records.forExercise(e.id),
        recordsReady: records.available,
        // A plan made for another item (a stale map) isn't this one's.
        progression: plans[item.id]?.item.exerciseId == e.id ? plans[item.id] : null,
        // The routine's superset, kept whole by [_settleGroups].
        supersetGroup: item.supersetGroup,
      );

  /// Starts a workout of [routine] ([items]), or a freeform one. Drafts are
  /// pre-filled from [previous] ("last time", see [PrefillPolicy.seedFor]);
  /// exercises added later get theirs from [lookupPrevious]. Sets are
  /// measured for personal records against [records] (and, for exercises
  /// added later, [lookupRecords]); [PrBaseline.unavailable] measures none.
  ///
  /// [freeExercises] start on the table with no target, after [items], one
  /// card each (an id twice is the same exercise twice, two cards): each
  /// repeats its card's sets in [previous] ("Repeat workout", where
  /// [previous] is the workout repeated). [title] names a workout that has
  /// no [routine] (stored as the session's name).
  ///
  /// [loggedFor] is the past day a workout from History's calendar is
  /// logged for ([ActiveSessionController.loggedFor]).
  ///
  /// [freeGroups] are [freeExercises]' supersets, place by place (the
  /// repeated workout's, `SetEntry.supersetGroup`); the routine's come with
  /// its [items]. Either way a group is kept only where its members are
  /// next to each other, two or more ([Supersets.normalize]).
  ///
  /// [freshDraft] is what an exercise with no target and no history starts
  /// at (the lifter's level's; see [PrefillPolicy.seedFor]'s last rule).
  ///
  /// [plans] are the routine items' progression plans, by item id
  /// (`SessionPlanner.load`), made with [progression]: their drafts follow
  /// [SessionPlanner.seedFor]. [lookupPlans] makes the plan of an exercise
  /// switched in for an item ([switchExercise]).
  static Future<ActiveSessionController> start({
    required SessionRepository repo,
    Routine? routine,
    List<RoutineExercise> items = const [],
    List<String> freeExercises = const [],
    List<int?> freeGroups = const [],
    String? title,
    required Map<String, Exercise> library,
    PreviousPerformance previous = PreviousPerformance.empty,
    PreviousLookup? lookupPrevious,
    PrBaseline records = PrBaseline.empty,
    PrLookup? lookupRecords,
    int Function(Exercise exercise) restFor = _fallbackRest,
    int warmupRestSeconds = RestLimits.warmup,
    RestSettings Function()? restSettings,
    WeightUnit unit = WeightUnit.kg,
    PrefillFrom prefillFrom = PrefillFrom.lastTime,
    DraftSeed Function(Exercise exercise, WeightUnit unit)? freshDraft,
    Map<String, ExercisePlan> plans = const {},
    PlanLookup? lookupPlans,
    ProgressionSettings? progression,
    SessionLayoutStore? layouts,
    RestStore? rests,
    DateTime? loggedFor,
  }) async {
    assert(freeGroups.isEmpty || freeGroups.length == freeExercises.length);
    final session = WorkoutSession(
      id: _uuid.v4(),
      date: clock.now(),
      durationSeconds: 0,
      routineId: routine?.id,
      name: routine?.name ?? title,
    );
    await repo.insertSession(session);

    final occurrences = RoutineExercise.occurrences(items);
    final exercises = <SessionExercise>[
      for (final item in items)
        if (library[item.exerciseId] != null)
          _fromItem(library[item.exerciseId]!, item, previous, records, plans,
              occurrence: occurrences[item.id] ?? 0),
    ];
    // The repeated workout's groups, under ids the routine's don't use.
    final shift = Supersets.freeId([for (final e in exercises) e.supersetGroup]);
    for (final (i, id) in freeExercises.indexed) {
      final e = library[id];
      if (e == null) continue;
      final occurrence = _freeOccurrence(exercises, id);
      final group = i < freeGroups.length ? freeGroups[i] : null;
      exercises.add(SessionExercise(
        exercise: e,
        occurrence: occurrence,
        draftReps: PrefillPolicy.defaultReps,
        draftWeight: PrefillPolicy.defaultWeightKg,
        restSeconds: restFor(e),
        previous: previous.forExercise(id, occurrence: occurrence),
        lastAnywhere: previous.lastAnywhere(id),
        records: records.forExercise(id),
        recordsReady: records.available,
        supersetGroup: group == null ? null : group + shift,
      )..plannedAtStart = true);
    }
    final day = loggedFor == null ? null : DateTime(loggedFor.year, loggedFor.month, loggedFor.day);
    final c = ActiveSessionController._(
        repo, session, routine?.name ?? title ?? tr('Freeform workout'), exercises, loggedFor: day)
      .._configure(
        lookup: lookupPrevious,
        lookupRecords: lookupRecords,
        restFor: restFor,
        warmupRest: warmupRestSeconds,
        restSettings: restSettings,
        unit: unit,
        prefillFrom: prefillFrom,
        freshDraft: freshDraft,
        lookupPlans: lookupPlans,
        progression: progression,
        layouts: layouts,
        rests: rests,
      );
    // Supersets whose members are together, nothing logged to rewrite.
    c._settleGroups(write: false);
    // An applied plan's extra sets (reps mode's "one more set").
    for (final e in exercises) {
      e._fitPlanRows();
    }
    exercises.forEach(c._reseed);
    c._focused = c._firstWithPendingRow() ?? exercises.firstOrNull;
    // Kept from the start: each routine item's card (its occurrence), so
    // its sets stay its own if the routine is edited while the workout is
    // open; the past day it is logged for; and a Repeat's cards, planned.
    if (items.isNotEmpty || day != null || freeExercises.isNotEmpty) c._saveLayout();
    return c;
  }

  /// Rebuilds an interrupted workout: the routine's exercises (if the routine
  /// still exists) plus any other exercise that already has sets. [previous]
  /// and [records] come from finished workouts only, so this one is never
  /// its own "last time" or its own record to beat; its sets so far are
  /// measured again on top of [records]. Its clock (pauses, last activity)
  /// carries on from [session].
  ///
  /// [layout] is how its tables stood when it was left ([SessionLayoutStore]):
  /// the exercises in that order (added ones included, removed ones left
  /// out), each with its rows and rest. Without it the routine's plan and
  /// the sets decide.
  ///
  /// [plans] (by item id, made with [progression]) are the routine's
  /// exercises' plans, as [start] had them: finished workouts only, so the
  /// same suggestions. An exercise with sets keeps its plan too, so its
  /// sets still to do follow the suggestion it was started with (prefill
  /// carries today's change to the next set only), and calibration
  /// carries on from the ratings logged.
  ///
  /// An exercise switched in for an item ([switchExercise]) comes back from
  /// [layout] as it was: in the item's card, or below it with the sets
  /// that were left, its plan from [lookupPlans].
  ///
  /// Sets find their card by exercise and occurrence ([SetEntry.card]), so
  /// the same exercise twice comes back as two cards; each routine item
  /// keeps the card [layout] had it on ([_itemOccurrences]). [layout]'s
  /// past day ([SessionPlan.loggedFor]) is the workout's [loggedFor].
  ///
  /// Supersets come back from [layout] (`ss`); without it, a card with
  /// sets is in the group its newest set was logged in, one without in its
  /// routine item's (logging.md §15.5), and each group's cards are put back
  /// together. Only groups of two or more next to each other are kept.
  static ActiveSessionController resume({
    required SessionRepository repo,
    required WorkoutSession session,
    required List<SetEntry> sets,
    Routine? routine,
    List<RoutineExercise> items = const [],
    required Map<String, Exercise> library,
    PreviousPerformance previous = PreviousPerformance.empty,
    PreviousLookup? lookupPrevious,
    PrBaseline records = PrBaseline.empty,
    PrLookup? lookupRecords,
    int Function(Exercise exercise) restFor = _fallbackRest,
    int warmupRestSeconds = RestLimits.warmup,
    RestSettings Function()? restSettings,
    WeightUnit unit = WeightUnit.kg,
    PrefillFrom prefillFrom = PrefillFrom.lastTime,
    DraftSeed Function(Exercise exercise, WeightUnit unit)? freshDraft,
    Map<String, ExercisePlan> plans = const {},
    PlanLookup? lookupPlans,
    ProgressionSettings? progression,
    SessionPlan? layout,
    SessionLayoutStore? layouts,
    SessionRestPlan? restPlan,
    RestStore? rests,
  }) {
    final occurrences = _itemOccurrences(items, layout);
    var exercises = <SessionExercise>[
      for (final item in items)
        if (library[item.exerciseId] != null)
          _fromItem(library[item.exerciseId]!, item, previous, records, plans,
              occurrence: occurrences[item.id] ?? 0),
    ];
    // The switches the tables were left with, before the sets find their
    // cards: an item's card showing another exercise, and an exercise that
    // took over an item after sets.
    final switched = <SessionExercise>[];
    for (final p in layout?.exercises ?? const <PlannedExercise>[]) {
      final to = library[p.exerciseId];
      if (to == null || exercises.any((e) => e.card == p.card)) continue;
      SessionExercise switchedCard(RoutineExercise item, {required RestPlan rest, String? replaces, int? sets}) =>
          SessionExercise(
            exercise: to,
            occurrence: p.occurrence,
            target: switchedTarget(item, to,
                sets: sets,
                warmups: sets == null ? null : 0,
                lastKg: previous.lastAnywhere(to.id)?.actualWeight,
                freshDraft: freshDraft,
                unit: unit),
            routineItem: item,
            replaces: replaces,
            draftReps: item.targetReps,
            draftWeight: item.targetWeight,
            restSeconds: rest.defaultSeconds,
            rest: rest,
            previous: previous.forExercise(to.id, occurrence: p.occurrence),
            lastAnywhere: previous.lastAnywhere(to.id),
            records: records.forExercise(to.id),
            recordsReady: records.available,
          );
      if (p.replaces case final itemId?) {
        final item = items.where((i) => i.id == itemId).firstOrNull;
        if (item == null) continue;
        final x = switchedCard(item, rest: item.rest, replaces: itemId, sets: math.max(1, p.workingRows));
        exercises.add(x);
        switched.add(x);
      } else if (p.itemId case final itemId?) {
        final i = exercises.indexWhere((e) => e.itemId == itemId);
        if (i < 0) continue;
        final x = switchedCard(exercises[i].routineItem!, rest: exercises[i].rest);
        exercises[i] = x;
        switched.add(x);
      }
    }
    final sorted = [...sets]..sort((a, b) => a.setNumber.compareTo(b.setNumber));
    for (final s in sorted) {
      var ex = exercises.where((x) => x.card == s.card).firstOrNull;
      if (ex == null) {
        final e = library[s.exerciseId];
        if (e == null) continue;
        ex = SessionExercise(
          exercise: e,
          occurrence: s.occurrence,
          draftReps: s.actualReps,
          draftWeight: s.actualWeight,
          restSeconds: restFor(e),
          previous: previous.forExercise(e.id, occurrence: s.occurrence),
          lastAnywhere: previous.lastAnywhere(e.id),
          records: records.forExercise(e.id),
          recordsReady: records.available,
        );
        exercises.add(ex);
      }
      ex.sets.add(s);
    }
    // A card with sets is in the superset its newest set was logged in (the
    // sets follow every change, [_writeGroups]); one without keeps its
    // routine item's. The tables, when kept, have the last word.
    for (final e in exercises) {
      if (e.sets.isEmpty) continue;
      final newest = e.sets.reduce((a, b) => (b.loggedAt ?? session.date).isBefore(a.loggedAt ?? session.date) ? a : b);
      e.supersetGroup = newest.supersetGroup;
    }
    if (layout == null) {
      // Without the tables, a superset's cards together again (the sets'
      // order alone may part them).
      exercises = Supersets.inGroupOrder(exercises, (e) => e.supersetGroup);
    } else {
      exercises = _laidOut(exercises, layout, (p) {
        final id = p.exerciseId;
        final e = library[id];
        if (e == null) return null;
        return SessionExercise(
          exercise: e,
          occurrence: p.occurrence,
          draftReps: PrefillPolicy.defaultReps,
          draftWeight: PrefillPolicy.defaultWeightKg,
          restSeconds: restFor(e),
          previous: previous.forExercise(id, occurrence: p.occurrence),
          lastAnywhere: previous.lastAnywhere(id),
          records: records.forExercise(id),
          recordsReady: records.available,
        );
      });
    }
    final c = ActiveSessionController._(
        repo, session, routine?.name ?? session.name ?? tr('Freeform workout'), exercises,
        loggedFor: layout?.loggedFor)
      .._configure(
        lookup: lookupPrevious,
        lookupRecords: lookupRecords,
        restFor: restFor,
        warmupRest: warmupRestSeconds,
        restSettings: restSettings,
        unit: unit,
        prefillFrom: prefillFrom,
        freshDraft: freshDraft,
        lookupPlans: lookupPlans,
        progression: progression,
        layouts: layouts,
        rests: rests,
      );
    // The rest edits it was left with.
    if (restPlan != null) c._restoreRests(restPlan);
    // Supersets whose members are together; the finish rewrites the sets.
    c._settleGroups(write: false);
    // A card that handed its sets left to another says so.
    for (final itemId in {for (final e in exercises) ?e.replaces}) {
      final chain = [
        for (final e in exercises)
          if (e.itemId == itemId || e.replaces == itemId) e,
      ];
      for (var i = 0; i + 1 < chain.length; i++) {
        chain[i].switchedTo = chain[i + 1].exercise.id;
      }
    }
    // The effort row rates the set logged last before the interruption.
    final byTime = [for (final e in exercises) ...e.sets]
      ..sort((a, b) => (a.loggedAt ?? session.date).compareTo(b.loggedAt ?? session.date));
    for (final s in byTime) {
      c._logOrder[s.id] = c._nextLog++;
    }
    // The medals of the sets logged so far.
    exercises.forEach(c._recomputePrs);
    // The lifter's Use or Undo, as the
    // tables kept them, then an applied plan's extra sets (which the tables
    // keep only once logged, or as many as the lifter left in).
    for (final e in exercises) {
      final rows = e._keptChoice?.planRows;
      c._restoreChoice(e);
      e._fitPlanRows(maxAdded: rows);
    }
    // Carries on from the sets logged so far (prefill rule 4).
    exercises.forEach(c._reseed);
    // With every row done, on the exercise logged last, as the focus stays
    // in the workout ([_advanceFrom]): a freeform workout's next set is a
    // new one there, the one a lock-screen Complete set kept while the app
    // was closed names. A card closed by "Replace exercise" after sets has
    // no row left, so the exercise that took over is the one with rows.
    final last = byTime.lastOrNull;
    c._focused = c._firstWithPendingRow() ??
        (last == null ? null : exercises.where((e) => e.sets.contains(last)).firstOrNull) ??
        exercises.firstOrNull;
    // A switched exercise's plan is made for it, not the item's; the
    // lock-screen taps kept while the app was closed wait for it
    // ([plansSettled]).
    c._plansSettled = Future.wait([
      for (final x in switched)
        if (c.exercises.contains(x)) c._fillPlan(x),
    ]).then<void>((_) {}, onError: (Object err) => debugPrint('Couldn\'t read a switched plan: $err'));
    return c;
  }

  Future<void> _plansSettled = Future<void>.value();

  /// Completes once the plans a reopened workout reads after it opens are
  /// in ([resume]: those of the exercises switched in for a routine item),
  /// so the rows show what they will log. A lock-screen Complete set kept
  /// while the app was closed is replayed after it (`LiveWorkout`).
  Future<void> get plansSettled => _plansSettled;

  /// Puts back what the tables kept of the lifter's choices about [e]'s
  /// plan ([SessionExercise._keptChoice], [PlanChoice]), once it has its
  /// plan: Use or Undo, with the sets logged before it done under the
  /// other plan (as [_toggleSuggestion] has them). So the rows show, and a
  /// kept lock-screen tap logs, what they did before the app was closed. A
  /// calibration an older build kept as stopped by a hand edit calibrates
  /// again, from the sets logged ([_recalibrate]): edits no longer stop it
  /// (F227).
  void _restoreChoice(SessionExercise e) {
    final choice = e._keptChoice;
    var plan = e.progression;
    if (choice == null || plan == null) return;
    e._keptChoice = null;
    if (choice.applied case final applied?) {
      plan = applied ? plan.use() : plan.undo();
      // The workout's sets were put in log order by their times ([resume]),
      // so those logged before the choice are the first so many.
      e._toggledAt = choice.logsBefore ?? _nextLog;
    }
    e.progression = plan;
  }

  void _configure({
    required PreviousLookup? lookup,
    required PrLookup? lookupRecords,
    required int Function(Exercise exercise) restFor,
    required int warmupRest,
    required RestSettings Function()? restSettings,
    required WeightUnit unit,
    required PrefillFrom prefillFrom,
    required DraftSeed Function(Exercise exercise, WeightUnit unit)? freshDraft,
    required PlanLookup? lookupPlans,
    required ProgressionSettings? progression,
    required SessionLayoutStore? layouts,
    required RestStore? rests,
  }) {
    _lookup = lookup;
    _lookupRecords = lookupRecords;
    _lookupPlans = lookupPlans;
    _restFor = restFor;
    _warmupRest = warmupRest;
    _restSettings = restSettings;
    this.unit = unit;
    _prefillFrom = prefillFrom;
    _freshDraft = freshDraft;
    _progression = progression ?? ProgressionSettings(level: ExperienceLevel.intermediate, unit: unit);
    _layouts = layouts;
    _rests = rests;
  }

  /// [exercises] as [layout] had them: in its order, each with its rows and
  /// rest. An exercise of [layout] that isn't among them (added and not
  /// logged yet) is made with [make]. Routine exercises [layout] doesn't
  /// have were removed during the workout and stay out, unless they have
  /// sets. A card goes by its item ([SessionExercise.itemId]), one that
  /// took over an item by that item and its card, any other by its card
  /// (its exercise and occurrence: the same exercise twice is two).
  static List<SessionExercise> _laidOut(
    List<SessionExercise> exercises,
    SessionPlan layout,
    SessionExercise? Function(PlannedExercise p) make,
  ) {
    final left = [...exercises];
    final out = <SessionExercise>[];
    for (final p in layout.exercises) {
      final itemId = p.itemId;
      final replaces = p.replaces;
      final found = (replaces != null
              ? left.where((e) => e.replaces == replaces && e.card == p.card)
              : itemId == null
                  ? left.where((e) => e.target == null && e.card == p.card)
                  : left.where((e) => e.itemId == itemId))
          .firstOrNull;
      final e = found ?? (itemId == null && replaces == null ? make(p) : null);
      if (e == null) continue;
      left.remove(e);
      e
        ..plan.clear()
        ..plan.addAll(p.rows)
        .._planIsFallback = false
        ..rest = e.rest.withSet(1, p.restSeconds)
        .._keptChoice = p.choice
        ..supersetGroup = p.supersetGroup
        ..plannedAtStart = p.plannedAtStart;
      out.add(e);
    }
    // Sets the tables don't know of (the tables were saved before them).
    out.addAll(left.where((e) => e.sets.isNotEmpty));
    return out;
  }

  /// Which card each routine item of a reopened workout is on, by item id:
  /// the one [layout] kept for it (so an item keeps its card, and its sets,
  /// when the routine was edited meanwhile), then, for the others in
  /// routine order, the first its exercise has free among [layout]'s cards.
  /// Without [layout], routine order ([RoutineExercise.occurrences]). Two
  /// items of one exercise in a layout from before P7 part 3 (no card kept,
  /// both read as the first) are told apart by routine order.
  static Map<String, int> _itemOccurrences(List<RoutineExercise> items, SessionPlan? layout) {
    if (layout == null) return RoutineExercise.occurrences(items);
    final byId = {for (final i in items) i.id: i};
    final out = <String, int>{};
    final used = <CardKey>{};
    for (final p in layout.exercises) {
      final item = byId[p.itemId];
      if (item == null || item.exerciseId != p.exerciseId || out.containsKey(item.id)) continue;
      if (used.add(p.card)) out[item.id] = p.occurrence;
    }
    // Cards of exercises added, or switched in.
    for (final p in layout.exercises) {
      if (byId[p.itemId]?.exerciseId != p.exerciseId) used.add(p.card);
    }
    final ordered = [...items.indexed]
      ..sort((a, b) {
        final byOrder = a.$2.orderInRoutine.compareTo(b.$2.orderInRoutine);
        return byOrder != 0 ? byOrder : a.$1.compareTo(b.$1);
      });
    for (final (_, item) in ordered) {
      if (out.containsKey(item.id)) continue;
      var k = 0;
      while (!used.add((exerciseId: item.exerciseId, occurrence: k))) {
        k++;
      }
      out[item.id] = k;
    }
    return out;
  }

  /// The first card of [exerciseId] that none of [cards] is on.
  static int _freeOccurrence(Iterable<SessionExercise> cards, String exerciseId) {
    final used = {
      for (final c in cards)
        if (c.exercise.id == exerciseId) c.occurrence,
    };
    var k = 0;
    while (used.contains(k)) {
      k++;
    }
    return k;
  }

  /// The card an exercise added now gets: the first of [exerciseId] that no
  /// card has, those taken out with their Undo still up included (Undo
  /// puts them back on their own card).
  int _nextOccurrence(String exerciseId) =>
      _freeOccurrence([...exercises, for (final r in _removals) r.exercise], exerciseId);

  /// Keeps the tables as they stand now ([finalPlan]), so a workout
  /// reopened comes back as it was left. Run after every change to the
  /// exercises, their order, their rows or their rest.
  void _saveLayout() {
    final layouts = _layouts;
    if (layouts == null || _closed) return;
    unawaited(layouts
        .save(_session.id, finalPlan)
        .catchError((Object err) => debugPrint('Couldn\'t keep the workout\'s tables: $err')));
  }

  /// [e]'s exercise as currently edited ([resolveExercise]).
  Exercise exerciseOf(SessionExercise e) => resolveExercise?.call(e.exercise.id) ?? e.exercise;

  /// Whether [e] has a set left to log: the focus view's ✓ and its step
  /// onto [e] go by it.
  bool hasPending(SessionExercise e) => _hasPending(e);

  bool _hasPending(SessionExercise e, [Exercise? exercise]) {
    final ex = exercise ?? exerciseOf(e);
    return e.hasPendingRow(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
  }

  SessionExercise? _firstWithPendingRow() => exercises.where(_hasPending).firstOrNull;

  /// The exercise whose current row the set dock shows; null when the
  /// workout has no exercises.
  SessionExercise? get focusedExercise {
    final f = _focused;
    if (f != null && exercises.contains(f)) return f;
    return _firstWithPendingRow() ?? exercises.lastOrNull;
  }

  /// [e]'s current row, for [e]'s exercise as currently edited.
  SetRowKey currentRowOf(SessionExercise e, {Exercise? exercise}) {
    final ex = exercise ?? exerciseOf(e);
    return e.currentRow(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
  }

  /// Whether [row] of [e] is the one the set dock shows.
  bool isCurrent(SessionExercise e, SetRowKey row, {Exercise? exercise}) =>
      identical(focusedExercise, e) && currentRowOf(e, exercise: exercise) == row;

  /// What [row] of [e] shows while it is pending, and logs when ticked:
  /// the lifter's values for it, else [SessionPlanner.seedFor]'s
  /// ([PrefillPolicy.seedFor], following [SessionExercise.progression]).
  DraftSeed rowValues(SessionExercise e, SetRowKey row, {Exercise? exercise}) =>
      _seed(e, row, exercise ?? exerciseOf(e), plan: e.progression);

  /// [rowValues] with [plan] in place of [e]'s own, and without the
  /// lifter's values for the row unless [withEdit].
  ///
  /// Sets logged before the lifter last chose a plan (Use or Undo,
  /// [SessionExercise._toggledAt], or [since] for a choice not made yet)
  /// were done under the other one: their change on the set before isn't
  /// carried to the rows still to do, which start at the chosen plan's
  /// numbers.
  DraftSeed _seed(SessionExercise e, SetRowKey row, Exercise ex,
      {ExercisePlan? plan, bool withEdit = true, int? since}) {
    final edit = withEdit ? e._edits[row] : null;
    final from = since ?? e._toggledAt;
    final unit = unitFor(ex);
    return fitTracking(SessionPlanner.seedFor(
      slot: e.slotFor(row.setNumber, side: row.side),
      today: e.sets,
      todayAt: from == null
          ? e.loggedAtSlot
          : (setClass, ordinal, side) {
              final s = e.loggedAtSlot(setClass, ordinal, side);
              return s == null || (_logOrder[s.id] ?? from) >= from ? s : null;
            },
      previous: e.previous,
      lastAnywhere: e.lastAnywhere,
      target: e.target,
      plannedWarmups: e.plannedWarmups,
      unit: unit,
      prefillFrom: _prefillFrom,
      edited: edit == null
          ? null
          : DraftSeed(
              reps: edit.reps,
              weightKg: edit.weightKg,
              seconds: edit.seconds,
              metres: edit.metres,
              source: PrefillSource.userEdit),
      editedWeight: edit?.weightByHand ?? true,
      floorKg: emptyBarKg(ex, unit),
      fallback: _freshDraft?.call(ex, unit),
      plan: plan,
    ), ex.tracking);
  }

  /// [seed] with only what [tracking] logs (logging.md §14.1): no reps for
  /// a hold or a run, no weight for a run, no time or distance for reps
  /// (last time may have been logged another way, before the exercise's
  /// tracking changed, §14.6). A hold with no time to go by aims at
  /// [TimedSets.defaultHoldSeconds], a run with neither a time nor a
  /// distance at [TimedSets.defaultCardioSeconds], so either logs as it
  /// shows.
  static DraftSeed fitTracking(DraftSeed seed, ExerciseTracking tracking) {
    final reps = tracking.usesReps ? seed.reps : 0;
    final weight = tracking.usesWeight ? seed.weightKg : 0.0;
    final metres = tracking.usesDistance ? seed.metres : 0.0;
    var seconds = tracking.usesDuration ? seed.seconds : 0;
    if (tracking == ExerciseTracking.duration && seconds <= 0) seconds = TimedSets.defaultHoldSeconds;
    if (tracking == ExerciseTracking.cardio && seconds <= 0 && metres <= 0) {
      seconds = TimedSets.defaultCardioSeconds;
    }
    if (reps == seed.reps && weight == seed.weightKg && seconds == seed.seconds && metres == seed.metres) {
      return seed;
    }
    return DraftSeed(reps: reps, weightKg: weight, seconds: seconds, metres: metres, source: seed.source);
  }

  /// Fills in [e]'s draft for its current row (the lifter's values for it,
  /// else [SessionPlanner.seedFor]'s). [exercise] is the exercise as
  /// currently edited. Calibration follows the ratings first.
  void _reseed(SessionExercise e, [Exercise? exercise]) {
    _recalibrate(e);
    final ex = exercise ?? exerciseOf(e);
    final row = currentRowOf(e, exercise: ex);
    final seed = rowValues(e, row, exercise: ex);
    e
      .._draftRow = row
      ..draftReps = seed.reps
      ..draftWeight = seed.weightKg
      ..draftSource = seed.source;
  }

  /// The lightest a barbell lift can be loaded (the empty bar,
  /// [TrainingLimits.barWeight]), so warm-ups never go below it; 0 for
  /// everything else.
  static double emptyBarKg(Exercise e, WeightUnit unit) =>
      e.equipmentType == 'Barbell' ? unit.toKg(TrainingLimits.barWeight(unit)) : 0;

  /// Bumps the revision of each of [changed] and tells the screen.
  void _changed(Iterable<SessionExercise?> changed) {
    for (final e in changed) {
      if (e != null) e.revision++;
    }
    if (!_disposed) notifyListeners();
  }

  void _setFocus(SessionExercise e) {
    final old = focusedExercise;
    _focused = e;
    if (!identical(old, e)) {
      old?.revision++;
      e.revision++;
    }
  }

  /// Adds [e] with drafts from what is known now, then fills in its "last
  /// time" once [lookupPrevious] (see [start]) has read it. It goes at the
  /// end, or right after [after] ("Add exercise below", H11), after [after]'s
  /// superset when it is in one (a group stays together). It gets the focus
  /// when nothing else has a row to do. Returns its card.
  ///
  /// An exercise already in the workout is added again (P7, Hevy's "the
  /// same exercise twice"): the new card is its own, on the first
  /// occurrence its exercise has free ([SessionExercise.occurrence]), with
  /// that card's "last time"; its records are the exercise's, so a card
  /// already in the workout lends them at once.
  SessionExercise addExercise(Exercise e, {SessionExercise? after}) {
    final sibling = exercises.where((x) => x.exercise.id == e.id && x.recordsReady).firstOrNull;
    final lookupRecords = sibling == null ? _lookupRecords : null;
    final added = SessionExercise(
      exercise: e,
      occurrence: _nextOccurrence(e.id),
      draftReps: PrefillPolicy.defaultReps,
      draftWeight: PrefillPolicy.defaultWeightKg,
      restSeconds: _restFor(e),
      records: sibling?.records,
      // With nothing to read them from, it has none.
      recordsReady: sibling != null || lookupRecords == null,
      previousReady: _lookup == null,
    );
    final focused = focusedExercise;
    var at = after == null ? -1 : exercises.indexOf(after);
    // Below a superset's member: below its group, which stays together.
    final group = at < 0 ? null : after!.supersetGroup;
    if (group != null) at = Supersets.runOf(_groups, group)?.end ?? at;
    if (at < 0) {
      exercises.add(added);
    } else {
      exercises.insert(at + 1, added);
    }
    listRevision++;
    _reseed(added);
    if (focused == null || !_hasPending(focused)) _setFocus(added);
    _changed([added]);
    _saveLayout();
    final lookup = _lookup;
    if (lookup != null) unawaited(_fillPrevious(added, lookup));
    if (lookupRecords != null) unawaited(_fillRecords(added, lookupRecords));
    return added;
  }

  /// Gives [e] its personal records once [lookup] has read them, and
  /// measures any sets it already has against them (silently: the moment
  /// for a toast has passed). If the read fails, none of its sets is a
  /// record.
  Future<void> _fillRecords(SessionExercise e, PrLookup lookup) async {
    final PrBaseline found;
    try {
      found = await lookup({e.exercise.id});
    } catch (err) {
      debugPrint('Couldn\'t read the records of ${e.exercise.name}: $err');
      return;
    }
    if (_disposed || !exercises.contains(e)) return;
    e
      ..records = found.forExercise(e.exercise.id)
      ..recordsReady = found.available;
    _recomputePrs(e);
    _changed([e]);
  }

  /// Measures [e]'s sets today, in the order they were logged, against its
  /// records before today: which set broke which record. An exercise's
  /// first workout is its baseline ([PrRecords.forWorkout], F266), as is a
  /// side's first set. Run after every change to [e]'s sets, so editing,
  /// retyping or deleting a set moves or clears its medal. Nothing is a record while its records are unknown
  /// ([SessionExercise.recordsReady]).
  ///
  /// Records are the exercise's, not a card's: with the same exercise on
  /// two cards (P7) every card of it is measured again, in the order their
  /// sets were logged, so a second card's set equal to the first card's is
  /// no record. Those other cards are marked changed.
  void _recomputePrs(SessionExercise e) {
    final cards = [
      for (final x in exercises)
        if (x.exercise.id == e.exercise.id) x,
    ];
    if (!cards.contains(e)) cards.add(e);
    for (final x in cards) {
      x.prHits.clear();
      x.prEntryIds.clear();
      x._firstWorkoutHits.clear();
      if (!identical(x, e)) x.revision++;
    }
    final known = cards.where((x) => x.recordsReady).firstOrNull;
    if (known == null) return;
    final book = PrRecords.forWorkout(known.records);
    // A first workout's book: today's sets on a plain one too, for
    // [recordCheck] alone (F267 there; [SessionExercise._firstWorkoutHits]).
    final today = book.isEmpty ? PrRecords() : null;
    DateTime at(SetEntry s) => s.loggedAt ?? _timing.start;
    final cardOf = <String, SessionExercise>{
      for (final x in cards)
        for (final s in x.sets) s.id: x,
    };
    final ordered = [for (final x in cards) ...x.sets]
      ..sort((a, b) {
        final byTime = at(a).compareTo(at(b));
        return byTime != 0 ? byTime : (_logOrder[a.id] ?? -1).compareTo(_logOrder[b.id] ?? -1);
      });
    // Assisted reps are measured by reps alone (less help isn't a record).
    final assisted = exerciseOf(e).tracking == ExerciseTracking.assisted;
    for (final s in ordered) {
      final hits = book.record(s, at(s), assisted: assisted);
      final would = today?.record(s, at(s), assisted: assisted) ?? const <PrHit>[];
      final x = cardOf[s.id]!;
      if (would.isNotEmpty && x.recordsReady) x._firstWorkoutHits[s.id] = would;
      if (hits.isEmpty || !x.recordsReady) continue;
      x.prHits[s.id] = hits;
      if (PrService.headline(hits) != null) x.prEntryIds.add(s.id);
    }
  }

  /// The headline records entry [entryId] of [e] broke, the one to name
  /// first first.
  List<PrHit> recordsOf(SessionExercise e, String entryId) {
    final hits = [...?e.prHits[entryId]?.where((h) => h.kind.headline)]
      ..sort((a, b) => a.kind.index.compareTo(b.kind.index));
    return hits;
  }

  /// What a record of entry [entryId] of [e] is asked about instead of
  /// cheered (F267), or null for a record that looks real. A value far
  /// beyond anything the lifter has done is likelier a slip on the keypad
  /// (a doubled 0) than a lift, and once saved it is a best no later set
  /// beats. Suspect is:
  /// - a weight or e1RM at least twice the best before it and at least 20
  ///   kg (or 4 of the exercise's steps, if less) above it, so a beginner's
  ///   5 to 8 kg dumbbells, or a first set that was light, is no "Typo?";
  /// - a bodyweight record's reps at least twice the best before, plus 5;
  /// - a weight or reps that is a keypad slip ([TrainingLimits.isKeypadSlip])
  ///   of what was typed over ([fromKg], [fromReps]: the row as planned, or
  ///   the set before a correction), of last time's set, or of the best.
  ///
  /// An exercise's first workout breaks no records (F266), yet its sets are
  /// the bests the next workout must beat: there a set is measured against
  /// the workout's earlier sets ([SessionExercise._firstWorkoutHits]), and
  /// asked about with no best named ("Typo? Check the weight.").
  String? recordCheck(SessionExercise e, String entryId, {double? fromKg, int? fromReps}) {
    final records = recordsOf(e, entryId);
    final entry = e.sets.where((s) => s.id == entryId).firstOrNull;
    final today = records.isEmpty ? e._firstWorkoutHits[entryId] : null;
    if ((records.isEmpty && PrService.headline(today ?? const []) == null) || entry == null) return null;
    final first = today != null;
    final ex = exerciseOf(e);
    final unit = unitFor(ex);
    final step = TrainingLimits.stepFor(ex, WeightUnit.kg) ?? TrainingLimits.fineStep(WeightUnit.kg);
    PrHit? hit(PrKind kind) => (today ?? e.prHits[entryId])?.where((h) => h.kind == kind).firstOrNull;
    bool far(PrHit? h) => h != null && h.value >= 2 * h.previous && h.value - h.previous >= math.min(20, 4 * step);
    final weight = hit(PrKind.weight), e1rm = hit(PrKind.e1rm), reps = hit(PrKind.reps);
    if (first && (far(weight) || far(e1rm))) return tr('Typo? Check the weight.');
    if (far(weight)) return tr('Typo? Your best was {0}.', [unit.format(weight!.previous)]);
    if (far(e1rm)) return tr('Typo? Your best e1RM was {0}.', [unit.format(e1rm!.previous)]);
    if (reps != null && reps.value >= 2 * reps.previous + 5) {
      if (first) return tr('Typo? Check the reps.');
      final best = reps.previous.round();
      return tr('Typo? Your best was {0}.', [plural(best, 'rep')]);
    }
    final last = e.previous?.sets.where((s) => s.setNumber == entry.setNumber && s.side == entry.side).firstOrNull;
    bool slip(double typed, List<double?> from) =>
        typed > 0 && from.any((v) => v != null && TrainingLimits.isKeypadSlip(typed, v));
    double? shown(double? kg) => kg == null || kg <= 0 ? null : unit.fromKg(kg);
    if (slip(unit.fromKg(entry.actualWeight), [shown(fromKg), shown(last?.actualWeight), shown(weight?.previous)])) {
      return tr('Typo? Check the weight.');
    }
    if (slip(entry.actualReps.toDouble(),
        [fromReps?.toDouble(), last?.actualReps.toDouble(), reps?.previous])) {
      return tr('Typo? Check the reps.');
    }
    return null;
  }

  /// Sets the lock screen's Complete set logged that broke a record (F264),
  /// oldest first, for the workout screen to celebrate when the lifter is
  /// back ([takeLockScreenRecord]). Kept here, not with the lock screen's
  /// handler, so a minimised workout's are there when its screen opens.
  final List<String> _lockScreenRecords = [];

  void noteLockScreenRecord(String entryId) => _lockScreenRecords.add(entryId);

  /// The newest of [noteLockScreenRecord]'s sets that is still a record,
  /// and forgets them all: one undone, corrected or deleted since is
  /// dropped. Null for none.
  ({SessionExercise exercise, SetEntry entry})? takeLockScreenRecord() {
    final ids = [..._lockScreenRecords];
    _lockScreenRecords.clear();
    for (final id in ids.reversed) {
      for (final e in exercises) {
        if (!e.prEntryIds.contains(id)) continue;
        final entry = e.sets.where((s) => s.id == id).firstOrNull;
        if (entry != null) return (exercise: e, entry: entry);
      }
    }
    return null;
  }

  /// The heaviest [e] has done for at least [minReps] reps in finished
  /// workouts (on [side], as records count sides): the PREVIOUS cell's
  /// "Best: 65 × 8". Null when there is none.
  PrSet? bestSet(SessionExercise e, {required int minReps, Side? side}) =>
      e.recordsReady ? e.records?.repMax(minReps, side: side) : null;

  Future<void> _fillPrevious(SessionExercise e, PreviousLookup lookup) async {
    final PreviousPerformance found;
    try {
      found = await lookup({e.exercise.id});
    } catch (err) {
      debugPrint('Couldn\'t read last time for ${e.exercise.name}: $err');
      return;
    }
    if (_disposed || !exercises.contains(e)) return;
    e
      ..previous = found.forExercise(e.exercise.id, occurrence: e.occurrence)
      ..lastAnywhere = found.lastAnywhere(e.exercise.id)
      ..previousReady = true;
    // Last time's sets, warm-ups and all, in place of the stand-in rows,
    // unless sets are logged or the rows were changed meanwhile.
    final structure = e.previous?.structure ?? const <SetType>[];
    if (e.sets.isEmpty && e._planIsFallback && structure.isNotEmpty) {
      e.plan
        ..clear()
        ..addAll(structure);
      e._planIsFallback = false;
      e._edits.removeWhere((row, _) => row.setNumber > e.plan.length);
      _saveLayout();
    }
    _reseed(e);
    _changed([e]);
  }

  // ---- Progression (roadmap §4.7 "UI", §4.8) -------------------------------

  /// What [e]'s card says about its plan; null when it has none.
  SuggestionState? suggestionOf(SessionExercise e, {Exercise? exercise}) {
    final plan = e.progression;
    if (plan == null) return null;
    final ex = exercise ?? exerciseOf(e);
    final work = _pendingWorkRows(e, ex);
    SetEntry? last;
    for (final s in e.sets) {
      if (!s.setType.countsTowardTarget) continue;
      if (last == null || (_logOrder[s.id] ?? -1) > (_logOrder[last.id] ?? -1)) last = s;
    }
    final draft = plan.calibrating && work.contains(currentRowOf(e, exercise: ex)) ? draftOf(e, exercise: ex) : null;
    final rowLeads = draft != null &&
        (draft.source == PrefillSource.userEdit || (last != null && plan.calibration!.weightKg == null));
    return SuggestionState(
      plan: plan,
      canToggle: plan.suggestion.action != ProgressionAction.start && _toggleChanges(e, ex, work),
      workDone: work.isEmpty,
      lastWorkKg: last?.actualWeight,
      nextSetKg: rowLeads ? draft.weightKg : null,
      nextTimeKg: plan.calibrating && last != null
          ? ProgressionService.calibratedStart(last.actualWeight,
              effort: last.effort, reps: last.actualReps, item: plan.item, exercise: ex, settings: _progression)
          : null,
    );
  }

  /// The working rows of [e] still to do.
  List<SetRowKey> _pendingWorkRows(SessionExercise e, Exercise ex) => [
        for (final r in e.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide))
          if (!e.isLogged(r) && e.typeOf(r.setNumber).countsTowardTarget) r,
      ];

  /// Whether Use (or Undo) would change what one of [rows] shows: they
  /// drop the lifter's values for those rows, so a row shows the other
  /// plan's draft (from the sets logged after the choice). Use also adds
  /// the rows of a plan with more sets than the table, and Undo takes them
  /// out ([SessionExercise._fitPlanRows]).
  bool _toggleChanges(SessionExercise e, Exercise ex, List<SetRowKey> rows) {
    final plan = e.progression!;
    final other = plan.applied ? plan.undo() : plan.use();
    if (other.applied ? e.target != null && e.workingRows() < other.suggestion.sets : e._hasPendingPlanRow) {
      return true;
    }
    for (final r in rows) {
      final now = rowValues(e, r, exercise: ex);
      final then = _seed(e, r, ex, plan: other, withEdit: false, since: _nextLog);
      if (now.reps != then.reps || (now.weightKg - then.weightKg).abs() > 1e-9) return true;
    }
    return false;
  }

  /// The chip's Use (I/A, or a Beginner after Undo): [e]'s working rows
  /// still to do follow its suggestion, values set on them by hand
  /// included (Use is the lifter's choice too).
  void applySuggestion(SessionExercise e) => _toggleSuggestion(e, applied: true);

  /// The chip's Undo: [e]'s working rows still to do go back to plain
  /// prefill (last time's numbers), as without a suggestion.
  void undoSuggestion(SessionExercise e) => _toggleSuggestion(e, applied: false);

  /// Use or Undo: the working rows still to do start at the chosen plan's
  /// numbers, whatever was logged before ([_seed]), with the plan's extra
  /// sets added or taken out.
  void _toggleSuggestion(SessionExercise e, {required bool applied}) {
    final plan = e.progression;
    if (plan == null || plan.applied == applied || !exercises.contains(e)) return;
    final ex = exerciseOf(e);
    for (final r in _pendingWorkRows(e, ex)) {
      e._edits.remove(r);
    }
    e
      ..progression = applied ? plan.use() : plan.undo()
      .._toggledAt = _nextLog
      .._fitPlanRows();
    _reseed(e, ex);
    _changed([e]);
    _saveLayout();
  }

  /// Calibration (§4.8) follows the newest working set logged: rated Easy /
  /// Good / Hard (either side of it), the next sets start where that puts
  /// them ([ExercisePlan.rated], a step from what it lifted); not rated, at
  /// its own weight once an earlier set was ([ExercisePlan.held]), so a
  /// weight set by hand leads from there (F227); with none rated, at the
  /// start weight, which prefill moves by today's sets. Worked out again
  /// after every change to [e]'s sets, so a rating cleared or a set undone
  /// moves it back.
  void _recalibrate(SessionExercise e) {
    final plan = e.progression;
    if (plan == null || !plan.calibrating) return;
    bool later(SetEntry a, SetEntry b) => (_logOrder[a.id] ?? -1) > (_logOrder[b.id] ?? -1);
    SetEntry? newest, rated;
    for (final s in e.sets) {
      if (!s.setType.countsTowardTarget) continue;
      if (newest == null || later(s, newest)) newest = s;
      if (s.effort != null && (rated == null || later(s, rated))) rated = s;
    }
    e.progression = rated == null
        ? plan.unrated()
        : rated.setNumber == newest!.setNumber
            ? plan.rated(rated, rated.effort!, exercise: e.exercise, settings: _progression)
            : plan.held(newest);
  }

  /// The lifter set a value on [e]'s working row [row] by hand. Calibration
  /// carries on (owner, F227, in place of §4.8's stop): the row keeps the
  /// value (`SessionPlanner.seedFor`), and once it is logged the next sets
  /// go from it ([_recalibrate]). So nothing changes here.
  void _editedByHand(SessionExercise e, SetRowKey row) {}

  // ---- Replace exercise (H10, roadmap §4.9) --------------------------------

  /// What "Replace exercise" would do to [e] now ([switchExercise]).
  SwitchPreview switchPreviewOf(SessionExercise e) {
    if (e.sets.isEmpty) return const SwitchPreview(inPlace: true, logged: 0, moving: 0);
    return SwitchPreview(inPlace: false, logged: e.groups.length, moving: _setsLeft(e, _emptyRows(e)));
  }

  /// [e]'s rows with nothing logged on them, by set number.
  static List<int> _emptyRows(SessionExercise e) => [
        for (var n = 1; n <= e.rowCount; n++)
          if (!e.sets.any((s) => s.setNumber == n)) n,
      ];

  /// The working sets of [empty] (at least one): what an exercise switched
  /// in after sets gets. Not the rows [e]'s own plan added: they were that
  /// exercise's progression, and the new one has its own.
  static int _setsLeft(SessionExercise e, List<int> empty) => math.max(
      1, empty.where((n) => e.typeOf(n).countsTowardTarget && !e._isPendingPlanRow(n)).length);

  /// "Replace exercise" (H10, roadmap §4.9): [to] takes [e]'s place.
  /// Returns null once it has, or what to tell the lifter.
  ///
  /// - **Before [e]'s first set** [to] takes over its card: the routine
  ///   item and its targets, the rest plan with this workout's edits, and
  ///   the rows (warm-ups, sets added or taken out). The rows fill in again
  ///   for [to]: its last time once read, and its own progression plan
  ///   (calibration for a Beginner's first time). Values typed on them were
  ///   for the other exercise and go.
  /// - **After sets** [e] keeps them and closes: its rows with nothing
  ///   logged go, so nothing is left to do on it, and it says what took
  ///   over ([SessionExercise.switchedTo]). [to] goes in right below with
  ///   the working sets left (at least one), the item's reps and [e]'s
  ///   rest plan.
  ///
  /// [to] does the item's targets at its own weight: its newest working set
  /// once read, else what an exercise with nothing to go by starts at (the
  /// lifter's level's). Switched back to the item's own exercise, the card
  /// is the item's again. The tables are kept at once (`session.order`),
  /// and the finish offers the switch to the routine
  /// ([RoutineChangeKind.replace]).
  ///
  /// Refused for an exercise already in the workout, and while a set of
  /// [e] is being written or taken back.
  String? switchExercise(SessionExercise e, Exercise to) {
    if (_closed || !exercises.contains(e)) return null;
    // A card that handed its sets on has nothing left to replace: the
    // exercise that took over is the one to switch.
    if (e.switchedTo case final id?) {
      final now = exercises.where((x) => x.exercise.id == id).firstOrNull?.exercise.name ?? tr('another exercise');
      return tr('{0} was already replaced by {1}. Replace {2} instead.', [e.exercise.name, now, now]);
    }
    if (exercises.any((x) => x.exercise.id == to.id)) return tr('{0} is already in this workout.', [to.name]);
    if (_inFlight.contains(e) || _undoing.contains(e)) {
      return tr('Still saving {0}. Try again in a moment.', [e.exercise.name]);
    }
    final focus = focusedExercise;
    final wasFocused = identical(focus, e);
    // The lifter has moved on from the last log.
    _undoableId = null;
    _rateTargetId = null;
    final SessionExercise x;
    if (e.sets.isEmpty) {
      final item = e.routineItem;
      // The card's own sets and warm-ups: the item's, or the sets left of
      // one that took over after sets.
      x = _standIn(
        e,
        to,
        target: item == null
            ? null
            : switchedTarget(item, to,
                sets: e.target?.targetSets, warmups: e.target?.warmupSets, freshDraft: _freshDraft, unit: unit),
        routineItem: item,
        replaces: e.replaces,
        // Not the rows the old exercise's plan added: the new one's plan
        // adds its own.
        plan: [
          for (var n = 1; n <= e.plan.length; n++)
            if (!e._isPendingPlanRow(n)) e.plan[n - 1],
        ],
      )
        .._planIsFallback = e._planIsFallback
        // Its place in a superset too.
        ..supersetGroup = e.supersetGroup;
      exercises[exercises.indexOf(e)] = x;
    } else {
      final empty = _emptyRows(e);
      final left = _setsLeft(e, empty);
      final item = e.routineItem;
      _closeRows(e, empty);
      e.switchedTo = to.id;
      x = _standIn(
        e,
        to,
        target: item == null
            ? null
            : switchedTarget(item, to, sets: left, warmups: 0, freshDraft: _freshDraft, unit: unit),
        routineItem: item,
        replaces: e.replaces ?? item?.id,
        plan: List.filled(left, SetType.normal, growable: true),
      )
        // Right below [e], in its superset: the rounds go on with it.
        ..supersetGroup = e.supersetGroup;
      exercises.insert(exercises.indexOf(e) + 1, x);
    }
    listRevision++;
    _reseed(x);
    if (wasFocused || focus == null || !_hasPending(focus)) _setFocus(x);
    _changed([e, x, focus]);
    _saveLayout();
    _saveRests();
    unawaited(_fillSwitched(x));
    final lookupRecords = _lookupRecords;
    if (lookupRecords != null) unawaited(_fillRecords(x, lookupRecords));
    return null;
  }

  /// The card [to] gets in place of [e]: [e]'s rest plan, [plan]'s rows,
  /// and nothing known about [to] yet but what [target] says (its last
  /// time and records are read next).
  SessionExercise _standIn(
    SessionExercise e,
    Exercise to, {
    required RoutineExercise? target,
    required RoutineExercise? routineItem,
    required String? replaces,
    required List<SetType> plan,
  }) =>
      SessionExercise(
        exercise: to,
        // Its own card of [to]: none is in the workout, but one taken out
        // with its Undo up keeps its card.
        occurrence: _nextOccurrence(to.id),
        target: target,
        routineItem: routineItem,
        replaces: replaces,
        draftReps: target?.targetReps ?? PrefillPolicy.defaultReps,
        draftWeight: target?.targetWeight ?? PrefillPolicy.defaultWeightKg,
        restSeconds: e.rest.defaultSeconds,
        rest: e.rest,
        plan: plan,
        // With nothing to read them from, it has none.
        recordsReady: _lookupRecords == null,
        previousReady: _lookup == null,
      )..plannedAtStart = e.plannedAtStart;

  /// Whether [to] goes in "Replace exercise"'s like-for-like list
  /// (`SwapGroups.swapsFor`): while the workout logs reps only
  /// ([TimedSets] off), not a hold or cardio (schema v6's tracking), which
  /// would take a reps item's "3 × 12" (the abs group's Plank). Once the
  /// workout logs time, they go in with their targets converted, a hold's
  /// by time and cardio's by time or distance ([switchedTarget]). "Search
  /// all exercises" offers every exercise, as "Add exercise" does; a hold
  /// picked there is logged by reps, as one added to the workout is.
  static bool fitsSwapList(Exercise to) => TimedSets.enabled || to.tracking.usesReps;

  /// [item] as an exercise switched in for it does it: its targets (reps,
  /// rule, target RPE, rest; [sets] and [warmups] when given) for [to], at
  /// [to]'s own weight, its newest working set ([lastKg]), else what an
  /// exercise with nothing to go by starts at ([freshDraft], the lifter's
  /// level's). [item] itself when [to] is its exercise.
  ///
  /// Planned the way [to] is logged (schema v6): an item planned by time
  /// or distance (0 reps, a hold's or a run's target) switched to an
  /// exercise done by reps gets reps ([freshDraft]'s, else
  /// [PrefillPolicy.defaultReps]) and no time or distance, so its rows can
  /// be logged and its row meets the metric CHECK. Once the workout logs
  /// time ([TimedSets]), one switched to an exercise done without reps (a
  /// hold or cardio, not [ExerciseTracking.usesReps]) gets 0 reps and keeps
  /// the item's own time (and, for cardio, its distance) when it had one; a
  /// reps item gets [TimedSets.defaultHoldSeconds] for a hold and
  /// [TimedSets.defaultCardioSeconds] for cardio. A hold goes no distance.
  @visibleForTesting
  static RoutineExercise switchedTarget(
    RoutineExercise item,
    Exercise to, {
    int? sets,
    int? warmups,
    double? lastKg,
    required DraftSeed Function(Exercise exercise, WeightUnit unit)? freshDraft,
    required WeightUnit unit,
  }) {
    final own = to.id == item.exerciseId;
    final target = item.copyWith(
      exerciseId: to.id,
      targetSets: sets,
      warmupSets: warmups,
      targetWeight: own
          ? null
          : lastKg ?? freshDraft?.call(to, unit).weightKg ?? PrefillPolicy.defaultWeightKg,
    );
    if (own) return target;
    final byTime = TimedSets.enabled && !to.tracking.usesReps;
    final timedSlot = item.targetReps <= 0;
    if (byTime) {
      final hold = to.tracking == ExerciseTracking.duration;
      final seconds = timedSlot ? item.targetDurationSeconds : null;
      final metres = timedSlot && !hold ? item.targetDistanceM : null;
      return target.copyWith(
        targetReps: 0,
        targetRepsMax: () => null,
        targetDurationSeconds: () =>
            seconds ?? (metres != null ? null : hold ? TimedSets.defaultHoldSeconds : TimedSets.defaultCardioSeconds),
        targetDistanceM: () => metres,
      );
    }
    if (timedSlot) {
      return target.copyWith(
        targetReps: math.max(1, freshDraft?.call(to, unit).reps ?? PrefillPolicy.defaultReps),
        targetRepsMax: () => null,
        targetDurationSeconds: () => null,
        targetDistanceM: () => null,
      );
    }
    return target;
  }

  /// Closes [e] for a switch after sets: its rows with nothing logged
  /// ([empty]) go, those after its last logged set from the plan, those
  /// between logged sets as [removeSet] takes a row out (the later sets
  /// move up, in the database too).
  void _closeRows(SessionExercise e, List<int> empty) {
    final last = e.sets.fold(0, (n, s) => math.max(n, s.setNumber));
    e._padPlan();
    if (e.plan.length > last) e.plan.removeRange(last, e.plan.length);
    if (e._rowTokens.length > last) e._rowTokens.removeRange(last, e._rowTokens.length);
    e._edits.removeWhere((row, _) => row.setNumber > last);
    e
      .._current = null
      .._planIsFallback = false;
    // From the bottom up, so the numbers of the others hold.
    for (final n in empty.reversed) {
      if (n >= last) continue;
      final removed = removeSet(e, n);
      if (removed == null) continue;
      unawaited(removed.saved.then((error) {
        if (error != null) debugPrint('A row of ${e.exercise.name} stayed: $error');
      }));
    }
    _reseed(e);
  }

  /// A switched-in exercise's last time, then its target's weight from it,
  /// then its progression plan, each filling its rows in as it comes.
  Future<void> _fillSwitched(SessionExercise x) async {
    final lookup = _lookup;
    if (lookup != null) await _fillPrevious(x, lookup);
    if (_disposed || !exercises.contains(x)) return;
    final t = x.target;
    final kg = x.lastAnywhere?.actualWeight;
    if (t != null && kg != null && t.exerciseId != x.routineItem?.exerciseId) {
      x.target = t.copyWith(targetWeight: kg);
      _reseed(x);
      _changed([x]);
    }
    await _fillPlan(x);
  }

  /// Gives [x] (an exercise switched in for a routine item) its own
  /// progression plan ([PlanLookup]): the item's targets on [x]'s history.
  /// Without one, or if the read fails, it has none, as an exercise added
  /// mid-workout.
  Future<void> _fillPlan(SessionExercise x) async {
    final plans = _lookupPlans;
    final target = x.target;
    if (plans == null || target == null) return;
    final Map<String, ExercisePlan> found;
    try {
      found = await plans([target]);
    } catch (err) {
      debugPrint('Couldn\'t work out the suggestion for ${x.exercise.name}: $err');
      return;
    }
    final plan = found[target.id];
    if (_disposed || !exercises.contains(x) || plan == null || plan.item.exerciseId != x.exercise.id) return;
    // A reopened workout's choices about it, kept with the tables.
    final rows = x._keptChoice?.planRows;
    x.progression = plan;
    _restoreChoice(x);
    x._fitPlanRows(maxAdded: rows);
    _reseed(x);
    _changed([x]);
  }

  // ---- Rest (roadmap §3.6, §3.9) ------------------------------------------

  /// The exercise whose current row the set dock shows ([focusedExercise]).
  SessionExercise? get focus => focusedExercise;

  /// The rest settings as they are now, with the workout's own warm-up
  /// rest: what the rest sheet's "→ Next" falls back to.
  RestSettings get restSettings => _restSettingsNow;

  RestSettings get _restSettingsNow {
    final s = _restSettings?.call() ??
        RestSettings(
          warmupSeconds: _warmupRest,
          restFor: (e) => e == null ? RestLimits.fallback : _restFor(e),
        );
    final warmup = _warmupEdit;
    // A past workout is typed in after the fact: no rest between its sets
    // ([loggedFor]).
    final timers = s.timersEnabled && loggedFor == null;
    if (warmup == null && timers == s.timersEnabled) return s;
    return RestSettings(
      timersEnabled: timers,
      warmupSeconds: warmup ?? s.warmupSeconds,
      beforeNextSeconds: s.beforeNextSeconds,
      restFor: s.restFor,
    );
  }

  /// Whether [e] has a plan to be done with: a routine item's card, or a
  /// Repeat workout's ([SessionExercise.plannedAtStart]).
  static bool _planned(SessionExercise e) => e.target != null || e.plannedAtStart;

  /// Whether [e] (a [_planned] exercise) has no working row left to do,
  /// leaving out set [except] (about to be logged): a warm-up row skipped
  /// doesn't hold it up.
  bool _targetDone(SessionExercise e, {int? except}) {
    final ex = exerciseOf(e);
    return !e.hasPendingWorkingRow(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide, except: except);
  }

  /// "All sets done · Finish": every [_planned] exercise (a routine's, or
  /// a Repeat workout's, F164) has its working sets done, and nothing added
  /// is still to do (an exercise added after everything else was done makes
  /// it false again). Never for a freeform workout built as it goes: its
  /// next exercise is usually not added yet ([allRowsLogged] there).
  bool get workoutComplete {
    if (!exercises.any(_planned)) return false;
    for (final e in exercises) {
      if (_planned(e) ? !_targetDone(e) : _hasPending(e)) return false;
    }
    return true;
  }

  /// Every row of every exercise is logged, in a workout that isn't
  /// [workoutComplete] (one built as it goes): the dock's Finish takes
  /// Log's place there too, with the set after the last a tap above it
  /// (F164). The rest and the lock screen go on as before: the next
  /// exercise is usually still to be added.
  bool get allRowsLogged => exercises.isNotEmpty && !exercises.any((e) => _hasPending(e));

  /// Whether logging set [setNumber] of [e] (a [_planned] exercise)
  /// finishes the workout.
  bool _completesWorkout(SessionExercise e, int setNumber) {
    if (!_planned(e)) return false;
    for (final x in exercises) {
      if (identical(x, e)) {
        if (!_targetDone(x, except: setNumber)) return false;
      } else if (_planned(x) ? !_targetDone(x) : _hasPending(x)) {
        return false;
      }
    }
    return true;
  }

  /// The rest logging [row] of [e] now would start (the resolver's rules,
  /// roadmap §3.6): what [logNext] and [logRow] return as
  /// [LogOutcome.decision].
  RestDecision restAfter(SessionExercise e, SetRowKey row, {Exercise? exercise}) =>
      _decide(e, row, exercise ?? exerciseOf(e));

  /// The rest [e]'s next set will start: its current row's, and for a
  /// single-side set the rest after both sides. What the card's chip, the
  /// rest bar and the header's ⏱ show, so the screen has one value.
  RestDecision previewRest(SessionExercise e, {Exercise? exercise}) {
    final ex = exercise ?? exerciseOf(e);
    return _decide(e, currentRowOf(e, exercise: ex), ex, wholeSet: true);
  }

  /// What the rest [d] decided for [e] comes to with [e]'s plan as it is
  /// now: the rule that made it, run again (the resolver's precedence, so
  /// "Same as set 1" falls back to Every set, "→ Next" to Settings, and a
  /// warm-up is the shorter of its rest and Every set). The rest sheet
  /// compares it before and after an edit, to move the rest under way. 0 is
  /// Off; null for a rest no plan value decides (a superset's, a first
  /// side's, timers off), and for none.
  int? restNowFor(SessionExercise e, RestDecision? d) {
    final source = d?.source;
    final type = switch (source) {
      RestSource.setOverride || RestSource.exerciseDefault || RestSource.beforeNext => SetType.normal,
      RestSource.warmup => SetType.warmup,
      _ => null,
    };
    if (d == null || type == null) return null;
    final k = d.setIndex ?? 1;
    return resolveRest(
      plan: e.rest,
      type: type,
      workingIndex: k,
      // The branch that decided it: the last set's "→ Next", else the set's
      // own value or Every set.
      targetSets: source == RestSource.beforeNext ? k : (e.target == null ? null : k + 1),
      workoutDone: false,
      firstSideOnly: false,
      settings: _restSettingsNow,
      exercise: exerciseOf(e),
    ).seconds;
  }

  RestDecision _decide(SessionExercise e, SetRowKey row, Exercise ex, {bool wholeSet = false}) =>
      _decideWith(e, row, ex, wholeSet: wholeSet).decision;

  /// [_decide], with where [e]'s superset goes after the set ([_rotation]):
  /// no rest while another member is still to do in the round
  /// ([RestSource.supersetNext]); at the round's end the set's own rest.
  ({RestDecision decision, ({bool rotates, SessionExercise? next}) rotation}) _decideWith(
    SessionExercise e,
    SetRowKey row,
    Exercise ex, {
    bool wholeSet = false,
  }) {
    final setNumber = row.setNumber;
    final type = e.typeOf(setNumber);
    final otherSideLogged = e.sets.any((s) => s.setNumber == setNumber);
    final completesSet = wholeSet || row.side == null || otherSideLogged;
    final k = e.completedSets + (type.countsTowardTarget && completesSet ? 1 : 0);
    final next = setNumber + 1;
    // A drop set planned right after: done straight after (H8).
    final nextIsDrop =
        next <= e.rowCount && e.typeOf(next) == SetType.drop && !e.sets.any((s) => s.setNumber == next);
    final rotation = _rotation(e, row, completesSet: completesSet, nextIsDrop: nextIsDrop);
    final decision = resolveRest(
      plan: e.rest,
      type: type,
      workingIndex: k,
      targetSets: e.target == null ? null : e.workingRows(upTo: setNumber),
      workoutDone: completesSet && _completesWorkout(e, setNumber),
      firstSideOnly: !completesSet,
      settings: _restSettingsNow,
      exercise: ex,
      nextIsDrop: nextIsDrop,
      supersetNext: rotation.next != null,
    );
    return (decision: decision, rotation: rotation);
  }

  /// Whether turning set [setNumber] of [e] into [type] skips the rest
  /// under way: a drop set is done straight after its parent, so making the
  /// current row a drop set ends the rest.
  bool typeChangeSkipsRest(SessionExercise e, int setNumber, SetType type) =>
      type == SetType.drop &&
      identical(focusedExercise, e) &&
      currentRowOf(e).setNumber == setNumber &&
      !e.sets.any((s) => s.setNumber == setNumber);

  /// What comes next, for the rest bar, the alert and the lock screen:
  /// "Bench Press · Set 3 · 8 × 60 kg" (the focused row and the values it
  /// shows, [nextUpValues]), or "Set 3 · 8 × 60 kg" without
  /// [withExercise]. The exercise is named in the app's language, as the
  /// card's headline is. Null when nothing is left to do.
  ///
  /// A single-side set the lock screen's Complete set logs whole
  /// ([wholeSetPartner]) is named whole, "Set 3, both sides", with the
  /// other side's values too when they differ; [perSide] names the side
  /// the dock is on instead ("Set 3, right side": the whole phrase, which
  /// reads in Arabic too, F219), for the in-app rest bar,
  /// which shows the dock that logs side by side.
  String? nextUpLabel(WeightUnit unit, {bool withExercise = true, bool perSide = false}) {
    final values = nextUpValues(unit, perSide: perSide);
    final f = focusedExercise;
    if (values == null || f == null) return null;
    final ex = exerciseOf(f);
    final row = currentRowOf(f, exercise: ex);
    final raw = f.nameOf(row.setNumber);
    final name = '${raw[0].toUpperCase()}${raw.substring(1)}';
    final partner = perSide ? null : wholeSetPartner(f, exercise: ex);
    final set = row.side == null
        ? name
        : partner != null
            ? tr('{0}, both sides', [name])
            : tr('{0}, {1}', [name, row.side!.sideName]);
    return '${withExercise ? '${f.exercise.displayName} · ' : ''}$set'
        '${values.isEmpty ? '' : ' · $values'}';
  }

  /// The focused row's values as [draftLabel] names them, in the exercise's
  /// own unit, with the other side's too when the set is logged whole and
  /// they differ ([wholeSetPartner], unless [perSide]): the tail of
  /// [nextUpLabel], and the iOS card's set line, so the two can't drift
  /// apart. Empty for a run with no distance or time set; null when nothing
  /// is left to do.
  String? nextUpValues(WeightUnit unit, {bool perSide = false}) {
    final f = focusedExercise;
    if (f == null || workoutComplete) return null;
    final ex = exerciseOf(f);
    final row = currentRowOf(f, exercise: ex);
    final shownUnit = ex.unitOverride ?? unit;
    final plus = amrapRepsOf(f, row);
    final label = draftLabel(rowValues(f, row, exercise: ex), ex.tracking, shownUnit, amrapReps: plus);
    final partner = perSide ? null : wholeSetPartner(f, exercise: ex);
    final other = partner == null ? label : draftLabel(partner.values, ex.tracking, shownUnit, amrapReps: plus);
    return other == label ? label : '$label$listComma$other';
  }

  /// The other side of [e]'s current set when the lock screen's Complete
  /// set logs both (`LiveWorkout`; decisions.md, P7: a single-side set is
  /// both its sides there): the current row has a side, the other side of
  /// its set isn't logged, and what it would log after it passes
  /// [logRefusal]. [values] are those: the row's own edit, else the side
  /// before it, which it copies once that is logged (PrefillPolicy rule
  /// 8). Null otherwise, so the label never says "both sides" when one is
  /// logged.
  ({SetRowKey row, DraftSeed values})? wholeSetPartner(SessionExercise e, {Exercise? exercise}) {
    final ex = exercise ?? exerciseOf(e);
    final row = currentRowOf(e, exercise: ex);
    final side = row.side;
    if (side == null) return null;
    final other = (setNumber: row.setNumber, side: side == Side.left ? Side.right : Side.left);
    if (e.isLogged(other) || e.isLogged(row)) return null;
    final values = e._edits.containsKey(other) ? rowValues(e, other, exercise: ex) : rowValues(e, row, exercise: ex);
    if (logRefusal(values, tracking: ex.tracking) != null) return null;
    return (row: other, values: values);
  }

  /// Whether [row] of [e] is its set plan's "+" set (5/3/1's "5+", P8): as
  /// many reps as possible, its reps the fewest.
  bool isAmrap(SessionExercise e, SetRowKey row) => amrapRepsOf(e, row) != null;

  /// The reps [row] of [e]'s set plan asks for when it is the "+" set
  /// ([isAmrap]), the fewest: what its "+" names wherever it is shown, as
  /// the table's "3/5+" does, while the row's own reps are what was done
  /// once typed. Null for any other row.
  int? amrapRepsOf(SessionExercise e, SetRowKey row) {
    final slot = e.slotFor(row.setNumber, side: row.side);
    if (slot.setClass != SetClass.work) return null;
    final planned = e.target?.setPlan?.forSet(slot.ordinal);
    return planned != null && planned.amrap ? planned.reps : null;
  }

  /// A row's values as the rest bar and the lock screen name them: "8 × 60
  /// kg", "12 reps", "+10 kg × 8", "−20 kg × 8", "0:45", "5 km · 25:00";
  /// a set plan's "+" set by the reps it asks for ([amrapReps]), "5+ × 85
  /// kg" (F248), whatever [v] holds. Reps alone are counted in the app's
  /// language ([plural]).
  static String draftLabel(DraftSeed v, ExerciseTracking tracking, WeightUnit unit, {int? amrapReps}) {
    final weighted = v.weightKg > PrService.epsilonKg;
    final reps = amrapReps != null ? '$amrapReps+' : '${v.reps}';
    final repsOnly = amrapReps != null ? tr('{0}+ reps', [amrapReps]) : plural(v.reps, 'rep');
    return switch (tracking) {
      ExerciseTracking.weightReps => '$reps × ${unit.format(v.weightKg)}',
      ExerciseTracking.bodyweight =>
        weighted ? '+${unit.format(v.weightKg)} × $reps' : repsOnly,
      ExerciseTracking.assisted =>
        weighted ? '−${unit.format(v.weightKg)} × $reps' : repsOnly,
      ExerciseTracking.duration =>
        weighted ? '${formatDuration(v.seconds)} · +${unit.format(v.weightKg)}' : formatDuration(v.seconds),
      ExerciseTracking.cardio => [
          if (v.metres > 0) formatDistance(v.metres, unit),
          if (v.seconds > 0) formatDuration(v.seconds),
        ].join(' · '),
    };
  }

  /// Whether the set [nextUpLabel] names would log with the values it
  /// shows: false for one [logNext] would refuse ([logRefusal]), such as a
  /// hold or a run planned by its time or distance with 0 reps (schema v6;
  /// the workout logs reps until `TimedSets` is on). The lock screen then
  /// offers no Complete set for it (`LiveWorkout`). False when nothing is
  /// left to do, and for a set plan's "+" set ([isAmrap], F248): it would
  /// log its fewest reps, and the count the lifter must give is the point
  /// of the set.
  bool get nextUpLoggable {
    final f = focusedExercise;
    if (f == null || workoutComplete) return false;
    final ex = exerciseOf(f);
    final row = currentRowOf(f, exercise: ex);
    if (isAmrap(f, row)) return false;
    return logRefusal(rowValues(f, row, exercise: ex), tracking: ex.tracking) == null;
  }

  /// The most reps, kilograms and hold seconds a set logs (logging.md
  /// §14.4); more is taken for a typo.
  static const maxReps = 999;
  static const maxWeightKg = 2000.0;
  static const maxHoldSeconds = 10800;

  /// Why a set with [values] can't be logged as [tracking] logs it, or null
  /// when it can (logging.md §14.4): reps 1–[maxReps] and a weight of
  /// 0–[maxWeightKg] for reps; a hold of 1 s to [maxHoldSeconds]; a run
  /// needs a distance or a time, at most 1,000 km and a day.
  static String? logRefusal(DraftSeed values, {ExerciseTracking tracking = ExerciseTracking.weightReps}) {
    if (values.weightKg < 0) return tr('Weight can\'t be negative.');
    if (values.weightKg > maxWeightKg) return tr('Weight can\'t be more than 2,000 kg.');
    switch (tracking) {
      case ExerciseTracking.weightReps || ExerciseTracking.bodyweight || ExerciseTracking.assisted:
        if (values.reps <= 0) return tr('Reps must be at least 1.');
        if (values.reps > maxReps) return tr('At most {0} reps.', [maxReps]);
      case ExerciseTracking.duration:
        if (values.seconds <= 0) return tr('Time must be at least 1 second.');
        if (values.seconds > maxHoldSeconds) return tr('A hold can be 3 hours at most.');
      case ExerciseTracking.cardio:
        if (values.seconds <= 0 && values.metres <= 0) return tr('Enter a distance or a time.');
        if (values.metres > ExerciseTracking.maxDistanceM) return tr('A distance can be 1,000 km at most.');
        if (values.seconds > ExerciseTracking.maxDurationSeconds) return tr('A time can be 24 hours at most.');
    }
    return null;
  }

  /// The rest after each set of [e], for this workout (the sheet's "Every
  /// set", box 1). Per-set values stay.
  void setRest(SessionExercise e, int seconds) => _editRest(e, e.rest.withSet(1, seconds));

  /// The rest after working set [k] of [e], for this workout; null is none
  /// of its own: set 1's ("Same as set 1"), whatever the routine has there.
  /// Saved back to the routine, that is a NULL there too.
  void setSetRest(SessionExercise e, int k, int? seconds) => _editRest(e, e.rest.withSet(k, seconds));

  /// [e]'s "→ Next", for this workout; null follows Settings' "before next
  /// exercise" ("Use app setting"), whatever the routine has.
  void setNextRest(SessionExercise e, int? seconds) => _editRest(e, e.rest.withNext(seconds));

  /// The workout's warm-up rest; null follows Settings.
  int? get warmupRestEdit => _warmupEdit;

  void setWarmupRest(int? seconds) {
    _warmupEdit = seconds == null ? null : RestLimits.clamp(seconds);
    _changed(exercises);
    _saveRests();
  }

  void _editRest(SessionExercise e, RestPlan plan) {
    if (plan == e.rest) return;
    e.rest = plan;
    _changed([e]);
    _saveLayout();
    _saveRests();
  }

  /// "Keep 1:45" after a ±15: [seconds] goes into the field of [e]'s plan
  /// that produced the rest ([decision]): the value after set k, the rest
  /// after each set, "→ Next", or the workout's warm-up rest. For this
  /// workout only. Returns what to tell the lifter, or null when nothing
  /// was kept.
  String? keepAdjusted(SessionExercise e, RestDecision decision, int seconds) {
    if (!exercises.contains(e)) return null;
    final s = RestLimits.clamp(seconds);
    final name = e.exercise.displayName;
    final value = _restText(s);
    switch (decision.source) {
      case RestSource.setOverride:
        final k = decision.setIndex;
        if (k == null) return null;
        setSetRest(e, k, s);
        return tr('{0} rest after set {1} is {2} for this workout.', [name, k, value]);
      case RestSource.exerciseDefault:
        setRest(e, s);
        return tr('{0} rest is {1} for this workout.', [name, value]);
      case RestSource.beforeNext:
        setNextRest(e, s);
        return tr('{0} rest before the next exercise is {1} for this workout.', [name, value]);
      case RestSource.warmup:
        setWarmupRest(s);
        return tr('Warm-up rest is {0} for this workout.', [value]);
      case RestSource.firstSide ||
            RestSource.timersOff ||
            RestSource.workoutComplete ||
            RestSource.dropNext ||
            RestSource.supersetNext ||
            RestSource.off:
        return null;
    }
  }

  /// "1:45", or "off".
  static String _restText(int seconds) =>
      seconds == 0 ? tr('off') : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  /// The routine exercises whose rest this workout changed: offered at the
  /// finish, ticked, to save back (through [finalPlan] and the change set).
  /// Exercises added during the workout are never written back, nor is one
  /// that took over an item after sets (the item's own card has its rest).
  List<RestChange> get restChanges => [
        for (final e in exercises)
          if (e.itemId != null && RoutineChangeSet.restDiffers(e.target!, e.rest, e.workingRows()))
            RestChange(exercise: e, itemId: e.itemId!, routine: e.target!.rest, session: e.rest),
      ];

  /// The plan [e] starts with, before this workout changes anything.
  RestPlan _baseRest(SessionExercise e) => e.target?.rest ?? RestPlan(defaultSeconds: _restFor(e.exercise));

  /// The workout's rest edits as they stand now.
  SessionRestPlan get sessionRestPlan => SessionRestPlan(
        warmupSeconds: _warmupEdit,
        plans: {
          for (final e in exercises)
            if (e.rest != _baseRest(e))
              SessionRestPlan.keyFor(itemId: e.itemId, exerciseId: e.exercise.id, occurrence: e.occurrence):
                  e.rest,
        },
      );

  void _restoreRests(SessionRestPlan saved) {
    _warmupEdit = saved.warmupSeconds;
    for (final e in exercises) {
      final plan = saved.planFor(itemId: e.itemId, exerciseId: e.exercise.id, occurrence: e.occurrence);
      if (plan != null) e.rest = plan;
    }
  }

  /// Keeps the workout's rest edits, so they survive the app being killed.
  void _saveRests() {
    final rests = _rests;
    if (rests == null || _closed) return;
    unawaited(rests
        .saveSessionPlan(_session.id, sessionRestPlan)
        .catchError((Object err) => debugPrint('Couldn\'t keep the workout\'s rest: $err')));
  }

  void _clearRests() {
    final rests = _rests;
    if (rests == null) return;
    unawaited(rests
        .clearSessionPlan(_session.id)
        .catchError((Object err) => debugPrint('Couldn\'t clear the workout\'s rest: $err')));
  }

  /// What the next rows are pre-filled from (Settings, or the workout's
  /// own settings sheet): every row not logged yet shows it at once. Values
  /// the lifter set on a row stay.
  PrefillFrom get prefillFrom => _prefillFrom;
  set prefillFrom(PrefillFrom from) {
    if (from == _prefillFrom) return;
    _prefillFrom = from;
    exercises.forEach(_reseed);
    _changed(exercises);
  }

  /// Exercises taken out whose Undo may still come ([takeOutExercise]):
  /// their sets are still in the database, deleted by [commitRemoval] or
  /// the finish. If the app closes first, the workout comes back with them
  /// (at the end, as sets its tables don't know of): never lost.
  final _removals = <RemovedExercise>[];

  /// Takes [e] out of the workout (its card's ⋮ menu, H10), with the sets
  /// it has: they are deleted. Shown at once; if the delete fails it comes
  /// back, as the database has it, and the message says so. Null when it
  /// went. [takeOutExercise] is the same with an Undo to keep.
  Future<String?> removeExercise(SessionExercise e) async {
    final removed = takeOutExercise(e);
    return removed == null ? null : commitRemoval(removed);
  }

  /// Takes [e] out of the workout at once, in memory: its sets stay in the
  /// database until [commitRemoval] (its Undo has gone), so Undo
  /// ([restoreExercise]) puts it back exactly with nothing to write and
  /// nothing that can fail: its place, its table as it was (rows, types,
  /// values set, rest, plan), its sets, and the order they were logged in.
  /// Nothing is re-inserted under an id once deleted (P9's sync: a delete
  /// is final). Null when it isn't in the workout.
  RemovedExercise? takeOutExercise(SessionExercise e) {
    final at = exercises.indexOf(e);
    if (at < 0) return null;
    holds.cancel(e);
    final wasFocused = identical(focusedExercise, e);
    final partners = [
      for (final x in membersOf(e))
        if (!identical(x, e)) x,
    ];
    exercises.removeAt(at);
    listRevision++;
    if (wasFocused) {
      _focused = null;
      final next = focusedExercise;
      if (next != null) _setFocus(next);
    }
    // A superset left with one card is none (logging.md §15.5).
    _settleGroups();
    _changed([focusedExercise, ...partners]);
    _saveLayout();
    final logOrder = <String, int>{};
    final focusBefore = <String, (SessionExercise, SetRowKey)>{};
    for (final s in e.sets) {
      if (_logOrder.remove(s.id) case final order?) logOrder[s.id] = order;
      if (_focusBefore.remove(s.id) case final before?) focusBefore[s.id] = before;
    }
    final result = RemovedExercise._(
      exercise: e,
      index: at,
      wasFocused: wasFocused,
      logOrder: logOrder,
      focusBefore: focusBefore,
      partners: partners,
    );
    _removals.add(result);
    // Another card of the exercise is measured without its sets.
    final sibling = exercises.where((x) => x.exercise.id == e.exercise.id).firstOrNull;
    if (sibling != null) {
      _recomputePrs(sibling);
      _changed([sibling]);
    }
    return result;
  }

  /// Makes [removed] real once its Undo has gone (the snackbar timed out,
  /// was swiped or replaced; the workout minimised): its sets are deleted.
  /// If that fails it comes back, as the database has it, and the message
  /// says so. Null when done, or when there was nothing left to do (put
  /// back, or already deleted).
  Future<String?> commitRemoval(RemovedExercise removed) async {
    if (!_removals.remove(removed)) return null;
    final e = removed.exercise;
    try {
      await _track(() async {
        // Its sets once the writes before have run, not now: a set's Undo
        // still waiting (on a sync, [restoreSet]) writes its row first, and
        // it may be the only set there is.
        final ids = [for (final s in e.sets) s.id];
        if (ids.isNotEmpty) await _repo.deleteSets(ids, const []);
      });
      return null;
    } catch (_) {
      if (_disposed || _closed) return tr('Couldn\'t remove {0}.', [e.exercise.name]);
      _putBack(removed);
      return tr('Couldn\'t remove {0}. Please try again.', [e.exercise.name]);
    }
  }

  /// Every removal still waiting, made real (the finish: none of their sets
  /// is saved with the workout; minimising: Home reads the workout as it
  /// is). One that fails comes back, and is saved.
  Future<void> commitRemovals() async {
    for (final r in [..._removals]) {
      await commitRemoval(r);
    }
  }

  /// Puts back an exercise [takeOutExercise] took out (Undo): at its old
  /// place (the end, if exercises before it have gone since), its table as
  /// it was, its sets with their log order; nothing to write, as they were
  /// never deleted. The same exercise added again since stays: the same
  /// exercise can be in a workout twice (P7), and the card added took
  /// another occurrence ([addExercise]), so each keeps its own sets.
  /// Returns an error message, or null.
  Future<String?> restoreExercise(RemovedExercise removed) async {
    final e = removed.exercise;
    if (_closed || _disposed) return tr('The workout has closed.');
    if (exercises.contains(e) || !_removals.contains(removed)) return null;
    // Never two cards on one card's sets.
    if (exercises.any((x) => x.card == e.card)) return tr('{0} is in the workout again.', [e.exercise.name]);
    _removals.remove(removed);
    _putBack(removed);
    return null;
  }

  /// The in-memory part of [restoreExercise], also used when a delete
  /// fails.
  void _putBack(RemovedExercise r) {
    final e = r.exercise;
    if (exercises.contains(e)) return;
    var at = math.min(r.index, exercises.length);
    // Never into the middle of a superset made since: after it.
    final left = at > 0 ? exercises[at - 1].supersetGroup : null;
    if (left != null && at < exercises.length && exercises[at].supersetGroup == left && e.supersetGroup != left) {
      at = Supersets.runOf(_groups, left)!.end + 1;
    }
    exercises.insert(at, e);
    // Its superset again, with the cards it had that are still in none.
    final g = e.supersetGroup;
    final regrouped = <SessionExercise>[];
    if (g != null) {
      for (final x in r.partners) {
        if (exercises.contains(x) && x.supersetGroup == null) {
          x.supersetGroup = g;
          regrouped.add(x);
        }
      }
    }
    _settleGroups();
    _writeGroups(regrouped);
    _changed(regrouped);
    listRevision++;
    _logOrder.addAll(r.logOrder);
    _focusBefore.addAll(r.focusBefore);
    if (r.wasFocused && _hasPending(e)) _setFocus(e);
    // Its sets count again for the exercise's other cards' records.
    _recomputePrs(e);
    _changed([e, focusedExercise]);
    _saveLayout();
  }

  /// Moves the exercise at [from] to [to] (indexes in [exercises] after the
  /// move): a drag, the Reorder sheet (H10), a screen reader's Move. The
  /// new order is kept with the workout and offered to the routine at the
  /// finish.
  ///
  /// Supersets stay together ([Supersets.move]): a member moved away from
  /// the others leaves its group (logging.md §15.2), and a card dropped
  /// between two members goes past their group. Returns what Undo puts
  /// back when the card left its superset, else null.
  SupersetChange? moveExercise(int from, int to) {
    if (from < 0 || from >= exercises.length) return null;
    final target = to.clamp(0, exercises.length - 1);
    if (from == target) return null;
    final e = exercises[from];
    final change = _changeOf(e);
    _apply(Supersets.move(_groups, from, target));
    return change != null && e.supersetGroup == null ? change._done(this) : null;
  }

  // ---- Supersets and circuits (logging.md §15, hevy-reference §2.10–2.11) --

  /// Each card's group, in workout order.
  List<int?> get _groups => [for (final e in exercises) e.supersetGroup];

  /// [e]'s superset as the workout shows it (its group's letter in workout
  /// order, how many cards it has and which of them [e] is: "Superset A",
  /// "Circuit B"); null when [e] is in none.
  SupersetTag? supersetOf(SessionExercise e) {
    if (e.supersetGroup == null) return null;
    final i = exercises.indexOf(e);
    return i < 0 ? null : Supersets.tags(_groups)[i];
  }

  /// The cards of [e]'s superset, in workout order ([e] among them); empty
  /// when it is in none.
  List<SessionExercise> membersOf(SessionExercise e) {
    final g = e.supersetGroup;
    if (g == null || !exercises.contains(e)) return const [];
    return [
      for (final x in exercises)
        if (x.supersetGroup == g) x,
    ];
  }

  /// What "Add to superset" offers [e] (hevy-reference §2.11's "Superset
  /// Bench Press with…"): every other card, those in a superset too (picking
  /// one makes [e] join it: a circuit), but a card that handed its sets on
  /// to another exercise. A member of a superset is offered the cards in
  /// none, to bring into its group. In workout order.
  List<SessionExercise> supersetCandidates(SessionExercise e) {
    if (!exercises.contains(e) || e.switchedTo != null) return const [];
    return [
      for (final x in exercises)
        if (!identical(x, e) && x.switchedTo == null && (e.supersetGroup == null || x.supersetGroup == null)) x,
    ];
  }

  /// "Superset [source] with [target]": the two become one group, the one
  /// joining moved next to the other ([Supersets.pair]): [target] right
  /// after [source], or [source] to the end of [target]'s group when
  /// [target] is in one (a circuit), or [target] to the end of [source]'s.
  /// Sets already logged on them follow. Returns null once done, or what
  /// to tell the lifter.
  String? pairSuperset(SessionExercise source, SessionExercise target) {
    if (_closed) return null;
    final s = exercises.indexOf(source);
    final t = exercises.indexOf(target);
    if (s < 0 || t < 0 || s == t) return null;
    final gs = source.supersetGroup;
    final gt = target.supersetGroup;
    if (gs != null && gt != null) {
      return gs == gt ? null : tr('{0} is in another superset. Remove it from that one first.', [target.exercise.name]);
    }
    _apply(Supersets.pair(_groups, s, t, newGroup: _freeGroupId()));
    return null;
  }

  /// "Remove from superset": [e] leaves its group, and goes just after it
  /// when it was in the middle, so the others stay together; a group left
  /// with one card is none (logging.md §15.5). The sets logged on them
  /// follow. Returns what Undo puts back ([restoreSupersets]), or null when
  /// [e] was in none.
  SupersetChange? leaveSuperset(SessionExercise e) {
    final i = exercises.indexOf(e);
    final change = _changeOf(e);
    if (i < 0 || change == null) return null;
    _apply(Supersets.leave(_groups, i));
    return change._done(this);
  }

  /// Undo of [leaveSuperset], or of a move that took a card out of its
  /// superset: the order and the groups as they were. Refused once the
  /// workout's cards or their order have changed since (the snackbar's
  /// Undo is for the change just made). Returns an error message, or null.
  String? restoreSupersets(SupersetChange change) {
    if (_closed || _disposed) return tr('The workout has closed.');
    final now = [...exercises];
    if (!listEquals(now, change._afterOrder) || !listEquals(_groups, change._afterGroups)) {
      return tr('The workout has changed since. Use Add to superset instead.');
    }
    _apply(SupersetLayout(
      [for (final e in change._order) now.indexOf(e)],
      Supersets.normalize(change._groups),
    ));
    return null;
  }

  /// The state [e]'s superset change starts from, or null when [e] is in
  /// none.
  SupersetChange? _changeOf(SessionExercise e) {
    final tag = supersetOf(e);
    if (tag == null) return null;
    return SupersetChange._(exercise: e, tag: tag, order: [...exercises], groups: _groups);
  }

  /// A group id no card has, those taken out with their Undo up included.
  int _freeGroupId() => Supersets.freeId([..._groups, for (final r in _removals) r.exercise.supersetGroup]);

  /// The cards in [layout]'s order with its groups: every card whose
  /// superset changed is told, the sets logged on it follow
  /// ([_writeGroups]), and the tables are kept.
  void _apply(SupersetLayout layout) {
    final before = {for (final e in exercises) e: e.supersetGroup};
    final moved = !layout.order.indexed.every((x) => x.$1 == x.$2);
    final next = layout.apply(exercises);
    exercises
      ..clear()
      ..addAll(next);
    for (final (i, e) in exercises.indexed) {
      e.supersetGroup = layout.groups[i];
    }
    final regrouped = [
      for (final e in exercises)
        if (before[e] != e.supersetGroup) e,
    ];
    if (!moved && regrouped.isEmpty) return;
    listRevision++;
    _writeGroups(regrouped);
    // A group's letter follows its place: every card of a group may read
    // another one now.
    _changed([
      for (final e in exercises)
        if (before[e] != null || e.supersetGroup != null) e,
    ]);
    _saveLayout();
  }

  /// Keeps the rule: a group is two or more cards next to each other
  /// ([Supersets.normalize]). Cards that lost theirs are told and, with
  /// [write], their sets follow.
  void _settleGroups({bool write = true}) {
    final normal = Supersets.normalize(_groups);
    final changed = <SessionExercise>[];
    for (final (i, e) in exercises.indexed) {
      if (e.supersetGroup == normal[i]) continue;
      e.supersetGroup = normal[i];
      changed.add(e);
    }
    if (changed.isEmpty || !write) return;
    _writeGroups(changed);
    _changed([
      for (final e in exercises)
        if (e.supersetGroup != null) e,
      ...changed,
    ]);
  }

  /// A write of the sets' groups failed: the finish writes every set's.
  bool _groupsUnsure = false;

  /// The sets logged on [cards] take their card's superset
  /// (`set_entries.superset_group`, logging.md §15.1), so a workout
  /// reopened without its tables, History, the export and "Save as
  /// routine" see the groups as they are now. After the writes under way.
  void _writeGroups(Iterable<SessionExercise> cards) {
    final byId = <String, int?>{};
    for (final e in cards) {
      for (var i = 0; i < e.sets.length; i++) {
        final s = e.sets[i];
        if (s.supersetGroup == e.supersetGroup) continue;
        e.sets[i] = s.copyWith(supersetGroup: () => e.supersetGroup);
        byId[s.id] = e.supersetGroup;
      }
    }
    if (byId.isEmpty) return;
    unawaited(_track(() => _repo.updateSupersetGroups(byId)).catchError((Object err) {
      _groupsUnsure = true;
      debugPrint('Couldn\'t write the sets\' supersets: $err');
    }));
  }

  /// Whether [x] still has a set to do in a round: a card with a target
  /// until its working sets are done, one without (freeform, added) always
  /// (its rounds go on as long as the lifter does, logging.md §15.4), but
  /// never a card that handed its sets on ("Replace exercise").
  bool _hasRoundWork(SessionExercise x) =>
      x.switchedTo == null && (x.target == null || !_targetDone(x));

  /// Where a superset goes after [e]'s set on [row] (logging.md §15.4):
  /// whether the set is a step of the round ([SetType.rotatesSuperset], a
  /// single-side one once both sides are in; a drop set ends its parent's
  /// step once no other drop follows it), and if so the member that comes
  /// next: the first after [e], cyclic, with work left and fewer working
  /// sets done than [e] will have. None is the round's end.
  ({bool rotates, SessionExercise? next}) _rotation(
    SessionExercise e,
    SetRowKey row, {
    required bool completesSet,
    required bool nextIsDrop,
  }) {
    const none = (rotates: false, next: null);
    final g = e.supersetGroup;
    final type = e.typeOf(row.setNumber);
    if (g == null || !completesSet || nextIsDrop) return none;
    if (!type.rotatesSuperset && type != SetType.drop) return none;
    final members = membersOf(e);
    final at = members.indexOf(e);
    if (members.length < 2 || at < 0) return none;
    final round = e.completedSets + (type.countsTowardTarget ? 1 : 0);
    for (var i = 1; i < members.length; i++) {
      final x = members[(at + i) % members.length];
      if (_hasRoundWork(x) && x.completedSets < round) return (rotates: true, next: x);
    }
    return (rotates: true, next: null);
  }

  /// The member a new round of [e]'s superset starts on: the first with
  /// work left; null when none has.
  SessionExercise? _roundStart(SessionExercise e) => membersOf(e).where(_hasRoundWork).firstOrNull;

  /// Warm-ups the menu's "Add warm-up sets" brings an exercise to: the
  /// free 40 / 60 / 80% ramp (hevy-reference H10).
  static const warmupRamp = 3;

  /// Whether [e] can take warm-up rows ([addWarmups]): nothing logged on
  /// it yet (the ramp comes before the working sets) and fewer than
  /// [warmupRamp] warm-ups planned.
  bool canAddWarmups(SessionExercise e) => e.sets.isEmpty && e.plannedWarmups < warmupRamp;

  /// Puts warm-up rows at the top of [e]'s table so it has [warmupRamp]:
  /// they pre-fill from the ramp, 40, 60 and 80% of the first working set
  /// ([PrefillPolicy.seedFor]). The first of them becomes current.
  void addWarmups(SessionExercise e, {Exercise? exercise}) {
    if (!canAddWarmups(e)) return;
    final ex = exercise ?? exerciseOf(e);
    final add = warmupRamp - e.plannedWarmups;
    e._padPlan();
    _shiftRows(e, from: 1, by: add);
    for (var i = 0; i < add; i++) {
      e.plan.insert(0, SetType.warmup);
      e._rowTokens.insert(0, Object());
    }
    e
      .._planIsFallback = false
      .._current = (
        setNumber: 1,
        side: ex.isUnilateral ? SessionExercise.sidesInOrder(ex.weakerSide).first : null,
      );
    _undoableId = null;
    _rateTargetId = null;
    _setFocus(e);
    _reseed(e, ex);
    _changed([e]);
    _saveLayout();
  }

  /// Makes [row] of [e] current: the set dock loads its values. A logged
  /// row can't be current.
  void focusRow(SessionExercise e, SetRowKey row, {Exercise? exercise}) {
    if (e.isLogged(row)) return;
    // The lifter has moved on from the last log.
    _undoableId = null;
    _rateTargetId = null;
    e._current = row;
    _setFocus(e);
    _reseed(e, exercise);
    _changed([e]);
  }

  /// The current row of [e] and the values it shows, read now: what the set
  /// dock displays and steps from.
  DraftSeed draftOf(SessionExercise e, {Exercise? exercise}) =>
      rowValues(e, currentRowOf(e, exercise: exercise), exercise: exercise);

  /// The lifter changes the current row's values (or [row]'s, a row not
  /// logged yet): they stay as set until that row is logged.
  void updateDraft(
    SessionExercise e, {
    int? reps,
    double? weight,
    int? seconds,
    double? metres,
    Exercise? exercise,
    SetRowKey? row,
  }) {
    final current = currentRowOf(e, exercise: exercise);
    RowEdit values(SetRowKey at) {
      final shown = rowValues(e, at, exercise: exercise);
      return (
        reps: reps ?? shown.reps,
        weightKg: weight ?? shown.weightKg,
        seconds: seconds ?? shown.seconds,
        metres: metres ?? shown.metres,
        weightByHand: weight != null || (e._edits[at]?.weightByHand ?? false),
      );
    }

    if (row != null && row != current) {
      // A value typed for a row that is no longer current (the dialog was
      // open while the focus moved): it still goes to that row.
      if (e.isLogged(row)) return;
      e._edits[row] = values(row);
      _editedByHand(e, row);
      _changed([e]);
      return;
    }
    if (current != e._draftRow) _reseed(e, exercise);
    // The value not given is the one the row shows now, as for a row that
    // isn't current: an untouched row's fallback seed is read live (the
    // level's, which can change mid-workout), so the draft filled in at the
    // last reseed may be behind what the dock shows.
    final next = values(current);
    e._edits[current] = next;
    _editedByHand(e, current);
    e
      ..draftReps = next.reps
      ..draftWeight = next.weightKg
      ..draftSource = PrefillSource.userEdit;
    _changed([e]);
  }

  /// Copies last time's set ([entry], the PREVIOUS cell) into [row] and
  /// makes it current.
  void copyToRow(SessionExercise e, SetRowKey row, SetEntry entry, {Exercise? exercise}) {
    if (e.isLogged(row)) return;
    e._edits[row] = (
      reps: entry.actualReps,
      weightKg: entry.actualWeight,
      seconds: entry.durationSeconds ?? 0,
      metres: entry.distanceM ?? 0,
      weightByHand: true,
    );
    _editedByHand(e, row);
    focusRow(e, row, exercise: exercise);
  }

  /// Adds a normal set at the end of [e]'s table and makes it current.
  void addSet(SessionExercise e, {Exercise? exercise}) {
    final ex = exercise ?? exerciseOf(e);
    _undoableId = null;
    _rateTargetId = null;
    e
      .._padPlan()
      ..plan.add(SetType.normal)
      .._planIsFallback = false;
    e._current = (
      setNumber: e.rowCount,
      side: ex.isUnilateral ? SessionExercise.sidesInOrder(ex.weakerSide).first : null,
    );
    _setFocus(e);
    _reseed(e, ex);
    _changed([e]);
    _saveLayout();
  }

  /// Logs [e]'s current row with the dock's values: the next set number, or
  /// for a single-side exercise the other side of the current set unless
  /// the lifter picked another row. The row is worked out now, not when
  /// the screen was built. [exercise] is the exercise as currently edited
  /// (single-side and weaker side can change mid-workout); it defaults to
  /// [exerciseOf].
  ///
  /// The set shows at once and is rolled back if the write fails. Returns
  /// null, logging nothing, while an earlier set of [e] is still being
  /// written, so a double tap logs one set.
  LogOutcome? logNext(SessionExercise e, {Exercise? exercise}) {
    final ex = exercise ?? exerciseOf(e);
    return _log(e, currentRowOf(e, exercise: ex), ex);
  }

  /// Logs [row] of [e] with the values it shows ([rowValues]), whichever row
  /// is current: the ✓ on any pending row. Returns null, logging nothing,
  /// for a row already logged (a ✓ is not a toggle) or while a set of [e]
  /// is being written.
  LogOutcome? logRow(SessionExercise e, SetRowKey row, {Exercise? exercise}) =>
      _log(e, row, exercise ?? exerciseOf(e));

  /// "Start 0:45 hold" (logging.md §14.2): times [e]'s current row against
  /// the time it shows. Starting a hold while paused resumes the workout,
  /// as logging does. Returns the row, or null when [e] has no row to do.
  SetRowKey? startHold(SessionExercise e, {Exercise? exercise}) {
    final ex = exercise ?? exerciseOf(e);
    if (!_hasPending(e, ex)) return null;
    final row = currentRowOf(e, exercise: ex);
    final now = clock.now();
    if (_timing.resume(now)) {
      holds.resume(now);
      _saveClock();
    }
    _timing.touch(now);
    _undoableId = null;
    _rateTargetId = null;
    holds.start(e, row, rowValues(e, row, exercise: ex).seconds);
    _changed([e]);
    return row;
  }

  /// Done on [e]'s running hold: the time held becomes its row's time,
  /// for the caller to log (`logSet` with the row returned, which starts
  /// the rest). Null when no hold runs on [e], or its row was logged
  /// meanwhile.
  SetRowKey? stopHold(SessionExercise e, {Exercise? exercise}) {
    final run = holds.runOf(e);
    if (run == null) return null;
    final held = holds.stop(e)!;
    if (e.isLogged(run.row)) return null;
    updateDraft(e, seconds: held, exercise: exercise, row: run.row);
    return run.row;
  }

  /// "+ Add weight" on a bodyweight set or a hold: its weight column and
  /// stepper show on this card from now on.
  void showAddedWeight(SessionExercise e) {
    if (e.addedWeightShown) return;
    e.addedWeightShown = true;
    _changed([e]);
  }

  /// Drops [e]'s running hold without logging it.
  void cancelHold(SessionExercise e) {
    holds.cancel(e);
    _changed([e]);
  }

  LogOutcome? _log(SessionExercise e, SetRowKey row, Exercise ex) {
    if (_inFlight.contains(e) || _undoing.contains(e) || e.isLogged(row)) return null;
    final values = rowValues(e, row, exercise: ex);
    final tracking = ex.tracking;
    final error = logRefusal(values, tracking: tracking);
    if (error != null) return LogOutcome._(error: error, saved: Future.value(error));
    // Logged another way (Log without timer, the lock screen), a hold
    // running on this row is dropped: the set logs the row's own time. The
    // row's ✓ stops it first (`logSet`), as Done does, since its TIME cell
    // shows the time held.
    if (holds.isRunning(e, row)) holds.cancel(e);
    // Before the set goes in, so it is exactly what [previewRest] showed.
    final (:decision, :rotation) = _decideWith(e, row, ex);

    final slot = e.slotFor(row.setNumber, side: row.side);
    final pending = pendingRating(e, row);
    final firstSide = row.side != null && !e.sets.any((s) => s.setNumber == row.setNumber);
    final now = clock.now();
    // Logging while paused resumes the workout: the lifter is clearly back.
    final resumed = _timing.resume(now);
    if (resumed) holds.resume(now);
    _timing.touch(now);
    final entry = SetEntry(
      id: _uuid.v4(),
      sessionId: _session.id,
      exerciseId: e.exercise.id,
      actualReps: tracking.usesReps ? values.reps : 0,
      actualWeight: tracking.usesWeight ? values.weightKg : 0,
      durationSeconds: tracking.usesDuration && values.seconds > 0 ? values.seconds : null,
      distanceM: tracking.usesDistance && values.metres > 0 ? values.metres : null,
      setNumber: row.setNumber,
      side: row.side,
      setType: slot.type,
      loggedAt: now,
      occurrence: e.occurrence,
      supersetGroup: e.supersetGroup,
      rpe: pending?.rpe,
      effort: pending?.effort,
    );
    if (e._pendingRating?.row == row) e._pendingRating = null;
    // What the lifter typed over, for [recordCheck]: the row as planned.
    final typedOver = e._edits[row] == null ? null : _seed(e, row, ex, plan: e.progression, withEdit: false);
    final wasFocused = focusedExercise;
    if (wasFocused != null) _focusBefore[entry.id] = (wasFocused, currentRowOf(wasFocused));
    e.sets.add(entry);
    _logOrder[entry.id] = _nextLog++;
    _offerUndo(entry.id, now);
    _rateTargetId = entry.id;
    _recomputePrs(e);
    final records = recordsOf(e, entry.id);
    // With no records too: an exercise's first workout's set is asked about.
    final check = recordCheck(e, entry.id, fromKg: typedOver?.weightKg, fromReps: typedOver?.reps);
    final edit = e._edits.remove(row);
    _inFlight.add(e);
    _advanceFrom(e, row, ex);
    // A superset's round (logging.md §15.4): on to the next member, or at
    // the round's end back to the first with work left.
    if (rotation.rotates) {
      final to = rotation.next ?? _roundStart(e);
      if (to != null) _setFocus(to);
    }
    _reseed(e, ex);
    final focusNow = focusedExercise;
    if (focusNow != null && !identical(focusNow, e)) _reseed(focusNow);
    _changed([e, wasFocused, focusNow]);

    final stored = _insert(entry).whenComplete(() {
      _inFlight.remove(e);
      _pendingSaves.remove(entry.id);
    });
    _pendingSaves[entry.id] = stored;
    // After the insert, which stamps the activity too.
    if (resumed) _saveClock();
    assert(decision.source != RestSource.firstSide || firstSide);
    return LogOutcome._(
      entry: entry,
      decision: decision,
      records: records,
      resumed: resumed,
      recordCheck: check,
      saved: stored.then((ok) {
        if (ok) return null;
        final i = e.sets.indexWhere((s) => s.id == entry.id);
        // Gone already: deleted while it was being written.
        if (i < 0 || _disposed) return tr('Couldn\'t save that set. Please try again.');
        final failed = e.sets.removeAt(i);
        _logOrder.remove(entry.id);
        _focusBefore.remove(entry.id);
        if (_undoableId == entry.id) _undoableId = null;
        if (_rateTargetId == entry.id) _rateTargetId = null;
        _recomputePrs(e);
        final back = (setNumber: failed.setNumber, side: failed.side);
        if (edit != null) e._edits[back] = edit;
        // Back to the set that failed, as it was, unless the lifter has
        // changed the current row since.
        final focused = focusedExercise;
        if (focused == null || !focused.draftDirty) {
          e._current = back;
          _setFocus(e);
        }
        _reseed(e);
        _changed([e, focused]);
        return tr('Couldn\'t save that set. Please try again.');
      }),
    );
  }

  /// After [row] of [e] is logged: the other side of the same set if it is
  /// still to do (single-side sets are done side after side, whichever
  /// came first), else the next row still to do after it, then one before
  /// it, then the first row to do of the exercises that follow. When every
  /// row is done the focus stays, on a new set after the last.
  void _advanceFrom(SessionExercise e, SetRowKey row, Exercise ex) {
    final rows = e.rowKeys(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
    final i = rows.indexOf(row);
    final otherSide = row.side == null
        ? null
        : rows.where((r) => r.setNumber == row.setNumber && r.side != row.side).firstOrNull;
    final next = [?otherSide, ...rows.skip(i + 1), ...rows.take(math.max(i, 0))]
        .where((r) => !e.isLogged(r))
        .firstOrNull;
    if (next != null) {
      e._current = next;
      _setFocus(e);
      return;
    }
    e._current = null;
    final at = exercises.indexOf(e);
    final others = [...exercises.skip(at + 1), ...exercises.take(math.max(at, 0))];
    _setFocus(others.where(_hasPending).firstOrNull ?? e);
  }

  Future<bool> _insert(SetEntry entry) async {
    try {
      await _repo.insertSet(entry);
      hooks.setSaved(_session.id);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Waits for every write under way, so the next one sees their rows.
  /// Both lists are read now, so a write [_track] adds next never waits
  /// for itself.
  Future<void> _settle() => Future.wait([..._pendingSaves.values, ..._writes]);

  /// Runs [write] after the writes under way, and lets [finish] wait for it.
  Future<T> _track<T>(Future<T> Function() write) {
    final run = _settle().then((_) => write());
    _watch(run);
    return run;
  }

  /// Lets [finish] wait for [write], already running.
  void _watch(Future<Object?> write) {
    final done = write.then<void>((_) {}, onError: (_) {});
    _writes.add(done);
    done.whenComplete(() => _writes.remove(done));
  }

  /// Completes once every write under way has (a workout minimised is
  /// read back for Home after this).
  Future<void> get idle => _settle();

  /// The entry logged most recently, and its exercise: what the effort row
  /// rates. Null before the first set.
  ({SessionExercise exercise, SetEntry entry})? get lastLogged {
    ({SessionExercise exercise, SetEntry entry})? best;
    var order = -1;
    for (final e in exercises) {
      for (final s in e.sets) {
        final o = _logOrder[s.id] ?? -1;
        if (best == null || o > order) {
          best = (exercise: e, entry: s);
          order = o;
        }
      }
    }
    return best;
  }

  /// How long after a log the dock's Undo can take it back. Undo is part
  /// of the feedback to a log (H1), not a way through the history: once
  /// this has passed, a set goes by swiping it.
  static const undoWindow = Duration(seconds: 10);

  /// The set the dock's Undo would take back: the one the last Log or ✓
  /// logged, once, for [undoWindow] after it, while it is still the set
  /// logged last and the lifter hasn't moved to another row. Null
  /// otherwise, so a double tap on Undo takes back one set, never a set
  /// logged long ago on another exercise.
  ({SessionExercise exercise, SetEntry entry})? get undoable {
    final id = _undoableId;
    final at = _undoableAt;
    if (id == null || at == null || !clock.now().isBefore(at.add(undoWindow))) return null;
    final last = lastLogged;
    return last != null && last.entry.id == id ? last : null;
  }

  /// When [undoable] runs out; null while there is nothing to undo.
  DateTime? get undoExpiresAt => undoable == null ? null : _undoableAt!.add(undoWindow);

  /// The set the last Log or ✓ logged, however long ago, while it is still
  /// the set logged last and the lifter hasn't moved on to another row
  /// ([undoable] without its [undoWindow]). The effort row rates it while
  /// the rest its log started counts down, so a set rated mid-rest is the
  /// set just done, not the next one.
  ({SessionExercise exercise, SetEntry entry})? get justDone {
    final id = _rateTargetId;
    if (id == null) return null;
    final last = lastLogged;
    return last != null && last.entry.id == id ? last : null;
  }

  void _offerUndo(String entryId, DateTime at) {
    _undoableId = entryId;
    _undoableAt = at;
  }

  /// Takes back the set [undoable] names: the set dock's Undo (H1). A
  /// logged ✓ is not a toggle, so a stray tap can't undo a set; this is the
  /// deliberate way back, right after the log. The row is to do again,
  /// showing the values it was logged with, and the focus returns to where
  /// it was before that log. Its rating goes with it.
  ///
  /// Shown at once; the entry is deleted after any write still running for
  /// it, and nothing logs on that exercise until then. If the delete fails
  /// the set is logged again, as the database has it, and can be undone
  /// again. Null when there is nothing to undo ([undoable]), or while that
  /// exercise's last undo is still being saved.
  UndoneLog? undoLastLog() {
    final last = undoable;
    if (last == null || _undoing.contains(last.exercise)) return null;
    _undoableId = null;
    _rateTargetId = null;
    return _takeBack(last.exercise, last.entry);
  }

  /// Takes back logged set [entryId] of [e], any of them, not only the last
  /// (owner, Dec 2026: a tap on a done set's ✓ undoes it). As [undoLastLog]:
  /// the row is to do again with the values it was logged with. Null when
  /// it isn't logged, or while that exercise's last undo is still saving.
  UndoneLog? unlog(SessionExercise e, String entryId) {
    if (_undoing.contains(e)) return null;
    final entry = e.sets.where((s) => s.id == entryId).firstOrNull;
    if (entry == null) return null;
    return _takeBack(e, entry);
  }

  UndoneLog _takeBack(SessionExercise e, SetEntry entry) {
    if (_undoableId == entry.id) _undoableId = null;
    if (_rateTargetId == entry.id) _rateTargetId = null;
    final row = (setNumber: entry.setNumber, side: entry.side);
    // A rating it gave the other side of its set goes back with it.
    final copy = _mirrored.remove(entry.id);
    final copied = copy == null ? null : e.sets.where((s) => s.id == copy.id).firstOrNull;
    if (copy != null && copied != null && copied.rpe == entry.rpe && copied.effort == entry.effort) {
      unawaited(rateEntry(e, copy.id, rpe: copy.rpe, effort: copy.effort));
    }
    final order = _logOrder.remove(entry.id);
    e.sets.removeWhere((s) => s.id == entry.id);
    _recomputePrs(e);
    // Its values stay on the row, unless the row would show them anyway.
    final shown = rowValues(e, row);
    final keep = shown.reps != entry.actualReps ||
        (shown.weightKg - entry.actualWeight).abs() > 1e-9 ||
        shown.seconds != (entry.durationSeconds ?? 0) ||
        (shown.metres - (entry.distanceM ?? 0)).abs() > 1e-9;
    final editBefore = e._edits[row];
    final ratingBefore = e._pendingRating;
    // Its rating comes back as the row's pick, as its values do.
    if (entry.rpe != null || entry.effort != null) {
      e._pendingRating = (row: row, rpe: entry.rpe, effort: entry.effort);
    }
    if (keep) {
      e._edits[row] = (
        reps: entry.actualReps,
        weightKg: entry.actualWeight,
        seconds: entry.durationSeconds ?? 0,
        metres: entry.distanceM ?? 0,
        // As it was logged, its weight too: the rating that moved it may be gone.
        weightByHand: true,
      );
    }

    final focusedBefore = focusedExercise;
    final (backTo, backRow) = _focusBefore.remove(entry.id) ?? (e, row);
    if (exercises.contains(backTo) && !backTo.isLogged(backRow)) {
      backTo._current = backRow;
      _setFocus(backTo);
    } else {
      e._current = row;
      _setFocus(e);
    }
    // Its pick after the log is stale once the focus is elsewhere.
    if (!identical(focusedExercise, e)) e._current = null;
    _reseed(e);
    final now = focusedExercise;
    if (now != null && !identical(now, e)) _reseed(now);
    _changed([e, focusedBefore, now]);

    _undoing.add(e);
    final saved = _track(() => _repo.deleteSets([entry.id], const [])).then<String?>(
      (_) => null,
      onError: (Object _) {
        if (_disposed) return tr('Couldn\'t undo that set.');
        // Logged again, as the database has it. Nothing was logged on it
        // meanwhile ([_undoing]), so its row is free, unless the rows moved
        // (one swiped away): then it stays out rather than take another's.
        if (e.isLogged(row) || row.setNumber > e.rowCount + 1) {
          return tr('Couldn\'t undo that set. Please try again.');
        }
        e.sets.add(entry);
        _logOrder[entry.id] = order ?? _nextLog++;
        _offerUndo(entry.id, clock.now());
        _recomputePrs(e);
        if (editBefore == null) {
          e._edits.remove(row);
        } else {
          e._edits[row] = editBefore;
        }
        e._pendingRating = ratingBefore;
        _reseed(e);
        _changed([e]);
        return tr('Couldn\'t undo that set. Please try again.');
      },
    ).whenComplete(() => _undoing.remove(e));
    return UndoneLog._(exercise: e, entry: entry, saved: saved);
  }

  /// The rating picked for [row] of [e] before it is logged, or null. A
  /// single-side set's second side with no pick of its own takes the
  /// rating its first side was logged with (F242): lifters feel one effort
  /// for the set, so "pick, Log, Log" rates both sides, as the lock
  /// screen's Complete set logs both.
  ({double? rpe, Effort? effort})? pendingRating(SessionExercise e, SetRowKey row) {
    final r = e._pendingRating;
    if (r != null && r.row == row) return r.rpe == null && r.effort == null ? null : (rpe: r.rpe, effort: r.effort);
    final first = _otherSide(e, row);
    return first == null || (first.rpe == null && first.effort == null)
        ? null
        : (rpe: first.rpe, effort: first.effort);
  }

  /// Picks the rating [row] of [e] is logged with (the effort row before
  /// Log): [rpe], or [effort] for the simple scale; both null clears it. A
  /// second side cleared stays cleared, rather than take its first side's
  /// rating ([pendingRating]).
  void ratePending(SessionExercise e, SetRowKey row, {double? rpe, Effort? effort}) {
    assert(rpe == null || effort == null, 'A set is rated with RPE or effort, not both');
    final cleared = rpe == null && effort == null;
    e._pendingRating = cleared && _otherSide(e, row) == null ? null : (row: row, rpe: rpe, effort: effort);
    _changed([e]);
  }

  /// The other side of [row]'s set, logged; null for a row with no side.
  SetEntry? _otherSide(SessionExercise e, SetRowKey row) {
    final side = row.side;
    if (side == null) return null;
    return e.entryFor((setNumber: row.setNumber, side: side == Side.left ? Side.right : Side.left));
  }

  /// The logged other side of [entry]'s set when it follows [entry]'s
  /// rating ([rateSet]): unrated, or rated as [entry] is now.
  SetEntry? _followerOf(SessionExercise e, SetEntry entry) {
    final other = _otherSide(e, (setNumber: entry.setNumber, side: entry.side));
    if (other == null) return null;
    final unrated = other.rpe == null && other.effort == null;
    return unrated || (other.rpe == entry.rpe && other.effort == entry.effort) ? other : null;
  }

  /// Whether the effort row's rating of [row] of [e] rates both sides of
  /// its set (F242), so it says "set 1, both sides": a pick for a first
  /// side, which its second side takes when logged ([pendingRating]); a
  /// logged side whose other side follows it ([rateSet]), or is still to
  /// do with no pick of its own.
  bool ratesBothSides(SessionExercise e, SetRowKey row) {
    final side = row.side;
    if (side == null) return false;
    final other = (setNumber: row.setNumber, side: side == Side.left ? Side.right : Side.left);
    final entry = e.entryFor(row);
    if (entry == null) return !e.isLogged(other);
    if (e.isLogged(other)) return _followerOf(e, entry) != null;
    return e._pendingRating?.row != other;
  }

  /// The effort row's rating of a logged set ([rateEntry]), which rates the
  /// set (F242): a single-side set's other side, logged, follows while it
  /// is unrated or still has the rating this side had, so one tap rates
  /// both and a change or a clear moves both; a side rated on its own keeps
  /// its rating. A second side still to do takes it when logged
  /// ([pendingRating]). The keypad's rate sheet names one side, and rates
  /// only it.
  Future<String?> rateSet(SessionExercise e, String entryId, {double? rpe, Effort? effort}) async {
    final entry = e.sets.where((s) => s.id == entryId).firstOrNull;
    final other = entry == null ? null : _followerOf(e, entry);
    if (other != null) _mirrored.putIfAbsent(entryId, () => (id: other.id, rpe: other.rpe, effort: other.effort));
    final errors = await Future.wait([
      rateEntry(e, entryId, rpe: rpe, effort: effort),
      if (other != null) rateEntry(e, other.id, rpe: rpe, effort: effort),
    ]);
    return errors.nonNulls.firstOrNull;
  }

  /// Rates the newest entry of [e] (the set just logged) with [rpe], or
  /// clears its rating when null; [effort] rates it Easy/Good/Hard instead.
  /// While [e] is finding its weight (calibration, §4.8), the rating moves
  /// the next sets: Easy one step up, Good the same, Hard the same (a step
  /// down if the set fell short of its reps). See [rateEntry].
  Future<String?> rateLastSet(SessionExercise e, double? rpe, {Effort? effort}) {
    if (e.sets.isEmpty) return Future.value(tr('Log a set first.'));
    var newest = e.sets.last;
    for (final s in e.sets) {
      if ((_logOrder[s.id] ?? -1) > (_logOrder[newest.id] ?? -1)) newest = s;
    }
    return rateEntry(e, newest.id, rpe: rpe, effort: effort);
  }

  /// Rates entry [entryId] of [e] with [rpe] (1–10, the RPE and RIR scales)
  /// or [effort] (the simple scale), or clears its rating when both are
  /// null. The two never coexist. Updates the screen first and, if the
  /// write fails, goes back to the stored rating. If that set is still being
  /// inserted, waits for it, so the rating isn't written to a row that
  /// doesn't exist yet. Returns an error message, or null. A rating that a
  /// newer one has replaced reports nothing: the newer one decides what
  /// shows.
  Future<String?> rateEntry(SessionExercise e, String entryId, {double? rpe, Effort? effort}) async {
    assert(rpe == null || effort == null, 'A set is rated with RPE or effort, not both');
    if (rpe != null && (rpe < 1 || rpe > 10)) return tr('RPE must be 1–10.');
    final before = e.sets.where((s) => s.id == entryId).firstOrNull;
    if (before == null) return tr('Log a set first.');
    // The first rating of an entry finds the stored value on screen: the
    // insert wrote it (or the database had it, for a resumed workout).
    _storedRating.putIfAbsent(entryId, () => (before.rpe, before.effort));
    final version = _ratingVersions[entryId] = (_ratingVersions[entryId] ?? 0) + 1;
    _replace(e, entryId, (s) => s.copyWith(rpe: () => rpe, effort: () => effort));
    // A first workout finding its weight: the next sets follow the rating
    // (§4.8), unless the lifter has set a weight by hand.
    _reseed(e);
    _changed([e]);

    // A failed insert rolls the set back and reports it already.
    if (!await (_pendingSaves[entryId] ?? Future.value(true))) return null;
    final rated = e.sets.where((s) => s.id == entryId).firstOrNull;
    if (rated == null) return null; // deleted meanwhile
    try {
      await _repo.updateSet(rated.copyWith(rpe: () => rpe, effort: () => effort));
      _storedRating[entryId] = (rpe, effort);
      return null;
    } catch (_) {
      if (_ratingVersions[entryId] != version) return null;
      final (storedRpe, storedEffort) = _storedRating[entryId]!;
      _replace(e, entryId, (s) => s.copyWith(rpe: () => storedRpe, effort: () => storedEffort));
      _reseed(e);
      _changed([e]);
      return effort == null && rpe != null
          ? tr('Couldn\'t save the RPE. Please try again.')
          : tr('Couldn\'t save the rating. Please try again.');
    }
  }

  /// Swaps the entry [id] of [e] for [change] of it, if it's still there.
  void _replace(SessionExercise e, String id, SetEntry Function(SetEntry) change) {
    final i = e.sets.indexWhere((s) => s.id == id);
    if (i >= 0) e.sets[i] = change(e.sets[i]);
  }

  /// Corrects a logged entry's reps, weight (kg), time (s) and/or distance
  /// (m), checked as its exercise logs them ([logRefusal]). Shown at once;
  /// put back if the write fails. Returns an error message, or null.
  Future<String?> correctSet(SessionExercise e, String entryId,
      {int? reps, double? weightKg, int? seconds, double? metres}) async {
    final before = e.sets.where((s) => s.id == entryId).firstOrNull;
    if (before == null) return null;
    final ex = exerciseOf(e);
    final checked = DraftSeed(
      reps: reps ?? before.actualReps,
      weightKg: weightKg ?? before.actualWeight,
      seconds: seconds ?? before.durationSeconds ?? 0,
      metres: metres ?? before.distanceM ?? 0,
      source: PrefillSource.userEdit,
    );
    // A set logged before its exercise's tracking changed is checked by
    // what it holds.
    final tracking = before.actualReps > 0 && !ex.tracking.usesReps
        ? ExerciseTracking.weightReps
        : before.actualReps == 0 && ex.tracking.usesReps
            ? ((before.distanceM ?? 0) > 0 ? ExerciseTracking.cardio : ExerciseTracking.duration)
            : ex.tracking;
    final error = logRefusal(checked, tracking: tracking);
    if (error != null) return error;
    _replace(
        e,
        entryId,
        (s) => s.copyWith(
              actualReps: reps,
              actualWeight: weightKg,
              durationSeconds: seconds == null ? null : () => seconds > 0 ? seconds : null,
              distanceM: metres == null ? null : () => metres > 0 ? metres : null,
            ));
    _recomputePrs(e);
    _reseed(e);
    _changed([e]);
    try {
      await _track(() async {
        final now = e.sets.where((s) => s.id == entryId).firstOrNull;
        if (now != null) await _repo.updateSet(now);
      });
      return null;
    } catch (_) {
      _replace(
          e,
          entryId,
          (s) => s.copyWith(
                actualReps: before.actualReps,
                actualWeight: before.actualWeight,
                durationSeconds: () => before.durationSeconds,
                distanceM: () => before.distanceM,
              ));
      _recomputePrs(e);
      _reseed(e);
      _changed([e]);
      return tr('Couldn\'t save that change. Please try again.');
    }
  }

  /// Changes row [setNumber] of [e] to [type]: the plan for a row not
  /// logged yet, and the entries (both sides) of a logged one. Labels and
  /// prefill follow at once; a failed write puts the old type back.
  /// Returns an error message, or null.
  Future<String?> setSetType(SessionExercise e, int setNumber, SetType type) async {
    if (setNumber < 1 || setNumber > e.rowCount) return null;
    e._padPlan();
    final oldPlan = e.plan[setNumber - 1];
    final logged = [for (final s in e.sets) if (s.setNumber == setNumber) s];
    e.plan[setNumber - 1] = type;
    e._planIsFallback = false;
    for (final s in logged) {
      _replace(e, s.id, (x) => x.copyWith(setType: type));
    }
    _recomputePrs(e);
    _reseed(e);
    _changed([e]);
    _saveLayout();
    if (logged.isEmpty) return null;
    try {
      await _track(() async {
        for (final s in logged) {
          final now = e.sets.where((x) => x.id == s.id).firstOrNull;
          if (now != null) await _repo.updateSet(now);
        }
      });
      return null;
    } catch (_) {
      final i = _rowIndexOf(e, logged.first.id);
      if (i != null && i <= e.plan.length) e.plan[i - 1] = oldPlan;
      for (final s in logged) {
        _replace(e, s.id, (x) => x.copyWith(setType: s.setType));
      }
      _recomputePrs(e);
      _reseed(e);
      _changed([e]);
      _saveLayout();
      return tr('Couldn\'t change the set type. Please try again.');
    }
  }

  /// The set number entry [id] has now (rows above it may have gone).
  int? _rowIndexOf(SessionExercise e, String id) =>
      e.sets.where((s) => s.id == id).firstOrNull?.setNumber;

  /// Takes row [setNumber] out of [e]'s table at once: both sides of a
  /// logged set, or a row not logged yet. Later rows move up so numbers stay
  /// 1..n. Pass the result to [restoreSet] to undo. Null when there is no
  /// such row.
  RemovedSet? removeSet(SessionExercise e, int setNumber) {
    // The rows move up: a hold on this card is dropped rather than moved.
    holds.cancel(e);
    if (setNumber < 1 || setNumber > e.rowCount) return null;
    e.rowToken(setNumber);
    final removed = [for (final s in e.sets) if (s.setNumber == setNumber) s];
    final plannedType = setNumber <= e.plan.length ? e.plan.removeAt(setNumber - 1) : null;
    final token = e._rowTokens.removeAt(setNumber - 1);
    final edits = {
      for (final entry in e._edits.entries)
        if (entry.key.setNumber == setNumber) entry.key.side: entry.value,
    };
    _shiftRows(e, from: setNumber + 1, by: -1, dropRow: setNumber);
    final logOrder = <String, int>{};
    for (final s in removed) {
      final order = _logOrder.remove(s.id);
      if (order != null) logOrder[s.id] = order;
      _focusBefore.remove(s.id);
    }
    e._planIsFallback = false;
    _recomputePrs(e);
    _reseed(e);
    _changed([e]);
    _saveLayout();

    final renumbered = [for (final s in e.sets) if (s.setNumber >= setNumber) s];
    final ids = [for (final s in removed) s.id];
    late final RemovedSet result;
    final saved = _track(() => _repo.deleteSets(ids, _current(e, renumbered))).then<String?>(
      (_) => null,
      onError: (Object _) {
        _reinsert(result);
        return tr('Couldn\'t delete that set. Please try again.');
      },
    );
    result = RemovedSet._(
      exercise: e,
      setNumber: setNumber,
      entries: removed,
      plannedType: plannedType,
      token: token,
      edits: edits,
      logOrder: logOrder,
      saved: saved,
    );
    return result;
  }

  /// Deletes a whole set (both sides of a single-side set), or a row not
  /// logged yet, and renumbers the later sets so numbers stay 1..n.
  Future<void> deleteSet(SessionExercise e, int setNumber) async {
    await removeSet(e, setNumber)?.saved;
  }

  /// Puts back a set [removeSet] took out (Undo), at its old place. Returns
  /// an error message, or null (also when its exercise went for good first).
  Future<String?> restoreSet(RemovedSet removed) async {
    final e = removed.exercise;
    if (_closed || _disposed || !exercises.contains(e)) return tr('The workout has closed.');
    // Undo before the delete was written: wait, so the rows go back after.
    if (await removed.saved != null) return null; // already back
    int? n;
    var back = const <String>{};
    try {
      await _track(() async {
        // Its exercise taken out since, for good (its removal made real
        // while this waited for its delete, [commitRemoval]): nothing to put
        // it back in, so nothing is written, and nothing to say.
        if (!exercises.contains(e) && !_removals.any((r) => identical(r.exercise, e))) return;
        // Its ids before it shows again: when its delete reached the
        // account before the Undo (a sync ran between, or is running: this
        // waits for it), final there, it comes back under new ids, and
        // shows under them, so a correction, rating or delete of it reaches
        // its row. Finishing waits for all of it.
        final entries = await _repo.restoreIds(removed.entries);
        final at = _reinsert(removed, entries);
        n = at;
        back = {for (final s in entries) s.id};
        final restored = [for (final s in e.sets) if (s.setNumber >= at) s];
        final write = _repo.putBackSets(
          [for (final s in restored) if (back.contains(s.id)) s],
          [for (final s in restored) if (!back.contains(s.id)) s],
        );
        // A rating waits for its row, as for a set still being logged.
        final stored = write.then((_) => true, onError: (Object _) => false);
        for (final id in back) {
          _pendingSaves[id] = stored;
        }
        try {
          await write;
        } finally {
          for (final id in back) {
            _pendingSaves.remove(id);
          }
        }
      });
      return null;
    } catch (_) {
      final i = n;
      if (i == null) return tr('Couldn\'t put that set back. Please try again.'); // never shown
      // Take it back out, as the database has it.
      e.sets.removeWhere((s) => back.contains(s.id));
      if (removed.plannedType != null && i <= e.plan.length) e.plan.removeAt(i - 1);
      if (i <= e._rowTokens.length) e._rowTokens.removeAt(i - 1);
      _shiftRows(e, from: i + 1, by: -1, dropRow: i);
      _recomputePrs(e);
      _reseed(e);
      _changed([e]);
      _saveLayout();
      return tr('Couldn\'t put that set back. Please try again.');
    }
  }

  /// The in-memory part of [restoreSet], also used when a delete fails.
  /// Returns the set number it went back to: its old one, or the end of
  /// the table if rows above it have gone since. [named] has its entries
  /// under the ids they go back with ([SessionRepository.restoreIds]).
  int _reinsert(RemovedSet r, [List<SetEntry>? named]) {
    final e = r.exercise;
    final n = math.min(r.setNumber, e.rowCount + 1);
    _shiftRows(e, from: n, by: 1);
    if (r.plannedType != null) {
      e._padPlan();
      e.plan.insert(math.min(n - 1, e.plan.length), r.plannedType!);
    }
    if (r.token != null) {
      while (e._rowTokens.length < n - 1) {
        e._rowTokens.add(Object());
      }
      e._rowTokens.insert(n - 1, r.token!);
    }
    for (final entry in r.edits.entries) {
      e._edits[(setNumber: n, side: entry.key)] = entry.value;
    }
    for (final (i, s) in r.entries.indexed) {
      final back = named?[i] ?? s;
      e.sets.add(back.copyWith(setNumber: n));
      // Its place in the order it was logged: a set put back is not the
      // set logged last, so the effort row and Undo stay on that one.
      _logOrder[back.id] = r.logOrder[s.id] ?? _nextLog++;
      // Back under a new id: what named it names it still.
      if (back.id != s.id) {
        if (_storedRating.remove(s.id) case final rating?) _storedRating[back.id] = rating;
        if (_undoableId == s.id) _undoableId = back.id;
        if (_rateTargetId == s.id) _rateTargetId = back.id;
      }
    }
    _recomputePrs(e);
    _reseed(e);
    _changed([e]);
    _saveLayout();
    return n;
  }

  /// Moves rows from set number [from] on by [by] (entries, values set on
  /// them, and the picked row). [dropRow]'s values and pick go.
  void _shiftRows(SessionExercise e, {required int from, required int by, int? dropRow}) {
    e.sets.removeWhere((s) => s.setNumber == dropRow);
    for (var i = 0; i < e.sets.length; i++) {
      final s = e.sets[i];
      if (s.setNumber >= from) e.sets[i] = s.copyWith(setNumber: s.setNumber + by);
    }
    final edits = Map.of(e._edits);
    e._edits.clear();
    for (final entry in edits.entries) {
      final k = entry.key;
      if (k.setNumber == dropRow) continue;
      e._edits[k.setNumber >= from ? (setNumber: k.setNumber + by, side: k.side) : k] = entry.value;
    }
    final picked = e._current;
    if (picked != null) {
      e._current = picked.setNumber == dropRow
          ? null
          : picked.setNumber >= from
              ? (setNumber: picked.setNumber + by, side: picked.side)
              : picked;
    }
  }

  /// [entries] as [e] has them now: renumbered since, or gone.
  static List<SetEntry> _current(SessionExercise e, List<SetEntry> entries) => [
        for (final s in entries) ?e.sets.where((x) => x.id == s.id).firstOrNull,
      ];

  // ---- Notes (H12, H13) ---------------------------------------------------

  /// The workout's own notes, for this one workout ("Add workout note" at
  /// the bottom of the list); null without any. An exercise's sticky note is
  /// the exercise's, not this.
  String? get notes => _notes;

  /// Saves [text] as the workout's notes (trimmed; blank clears them).
  /// Shown at once; if the write fails the notes go back to what they were
  /// and the message says so. A workout reopened later has them: they are
  /// in its row. Returns an error message, or null.
  Future<String?> setNotes(String? text) async {
    if (_closed) return null;
    final notes = SessionRepository.cleanNotes(text);
    if (notes == _notes) return null;
    final before = _notes;
    _notes = notes;
    _changed(const []);
    try {
      await _track(() => _repo.updateNotes(_session.id, notes));
      return null;
    } catch (_) {
      // Unless newer notes have taken their place meanwhile.
      if (_notes == notes && !_disposed) {
        _notes = before;
        _changed(const []);
      }
      return tr('Couldn\'t save the note. Please try again.');
    }
  }

  // ---- The clock (honest duration, P3 item 6) ------------------------------

  /// Whether the lifter has paused the workout.
  bool get isPaused => _timing.isPaused;

  /// When the workout started.
  DateTime get startedAt => _timing.start;

  /// Working-out time so far: paused time and time away excluded
  /// ([SessionClock]).
  int get activeSeconds => _timing.activeSeconds(clock.now());

  /// Paused time so far, the open pause and time away included.
  int get pausedSecondsNow => _timing.pausedSecondsAt(clock.now());

  /// How long the open pause has lasted; 0 while running.
  int get openPauseSeconds => _timing.openPauseSeconds(clock.now());

  /// When the working-out clock read zero: the start, moved on by the
  /// paused time already over. The clock is the time since then, less the
  /// open pause, so a face that counts by itself (the iOS Live Activity)
  /// counts up from here and stands still at [pausedAt].
  DateTime get activeSince => _timing.start.add(Duration(seconds: _timing.pausedSeconds));

  /// When the open pause began; null while the workout runs.
  DateTime? get pausedAt => _timing.pausedAt;

  /// When the first set still logged was: the start can't move past it.
  DateTime? get _firstLoggedAt {
    DateTime? first;
    for (final e in exercises) {
      for (final s in e.sets) {
        final at = s.loggedAt;
        if (at != null && (first == null || at.isBefore(first))) first = at;
      }
    }
    return first;
  }

  /// Saves the clock as it is now. Each write holds the whole state, so a
  /// failed one is put right by the next; the screen goes on with what it
  /// shows meanwhile.
  void _saveClock() {
    final t = _timing;
    final pausedAt = t.pausedAt;
    final pausedSeconds = t.pausedSeconds;
    final lastActiveAt = t.lastActiveAt;
    unawaited(_track(() => _repo.updateClock(
          _session.id,
          pausedAt: pausedAt,
          pausedSeconds: pausedSeconds,
          lastActiveAt: lastActiveAt,
        )).catchError((Object err) => debugPrint('Couldn\'t save the workout clock: $err')));
  }

  /// Pauses the workout: its clock stops until [resumeFromPause], or until
  /// the next set is logged. Does nothing when already paused or closed.
  void pause() {
    final now = clock.now();
    if (_closed || !_timing.pause(now)) return;
    holds.pause(now);
    _saveClock();
    _changed(const []);
  }

  /// Ends the pause: the paused time stays out of the workout's length.
  /// Does nothing when not paused.
  void resumeFromPause() {
    final now = clock.now();
    if (_closed || !_timing.resume(now)) return;
    holds.resume(now);
    _saveClock();
    _changed(const []);
  }

  /// The app is being left mid-workout (`paused` or `hidden`): marks the
  /// workout active now, so the time away can be told apart when it comes
  /// back ([excludeTimeAway]). Safe to call twice.
  void touch() {
    if (_closed) return;
    final now = clock.now();
    _timing.touch(now);
    // At once, not after the writes under way: the app may be suspended
    // any moment now.
    _watch(_repo
        .touchSession(_session.id, now)
        .catchError((Object err) => debugPrint('Couldn\'t mark the workout active: $err')));
  }

  /// The app is back (or the workout was reopened from Home): if more than
  /// [SessionClock.awayLimit] has passed since anything happened, that whole
  /// gap is left out of the workout's length, and returned so the screen
  /// can say so. Null when there was no such gap, or while paused (the pause
  /// already leaves the time out).
  Duration? excludeTimeAway() {
    if (_closed) return null;
    final gap = _timing.excludeAway(clock.now());
    if (gap == Duration.zero) return null;
    _saveClock();
    _changed(const []);
    return gap;
  }

  /// The longest ago a workout can have started.
  static const maxLength = Duration(hours: 24);

  /// Moves the start of the workout to [start] (the timer was started late,
  /// or early). Returns a message instead when [start] is in the future,
  /// after the first set or an open pause, or more than [maxLength] ago,
  /// or when the write fails (the start is then put back).
  Future<String?> changeStart(DateTime start) async {
    if (_closed) return null;
    final now = clock.now();
    if (start.isAfter(now)) return tr('The start can\'t be in the future.');
    final first = _firstLoggedAt;
    if (first != null && start.isAfter(first)) return tr('The start can\'t be after your first set.');
    final pausedAt = _timing.pausedAt;
    if (pausedAt != null && start.isAfter(pausedAt)) {
      return tr('The start can\'t be after the pause began.');
    }
    if (now.difference(start) > maxLength) return tr('The start must be within the last 24 hours.');
    final t = _timing;
    final (startBefore, pausedBefore, activeBefore) = (t.start, t.pausedSeconds, t.lastActiveAt);
    t.moveStart(start);
    final pausedSeconds = t.pausedSeconds;
    _changed(const []);
    try {
      await _track(() => _repo.updateStart(_session.id, start, pausedSeconds: pausedSeconds));
      return null;
    } catch (_) {
      t
        ..start = startBefore
        ..pausedSeconds = pausedBefore
        ..lastActiveAt = activeBefore;
      _changed(const []);
      return tr('Couldn\'t change the start. Please try again.');
    }
  }

  /// Saves the duration and marks the workout finished. A session with no
  /// sets is discarded instead. Returns true if a session was saved. Throws
  /// if the write fails; the workout then stays open, so it can be retried.
  ///
  /// The duration is the active time ([activeSeconds]): pauses and time
  /// away are left out, so a workout finished the morning after is as long
  /// as it was, not 20 hours. Finishing while paused ends the pause first,
  /// so the paused time stays out.
  ///
  /// Rows logged out of order leave gaps where a row was never logged;
  /// once saved, the sets are numbered 1..n again (if that write fails the
  /// gaps stay, which only shows in History's numbering).
  ///
  /// A past workout ([loggedFor]) is moved to its day as it is saved, at
  /// the time of day it was started, its sets with it (as History's "Change
  /// date" does), in the same write: if it fails, nothing is saved, this
  /// throws and the workout stays open, so Finish can be tried again. Its
  /// length is [lengthSeconds] when given (how long the lifter says it
  /// took, [estimatedLength] offered), else the time spent logging it; its
  /// time of day [startTime] when given (when the lifter says it started,
  /// F59), still never ending after now.
  ///
  /// Cards that aren't a routine item's (added, freeform) are put on the
  /// first cards their exercise has free, in workout order, in that write
  /// too ([SessionExercise.occurrence]): one added while a card taken out
  /// still had its Undo, or the second of two once the first was removed,
  /// is saved as the card it now is, so PREVIOUS, Repeat and the change set
  /// read it as that. A routine item's card keeps the item's.
  Future<bool> finish({int? lengthSeconds, ({int hour, int minute})? startTime}) async {
    if (_closed) return false;
    holds.cancelAll();
    // A set still being written decides whether there is anything to save.
    await _settle();
    // An exercise taken out, its Undo still up: its sets aren't saved.
    await commitRemovals();
    if (!hasEntries) {
      await _repo.deleteSession(_session.id);
      _closed = true;
      _clearLayout();
      _clearRests();
      return false;
    }
    final now = clock.now();
    final paused = _timing.pausedSecondsAt(now);
    final day = loggedFor;
    final active = day != null && lengthSeconds != null
        ? lengthSeconds.clamp(0, maxLength.inSeconds)
        : _timing.activeSeconds(now);
    final cards = _closedGaps();
    final at = startTime;
    await _repo.finishSession(
      _session.id,
      active,
      now,
      pausedSeconds: paused,
      start: day == null
          ? null
          : movedSessionStart(
              session.copyWith(
                  durationSeconds: active,
                  date: at == null ? null : DateTime(day.year, day.month, day.day, at.hour, at.minute)),
              day,
              now: now),
      occurrences: {
        for (final MapEntry(key: e, value: occurrence) in cards.entries)
          for (final s in e.sets) s.id: occurrence,
      },
    );
    for (final MapEntry(key: e, value: occurrence) in cards.entries) {
      e._occurrence = occurrence;
      for (var i = 0; i < e.sets.length; i++) {
        e.sets[i] = e.sets[i].copyWith(occurrence: occurrence);
      }
    }
    _timing.finish(now);
    _closed = true;
    _clearLayout();
    _clearRests();
    final renumbered = <SetEntry>[];
    for (final e in exercises) {
      final groups = e.groups;
      for (var i = 0; i < groups.length; i++) {
        for (final s in groups[i]) {
          if (s.setNumber != i + 1) renumbered.add(s.copyWith(setNumber: i + 1));
        }
      }
    }
    if (renumbered.isNotEmpty) {
      try {
        await _repo.deleteSets(const [], renumbered);
      } catch (err) {
        debugPrint('Couldn\'t renumber the saved sets: $err');
      }
    }
    // The supersets as they ended, numbered 0, 1, 2… in card order
    // (`set_entries.superset_group` within its workout, logging.md §15.1):
    // what History's bracket, the export, Repeat and "Save as routine" read.
    final groups = Supersets.compact(_groups);
    final regrouped = <String, int?>{
      for (final (i, e) in exercises.indexed)
        for (final s in e.sets)
          if (_groupsUnsure || s.supersetGroup != groups[i]) s.id: groups[i],
    };
    if (regrouped.isNotEmpty) {
      try {
        await _repo.updateSupersetGroups(regrouped);
      } catch (err) {
        debugPrint('Couldn\'t write the saved sets\' supersets: $err');
      }
    }
    // Another phone's sets of this workout (sync) numbered with these.
    await hooks.finished(_session.id);
    return true;
  }

  /// The cards [finish] moves, and the card each goes to: those that
  /// aren't a routine item's (no target, not standing in for one) close up
  /// onto the first cards of their exercise that no routine item's card
  /// has, those with sets to save first, each keeping its order (two
  /// dragged past each other keep their cards). Only those that move.
  Map<SessionExercise, int> _closedGaps() {
    bool free(SessionExercise e) => e.target == null && e.replaces == null;
    final used = <CardKey>{
      for (final e in exercises)
        if (!free(e)) e.card,
    };
    final out = <SessionExercise, int>{};
    int empty(SessionExercise e) => e.sets.isEmpty ? 1 : 0;
    final byOccurrence = [
      for (final e in exercises)
        if (free(e)) e,
    ]..sort((a, b) {
        final bySets = empty(a).compareTo(empty(b));
        return bySets != 0 ? bySets : a.occurrence.compareTo(b.occurrence);
      });
    for (final e in byOccurrence) {
      var k = 0;
      while (!used.add((exerciseId: e.exercise.id, occurrence: k))) {
        k++;
      }
      if (k != e.occurrence) out[e] = k;
    }
    return out;
  }

  /// Deletes the workout and its sets. Throws if the write fails.
  Future<void> discard() async {
    if (_closed) return;
    holds.cancelAll();
    await _settle();
    // Their sets go with the workout's.
    _removals.clear();
    await _repo.deleteSession(_session.id);
    _closed = true;
    _clearLayout();
    _clearRests();
  }

  /// The workout is over: its tables no longer need keeping.
  void _clearLayout() {
    final layouts = _layouts;
    if (layouts == null) return;
    unawaited(layouts
        .clear(_session.id)
        .catchError((Object err) => debugPrint('Couldn\'t clear the workout\'s tables: $err')));
  }

  @override
  void dispose() {
    _disposed = true;
    holds.dispose();
    super.dispose();
  }
}
