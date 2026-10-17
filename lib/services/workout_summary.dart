import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import 'pr_service.dart';
import 'routine_change_set.dart' show PlannedExercise, SessionPlan;
import 'stats/volume_rules.dart';
import 'stats_service.dart';

/// Lab 2's weighted score for a routine workout (roadmap P3 item 7): each
/// planned exercise counts by its target sets, and an exercise can't count
/// for more than its own plan.
///
///   r_i = min(done_i / target_i, 1)
///   score = round(100 × Σ target_i · r_i / Σ target_i)
///
/// done_i is the working sets done ([SetType.countsTowardTarget], a
/// single-side set once both sides are logged) on the item's card (its
/// exercise and which card of it, [SessionPlan.itemCards]: the card the
/// workout kept for it, else its place in routine order, so a routine with
/// Bench Press twice scores each Bench item on its own card), or on
/// one switched in for it ("Replace exercise", roadmap §4.9). Exercises
/// added mid-workout count toward the totals, not the score. Freeform
/// workouts have none.
class WorkoutScore {
  const WorkoutScore({required this.score, required this.planned, required this.done});

  /// 0–100.
  final int score;

  /// Σ target_i: the working sets the routine planned.
  final int planned;

  /// Σ min(done_i, target_i): planned sets done, extras not counted.
  final int done;

  /// The score of [sets] against [items]; null when nothing was planned
  /// (a freeform workout, or a routine with no exercises left). With the
  /// workout's tables ([plan]), the sets of an exercise switched in for an
  /// item count for that item ([SessionPlan.cardsFor]).
  static WorkoutScore? of(List<RoutineExercise> items, Iterable<SetEntry> sets, {SessionPlan? plan}) {
    final done = doneWorkingSets(sets);
    // Each item's own card: the one the workout kept for it, else its
    // place in routine order (SessionPlan.itemCards).
    final own = SessionPlan.itemCards(items, plan);
    var planned = 0;
    var weighted = 0.0;
    var counted = 0;
    // A card's sets count once, for the first item that has it.
    final left = Map.of(done);
    for (final item in items) {
      final target = item.targetSets;
      if (target <= 0) continue;
      var used = 0;
      for (final card in {?own[item.id], ...?plan?.cardsFor(item.id)}) {
        final d = left[card] ?? 0;
        final take = d < target - used ? d : target - used;
        left[card] = d - take;
        used += take;
      }
      final r = used / target; // = min(done_i / target_i, 1)
      planned += target;
      weighted += target * r;
      counted += used;
    }
    if (planned == 0) return null;
    return WorkoutScore(score: (100 * weighted / planned).round(), planned: planned, done: counted);
  }

  /// Working sets done per card ([CardKey]): a set counts once
  /// ([SetType.countsTowardTarget]), and a single-side set only once both
  /// its sides are logged. Each card numbers its sets from 1.
  static Map<CardKey, int> doneWorkingSets(Iterable<SetEntry> sets) {
    final groups = <(CardKey, int), List<SetEntry>>{};
    for (final s in sets) {
      groups.putIfAbsent((s.card, s.setNumber), () => []).add(s);
    }
    final done = <CardKey, int>{};
    for (final MapEntry(key: (card, _), value: g) in groups.entries) {
      if (!g.first.setType.countsTowardTarget || !isDone(g)) continue;
      done[card] = (done[card] ?? 0) + 1;
    }
    return done;
  }

  /// Whether a set (its entries) is complete: two-sided, or both sides.
  static bool isDone(List<SetEntry> group) =>
      group.any((s) => s.side == null) || group.map((s) => s.side).toSet().length == 2;
}

/// One exercise's best record of the workout: the one the summary names.
class ExerciseRecord {
  const ExerciseRecord({required this.exerciseId, required this.hit, required this.others, this.hits = const []});

  final String exerciseId;

  /// The headline record to name ([PrKind] order: e1RM, weight, set
  /// volume, reps), at its best value of the day.
  final PrHit hit;

  /// How many other headline kinds the exercise broke today.
  final int others;

  /// Every headline kind it broke today, at its best value of the day and
  /// against its best before the workout: what its tile opens (F261).
  final List<PrHit> hits;

