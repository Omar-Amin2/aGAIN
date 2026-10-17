import 'dart:math' as math;

import '../db/repositories/session_repository.dart';
import '../models/exercise.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import 'previous_performance.dart';

/// A set as records keep it: its load (kg), its reps and the day it was
/// done.
typedef PrSet = ({double weightKg, int reps, DateTime date});

/// The kinds of personal record, in the order they are named when one set
/// sets several: the first is the one the toast shows. Without estimated
/// maxes (a Beginner's) the estimate goes last ([PrService.toName]).
enum PrKind {
  /// Best estimated one-rep max (Epley), from sets of 1–12 reps.
  e1rm,

  /// Heaviest weight, at any reps.
  weight,

  /// Most weight × reps in one set.
  setVolume,

  /// Most reps in a set with no added weight: bodyweight work, and any
  /// assisted set (less assistance isn't counted, hevy-reference §2.14).
  reps,

  /// The longest distance in one set: a run (logging.md §14.7).
  distance,

  /// The longest time in one set: a hold, or a run.
  duration,

  /// Heaviest weight for at least r reps, r = 1–20 (the rep-max or "Set
  /// records" table).
  repMax;

  /// Headline records get the medal in the SET cell and the toast (H6).
  /// Rep maxes are kept quietly: otherwise nearly every new rep count would
  /// fire one, and the reward would stop meaning anything.
  bool get headline => this != repMax;
}

/// A record one set broke.
class PrHit {
  const PrHit(this.kind, {required this.value, required this.previous, this.reps});

  final PrKind kind;

  /// The new best: kilograms, reps for [PrKind.reps], meters for
  /// [PrKind.distance], seconds for [PrKind.duration].
  final double value;

  /// The best before this set, in the same unit. Every kind needs one: a
  /// first value is a baseline, not a record.
  final double previous;

  /// For [PrKind.repMax], the r of the row it beat; null otherwise.
  final int? reps;

  @override
  String toString() => 'PrHit(${kind.name} $previous → $value${reps == null ? '' : ' at $reps+'})';
}

/// The rules every personal record follows, in the workout and in Trends
/// (roadmap P3 item 5):
///
/// - Only sets that count for PRs ([SetType.countsForPr]: working and
///   failure sets) are measured or measured against.
/// - An exercise's first workout is its baseline, not PRs
///   ([PrRecords.forWorkout], F266); each kind also needs a best of its own
///   to beat.
/// - Weights compare with [epsilonKg], since a 225 lb entry isn't a round
///   number of kilograms.
/// - Single-side sets are measured per side ([PrRecords.evaluate]), so the
///   weaker side can set its own records.
class PrService {
  PrService._();

  /// Two weights this close are the same weight.
  static const epsilonKg = 0.01;

  /// Estimated maxes come from sets of at most this many reps; beyond it
  /// Epley overestimates.
  static const e1rmMaxReps = 12;

  /// The rep-max table runs from 1 to this many reps.
  static const repMaxLimit = 20;

  /// Epley's estimate. A single rep is its own 1RM.
  static double epley(double weight, int reps) {
    if (reps <= 0 || weight <= 0) return 0;
    if (reps == 1) return weight;
    return weight * (1 + reps / 30);
  }

  /// [hits] in the order they are named: [PrKind]'s, or with [estimates]
  /// off (`Feature.strengthCharts`, off for Beginners: they see no
  /// estimated maxes, decisions.md:9321) the estimated 1RM last, so a toast
  /// leads with "Heaviest weight · 62.5 kg", a number that was on the bar
  /// (F262). The toast, its announcement, the summary and the records
  /// sheet all name them in this order.
  static List<PrHit> toName(Iterable<PrHit> hits, {required bool estimates}) {
    int rank(PrKind k) => !estimates && k == PrKind.e1rm ? PrKind.values.length : k.index;
    return [...hits]..sort((a, b) => rank(a.kind).compareTo(rank(b.kind)));
  }

  /// The headline record of [hits] to name first (in [PrKind] order), or
  /// null when there is none.
  static PrHit? headline(Iterable<PrHit> hits) {
    PrHit? best;
    for (final h in hits) {
      if (h.kind.headline && (best == null || h.kind.index < best.kind.index)) best = h;
    }
    return best;
  }
}

