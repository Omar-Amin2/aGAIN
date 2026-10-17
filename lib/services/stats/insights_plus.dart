import 'dart:math' as math;

import '../../l10n/l10n.dart';
import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/set_entry.dart';
import '../../models/workout_session.dart';
import '../../utils/units.dart';
import '../pr_service.dart';
import '../stats_service.dart';
import 'exercise_stats.dart';
import 'volume_rules.dart';

/// What Insights+ (Pro) works out from the history: the RPE-adjusted
/// estimated 1RM, plateaus, an exercise's custom chart (also year over
/// year), the left/right balance and the monthly report. Plain functions
/// over sessions and sets, like [StatsService]; Trends' free charts don't
/// change.
abstract final class InsightsPlus {
  /// Reps in reserve counted at most: past this, an RPE says too little
  /// about how close the set was to a max.
  static const maxReserve = 4;

  /// The estimated 1RM of [weight] × [reps], with the reps left in the tank
  /// added (RPE 8 is 2 more): Epley on reps + (10 − RPE). Without an RPE,
  /// the plain Epley estimate. An RPE under 6 counts as 4 in reserve.
  static double adjustedE1rm(double weight, int reps, double? rpe) {
    if (reps <= 0 || weight <= 0) return 0;
    if (rpe == null) return PrService.epley(weight, reps);
    final reserve = (10 - rpe).clamp(0, maxReserve).toDouble();
    final total = reps + reserve;
    if (total <= 1) return weight;
    return weight * (1 + total / 30);
  }

  static Iterable<WorkoutSession> _live(Iterable<WorkoutSession> sessions) =>
      sessions.where((s) => !s.isDeleted);

  static List<WorkoutSession> _chronological(Iterable<WorkoutSession> sessions) =>
      [..._live(sessions)]..sort((a, b) => a.date.compareTo(b.date));