  /// [hits] (or [hit] alone) in the order they are named
  /// (`PrService.toName`): a Beginner's ([estimates] off) the estimate last
  /// (F262).
  List<PrHit> named({required bool estimates}) => PrService.toName(hits.isEmpty ? [hit] : hits, estimates: estimates);
}

/// What the workout summary shows, worked out once from the stores
/// (HistoryStore's sessions and sets, RoutineStore's items) when it opens.
/// No controller is kept: the workout screen is gone by then.
class WorkoutSummary {
  const WorkoutSummary({
    required this.session,
    required this.score,
    required this.sets,
    required this.volume,
    required this.previousVolume,
    required this.workoutNumber,
    required this.records,
    this.plusSets = const [],
  });

  final WorkoutSession session;

  /// Null for freeform workouts: no score, no band.
  final WorkoutScore? score;

  /// Sets done, warm-ups excluded ([StatsService.setCount]).
  final int sets;

  /// Volume (kg), warm-ups excluded, by the app's [VolumeRules] (the
  /// workout's own running total, History's and Home's for it).
  final double volume;

  /// The volume of the last workout of the same routine before this one,
  /// by the same rules on its own day; null for freeform workouts or a
  /// routine's first.
  final double? previousVolume;

  /// This is the lifter's n-th finished workout.
  final int workoutNumber;

  /// At most one per exercise, in the order the exercises were done.
  final List<ExerciseRecord> records;

  /// Its set plans' "+" sets, against the routine's last workout (F252):
  /// like [records], what this workout did, not a nudge.
  final List<PlusSetResult> plusSets;

  bool get isFreeform => session.routineId == null;

  /// Volume against the last time, as a whole percentage (+4, −3); null
  /// when there is nothing to compare with.
  int? get volumeChangePercent {
    final before = previousVolume;
    if (before == null || before <= 0) return null;
    return ((volume - before) / before * 100).round();
  }

  /// Builds the summary of [session] ([sets] are its sets) against
  /// [items] (its routine's, empty for freeform) and the rest of the
  /// history ([history], [setsBySession]: finished workouts). [plan] is the
  /// workout's tables at the finish, when the workout screen handed them
  /// over: an exercise switched in for an item counts for it. Volume counts
  /// by [rules] (logging.md §17: bodyweight work at the body weight of
  /// each workout's day, per-dumbbell weights twice), reps × weight
  /// without them.
  static WorkoutSummary build({
    required WorkoutSession session,
    required List<SetEntry> sets,
    required List<RoutineExercise> items,
    required List<WorkoutSession> history,
    required Map<String, List<SetEntry>> setsBySession,
    SessionPlan? plan,
    VolumeRules rules = VolumeRules.plain,
    bool Function(String exerciseId)? isAssisted,
  }) {
    bool counts(WorkoutSession s) => s.isFinished && !s.isDeleted && s.id != session.id;
    final before = [
      for (final s in history)
        if (counts(s) && !s.date.isAfter(session.date)) s,
    ];

    WorkoutSession? lastOfRoutine;
    if (session.routineId != null) {
      for (final s in before) {
        if (s.routineId != session.routineId) continue;
        if (lastOfRoutine == null || s.date.isAfter(lastOfRoutine.date)) lastOfRoutine = s;
      }
    }

    return WorkoutSummary(
      session: session,
      score: session.routineId == null ? null : WorkoutScore.of(items, sets, plan: plan),
      sets: StatsService.setCount(sets),
      volume: StatsService.totalVolume(sets, rules: rules, on: session.date),
      previousVolume: lastOfRoutine == null
          ? null
          : StatsService.totalVolume(setsBySession[lastOfRoutine.id] ?? const [],
              rules: rules, on: lastOfRoutine.date),
      workoutNumber: before.length + (session.isFinished && !session.isDeleted ? 1 : 0),
      records: recordsOf(session, sets, before, setsBySession, isAssisted: isAssisted, calibrated: {
        for (final e in plan?.exercises ?? const <PlannedExercise>[])
          if (e.calibrated) e.exerciseId,
      }),
      plusSets: session.routineId == null
          ? const []
          : PlusSetResult.ofWorkout(items, sets, setsBySession[lastOfRoutine?.id] ?? const []),
    );
  }

