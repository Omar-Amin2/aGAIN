import 'dart:math' as math;

import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/set_entry.dart';
import '../../models/workout_session.dart';
import '../../utils/units.dart';
import '../pr_service.dart';
import '../stats_service.dart';
import 'volume_rules.dart';
import '../../l10n/l10n.dart';

/// What a metric's values are.
enum MetricKind {
  /// Kilograms.
  weight,
  reps,

  /// Seconds.
  time,

  /// Meters.
  distance,

  /// Seconds per kilometer: lower is better.
  pace,
}

/// A value the exercise detail charts per workout and keeps a record of
/// (hevy-reference H18's metric chips and Personal Records).
enum ExerciseMetric {
  /// The heaviest set's weight: the load, or the added weight of
  /// bodyweight work and holds.
  heaviest(MetricKind.weight),

  /// The best Epley estimate of a set, as Trends' 1RM chart plots it.
  e1rm(MetricKind.weight),

  /// The most weight × reps in one set.
  bestSetVolume(MetricKind.weight),

  /// The workout's volume of this exercise ([VolumeRules]: body weight
  /// counted, a per-dumbbell weight twice).
  sessionVolume(MetricKind.weight),

  /// Reps added up over the workout's sets, warm-ups left out.
  sessionReps(MetricKind.reps),

  /// The most reps in one set.
  mostReps(MetricKind.reps),

  /// The longest set: a hold, a run.
  longestTime(MetricKind.time),

  /// Time added up over the workout's sets.
  sessionTime(MetricKind.time),

  /// The longest distance in one set.
  longestDistance(MetricKind.distance),

  /// Distance added up over the workout's sets.
  sessionDistance(MetricKind.distance),

  /// The fastest set with a time and a distance.
  bestPace(MetricKind.pace);

  const ExerciseMetric(this.kind);
  final MetricKind kind;

  /// Whether less is better (pace).
  bool get lowerIsBetter => kind == MetricKind.pace;

  /// [value] (in the metric's stored unit) as the lifter reads it: "100
  /// kg", "12 reps", "1:30", "5.25 km", "5:30 /km"; in pounds and miles
  /// for a lifter in pounds.
  String format(double value, WeightUnit unit) => switch (kind) {
        MetricKind.weight => unit.format(value),
        MetricKind.reps => plural(value.round(), 'rep'),
        MetricKind.time => formatDuration(value.round()),
        MetricKind.distance => formatDistance(value, unit),
        MetricKind.pace => unit == WeightUnit.lb
            ? '${formatDuration((value * metersPerMile / 1000).round())} /mi'
            : '${formatDuration(value.round())} /km',
      };

  /// The chip's name, for an exercise logged by [tracking].
  String chipLabel(ExerciseTracking tracking) => switch (this) {
        heaviest => tracking.weightIsOptional ? tr('Added weight') : tr('Heaviest weight'),
        e1rm => 'e1RM',
        bestSetVolume => tr('Best set volume'),
        sessionVolume => tr('Session volume'),
        sessionReps => tracking == ExerciseTracking.weightReps ? tr('Reps') : tr('Session reps'),
        mostReps => tr('Most reps'),
        longestTime => tracking == ExerciseTracking.cardio ? tr('Longest time') : tr('Best time'),
        sessionTime => tr('Session time'),
        longestDistance => tr('Longest distance'),
        sessionDistance => tr('Session distance'),
        bestPace => tr('Best pace'),
      };

  /// The record's name in the Personal records list.
  String recordLabel(ExerciseTracking tracking) => switch (this) {
        heaviest => tracking.weightIsOptional ? tr('Most added weight') : tr('Heaviest weight'),
        e1rm => tr('Best estimated 1RM'),
        bestSetVolume => tr('Best set volume'),
        sessionVolume => tr('Best session volume'),
        sessionReps => tr('Most reps in a workout'),
        mostReps => tr('Most reps in a set'),
        longestTime => tracking == ExerciseTracking.cardio ? tr('Longest time') : tr('Longest hold'),
        sessionTime => tr('Most time in a workout'),
        longestDistance => tr('Longest distance'),
        sessionDistance => tr('Most distance in a workout'),
        bestPace => tr('Best pace'),
      };

