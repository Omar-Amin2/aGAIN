import 'dart:math' as math;

import '../../models/set_entry.dart';
import '../../models/workout_session.dart';
import '../pr_service.dart';
import '../stats_service.dart';
import 'volume_rules.dart';

/// What Insights+ (Pro) works out from the history: the RPE-adjusted
/// estimated 1RM, plateaus, a lift's custom chart (also year over year)
/// and the monthly report. Plain functions over sessions and sets, like
/// [StatsService]; Trends' free charts don't change.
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
  /// workout's best for a best-of metric, its total for volume.
  static List<OneRepMaxPoint> series({
    required String exerciseId,
    required InsightMetric metric,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
  }) {
    final out = <OneRepMaxPoint>[];
    for (final s in _chronological(sessions)) {
      final sets = [
        for (final e in setsBySession[s.id] ?? const <SetEntry>[])
          if (e.exerciseId == exerciseId) e,
      ];
      final v = metric.of(sets);
      if (v > 0) out.add(OneRepMaxPoint(s.date, v));
    }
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

/// What a custom chart plots for one lift.
enum InsightMetric {
  adjustedE1rm('Est. 1RM, RPE-adjusted'),
  e1rm('Est. 1RM'),
  heaviest('Heaviest weight'),
  volume('Weight lifted');

  const InsightMetric(this.label);

  /// English; translated where shown.
  final String label;

  /// The value of one workout's [sets] of the lift; 0 for none.
  double of(List<SetEntry> sets) {
    var out = 0.0;
    for (final e in sets) {
      if (this == volume) {
        if (e.setType.countsForVolume) out += e.actualWeight * e.actualReps;
        continue;
      }
      if (!e.setType.countsForPr) continue;
      final v = switch (this) {
        adjustedE1rm => InsightsPlus.adjustedE1rm(e.actualWeight, e.actualReps, e.rpe),
        e1rm => PrService.epley(e.actualWeight, e.actualReps),
        heaviest => e.actualReps > 0 ? e.actualWeight : 0.0,
        volume => 0.0,
      };
      out = math.max(out, v);
    }
    return out;
  }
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