/// A set plan's "+" set as logged (5/3/1's "5+", P8), with the same set
/// the last time the routine was done (in 5/3/1, last cycle's week): what
/// the workout says after it and the summary lists (F252). Records keep
/// rep maxes quietly, and a "+" set short of its reps counts as done like
/// any other, so this is where a beaten or missed "+" set is told. It only
/// reports: no rule moves a set-plan item (decisions.md 8835-8836).
class PlusSetResult {
  const PlusSetResult({
    required this.exerciseId,
    required this.planned,
    required this.done,
    this.last,
    this.trainingMax = false,
  });

  final String exerciseId;

  /// The plan's reps for it: the fewest.
  final int planned;

  final SetEntry done;

  /// The same set the last time the routine was done; null the first time.
  final SetEntry? last;

  /// Whether the plan's loads are shares of a training max (5/3/1): one
  /// short of its reps keeps the training max (`TrainingMaxRaise`'s missed
  /// reps).
  final bool trainingMax;

  /// Fewer reps than the plan asks.
  bool get short => done.actualReps < planned;

  /// [last] at today's weight: the reps alone tell them apart.
  bool get sameWeight => last != null && (last!.actualWeight - done.actualWeight).abs() <= PrService.epsilonKg;

  /// [done], working set [slot] of [target], when its plan makes that set
  /// a "+" set; null otherwise. [previous] is counted only as a workout of
  /// the routine ([PreviousSession.fromRoutine]): another routine's is
  /// another plan's.
  static PlusSetResult? of(RoutineExercise? target, SetSlot slot, SetEntry done, PreviousSession? previous) {
    final plan = target?.setPlan;
    final planned = slot.setClass == SetClass.work ? plan?.forSet(slot.ordinal) : null;
    if (plan == null || planned == null || !planned.amrap || done.actualReps <= 0) return null;
    return PlusSetResult(
      exerciseId: done.exerciseId,
      planned: planned.reps,
      done: done,
      last: previous != null && previous.fromRoutine
          ? previous.slot(SetClass.work, slot.ordinal, side: slot.side)
          : null,
      trainingMax: plan.usesTrainingMax,
    );
  }

  /// The "+" sets of a workout of [items]' routine ([sets]), in [items]'
  /// order, against [lastSets], the routine's workout before it. Each is
  /// its card's k-th working set (warm-ups don't move it), on its own card,
  /// as `TrainingMaxRaise` finds them.
  static List<PlusSetResult> ofWorkout(List<RoutineExercise> items, List<SetEntry> sets, List<SetEntry> lastSets) {
    final occurrences = RoutineExercise.occurrences(items);
    List<SetEntry> card(List<SetEntry> from, RoutineExercise item) => [
          for (final e in from)
            if (e.exerciseId == item.exerciseId && e.occurrence == (occurrences[item.id] ?? 0)) e,
        ];
    return [
      for (final item in items)
        if (item.setPlan case final plan?)
          for (final (k, planned) in plan.sets.indexed)
            if (planned.amrap)
              if (entryAt(card(sets, item), SetClass.work, k + 1) case final done? when done.actualReps > 0)
                PlusSetResult(
                  exerciseId: item.exerciseId,
                  planned: planned.reps,
                  done: done,
                  last: entryAt(card(lastSets, item), SetClass.work, k + 1),
                  trainingMax: plan.usesTrainingMax,
                ),
    ];
  }
}

/// One exercise's bests, kept per side. Build it from history, then
/// [record] each new set in the order it was done: each returns the
/// records it broke.
class PrRecords {
  PrRecords() : _baseline = false;

  PrRecords._(Map<Side?, _Bests> bySide) : _baseline = false {
    bySide.forEach((side, b) => _bySide[side] = b.copy());
  }

  PrRecords._first() : _baseline = true;