  /// The chips an exercise logged by [tracking] can show, in order
  /// (Hevy's by exercise type); only those with data are shown.
  static List<ExerciseMetric> chipsFor(ExerciseTracking tracking) => switch (tracking) {
        ExerciseTracking.weightReps => const [heaviest, e1rm, bestSetVolume, sessionVolume, sessionReps],
        ExerciseTracking.bodyweight => const [mostReps, sessionReps, sessionVolume, heaviest],
        ExerciseTracking.assisted => const [mostReps, sessionReps, sessionVolume],
        // Holds are logged by reps until the hold timer arrives (TimedSets).
        ExerciseTracking.duration => const [longestTime, sessionTime, heaviest, mostReps, sessionReps],
        ExerciseTracking.cardio => const [longestDistance, longestTime, bestPace, sessionDistance],
      };

  /// The records an exercise logged by [tracking] keeps, in order.
  static List<ExerciseMetric> recordsFor(ExerciseTracking tracking) => switch (tracking) {
        ExerciseTracking.weightReps => const [heaviest, e1rm, bestSetVolume, sessionVolume],
        ExerciseTracking.bodyweight => const [mostReps, sessionReps, sessionVolume, heaviest],
        ExerciseTracking.assisted => const [mostReps, sessionReps, sessionVolume],
        ExerciseTracking.duration => const [longestTime, heaviest, mostReps],
        ExerciseTracking.cardio => const [longestDistance, longestTime, bestPace],
      };
}

/// One workout's value of a metric.
class MetricPoint {
  const MetricPoint(this.date, this.value);
  final DateTime date;

  /// In the metric's stored unit ([MetricKind]).
  final double value;
}

/// One workout with this exercise: the workout and its sets of it, in the
/// order they were logged.
class ExerciseSession {
  const ExerciseSession(this.session, this.sets);
  final WorkoutSession session;
  final List<SetEntry> sets;
}

/// Everything the exercise detail screen shows of one exercise's history
/// (hevy-reference H18, logging.md §18): its workouts newest first, a
/// value per workout for each metric, its records and the rep-max table.
/// Pure: built from the history and the volume rules, worked out when
/// read. Workouts in Recently deleted never count.
///
/// Weights and records are the weight logged, as the workout's own
/// records are (`PrRecords`): the added weight of bodyweight work, per
/// dumbbell. Only session volume counts the body weight and both
/// dumbbells ([VolumeRules]).
class ExerciseStats {
  ExerciseStats._(this.exercise, this.sessions, this._rules, this._history);

  factory ExerciseStats.of({
    required Exercise exercise,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    VolumeRules rules = VolumeRules.plain,
  }) {
    final withIt = <ExerciseSession>[];
    final newestFirst = [for (final s in sessions) if (!s.isDeleted) s]
      ..sort((a, b) => b.date.compareTo(a.date));
    for (final s in newestFirst) {
      final sets = [
        for (final e in setsBySession[s.id] ?? const <SetEntry>[])
          if (e.exerciseId == exercise.id) e,
      ];
      if (sets.isNotEmpty) withIt.add(ExerciseSession(s, sets));
    }
    return ExerciseStats._(exercise, List.unmodifiable(withIt), rules,
        (sessions: sessions, setsBySession: setsBySession));
  }

  final Exercise exercise;

  /// The workouts with this exercise, newest first.
  final List<ExerciseSession> sessions;
  final VolumeRules _rules;
  final ({List<WorkoutSession> sessions, Map<String, List<SetEntry>> setsBySession}) _history;

  bool get isEmpty => sessions.isEmpty;

  final _series = <ExerciseMetric, List<MetricPoint>>{};

  /// [metric]'s value in each workout that has one, oldest first.
  List<MetricPoint> series(ExerciseMetric metric) => _series[metric] ??= List.unmodifiable([
        for (final s in sessions.reversed)
          if (valueIn(s, metric) case final v?) MetricPoint(s.session.date, v),
      ]);

  /// The chips worth showing: the tracking's ([ExerciseMetric.chipsFor])
  /// that have a value in some workout.
  List<ExerciseMetric> get metrics =>
      [for (final m in ExerciseMetric.chipsFor(exercise.tracking)) if (series(m).isNotEmpty) m];

  /// The records, best first by the tracking's order, each the best value
  /// and the first workout that reached it.
  List<ExerciseRecord> get records => [
        for (final m in ExerciseMetric.recordsFor(exercise.tracking)) ?best(m),
      ];

