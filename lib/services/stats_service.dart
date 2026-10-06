import '../models/exercise.dart';
import '../models/goal.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';
import '../models/workout_session.dart';
import 'pr_service.dart';

/// Pure functions that derive trends, PRs and goal progress from raw history.
/// Nothing here is persisted — it is recomputed on read.
///
/// What each set counts toward follows its type ([SetType]): warm-ups add
/// nothing to set counts or volume, and only working and failure sets can
/// set a record or an estimated 1RM.
class StatsService {
  StatsService._();

  /// Epley estimate. A single rep is its own 1RM ([PrService.epley]).
  static double estimatedOneRepMax(double weight, int reps) => PrService.epley(weight, reps);

  /// Number of sets, counting a single-side left + right pair once.
  /// Warm-ups don't count ([SetType.countsForVolume]).
  static int setCount(Iterable<SetEntry> sets) => sets
      .where((s) => s.setType.countsForVolume)
      .map((s) => '${s.exerciseId}#${s.setNumber}')
      .toSet()
      .length;

  /// Reps × weight over [sets], warm-ups excluded.
  static double totalVolume(Iterable<SetEntry> sets) =>
      sets.fold(0.0, (sum, s) => sum + s.countedVolume);

  /// Monday 00:00 of the week containing [d].
  static DateTime startOfWeek(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return day.subtract(Duration(days: day.weekday - DateTime.monday));
  }

  /// Volume per week for the last [weeks] weeks (oldest first), ending with
  /// the week containing [now].
  static List<WeeklyPoint> weeklyVolume({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
    required DateTime now,
    int weeks = 8,
  }) {
    final thisWeek = startOfWeek(now);
    final points = List.generate(weeks, (i) {
      final start = DateTime(
          thisWeek.year, thisWeek.month, thisWeek.day - 7 * (weeks - 1 - i));
      return WeeklyPoint(start, 0, 0);
    });
    for (final s in sessions) {
      final w = startOfWeek(s.date);
      final idx = points.indexWhere((p) => p.weekStart == w);
      if (idx < 0) continue;
      final p = points[idx];
      points[idx] = WeeklyPoint(
        p.weekStart,
        p.volume + totalVolume(setsBySession[s.id] ?? const []),
        p.sessions + 1,
      );
    }
    return points;
  }

  /// Total volume grouped by the exercise's muscle group, largest first.
  static List<MapEntry<String, double>> volumeByMuscleGroup(
    Iterable<SetEntry> sets,
    Map<String, Exercise> exercises,
  ) {
    final map = <String, double>{};
    for (final s in sets) {
      if (!s.setType.countsForVolume) continue;
      final group = exercises[s.exerciseId]?.muscleGroup ?? 'Other';
      map[group] = (map[group] ?? 0) + s.volume;
    }
    final list = map.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return list;
  }

  /// Best estimated 1RM per session for one exercise, in chronological order.
  static List<OneRepMaxPoint> oneRepMaxProgression({
    required String exerciseId,
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
  }) {
    final chronological = [...sessions]..sort((a, b) => a.date.compareTo(b.date));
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
  /// own ([PrRecords]): an exercise's very first set is a baseline, not a
  /// PR; warm-ups and drop sets never count ([SetType.countsForPr]);
  /// weights compare within [PrService.epsilonKg]; single-side sets are
  /// measured per side. Sets are replayed in the order they were logged.
  ///
  /// [PersonalRecord.bestOneRepMax] is the best Epley estimate at any reps
  /// (as the e1RM chart plots it), [PersonalRecord.heaviestWeight] the
  /// heaviest set.
  static PrSummary personalRecords({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
  }) {
    final chronological = [...sessions]..sort((a, b) => a.date.compareTo(b.date));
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
      for (final e in sets) {
        final hits = books.putIfAbsent(e.exerciseId, PrRecords.new).record(e, s.date);
        if (PrService.headline(hits) != null && prExercises.add(e.exerciseId)) prEvents++;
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
    }
    final list = records.values.toList()
      ..sort((a, b) => b.bestOneRepMax.compareTo(a.bestOneRepMax));
    return PrSummary(list, prEvents);
  }

  static int sessionsInWeekOf(List<WorkoutSession> sessions, DateTime now) {
    final start = startOfWeek(now);
    final end = start.add(const Duration(days: 7));
    return sessions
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
  }) {
    final double current;
    switch (goal.type) {
      case GoalType.weeklySessionCount:
        current = sessionsInWeekOf(sessions, now).toDouble();
      case GoalType.targetOneRepMax:
        var best = 0.0;
        for (final s in sessions) {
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
}

class WeeklyPoint {
  const WeeklyPoint(this.weekStart, this.volume, this.sessions);
  final DateTime weekStart;
  final double volume;
  final int sessions;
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
