import 'dart:math' as math;

import '../models/exercise.dart';
import '../models/goal.dart';
import '../models/muscle.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import 'pr_service.dart';
import 'stats/volume_rules.dart';
import '../utils/units.dart' show WeightUnit;

/// Pure functions that derive trends, PRs and goal progress from raw history.
/// Nothing here is persisted — it is recomputed on read.
///
/// Workouts in Recently deleted (`WorkoutSession.isDeleted`) never count,
/// even when a caller passes them in. What each set counts toward follows
/// its type ([SetType]): warm-ups add nothing to set counts or volume, and
/// only working and failure sets can set a record or an estimated 1RM.
///
/// Volume follows [VolumeRules] (logging.md §17) when a caller passes them:
/// bodyweight work counts the lifter's body weight on the day, a weight
/// logged per dumbbell counts twice, a hold or a run adds none. Without
/// them every set counts as logged, reps × weight.
class StatsService {
  StatsService._();

  static Iterable<WorkoutSession> _live(Iterable<WorkoutSession> sessions) =>
      sessions.where((s) => !s.isDeleted);

  /// Epley estimate. A single rep is its own 1RM ([PrService.epley]).
  static double estimatedOneRepMax(double weight, int reps) => PrService.epley(weight, reps);

  /// Number of sets, counting a single-side left + right pair once.
  /// Warm-ups don't count ([SetType.countsForVolume]).
  static int setCount(Iterable<SetEntry> sets) =>
      loggedCount(sets.where((s) => s.setType.countsForVolume));

  /// Every set in [sets], warm-ups too, a left + right pair once: what is
  /// saved of a workout. An imported workout can have an exercise twice,
  /// each card numbered from 1 ([SetEntry.occurrence]), so the card counts.
  static int loggedCount(Iterable<SetEntry> sets) =>
      sets.map((s) => '${s.exerciseId}#${s.occurrence}#${s.setNumber}').toSet().length;

  /// The volume of [sets], warm-ups excluded, all done in a workout on
  /// [on] (the day bodyweight work is weighed on): by [rules], reps ×
  /// weight without them.
  static double totalVolume(Iterable<SetEntry> sets,
          {VolumeRules rules = VolumeRules.plain, DateTime? on}) =>
      rules.totalKg(sets, on: on);

  /// The volume of every workout in [sessions] ([totalVolume] of each, on
  /// its own day).
  static double historyVolume({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    VolumeRules rules = VolumeRules.plain,
  }) =>
      _live(sessions).fold(
          0.0,
          (sum, s) =>
              sum + totalVolume(setsBySession[s.id] ?? const [], rules: rules, on: s.date));

  /// Midnight starting the week that contains [d], for weeks that begin on
  /// [firstWeekday] (a [DateTime.weekday]; Settings' "Week starts on").
  /// Counted in calendar days, not 24-hour steps: in Egypt the clocks change
  /// at midnight, and stepping back over that landed on 23:00 the day
  /// before, a week of its own.
  static DateTime startOfWeek(DateTime d, {int firstWeekday = DateTime.monday}) {
    final back = (d.weekday - firstWeekday) % 7;
    return DateTime(d.year, d.month, d.day - back);
  }

  /// Volume, time trained and sets per week for the last [weeks] weeks
  /// (oldest first), ending with the week containing [now].
  static List<WeeklyPoint> weeklyVolume({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required DateTime now,
    int weeks = 8,
    int firstWeekday = DateTime.monday,
    VolumeRules rules = VolumeRules.plain,
  }) {
    final thisWeek = startOfWeek(now, firstWeekday: firstWeekday);
    final points = List.generate(weeks, (i) {
      final start = DateTime(
          thisWeek.year, thisWeek.month, thisWeek.day - 7 * (weeks - 1 - i));
      return WeeklyPoint(start, 0, 0);
    });
    for (final s in _live(sessions)) {
      final w = startOfWeek(s.date, firstWeekday: firstWeekday);
      final idx = points.indexWhere((p) => p.weekStart == w);
      if (idx < 0) continue;
      final p = points[idx];
      final logged = setsBySession[s.id] ?? const <SetEntry>[];
      points[idx] = WeeklyPoint(
        p.weekStart,
        p.volume + totalVolume(logged, rules: rules, on: s.date),
        p.sessions + 1,
        durationSeconds: p.durationSeconds + s.durationSeconds,
        sets: p.sets + setCount(logged),
      );
    }
    return points;
  }

