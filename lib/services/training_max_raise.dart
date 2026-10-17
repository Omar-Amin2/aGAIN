import '../l10n/l10n.dart';
import '../models/exercise.dart';
import '../models/muscle.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../models/set_type.dart';
import '../utils/units.dart';
import 'previous_performance.dart';
import 'stats_service.dart';

/// Pro's periodized blocks: the training max raised after a cycle (5/3/1's
/// four lifts, or any program whose loads are shares of a training max).
/// Wendler's rule: about 2.5 kg (5 lb) on an upper-body lift and 5 kg
/// (10 lb) on a lower-body one, unless a "+" set of the cycle missed its
/// reps, in which case the training max stays (F254: it was the last "+"
/// set only, which for 5/3/1 is W3's 1+, never missed). The free program's text says the
/// same and the builder's line still changes it by hand (decisions.md,
/// "P8": "An automatic raise belongs to Pro's periodized blocks").
abstract final class TrainingMaxRaise {
  /// The highest share of the training max a deload set asks.
  static const deloadTopPercent = 60.0;

  /// Muscles that make a lift lower body.
  static const _lower = {
    MuscleBucket.quads,
    MuscleBucket.hamstrings,
    MuscleBucket.glutes,
    MuscleBucket.lowerBack,
    MuscleBucket.legsUnspecified,
    MuscleBucket.calves,
    MuscleBucket.hips,
  };

  /// Whether [exercise] is lower body: the muscle it works most is a leg,
  /// hip or lower-back muscle (a deadlift is).
  static bool isLower(Exercise? exercise) {
    final shares = StatsService.hardSetShares(exercise);
    if (shares.isEmpty) return false;
    final top = shares.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    return _lower.contains(top);
  }

  /// One raise in kg: 2.5 or 5 kg, or 5 or 10 lb in kg.
  static double stepKg(bool lower, WeightUnit unit) =>
      unit == WeightUnit.kg ? (lower ? 5 : 2.5) : unit.toKg(lower ? 10 : 5);

  /// A program's "How it progresses" ([text]; 5/3/1's "about {0} upper,
  /// {1} lower") with one raise in [unit], so a lifter in pounds reads 5 lb
  /// and 10 lb, not kilograms (F253).
  static String progressIn(String text, WeightUnit unit) =>
      tr(text, [unit.format(stepKg(false, unit)), unit.format(stepKg(true, unit))]);

  /// The lifts of [routines] (one program's days) with a training max, each
  /// with its next one and its "+" sets since [since] (the last raise, or
  /// when the program started; every session when null). A lift with a "+"
  /// set that missed its reps keeps its training max.
  static List<RaiseLift> propose({
    required List<Routine> routines,
    required List<RoutineExercise> Function(String routineId) itemsFor,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required Exercise? Function(String id) findExercise,
    required WeightUnit unit,
    DateTime? since,
  }) {
    // Each lift's training max, the highest when the days differ.
    final current = <String, double>{};
    for (final r in routines) {
      for (final i in itemsFor(r.id)) {
        final tm = i.trainingMaxKg;
        if (!(i.setPlan?.usesTrainingMax ?? false) || tm == null || tm <= 0) continue;
        if (tm > (current[i.exerciseId] ?? 0)) current[i.exerciseId] = tm;
      }
    }
    final byId = {for (final r in routines) r.id: r};
    final cycle = [
      for (final s in sessions)
        if (!s.isDeleted && byId.containsKey(s.routineId) && (since == null || s.date.isAfter(since))) s,
    ]..sort((a, b) => a.date.compareTo(b.date));

    // The lift's logged "+" sets in the cycle, oldest first: each found as
    // its card's k-th working set (warm-ups added at the top move the set
    // numbers, not the working sets), on its own card (a second card of
    // the lift, FSL or BBB, doesn't stand in).
    List<PlusSet> plusSets(String exerciseId) => [
          for (final s in cycle)
            for (final item in itemsFor(s.routineId!))
              if (item.exerciseId == exerciseId && item.setPlan != null)
                for (final (k, planned) in item.setPlan!.sets.indexed)
                  if (planned.amrap)
                    if (entryAt([
                      for (final e in setsBySession[s.id] ?? const <SetEntry>[])
                        if (e.exerciseId == exerciseId &&
                            e.occurrence == (RoutineExercise.occurrences(itemsFor(s.routineId!))[item.id] ?? 0))
                          e,
                    ], SetClass.work, k + 1)
                        case final e? when e.setType.countsForPr)
                      PlusSet(planned: planned.reps, done: e.actualReps),
        ];

    return [
      for (final MapEntry(key: id, value: tm) in current.entries)
        () {
          final plus = plusSets(id);
          final short = plus.any((p) => p.short);
          final step = stepKg(isLower(findExercise(id)), unit);
          return RaiseLift(
              exerciseId: id,
              currentKg: tm,
              nextKg: short ? tm : tm + step,
              missedReps: short,
              stepKg: step,
              plusSets: plus);
        }(),
    ];
  }