  /// The workout's personal records, one per exercise (the same rules as
  /// in the workout and in Trends, [PrRecords]): its sets replayed in the
  /// order they were logged on the records of the workouts [before] it.
  /// The exercises that were [calibrated] (finding their weight) set their
  /// baseline and break none, as in the workout (F266).
  static List<ExerciseRecord> recordsOf(
    WorkoutSession session,
    List<SetEntry> sets,
    List<WorkoutSession> before,
    Map<String, List<SetEntry>> setsBySession, {
    bool Function(String exerciseId)? isAssisted,
    Set<String> calibrated = const {},
  }) =>
      recordsAndEntries(session, sets, before, setsBySession, isAssisted: isAssisted, calibrated: calibrated)
          .records;

  /// [recordsOf], and the ids of the entries that broke a headline record:
  /// the sets History's workout marks with the medal, as the workout's own
  /// table does (`ActiveSessionController.prEntryIds`; rep maxes stay
  /// quiet).
  static ({List<ExerciseRecord> records, Set<String> entryIds}) recordsAndEntries(
    WorkoutSession session,
    List<SetEntry> sets,
    List<WorkoutSession> before,
    Map<String, List<SetEntry>> setsBySession, {
    bool Function(String exerciseId)? isAssisted,
    Set<String> calibrated = const {},
  }) {
    final entryIds = <String>{};
    final ids = {for (final s in sets) s.exerciseId};
    final baseline = PrBaseline.fromHistory(
      sessions: before,
      setsBySession: setsBySession,
      exerciseIds: ids,
    );
    DateTime at(SetEntry s) => s.loggedAt ?? session.date;
    final ordered = [...sets]
      ..sort((a, b) {
        final byTime = at(a).compareTo(at(b));
        return byTime != 0 ? byTime : a.setNumber.compareTo(b.setNumber);
      });
    final books = <String, PrRecords>{};
    // The best hit of each headline kind, per exercise.
    final best = <String, Map<PrKind, PrHit>>{};
    final order = <String>[];
    for (final s in ordered) {
      final book = books.putIfAbsent(
          s.exerciseId, () => baseline.forExercise(s.exerciseId)?.copy() ?? PrRecords());
      for (final hit in book.record(s, at(s), assisted: isAssisted?.call(s.exerciseId) ?? false)) {
        if (!hit.kind.headline || calibrated.contains(s.exerciseId)) continue;
        entryIds.add(s.id);
        final kinds = best.putIfAbsent(s.exerciseId, () {
          order.add(s.exerciseId);
          return {};
        });
        final old = kinds[hit.kind];
        if (old == null || hit.value > old.value) {
          kinds[hit.kind] = PrHit(hit.kind, value: hit.value, previous: old?.previous ?? hit.previous);
        }
      }
    }
    final records = [
      for (final id in order)
        () {
          final kinds = best[id]!;
          final top = PrService.headline(kinds.values)!;
          return ExerciseRecord(exerciseId: id, hit: top, others: kinds.length - 1, hits: [...kinds.values]);
        }(),
    ];
    return (records: records, entryIds: entryIds);
  }

  /// How many records each finished workout of [sessions] set, by id: one
  /// per exercise in which a set broke a headline record, as its summary's
  /// [records] and Trends' count them (`StatsService.personalRecords`).
  /// One replay of the whole history, oldest first, for History's tiles.
  static Map<String, int> recordCounts({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    bool Function(String exerciseId)? isAssisted,
  }) {
    final chronological = [
      for (final s in sessions)
        if (s.isFinished && !s.isDeleted) s,
    ]..sort((a, b) => a.date.compareTo(b.date));
    final books = <String, PrRecords>{};
    final counts = <String, int>{};
    for (final s in chronological) {
      DateTime at(SetEntry e) => e.loggedAt ?? s.date;
      final sets = [
        for (final e in setsBySession[s.id] ?? const <SetEntry>[])
          if (PrRecords.counts(e)) e,
      ]..sort((a, b) {
          final byTime = at(a).compareTo(at(b));
          return byTime != 0 ? byTime : a.setNumber.compareTo(b.setNumber);
        });
      final broke = <String>{};
      for (final e in sets) {
        final hits = books
            .putIfAbsent(e.exerciseId, PrRecords.new)
            .record(e, at(e), assisted: isAssisted?.call(e.exerciseId) ?? false);
        if (hits.any((h) => h.kind.headline)) broke.add(e.exerciseId);
      }
      if (broke.isNotEmpty) counts[s.id] = broke.length;
    }
    return counts;
  }
}
