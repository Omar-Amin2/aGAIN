import '../l10n/l10n.dart';
import '../models/exercise.dart';
import '../models/muscle.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../utils/units.dart';
import 'stats_service.dart';

/// Pro's periodized blocks: the training max raised after a cycle (5/3/1's
/// four lifts, or any program whose loads are shares of a training max).
/// Wendler's rule: about 2.5 kg (5 lb) on an upper-body lift and 5 kg
/// (10 lb) on a lower-body one, unless the last "+" set missed its reps, in
/// which case the training max stays. The free program's text says the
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
  /// with its next one. A lift whose last "+" set missed its reps keeps its
  /// training max.
  static List<RaiseLift> propose({
    required List<Routine> routines,
    required List<RoutineExercise> Function(String routineId) itemsFor,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required Exercise? Function(String id) findExercise,
    required WeightUnit unit,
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
    final recent = [
      for (final s in sessions)
        if (!s.isDeleted && byId.containsKey(s.routineId)) s,
    ]..sort((a, b) => b.date.compareTo(a.date));

    // Whether the lift's last logged "+" set (in a session of these days)
    // fell short of its reps; null when there is none yet.
    bool? missed(String exerciseId) {
      for (final s in recent) {
        for (final item in itemsFor(s.routineId!)) {
          final plan = item.setPlan;
          if (item.exerciseId != exerciseId || plan == null) continue;
          final k = plan.sets.lastIndexWhere((p) => p.amrap);
          if (k < 0) continue;
          for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
            if (e.exerciseId == exerciseId && e.setNumber == k + 1 && e.setType.countsForPr) {
              return e.actualReps < plan.sets[k].reps;
            }
          }
        }
      }
      return null;
    }

    return [
      for (final MapEntry(key: id, value: tm) in current.entries)
        () {
          final short = missed(id) ?? false;
          final step = stepKg(isLower(findExercise(id)), unit);
          return RaiseLift(exerciseId: id, currentKg: tm, nextKg: short ? tm : tm + step, missedReps: short, stepKg: step);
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

/// A lift's training max now and next ([TrainingMaxRaise.propose]).
class RaiseLift {
  const RaiseLift({
    required this.exerciseId,
    required this.currentKg,
    required this.nextKg,
    required this.missedReps,
    required this.stepKg,
  });
  final String exerciseId;
  final double currentKg;
  final double nextKg;

  /// The last "+" set fell short, so [nextKg] is [currentKg].
  final bool missedReps;

  /// One step up or down in the sheet: the raise for this lift.
  final double stepKg;

  RaiseLift withNext(double kg) =>
      RaiseLift(exerciseId: exerciseId, currentKg: currentKg, nextKg: kg, missedReps: missedReps, stepKg: stepKg);
}
