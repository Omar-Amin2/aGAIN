// Insights+ (Pro): the RPE-adjusted estimated 1RM, a lift's custom chart and
// year over year, plateau alerts and the monthly report.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/services/stats/insights_plus.dart';
import 'package:workout_tracker/utils/units.dart';

final _sessions = <WorkoutSession>[];
final _sets = <String, List<SetEntry>>{};

void _log(DateTime date, String exercise, double kg, int reps, {double? rpe, SetType type = SetType.normal}) {
  final id = 's${_sessions.length}';
  _sessions.add(WorkoutSession(id: id, date: date, durationSeconds: 3000));
  _sets[id] = [
    SetEntry(
      id: '$id-1',
      sessionId: id,
      exerciseId: exercise,
      actualReps: reps,
      actualWeight: kg,
      setNumber: 1,
      rpe: rpe,
      setType: type,
    ),
  ];
}

void main() {
  setUp(() {
    _sessions.clear();
    _sets.clear();
  });

  test('the RPE-adjusted 1RM adds the reps left; no RPE is plain Epley', () {
    expect(InsightsPlus.adjustedE1rm(100, 5, 8), closeTo(123.33, 0.01));
    expect(InsightsPlus.adjustedE1rm(100, 5, null), closeTo(116.67, 0.01));
    expect(InsightsPlus.adjustedE1rm(100, 1, 10), 100);
    expect(InsightsPlus.adjustedE1rm(100, 5, 3), closeTo(130, 0.01), reason: 'at most 4 in reserve');
    expect(InsightsPlus.adjustedE1rm(0, 5, 8), 0);
  });

  test('a custom chart: one point per workout, best of or total; warm-ups left out', () {
    final d = DateTime(2026, 9, 1);
    _log(d, 'bench', 100, 5, rpe: 8);
    _sets['s0']!.add(SetEntry(
        id: 'w', sessionId: 's0', exerciseId: 'bench', actualReps: 5, actualWeight: 140, setNumber: 2,
        setType: SetType.warmup));
    _log(d.add(const Duration(days: 3)), 'squat', 120, 5);
    List<double> of(InsightMetric m) => [
          for (final p in InsightsPlus.series(exerciseId: 'bench', metric: m, sessions: _sessions, setsBySession: _sets))
            p.value,
        ];
    expect(of(InsightMetric.adjustedE1rm).single, closeTo(123.33, 0.01));
    expect(of(InsightMetric.e1rm).single, closeTo(116.67, 0.01));
    expect(of(InsightMetric.heaviest), [100]);
    expect(of(InsightMetric.volume), [500], reason: 'a warm-up is no volume');
  });

  test('year over year: this year and last, each by day of the year', () {
    _log(DateTime(2025, 3, 1), 'bench', 90, 5);
    _log(DateTime(2026, 3, 1), 'bench', 100, 5);
    _log(DateTime(2024, 3, 1), 'bench', 80, 5);
    final yoy = InsightsPlus.yearOverYear(
        InsightsPlus.series(
            exerciseId: 'bench', metric: InsightMetric.heaviest, sessions: _sessions, setsBySession: _sets),
        DateTime(2026, 10, 13));
    expect(yoy.thisYear.map((p) => p.value), [100]);
    expect(yoy.lastYear.map((p) => p.value), [90]);
    expect(YearOverYear.dayOfYear(DateTime(2026)), 0);
    expect(YearOverYear.dayOfYear(DateTime(2026, 12, 31)), 1);
  });

  test('a plateau: trained regularly, no new best in 4 weeks; never one still rising or left off', () {
    final now = DateTime(2026, 10, 13);
    DateTime ago(int days) => now.subtract(Duration(days: days));
    // Bench: best 7 weeks ago, five workouts since, the last 3 days ago.
    _log(ago(49), 'bench', 100, 5);
    for (final d in [40, 30, 20, 10, 3]) {
      _log(ago(d), 'bench', 95, 5);
    }
    // Squat: a new best every time.
    for (final (i, d) in [49, 40, 30, 20, 10, 3].indexed) {
      _log(ago(d), 'squat', 100.0 + 5 * i, 5);
    }
    // Row: stalled, but not done for three weeks.
    _log(ago(70), 'row', 80, 8);
    for (final d in [60, 50, 40, 30, 21]) {
      _log(ago(d), 'row', 70, 8);
    }
    final list = InsightsPlus.plateaus(sessions: _sessions, setsBySession: _sets, now: now);
    expect(list.map((p) => p.exerciseId), ['bench']);
    expect(list.single.weeks, 7);
    expect(list.single.workoutsSince, 5);
    expect(list.single.best, closeTo(116.67, 0.01));
  });

  test('a harder set at a lower RPE is a new best, so no plateau', () {
    final now = DateTime(2026, 10, 13);
    _log(now.subtract(const Duration(days: 49)), 'bench', 100, 5, rpe: 10);
    for (final d in [40, 30, 20, 10]) {
      _log(now.subtract(Duration(days: d)), 'bench', 95, 5, rpe: 10);
    }
    // Same weight as the old best, with 2 reps left: a better 1RM.
    _log(now.subtract(const Duration(days: 3)), 'bench', 100, 5, rpe: 8);
    expect(InsightsPlus.plateaus(sessions: _sessions, setsBySession: _sets, now: now), isEmpty);
  });

  test('the monthly report: its workouts, time, weight, sets, records and new bests', () {
    _log(DateTime(2026, 8, 20), 'bench', 100, 5);
    _log(DateTime(2026, 8, 25), 'squat', 140, 5);
    _log(DateTime(2026, 9, 3), 'bench', 105, 5);
    _log(DateTime(2026, 9, 10), 'squat', 130, 5);
    _log(DateTime(2026, 9, 17), 'deadlift', 180, 3);
    _log(DateTime(2026, 10, 1), 'bench', 110, 5);
    final r = InsightsPlus.monthly(month: DateTime(2026, 9, 15), sessions: _sessions, setsBySession: _sets);
    expect(r.month, DateTime(2026, 9));
    expect(r.workouts, 3);
    expect(r.durationSeconds, 9000);
    expect(r.volumeKg, 105 * 5 + 130 * 5 + 180 * 3);
    expect(r.sets, 3);
    expect(r.records, 1, reason: "bench's 105; a first deadlift is a baseline");
    expect(r.gains.map((g) => g.exerciseId), ['bench']);
    expect(r.gains.single.fraction, closeTo(0.05, 0.001));

    final text = encodeMonthlyReport(r, unit: WeightUnit.kg, nameOf: (id) => id);
    expect(text, contains('3 workouts'));
    expect(text, contains('• bench: 116.7 kg → 122.5 kg'));
    expect(InsightsPlus.monthly(month: DateTime(2026, 7), sessions: _sessions, setsBySession: _sets).isEmpty,
        isTrue);
  });
}