  /// The best value of [metric] and the first workout that reached it;
  /// null when no workout has one.
  ExerciseRecord? best(ExerciseMetric metric) {
    ExerciseRecord? out;
    for (final p in series(metric)) {
      final better = out == null ||
          (metric.lowerIsBetter
              ? p.value < out.value - _eps(metric)
              : p.value > out.value + _eps(metric));
      if (better) out = ExerciseRecord(metric, p.value, p.date);
    }
    return out;
  }

  static double _eps(ExerciseMetric m) => m.kind == MetricKind.weight ? PrService.epsilonKg : 1e-9;

  /// The rep-max table, rows 1–20 ([StatsService.repMaxTable]); empty for
  /// an exercise whose sets move no weight: holds and runs, and bodyweight
  /// work never done with added weight.
  ///
  /// Bodyweight work's table is of added weight, and only of the rows done:
  /// Epley on the added weight alone estimates nonsense (5 reps at +20 kg
  /// would make 20 reps at +14 kg, and a row at body weight "about 20
  /// reps within reach"), since the body is most of the load.
  late final List<RepMaxRow> repMaxes = _hasWeights
      ? StatsService.repMaxTable(
          exerciseId: exercise.id,
          sessions: _history.sessions,
          setsBySession: _history.setsBySession,
          estimates: exercise.tracking == ExerciseTracking.weightReps,
        )
      : const [];

  bool get _hasWeights {
    final t = exercise.tracking;
    if (!t.usesReps || t == ExerciseTracking.assisted) return false;
    return series(ExerciseMetric.heaviest).isNotEmpty;
  }

  /// [metric]'s value in workout [s]; null when it has none (no set that
  /// counts, nothing above 0).
  double? valueIn(ExerciseSession s, ExerciseMetric metric) {
    final record = [for (final e in s.sets) if (PrRecords.counts(e)) e];
    final working = [for (final e in s.sets) if (e.setType.countsForVolume) e];
    double? positive(double v) => v > 0 ? v : null;
    double? most(Iterable<double> values) =>
        values.isEmpty ? null : positive(values.reduce(math.max));
    switch (metric) {
      case ExerciseMetric.heaviest:
        return most([for (final e in record) if (e.actualWeight > PrService.epsilonKg) e.actualWeight]);
      case ExerciseMetric.e1rm:
        return most([for (final e in record) PrService.epley(e.actualWeight, e.actualReps)]);
      case ExerciseMetric.bestSetVolume:
        return most([for (final e in record) e.actualWeight * e.actualReps]);
      case ExerciseMetric.sessionVolume:
        return positive(_rules.totalKg(s.sets, on: s.session.date));
      case ExerciseMetric.sessionReps:
        return positive(working.fold(0.0, (n, e) => n + e.actualReps));
      case ExerciseMetric.mostReps:
        return most([for (final e in record) e.actualReps.toDouble()]);
      case ExerciseMetric.longestTime:
        return most([
          for (final e in s.sets)
            if (e.setType.countsForPr && (e.durationSeconds ?? 0) > 0) e.durationSeconds!.toDouble(),
        ]);
      case ExerciseMetric.sessionTime:
        return positive(working.fold(0.0, (n, e) => n + (e.durationSeconds ?? 0)));
      case ExerciseMetric.longestDistance:
        return most([
          for (final e in s.sets)
            if (e.setType.countsForPr && (e.distanceM ?? 0) > 0) e.distanceM!,
        ]);
      case ExerciseMetric.sessionDistance:
        return positive(working.fold(0.0, (n, e) => n + (e.distanceM ?? 0)));
      case ExerciseMetric.bestPace:
        final paces = [
          for (final e in s.sets)
            if (e.setType.countsForPr && (e.durationSeconds ?? 0) > 0 && (e.distanceM ?? 0) > 0)
              e.durationSeconds! / (e.distanceM! / 1000),
        ];
        return paces.isEmpty ? null : paces.reduce(math.min);
    }
  }
}

/// A personal record of one metric: its best value and the day it was
/// first reached.
class ExerciseRecord {
  const ExerciseRecord(this.metric, this.value, this.date);
  final ExerciseMetric metric;
  final double value;
  final DateTime date;
}