  /// Total volume grouped by the exercise's muscle group, largest first.
  /// [sessionDates] (a workout's id to its day) weighs bodyweight work on
  /// the day it was done, by [rules].
  static List<MapEntry<String, double>> volumeByMuscleGroup(
    Iterable<SetEntry> sets,
    Map<String, Exercise> exercises, {
    VolumeRules rules = VolumeRules.plain,
    Map<String, DateTime> sessionDates = const {},
  }) {
    final map = <String, double>{};
    for (final s in sets) {
      if (!s.setType.countsForVolume) continue;
      final group = exercises[s.exerciseId]?.muscleGroup ?? 'Other';
      map[group] = (map[group] ?? 0) + rules.setVolumeKg(s, on: sessionDates[s.sessionId]);
    }
    final list = map.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return list;
  }

  /// The RPE below which a set isn't hard: RPE 7, three reps or fewer in
  /// reserve (roadmap E33, levels.md §9.6). logging.md §19.1's 6 is the
  /// design doc's; the roadmap wins.
  static const hardSetMinRpe = 7.0;

  /// The weekly hard sets a muscle is commonly said to need, and the most
  /// that still counts as productive: Trends' band (§19.3). General
  /// guidance, not a prescription; the levels design may move it.
  static const hardSetBand = (low: 10.0, high: 20.0);

  /// The full weeks Trends' "4-week avg" of hard sets averages, at most.
  static const hardSetAverageWeeks = 4;

  /// Whether [s], a set of [exercise], is a hard set (§19.1): a working or
  /// failure set ([SetType.countsAsHardSet]), unrated or rated RPE 7 or
  /// more ([hardSetMinRpe]), of an exercise that isn't cardio. A simple Easy / Good / Hard
  /// rating isn't an RPE and doesn't change it.
  static bool isHardSet(SetEntry s, Exercise? exercise) =>
      s.setType.countsAsHardSet &&
      (s.rpe == null || s.rpe! >= hardSetMinRpe) &&
      (exercise?.tracking.countsAsHardSet ?? true);

  /// What one hard set of [exercise] counts toward each bucket (§19.1): 1
  /// for a primary muscle, 0.5 for a secondary one, once per bucket (a
  /// bucket with a primary muscle and a secondary one, such as lats and
  /// middle back, gets 1). An exercise without muscle data counts 1 toward
  /// its muscle group's bucket (§19.2); one these stats don't know, toward
  /// [MuscleBucket.other].
  static Map<MuscleBucket, double> hardSetShares(Exercise? exercise) {
    if (exercise == null) return const {MuscleBucket.other: 1};
    final shares = <MuscleBucket, double>{
      for (final m in exercise.secondaryMuscleList) m.bucket: 0.5,
    };
    for (final m in exercise.primaryMuscleList) {
      shares[m.bucket] = 1;
    }
    if (shares.isEmpty) shares[MuscleBucket.forGroup(exercise.muscleGroup)] = 1;
    return shares;
  }