  /// The book a workout's sets are [record]ed on, in the order they were
  /// done: a copy of [before], the exercise's bests from the workouts before
  /// it (null when it has none). An exercise's first workout is its
  /// baseline (F266, the owner's rule): with nothing before it, its sets
  /// set the bests and break no records, however they compare with each
  /// other, so a first workout's steps up (a calibration's, chosen by the
  /// app) aren't cheered. They are bests all the same, for the next
  /// workout to beat. The workout, its summary, History and Trends all
  /// replay this way, so they agree (decisions.md:9597-9598).
  factory PrRecords.forWorkout(PrRecords? before) =>
      before == null || before.isEmpty ? PrRecords._first() : before.copy();

  final Map<Side?, _Bests> _bySide = {};

  /// Its sets are an exercise's first workout ([PrRecords.forWorkout]).
  final bool _baseline;

  /// Whether [s] can hold or break a record: reps, or a time or a distance
  /// (a hold, a run).
  static bool counts(SetEntry s) => s.setType.countsForPr && s.hasMetric && s.actualWeight >= 0;

  /// Whether [s] is timed rather than counted (no reps).
  static bool _timed(SetEntry s) => s.actualReps <= 0;

  /// Sets recorded so far.
  int get length => _bySide.values.fold(0, (n, b) => n + b.count + b.timedCount);
  bool get isEmpty => length == 0;

  /// A copy, so today's sets can be replayed on top of a frozen baseline.
  PrRecords copy() => PrRecords._(_bySide);

  /// Adds [s], done on [date], to the bests (sets that don't count are
  /// ignored).
  void add(SetEntry s, DateTime date) {
    if (!counts(s)) return;
    if (_timed(s)) {
      addTimed(s.side, seconds: s.durationSeconds ?? 0, metres: s.distanceM ?? 0);
      return;
    }
    addSet(s.side, (weightKg: s.actualWeight, reps: s.actualReps, date: date));
  }

  /// Adds [count] timed sets on [side] whose best are [seconds] and
  /// [metres] (history read grouped, `SessionRepository.setBestsFor`).
  void addTimed(Side? side, {int seconds = 0, double metres = 0, int count = 1}) {
    if ((seconds <= 0 && metres <= 0) || count <= 0) return;
    _bySide.putIfAbsent(side, _Bests.new).addTimed(seconds, metres, count: count);
  }

  /// Adds [count] sets of [set] on [side]: history read grouped by load
  /// and reps (`SessionRepository.setBestsFor`), with its first [date].
  void addSet(Side? side, PrSet set, {int count = 1}) {
    if (set.reps <= 0 || set.weightKg < 0 || count <= 0) return;
    _bySide.putIfAbsent(side, _Bests.new).add(set, count: count);
  }

  /// The bests a set on [side] is measured against: that side's sets and
  /// two-sided ones (logged before the exercise was single-side). A
  /// two-sided set is measured against every set.
  _Bests _against(Side? side) {
    final parts = [
      for (final MapEntry(:key, :value) in _bySide.entries)
        if (side == null || key == null || key == side) value,
    ];
    if (parts.length == 1) return parts.single;
    return _Bests.merged(parts);
  }

