import '../models/exercise.dart';
import '../models/goal.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';

/// Pure functions that derive trends, PRs and goal progress from raw history.
/// Nothing here is persisted — it is recomputed on read.
///
/// Workouts in Recently deleted (`WorkoutSession.isDeleted`) never count,
/// even when a caller passes them in.
class StatsService {
  StatsService._();

  static Iterable<WorkoutSession> _live(Iterable<WorkoutSession> sessions) =>
      sessions.where((s) => !s.isDeleted);

  /// Epley estimate. A single rep is its own 1RM.
  static double estimatedOneRepMax(double weight, int reps) {
    if (reps <= 0 || weight <= 0) return 0;
    if (reps == 1) return weight;
    return weight * (1 + reps / 30);
  }

  /// Number of sets, counting a single-side left + right pair once.
  static int setCount(Iterable<SetEntry> sets) =>
      sets.map((s) => '${s.exerciseId}#${s.setNumber}').toSet().length;

  static double totalVolume(Iterable<SetEntry> sets) =>
      sets.fold(0.0, (sum, s) => sum + s.volume);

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
        p.volume + totalVolume(logged),
        p.sessions + 1,
        durationSeconds: p.durationSeconds + s.durationSeconds,
        sets: p.sets + setCount(logged),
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
    final chronological = [..._live(sessions)]..sort((a, b) => a.date.compareTo(b.date));
    final out = <OneRepMaxPoint>[];
    for (final s in chronological) {
      double best = 0;
      for (final e in setsBySession[s.id] ?? const <SetEntry>[]) {
        if (e.exerciseId != exerciseId) continue;
        final est = estimatedOneRepMax(e.actualWeight, e.actualReps);
        if (est > best) best = est;
      }
      if (best > 0) out.add(OneRepMaxPoint(s.date, best));
    }
    return out;
  }

  /// Personal records per exercise, plus how many times a PR was set: a
  /// session counts once for each exercise in which some set beat the best
  /// estimated 1RM before it, however many sets did. An exercise's very first
  /// set is a baseline, not a PR.
  static PrSummary personalRecords({
    required List<WorkoutSession> sessions,
    required Map<String, List<SetEntry>> setsBySession,
  }) {
    final chronological = [..._live(sessions)]..sort((a, b) => a.date.compareTo(b.date));
    final records = <String, PersonalRecord>{};
    var prEvents = 0;
    for (final s in chronological) {
      final sets = [...?setsBySession[s.id]]
        ..sort((a, b) => a.setNumber.compareTo(b.setNumber));
      final prExercises = <String>{};
      for (final e in sets) {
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
        final isPr = est > prev.bestOneRepMax;
        if (isPr && prExercises.add(e.exerciseId)) prEvents++;
        records[e.exerciseId] = PersonalRecord(
          exerciseId: e.exerciseId,
          bestOneRepMax: isPr ? est : prev.bestOneRepMax,
          heaviestWeight:
              e.actualWeight > prev.heaviestWeight ? e.actualWeight : prev.heaviestWeight,
          achievedOn: isPr ? s.date : prev.achievedOn,
        );
      }
    }
    final list = records.values.toList()
      ..sort((a, b) => b.bestOneRepMax.compareTo(a.bestOneRepMax));
    return PrSummary(list, prEvents);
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
            if (e.exerciseId != goal.targetExerciseId) continue;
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