  /// Hard sets per muscle in the week starting [weekStart] (logging.md
  /// §19.1): seven calendar days from that midnight, so a week still under
  /// way counts what is done so far. A single-side pair (left and right of
  /// one set number) counts once; it is hard if either side is.
  static Map<MuscleBucket, double> weeklyHardSets({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required Map<String, Exercise> exercises,
    required DateTime weekStart,
  }) {
    final end = DateTime(weekStart.year, weekStart.month, weekStart.day + 7);
    final out = <MuscleBucket, double>{};
    for (final s in _live(sessions)) {
      if (s.date.isBefore(weekStart) || !s.date.isBefore(end)) continue;
      final counted = <String>{};
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        final exercise = exercises[e.exerciseId];
        if (!isHardSet(e, exercise)) continue;
        if (!counted.add('${e.exerciseId}#${e.occurrence}#${e.setNumber}')) continue;
        hardSetShares(exercise).forEach((b, share) => out[b] = (out[b] ?? 0) + share);
      }
    }
    return out;
  }

  /// How many of the [weeks] full weeks before the one starting
  /// [thisWeekStart] the lifter has history in: those ending after their
  /// first workout, at least 1. A lifter who started 10 days ago has one
  /// or two, not four of nothing.
  static int averageWeeks({
    required List<WorkoutSession> sessions,
    required DateTime thisWeekStart,
    int weeks = hardSetAverageWeeks,
  }) {
    DateTime? first;
    for (final s in _live(sessions)) {
      if (first == null || s.date.isBefore(first)) first = s.date;
    }
    if (first == null) return 1;
    var n = 0;
    for (var w = 1; w <= weeks; w++) {
      final end = DateTime(thisWeekStart.year, thisWeekStart.month, thisWeekStart.day - 7 * (w - 1));
      if (first.isBefore(end)) n++;
    }
    return math.max(1, n);
  }

  /// The average week of the [weeks] full weeks before the one starting
  /// [thisWeekStart] ([weeklyHardSets] of each, added up and divided by
  /// the weeks the lifter has history in, [averageWeeks]): the week under
  /// way is left out, so a Monday doesn't pull it down, and so are the
  /// weeks before the first workout, so a new lifter's average isn't
  /// diluted by weeks they didn't train yet.
  static Map<MuscleBucket, double> averageHardSets({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required Map<String, Exercise> exercises,
    required DateTime thisWeekStart,
    int weeks = hardSetAverageWeeks,
  }) {
    final divisor = averageWeeks(sessions: sessions, thisWeekStart: thisWeekStart, weeks: weeks);
    final total = <MuscleBucket, double>{};
    for (var w = 1; w <= weeks; w++) {
      final start = DateTime(thisWeekStart.year, thisWeekStart.month, thisWeekStart.day - 7 * w);
      weeklyHardSets(
        sessions: sessions,
        setsBySession: setsBySession,
        exercises: exercises,
        weekStart: start,
      ).forEach((b, v) => total[b] = (total[b] ?? 0) + v);
    }
    return {for (final MapEntry(:key, :value) in total.entries) key: value / divisor};
  }

  /// The rep-max table of [exerciseId] (logging.md §18.1, hevy-reference
  /// H18's "Set records"), rows 1 to [maxReps]: row r is the heaviest set
  /// of at least r reps that can hold a record (`PrRecords.repMax`, warm-ups
  /// and drop sets left out), so the table never goes up as r grows, with
  /// the reps it was done for ("from 6 reps") and its day.
  ///
  /// A row no set reached is an estimate from the best estimated 1RM
  /// (`PrRecords.bestE1rm`, sets of 1–12 reps), inverse Epley:
  /// e1RM / (1 + r/30), never above the row before it. With no weighted
  /// set at all, or without [estimates], there are no estimates, and only
  /// rows done are returned.
  static List<RepMaxRow> repMaxTable({
    required String exerciseId,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    int maxReps = PrService.repMaxLimit,
    bool estimates = true,
  }) {
    final records = PrRecords();
    for (final s in _live(sessions)) {
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        if (e.exerciseId == exerciseId) records.add(e, s.date);
      }
    }
    final e1rm = records.bestE1rm();
    final rows = <RepMaxRow>[];
    for (var r = 1; r <= maxReps; r++) {
      final best = records.repMax(r);
      if (best != null) {
        rows.add(RepMaxRow(reps: r, loadKg: best.weightKg, fromReps: best.reps, date: best.date));
        continue;
      }
      if (!estimates || e1rm <= 0) break;
      var estimate = r == 1 ? e1rm : e1rm / (1 + r / 30);
      if (rows.isNotEmpty) estimate = math.min(estimate, rows.last.loadKg);
      rows.add(RepMaxRow(reps: r, loadKg: estimate));
    }
    return rows;
  }

  /// Best estimated 1RM per session for one exercise, in chronological order.
  static List<OneRepMaxPoint> oneRepMaxProgression({
    required String exerciseId,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
  }) {
    final chronological = [..._live(sessions)]..sort((a, b) => a.date.compareTo(b.date));
    final out = <OneRepMaxPoint>[];
    for (final s in chronological) {
      double best = 0;
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        if (e.exerciseId != exerciseId || !e.setType.countsForPr) continue;
        final est = estimatedOneRepMax(e.actualWeight, e.actualReps);
        if (est > best) best = est;
      }
      if (best > 0) out.add(OneRepMaxPoint(s.date, best));
    }
    return out;
  }

  /// Personal records per exercise, plus how many times a PR was set: a
  /// session counts once for each exercise in which some set broke a
  /// headline record, however many sets did. The rules are the workout's
  /// own ([PrRecords]): an exercise's first workout is its baseline, not
  /// PRs (F266), though its bests count here; warm-ups and drop sets never count ([SetType.countsForPr]);
  /// weights compare within [PrService.epsilonKg]; single-side sets are
  /// measured per side. Sets are replayed in the order they were logged.
  ///
  /// [PersonalRecord.bestOneRepMax] is the best Epley estimate at any reps
  /// (as the e1RM chart plots it), [PersonalRecord.heaviestWeight] the
  /// heaviest set.
  ///
  /// [isAssisted] tells an assisted exercise (its records are reps alone,
  /// hevy-reference §2.14); none by default.
  static PrSummary personalRecords({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    bool Function(String exerciseId)? isAssisted,
  }) {
    final chronological = [..._live(sessions)]..sort((a, b) => a.date.compareTo(b.date));
    final books = <String, PrRecords>{};
    final records = <String, PersonalRecord>{};
    var prEvents = 0;
    for (final s in chronological) {
      DateTime at(SetEntry e) => e.loggedAt ?? s.date;
      final sets = [
        for (final e in setsBySession[s.id] ?? const <SetEntry>[])
          if (PrRecords.counts(e)) e,
      ]..sort((a, b) {
          final byTime = at(a).compareTo(at(b));
          return byTime != 0 ? byTime : a.setNumber.compareTo(b.setNumber);
        });
      final prExercises = <String>{};
      // Each workout on the bests before it: an exercise's first is its
      // baseline ([PrRecords.forWorkout]).
      final today = <String, PrRecords>{};
      for (final e in sets) {
        final hits = today
            .putIfAbsent(e.exerciseId, () => PrRecords.forWorkout(books[e.exerciseId]))
            .record(e, s.date, assisted: isAssisted?.call(e.exerciseId) ?? false);
        if (PrService.headline(hits) != null && prExercises.add(e.exerciseId)) prEvents++;
        // A hold or a run has no load to list (its records are its time
        // and distance, on the exercise's page).
        if (e.actualReps <= 0) continue;
        final est = estimatedOneRepMax(e.actualWeight, e.actualReps);
        final prev = records[e.exerciseId];
        if (prev == null) {
          records[e.exerciseId] = PersonalRecord(
            exerciseId: e.exerciseId,
            bestOneRepMax: est,
            heaviestWeight: e.actualWeight,
            achievedOn: s.date,
          );
          continue;
        }
        final better = est > prev.bestOneRepMax + PrService.epsilonKg;
        records[e.exerciseId] = PersonalRecord(
          exerciseId: e.exerciseId,
          bestOneRepMax: better ? est : prev.bestOneRepMax,
          heaviestWeight: e.actualWeight > prev.heaviestWeight ? e.actualWeight : prev.heaviestWeight,
          achievedOn: better ? s.date : prev.achievedOn,
        );
      }
      books.addAll(today);
    }
    final list = records.values.toList()
      ..sort((a, b) => b.bestOneRepMax.compareTo(a.bestOneRepMax));
    return PrSummary(list, prEvents);
  }

  /// Each exercise's best set, for Trends' "Best sets" (what a lifter
  /// without strength charts sees, roadmap §4.3): the heaviest set that can
  /// hold a record ([PrRecords.counts]), the one with more reps on a tie and
  /// the first done on a tie of both. An exercise only ever done at 0 kg
  /// (bodyweight) is measured by reps alone (§4.11). Weighted exercises come
  /// first, heaviest first, then the bodyweight ones by reps.
  static List<BestSet> bestSets({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
  }) {
    final chronological = [..._live(sessions)]..sort((a, b) => a.date.compareTo(b.date));
    final best = <String, BestSet>{};
    for (final s in chronological) {
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        // Weight × reps only: a hold or a run has neither.
        if (!PrRecords.counts(e) || e.actualReps <= 0) continue;
        final prev = best[e.exerciseId];
        final heavier = prev == null ||
            e.actualWeight > prev.weightKg + PrService.epsilonKg ||
            ((e.actualWeight - prev.weightKg).abs() <= PrService.epsilonKg &&
                e.actualReps > prev.reps);
        if (heavier) {
          best[e.exerciseId] = BestSet(
              exerciseId: e.exerciseId, weightKg: e.actualWeight, reps: e.actualReps, date: s.date);
        }
      }
    }
    return best.values.toList()
      ..sort((a, b) {
        final byWeight = b.weightKg.compareTo(a.weightKg);
        return byWeight != 0 ? byWeight : b.reps.compareTo(a.reps);
      });
  }

  static int sessionsInWeekOf(List<WorkoutSession> sessions, DateTime now,
      {int firstWeekday = DateTime.monday}) {
    final start = startOfWeek(now, firstWeekday: firstWeekday);
    final end = DateTime(start.year, start.month, start.day + 7);
    return _live(sessions)
        .where((s) => !s.date.isBefore(start) && s.date.isBefore(end))
        .length;
  }

  /// Current value and 0..1 progress for a goal. Only [sessions] count (the
  /// finished ones, from `HistoryStore.sessions`): [setsBySession] may also
  /// hold the sets of a workout still in progress.
  static GoalProgress goalProgress({
    required Goal goal,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required DateTime now,
    int firstWeekday = DateTime.monday,
  }) {
    final double current;
    switch (goal.type) {
      case GoalType.weeklySessionCount:
        current = sessionsInWeekOf(sessions, now, firstWeekday: firstWeekday).toDouble();
      case GoalType.targetOneRepMax:
        var best = 0.0;
        for (final s in _live(sessions)) {
          for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
            if (e.exerciseId != goal.targetExerciseId || !e.setType.countsForPr) continue;
            final est = estimatedOneRepMax(e.actualWeight, e.actualReps);
            if (est > best) best = est;
          }
        }
        current = best;
    }
    final fraction =
        goal.targetValue <= 0 ? 0.0 : (current / goal.targetValue).clamp(0.0, 1.0);
    return GoalProgress(current, fraction);
  }

  /// The [goals] workout [session] met (F96, the summary's): short without
  /// it, reached with it. A weekly goal counts the week the workout started
  /// in (one past midnight, or logged for a past day), not this one; a 1RM
  /// goal the best estimate ever, so a later workout above it meets
  /// nothing.
  static List<Goal> goalsMetBy({
    required List<Goal> goals,
    required WorkoutSession session,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    int firstWeekday = DateTime.monday,
  }) {
    final without = [
      for (final s in sessions)
        if (s.id != session.id) s,
    ];
    bool reached(Goal g, List<WorkoutSession> list) => goalProgress(
          goal: g,
          sessions: list,
          setsBySession: setsBySession,
          now: session.date,
          firstWeekday: firstWeekday,
        ).achieved;
    return [
      for (final g in goals)
        if (!reached(g, without) && reached(g, [...without, session])) g,
    ];
  }

  /// A reached 1RM goal's next target (F96), in kg: the first round step
  /// (2.5 kg, or 5 lb in [unit]) at least 2.5% above the higher of its
  /// target ([targetKg]) and the best estimate ([bestKg]).
  static double nextOneRepMaxTarget(double targetKg, double bestKg, WeightUnit unit) {
    final base = unit.fromKg(math.max(targetKg, bestKg));
    final step = unit == WeightUnit.kg ? 2.5 : 5.0;
    var next = ((base * 1.025 - 1e-9) / step).ceil() * step;
    if (next <= base) next += step;
    return unit.toKg(next);
  }
}