  /// [exerciseId]'s value in each workout it was done in, oldest first: the
  /// workout's best for a best-of metric, its total for a total, as the
  /// exercise's page works them out ([ExerciseStats]; volume by [rules]).
  /// [InsightMetric.setsPerWeek] has a point a week instead (weeks start on
  /// [firstWeekday]), from its first week to its last, a week without the
  /// exercise at 0.
  static List<OneRepMaxPoint> series({
    required String exerciseId,
    required InsightMetric metric,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    VolumeRules rules = VolumeRules.plain,
    int firstWeekday = DateTime.monday,
  }) {
    if (metric == InsightMetric.setsPerWeek) {
      return _setsPerWeek(exerciseId, sessions, setsBySession, firstWeekday);
    }
    if (metric.base case final base?) {
      // A series reads the sets alone, never the exercise's details, so its
      // id is enough (one no longer in the library charts too).
      final stats = ExerciseStats.of(
        exercise: Exercise(id: exerciseId, name: exerciseId, muscleGroup: '', equipmentType: ''),
        sessions: sessions,
        setsBySession: setsBySession,
        rules: rules,
      );
      return [for (final p in stats.series(base)) OneRepMaxPoint(p.date, p.value)];
    }
    final out = <OneRepMaxPoint>[];
    for (final s in _chronological(sessions)) {
      var best = 0.0;
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        if (e.exerciseId != exerciseId || !e.setType.countsForPr) continue;
        best = math.max(best, adjustedE1rm(e.actualWeight, e.actualReps, e.rpe));
      }
      if (best > 0) out.add(OneRepMaxPoint(s.date, best));
    }
    return out;
  }

  /// [exerciseId]'s working sets each week, a left + right pair once
  /// ([StatsService.setCount]).
  static List<OneRepMaxPoint> _setsPerWeek(String exerciseId, List<WorkoutSession> sessions,
      Map<String, List<SetEntry>> setsBySession, int firstWeekday) {
    final byWeek = <DateTime, int>{};
    for (final s in _live(sessions)) {
      // Counted workout by workout: two workouts' set 1s are two sets.
      final n = StatsService.setCount([
        for (final e in setsBySession[s.id] ?? const <SetEntry>[])
          if (e.exerciseId == exerciseId) e,
      ]);
      if (n == 0) continue;
      final week = StatsService.startOfWeek(s.date, firstWeekday: firstWeekday);
      byWeek[week] = (byWeek[week] ?? 0) + n;
    }
    if (byWeek.isEmpty) return const [];
    final weeks = byWeek.keys.toList()..sort();
    return [
      for (var w = weeks.first; !w.isAfter(weeks.last); w = DateTime(w.year, w.month, w.day + 7))
        OneRepMaxPoint(w, (byWeek[w] ?? 0).toDouble()),
    ];
  }

  /// Each exercise logged one side at a time (its sets have a
  /// [SetEntry.side]) and how its sides compare: every week both were done,
  /// each side's best working set, by [SideBalance.metricFor] its tracking
  /// ([trackingOf]). Weeks start on [firstWeekday]. The exercise trained
  /// most recently first.
  static List<SideBalance> balance({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required ExerciseTracking Function(String exerciseId) trackingOf,
    int firstWeekday = DateTime.monday,
  }) {
    final best = <String, Map<DateTime, Map<Side, double>>>{};
    for (final s in _live(sessions)) {
      final week = StatsService.startOfWeek(s.date, firstWeekday: firstWeekday);
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        final side = e.side;
        if (side == null || !PrRecords.counts(e)) continue;
        final metric = SideBalance.metricFor(trackingOf(e.exerciseId));
        if (metric == null) continue;
        final v = SideBalance.valueOf(e, metric);
        if (v <= 0) continue;
        final sides = (best[e.exerciseId] ??= {})[week] ??= {};
        if (v > (sides[side] ?? 0)) sides[side] = v;
      }
    }
    final out = <SideBalance>[];
    best.forEach((id, weeks) {
      final both = [
        for (final MapEntry(key: week, value: sides) in weeks.entries)
          if ((sides[Side.left], sides[Side.right]) case (final double left, final double right))
            SideWeek(week, left: left, right: right),
      ]..sort((a, b) => a.weekStart.compareTo(b.weekStart));
      if (both.isNotEmpty) {
        out.add(SideBalance(exerciseId: id, metric: SideBalance.metricFor(trackingOf(id))!, weeks: both));
      }
    });
    out.sort((a, b) => b.latest.weekStart.compareTo(a.latest.weekStart));
    return out;
  }

  /// [points] split by calendar year, for "year over year": this year's
  /// (of [now]) and last year's, each placed by its day of the year.
  static YearOverYear yearOverYear(List<OneRepMaxPoint> points, DateTime now) {
    List<OneRepMaxPoint> of(int year) => [for (final p in points) if (p.date.year == year) p];
    return YearOverYear(thisYear: of(now.year), lastYear: of(now.year - 1), year: now.year);
  }

  /// Lifts that have stalled: done regularly, but with no new best
  /// RPE-adjusted estimated 1RM for [weeks] weeks or more. Regularly means
  /// at least [minSessions] workouts since that best and one in the last
  /// two weeks. Longest stall first.
  static List<Plateau> plateaus({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required DateTime now,
    int weeks = 4,
    int minSessions = 4,
  }) {
    final best = <String, OneRepMaxPoint>{};
    final last = <String, DateTime>{};
    final dates = <String, List<DateTime>>{};
    for (final s in _chronological(sessions)) {
      final byExercise = <String, double>{};
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        if (!e.setType.countsForPr) continue;
        final v = adjustedE1rm(e.actualWeight, e.actualReps, e.rpe);
        if (v > (byExercise[e.exerciseId] ?? 0)) byExercise[e.exerciseId] = v;
      }
      byExercise.forEach((id, v) {
        (dates[id] ??= []).add(s.date);
        last[id] = s.date;
        // A best has to beat the last one by more than the scale's error.
        if (v > (best[id]?.value ?? 0) + PrService.epsilonKg) best[id] = OneRepMaxPoint(s.date, v);
      });
    }
    final out = <Plateau>[];
    best.forEach((id, b) {
      final days = now.difference(b.date).inDays;
      if (days < weeks * 7) return;
      if (now.difference(last[id]!).inDays > 14) return;
      final since = dates[id]!.where((d) => d.isAfter(b.date)).length;
      if (since < minSessions) return;
      out.add(Plateau(exerciseId: id, best: b.value, bestOn: b.date, weeks: days ~/ 7, workoutsSince: since));
    });
    out.sort((a, b) => b.weeks.compareTo(a.weeks));
    return out;
  }

  /// The month starting [month] (its first day): workouts, time, weight
  /// lifted, sets, the times a record fell, and the lifts that reached a new
  /// best RPE-adjusted 1RM, biggest gain first.
  static MonthlyReport monthly({
    required DateTime month,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    VolumeRules rules = VolumeRules.plain,
    bool Function(String exerciseId)? isAssisted,
  }) {
    final from = DateTime(month.year, month.month);
    final to = DateTime(month.year, month.month + 1);
    final live = _chronological(sessions);
    final inMonth = [for (final s in live) if (!s.date.isBefore(from) && s.date.isBefore(to)) s];
    final upTo = [for (final s in live) if (s.date.isBefore(to)) s];
    final before = [for (final s in live) if (s.date.isBefore(from)) s];
    int prEvents(List<WorkoutSession> list) => StatsService.personalRecords(
          sessions: list,
          setsBySession: setsBySession,
          isAssisted: isAssisted,
        ).prEvents;

    Map<String, double> bests(List<WorkoutSession> list) {
      final out = <String, double>{};
      for (final s in list) {
        for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
          if (!e.setType.countsForPr) continue;
          final v = adjustedE1rm(e.actualWeight, e.actualReps, e.rpe);
          if (v > (out[e.exerciseId] ?? 0)) out[e.exerciseId] = v;
        }
      }
      return out;
    }

    final then = bests(before);
    final now = bests(inMonth);
    final gains = <LiftGain>[
      for (final MapEntry(key: id, value: v) in now.entries)
        if ((then[id] ?? 0) > 0 && v > then[id]! + PrService.epsilonKg)
          LiftGain(exerciseId: id, from: then[id]!, to: v),
    ]..sort((a, b) => b.fraction.compareTo(a.fraction));

    return MonthlyReport(
      month: from,
      workouts: inMonth.length,
      durationSeconds: inMonth.fold(0, (n, s) => n + math.max(0, s.durationSeconds)),
      volumeKg: StatsService.historyVolume(sessions: inMonth, setsBySession: setsBySession, rules: rules),
      sets: inMonth.fold(0, (n, s) => n + StatsService.setCount(setsBySession[s.id] ?? const [])),
      records: prEvents(upTo) - prEvents(before),
      gains: gains,
    );
  }
}