  /// The records [s] would break, without adding it. None for a set that
  /// doesn't count, or when nothing on its side came before it (a
  /// baseline).
  ///
  /// A timed set (a hold, a run) is measured by its time and distance
  /// against timed sets only. An [assisted] set's record is its reps,
  /// whatever the assistance (hevy-reference §2.14).
  List<PrHit> evaluate(SetEntry s, {bool assisted = false}) {
    if (!counts(s)) return const [];
    final b = _against(s.side);
    if (_timed(s)) {
      if (b.timedCount == 0) return const [];
      final metres = s.distanceM ?? 0;
      final seconds = s.durationSeconds ?? 0;
      return [
        if (metres > 0 && b.metres > 0 && metres > b.metres + 0.5)
          PrHit(PrKind.distance, value: metres, previous: b.metres),
        if (seconds > 0 && b.seconds > 0 && seconds > b.seconds)
          PrHit(PrKind.duration, value: seconds.toDouble(), previous: b.seconds.toDouble()),
      ];
    }
    if (b.count == 0) return const [];
    const eps = PrService.epsilonKg;
    final w = s.actualWeight;
    final r = s.actualReps;
    // No added weight: bodyweight work, where reps are the record; and an
    // assisted set, whose weight is the help it had.
    if (w <= eps || assisted) {
      if (b.maxReps == 0) return const [];
      final most = b.maxReps;
      return r > most ? [PrHit(PrKind.reps, value: r.toDouble(), previous: most.toDouble())] : const [];
    }
    final hits = <PrHit>[];
    // ε scales with what multiplies the weight, so the same load within ε
    // is never a record of any kind.
    if (r <= PrService.e1rmMaxReps) {
      final best = b.e1rm;
      final e = PrService.epley(w, r);
      if (best > 0 && e > best + eps * (1 + r / 30)) hits.add(PrHit(PrKind.e1rm, value: e, previous: best));
    }
    final heaviest = b.weight;
    if (heaviest > eps && w > heaviest + eps) {
      hits.add(PrHit(PrKind.weight, value: w, previous: heaviest));
    }
    final volume = b.setVolume;
    if (volume > 0 && w * r > volume + eps * r) {
      hits.add(PrHit(PrKind.setVolume, value: w * r, previous: volume));
    }
    // The most reps (up to 20) with a best to beat. Bests never go up with
    // reps, so if this one isn't beaten, no row below it is.
    for (var rr = math.min(r, PrService.repMaxLimit); rr >= 1; rr--) {
      final best = b.repMax(rr);
      if (best == null) continue;
      if (w > best.weightKg + eps) {
        hits.add(PrHit(PrKind.repMax, value: w, previous: best.weightKg, reps: rr));
      }
      break;
    }
    return hits;
  }

  /// [evaluate]s [s], then [add]s it. None on a first workout's book
  /// ([PrRecords.forWorkout]).
  List<PrHit> record(SetEntry s, DateTime date, {bool assisted = false}) {
    final hits = _baseline ? const <PrHit>[] : evaluate(s, assisted: assisted);
    add(s, date);
    return hits;
  }

  /// The longest time held or run on [side]; 0 when none.
  int longestSeconds({Side? side}) => _against(side).seconds;

  /// The longest distance on [side], in meters; 0 when none.
  double longestMetres({Side? side}) => _against(side).metres;

  /// The heaviest set of at least [minReps] reps (its rep max), on [side]
  /// as [evaluate] counts sides: more reps break a tie, then the earlier
  /// day. Null when there is none.
  PrSet? repMax(int minReps, {Side? side}) => _against(side).repMax(math.max(1, minReps));

  /// The heaviest weight recorded on [side]; 0 when none.
  double heaviest({Side? side}) => _against(side).weight;

  /// The best estimated 1RM (1–12 reps) recorded on [side]; 0 when none.
  double bestE1rm({Side? side}) => _against(side).e1rm;
}

/// The bests of one side of one exercise. Everything derives from the
/// heaviest set at each exact rep count, so the bests are compact (a few
/// dozen entries after years of training) and order-free: built from
/// history in any order, they come out the same.
class _Bests {
  _Bests();

  _Bests.merged(Iterable<_Bests> parts) {
    for (final p in parts) {
      count += p.count;
      timedCount += p.timedCount;
      seconds = math.max(seconds, p.seconds);
      metres = math.max(metres, p.metres);
      p.heaviestAt.forEach((_, s) => _keep(s));
    }
  }

  /// Sets with reps.
  int count = 0;

  /// Timed sets (no reps), and their longest time and distance.
  int timedCount = 0;
  int seconds = 0;
  double metres = 0;

  void addTimed(int seconds, double metres, {int count = 1}) {
    timedCount += count;
    this.seconds = math.max(this.seconds, seconds);
    this.metres = math.max(this.metres, metres);
  }

  /// The heaviest set at each exact rep count; the earlier one on a tie.
  final Map<int, PrSet> heaviestAt = {};

  _Bests copy() => _Bests.merged([this]);

  void add(PrSet s, {int count = 1}) {
    this.count += count;
    _keep(s);
  }

  void _keep(PrSet s) {
    const eps = PrService.epsilonKg;
    final old = heaviestAt[s.reps];
    if (old == null ||
        s.weightKg > old.weightKg + eps ||
        ((s.weightKg - old.weightKg).abs() <= eps && s.date.isBefore(old.date))) {
      heaviestAt[s.reps] = s;
    }
  }