class WeeklyPoint {
  const WeeklyPoint(this.weekStart, this.volume, this.sessions,
      {this.durationSeconds = 0, this.sets = 0});
  final DateTime weekStart;
  final double volume;
  final int sessions;

  /// The week's workouts' lengths, added up.
  final int durationSeconds;

  /// Sets logged, a left and right pair counted once ([StatsService.setCount]).
  final int sets;
}

class OneRepMaxPoint {
  const OneRepMaxPoint(this.date, this.value);
  final DateTime date;
  final double value;
}

class PersonalRecord {
  const PersonalRecord({
    required this.exerciseId,
    required this.bestOneRepMax,
    required this.heaviestWeight,
    required this.achievedOn,
  });
  final String exerciseId;
  final double bestOneRepMax;
  final double heaviestWeight;
  final DateTime achievedOn;
}

/// An exercise's best set ([StatsService.bestSets]).
class BestSet {
  const BestSet({
    required this.exerciseId,
    required this.weightKg,
    required this.reps,
    required this.date,
  });

  final String exerciseId;
  final double weightKg;
  final int reps;

  /// The day of the workout it was done in.
  final DateTime date;

  /// Done at 0 kg: measured by reps.
  bool get isBodyweight => weightKg <= 0;
}

/// A row of the rep-max table ([StatsService.repMaxTable]).
class RepMaxRow {
  const RepMaxRow({required this.reps, required this.loadKg, this.fromReps, this.date});

  /// At least this many reps.
  final int reps;

  /// The heaviest weight done for [reps] or more, in kg, or the estimate.
  final double loadKg;

  /// The reps of the set it is: more than [reps] when no heavier set had
  /// fewer ("from 6 reps"). Null for an estimate.
  final int? fromReps;

  /// The day of the workout the set was done in; null for an estimate.
  final DateTime? date;

  /// No set of [reps] or more yet: worked out from the best estimated 1RM.
  bool get isEstimate => fromReps == null;
}

class PrSummary {
  const PrSummary(this.records, this.prEvents);
  final List<PersonalRecord> records;
  final int prEvents;
}

class GoalProgress {
  const GoalProgress(this.current, this.fraction);
  final double current;
  final double fraction;
  bool get achieved => fraction >= 1;
}