/// What a custom chart plots for one exercise: Insights+'s RPE-adjusted
/// 1RM, a best or total of each workout as the exercise's page charts it
/// ([base]), or its sets a week. Each exercise offers the ones that fit how
/// it is logged ([forTracking]). Saved by name (`LiftChartStore`).
enum InsightMetric {
  adjustedE1rm(null),
  e1rm(ExerciseMetric.e1rm),
  heaviest(ExerciseMetric.heaviest),
  bestSet(ExerciseMetric.bestSetVolume),
  volume(ExerciseMetric.sessionVolume),
  reps(ExerciseMetric.sessionReps),
  mostReps(ExerciseMetric.mostReps),
  longestTime(ExerciseMetric.longestTime),
  time(ExerciseMetric.sessionTime),
  longestDistance(ExerciseMetric.longestDistance),
  distance(ExerciseMetric.sessionDistance),
  pace(ExerciseMetric.bestPace),
  setsPerWeek(null);

  const InsightMetric(this.base);

  /// The exercise page's metric it charts; null for Insights+'s own.
  final ExerciseMetric? base;

  /// The metrics an exercise logged by [tracking] offers, in order: for
  /// weight × reps the two estimated 1RMs first, then its page's chips
  /// ([ExerciseMetric.chipsFor]), then its sets a week. Runs have no sets a
  /// week: a run is one set however far it goes.
  static List<InsightMetric> forTracking(ExerciseTracking tracking) => [
        if (tracking == ExerciseTracking.weightReps) ...[adjustedE1rm, e1rm],
        for (final m in ExerciseMetric.chipsFor(tracking))
          if (m != ExerciseMetric.e1rm) values.firstWhere((v) => v.base == m),
        if (tracking != ExerciseTracking.cardio) setsPerWeek,
      ];

  /// Its chip's name, for an exercise logged by [tracking].
  String label(ExerciseTracking tracking) => switch (this) {
        adjustedE1rm => tr('Est. 1RM, RPE-adjusted'),
        e1rm => tr('Est. 1RM'),
        volume => tr('Weight lifted'),
        setsPerWeek => tr('Sets per week'),
        _ => base!.chipLabel(tracking),
      };

  MetricKind? get _kind => this == adjustedE1rm ? MetricKind.weight : base?.kind;

  /// [value] as the lifter reads it: "100 kg", "12 reps", "1:30", "5.25
  /// km", "5:30 /km", "8 sets"; in pounds and miles for a lifter in pounds.
  String format(double value, WeightUnit unit) => switch (this) {
        setsPerWeek => plural(value.round(), 'set'),
        adjustedE1rm => unit.format(value),
        _ => base!.format(value, unit),
      };