  /// The days of [routines] that are deload days: every lift with a
  /// training max at [deloadTopPercent] or less.
  static List<Routine> deloadDays(List<Routine> routines, List<RoutineExercise> Function(String) itemsFor) => [
        for (final r in routines)
          if (itemsFor(r.id).where((i) => i.setPlan?.usesTrainingMax ?? false).toList() case final planned
              when planned.isNotEmpty &&
                  planned.every((i) => i.setPlan!.sets.every((p) => (p.percent ?? 0) <= deloadTopPercent)))
            r,
      ];

  /// Whether the cycle is done: every deload day was done after [since]
  /// (the last raise, or when the program started).
  static bool cycleDone({
    required List<Routine> routines,
    required List<RoutineExercise> Function(String routineId) itemsFor,
    required List<WorkoutSession> sessions,
    required DateTime since,
  }) {
    final deload = deloadDays(routines, itemsFor);
    if (deload.isEmpty) return false;
    final done = {
      for (final s in sessions)
        if (!s.isDeleted && s.date.isAfter(since)) s.routineId,
    };
    return deload.every((r) => done.contains(r.id));
  }

  /// The workout that ended the latest cycle after [since] (the last raise,
  /// or when the program started), or null while none has ([cycleDone]).
  /// Cycles follow one another: each ends with the workout that does the
  /// last of the deload days not done since the one before ended. So a
  /// lifter who never raises their maxes ends a cycle once a deload week,
  /// not on every deload day after the first cycle (F253: [cycleDone] stays
  /// true from then on).
  static WorkoutSession? lastCycleEnd({
    required List<Routine> routines,
    required List<RoutineExercise> Function(String routineId) itemsFor,
    required List<WorkoutSession> sessions,
    required DateTime since,
  }) {
    final deload = {for (final r in deloadDays(routines, itemsFor)) r.id};
    if (deload.isEmpty) return null;
    final ordered = [
      for (final s in sessions)
        if (!s.isDeleted && s.date.isAfter(since) && deload.contains(s.routineId)) s,
    ]..sort((a, b) => a.date.compareTo(b.date));
    WorkoutSession? end;
    final done = <String>{};
    for (final s in ordered) {
      done.add(s.routineId!);
      if (done.length < deload.length) continue;
      end = s;
      done.clear();
    }
    return end;
  }

  /// [routines]' items with the training maxes of [lifts] (by exercise):
  /// what to save for each routine that changes.
  static Map<Routine, List<RoutineExercise>> apply({
    required List<Routine> routines,
    required List<RoutineExercise> Function(String routineId) itemsFor,
    required Map<String, double> lifts,
  }) {
    final out = <Routine, List<RoutineExercise>>{};
    for (final r in routines) {
      var changed = false;
      final items = <RoutineExercise>[];
      for (final i in itemsFor(r.id)) {
        final kg = (i.setPlan?.usesTrainingMax ?? false) ? lifts[i.exerciseId] : null;
        if (kg != null && kg != i.trainingMaxKg) {
          changed = true;
          items.add(i.copyWith(trainingMaxKg: () => kg));
        } else {
          items.add(i);
        }
      }
      if (changed) out[r] = items;
    }
    return out;
  }
}

/// A "+" set of the cycle: its planned reps (the fewest) and the reps done.
class PlusSet {
  const PlusSet({required this.planned, required this.done});
  final int planned;
  final int done;
  bool get short => done < planned;

  @override
  bool operator ==(Object other) => other is PlusSet && other.planned == planned && other.done == done;

  @override
  int get hashCode => Object.hash(planned, done);

  @override
  String toString() => '$planned+: $done';
}

/// A lift's training max now and next ([TrainingMaxRaise.propose]).
class RaiseLift {
  const RaiseLift({
    required this.exerciseId,
    required this.currentKg,
    required this.nextKg,
    required this.missedReps,
    required this.stepKg,
    this.plusSets = const [],
  });
  final String exerciseId;
  final double currentKg;
  final double nextKg;

  /// A "+" set of the cycle fell short, so [nextKg] is [currentKg].
  final bool missedReps;

  /// One step up or down in the sheet: the raise for this lift.
  final double stepKg;

  /// The cycle's "+" sets, oldest first: what decides the raise, shown
  /// under it.
  final List<PlusSet> plusSets;

  RaiseLift withNext(double kg) => RaiseLift(
      exerciseId: exerciseId,
      currentKg: currentKg,
      nextKg: kg,
      missedReps: missedReps,
      stepKg: stepKg,
      plusSets: plusSets);
}