  double get weight => heaviestAt.values.fold(0.0, (m, s) => math.max(m, s.weightKg));

  double get e1rm {
    var best = 0.0;
    heaviestAt.forEach((reps, s) {
      if (reps <= PrService.e1rmMaxReps && s.weightKg > PrService.epsilonKg) {
        best = math.max(best, PrService.epley(s.weightKg, reps));
      }
    });
    return best;
  }

  double get setVolume {
    var best = 0.0;
    heaviestAt.forEach((reps, s) => best = math.max(best, s.weightKg * reps));
    return best;
  }

  int get maxReps => heaviestAt.keys.fold(0, math.max);

  PrSet? repMax(int minReps) {
    const eps = PrService.epsilonKg;
    PrSet? best;
    heaviestAt.forEach((reps, s) {
      if (reps < minReps) return;
      final b = best;
      final better = b == null ||
          s.weightKg > b.weightKg + eps ||
          ((s.weightKg - b.weightKg).abs() <= eps &&
              (s.reps > b.reps || (s.reps == b.reps && s.date.isBefore(b.date))));
      if (better) best = s;
    });
    return best;
  }
}

/// Every exercise's records from finished workouts, by exercise id: what
/// a workout measures its sets against. It is frozen when the workout
/// starts; today's sets are replayed on top of it ([PrRecords.copy]).
class PrBaseline {
  const PrBaseline._(this._byExercise, {this.available = true});

  factory PrBaseline(Map<String, PrRecords> byExercise) => PrBaseline._(Map.unmodifiable(byExercise));

  /// Indexes [setsBySession] of the finished [sessions] (each set dated by
  /// its workout), for [exerciseIds], or every exercise when null.
  factory PrBaseline.fromHistory({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    Set<String>? exerciseIds,
  }) {
    final byExercise = <String, PrRecords>{};
    for (final session in sessions) {
      if (!session.isFinished || session.isDeleted) continue;
      for (final s in setsBySession[session.id] ?? const <SetEntry>[]) {
        if (exerciseIds != null && !exerciseIds.contains(s.exerciseId)) continue;
        if (!PrRecords.counts(s)) continue;
        byExercise.putIfAbsent(s.exerciseId, PrRecords.new).add(s, session.date);
      }
    }
    return PrBaseline(byExercise);
  }

  /// No history: every exercise starts from a baseline.
  static const empty = PrBaseline._({});

  /// The records couldn't be read. Nothing is measured against them, so no
  /// set is called a record, for a lifter with years of history as for one
  /// in a first workout.
  static const unavailable = PrBaseline._({}, available: false);

  final Map<String, PrRecords> _byExercise;

  /// False for [unavailable]: what each exercise has done is unknown, not
  /// nothing.
  final bool available;

  /// [exerciseId]'s records; null when it has none (or they are
  /// [unavailable]).
  PrRecords? forExercise(String exerciseId) => _byExercise[exerciseId];

  Set<String> get exerciseIds => _byExercise.keys.toSet();

  /// Reads the records of [exerciseIds] from the database: finished,
  /// non-deleted workouts only, grouped there by side, load and reps so
  /// years of history come back as a few dozen rows per exercise. With
  /// [until] (a past workout's date), only workouts dated then or before.
  static Future<PrBaseline> load(SessionRepository repo, {required Set<String> exerciseIds, DateTime? until}) async {
    if (exerciseIds.isEmpty) return empty;
    final rows = await repo.setBestsFor(exerciseIds, until: until, types: {
      for (final t in SetType.values)
        if (t.countsForPr) t,
    });
    final byExercise = <String, PrRecords>{};
    for (final MapEntry(key: id, value: bests) in rows.entries) {
      final records = byExercise[id] = PrRecords();
      for (final b in bests) {
        if (b.reps <= 0) {
          records.addTimed(b.side, seconds: b.maxSeconds ?? 0, metres: b.maxMetres ?? 0, count: b.count);
        } else {
          records.addSet(b.side, (weightKg: b.weightKg, reps: b.reps, date: b.firstDone), count: b.count);
        }
      }
    }
    return PrBaseline(byExercise);
  }
}