  /// [value] in the lifter's unit, as the chart draws it.
  double display(double value, WeightUnit unit) => switch (_kind) {
        MetricKind.weight => unit.fromKg(value),
        MetricKind.distance => unit == WeightUnit.lb ? value / metersPerMile : value / 1000,
        _ => value,
      };
}

/// How the two sides of an exercise logged one side at a time compare
/// ([InsightsPlus.balance]).
class SideBalance {
  const SideBalance({required this.exerciseId, required this.metric, required this.weeks});
  final String exerciseId;

  /// What each side's best is ([metricFor]).
  final ExerciseMetric metric;

  /// The weeks both sides were done, oldest first; never empty.
  final List<SideWeek> weeks;

  SideWeek get latest => weeks.last;

  /// Sides closer than this count as even: a 90% limb symmetry index, the
  /// usual line for a real imbalance, and wider than a set's day-to-day
  /// spread (a rep either way).
  static const even = 0.10;

  /// What a side's best is for an exercise logged by [tracking]: the
  /// estimated 1RM of a lift, the most reps in a set of bodyweight work,
  /// the longest hold; null for runs.
  static ExerciseMetric? metricFor(ExerciseTracking tracking) => switch (tracking) {
        ExerciseTracking.weightReps => ExerciseMetric.e1rm,
        ExerciseTracking.bodyweight || ExerciseTracking.assisted => ExerciseMetric.mostReps,
        ExerciseTracking.duration => ExerciseMetric.longestTime,
        ExerciseTracking.cardio => null,
      };

  /// [s]'s value by [metric]; 0 for none.
  static double valueOf(SetEntry s, ExerciseMetric metric) => switch (metric) {
        ExerciseMetric.e1rm => PrService.epley(s.actualWeight, s.actualReps),
        ExerciseMetric.mostReps => s.actualReps.toDouble(),
        ExerciseMetric.longestTime => (s.durationSeconds ?? 0).toDouble(),
        _ => 0,
      };
}

/// One week of a [SideBalance]: each side's best.
class SideWeek {
  const SideWeek(this.weekStart, {required this.left, required this.right});

  /// Midnight starting the week.
  final DateTime weekStart;
  final double left;
  final double right;

  /// How far the weaker side is behind the stronger, as a share of the
  /// stronger: 0.1 is 10%.
  double get gap => (left - right).abs() / math.max(left, right);

  /// The side behind; null when they are within [SideBalance.even].
  Side? get weaker => gap < SideBalance.even ? null : (left < right ? Side.left : Side.right);
}

/// A lift's points this year and last, for the year-over-year chart.
class YearOverYear {
  const YearOverYear({required this.thisYear, required this.lastYear, required this.year});
  final List<OneRepMaxPoint> thisYear;
  final List<OneRepMaxPoint> lastYear;

  /// The calendar year of [thisYear].
  final int year;

  /// Where [date] goes across a year, 0 (1 January) to 1 (31 December).
  static double dayOfYear(DateTime date) {
    final start = DateTime(date.year);
    final days = DateTime(date.year + 1).difference(start).inDays;
    return date.difference(start).inDays / (days - 1);
  }
}

/// A lift with no new best for a while ([InsightsPlus.plateaus]).
class Plateau {
  const Plateau({
    required this.exerciseId,
    required this.best,
    required this.bestOn,
    required this.weeks,
    required this.workoutsSince,
  });
  final String exerciseId;

  /// The best RPE-adjusted estimated 1RM, in kg, and when.
  final double best;
  final DateTime bestOn;

  /// Whole weeks since [bestOn].
  final int weeks;

  /// Workouts with the lift since then.
  final int workoutsSince;
}

/// A lift's new best in the month ([MonthlyReport.gains]).
class LiftGain {
  const LiftGain({required this.exerciseId, required this.from, required this.to});
  final String exerciseId;

  /// The best before the month and in it, in kg.
  final double from;
  final double to;

  double get fraction => (to - from) / from;
}

/// A month's training ([InsightsPlus.monthly]).
class MonthlyReport {
  const MonthlyReport({
    required this.month,
    required this.workouts,
    required this.durationSeconds,
    required this.volumeKg,
    required this.sets,
    required this.records,
    required this.gains,
  });

  /// The first day of the month.
  final DateTime month;
  final int workouts;
  final int durationSeconds;
  final double volumeKg;
  final int sets;

  /// Times a record fell, counted as Trends counts them (once per lift per
  /// workout).
  final int records;
  final List<LiftGain> gains;

  bool get isEmpty => workouts == 0;
}
