// Insights+ (Pro): the RPE-adjusted estimated 1RM, an exercise's custom chart
// (the metrics that fit how it is logged) and year over year, the left/right
// balance, plateau alerts and the monthly report.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/services/stats/exercise_stats.dart';
import 'package:workout_tracker/services/stats/insights_plus.dart';
import 'package:workout_tracker/utils/units.dart';

final _sessions = <WorkoutSession>[];
final _sets = <String, List<SetEntry>>{};

/// A workout on [date] with [sets] of [exercise]: (kg, reps, side), or a
/// time or distance alone.
void _workout(DateTime date, String exercise, List<(double, int, Side?)> sets,
    {int? seconds, double? metres, SetType type = SetType.normal}) {
  final id = 's${_sessions.length}';
  _sessions.add(WorkoutSession(id: id, date: date, durationSeconds: 3000));
  _sets[id] = [
    for (final (i, (kg, reps, side)) in sets.indexed)
      SetEntry(
        id: '$id-$i',
        sessionId: id,
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: kg,
        // A left and right pair share a set number.
        setNumber: side == Side.right ? i : i + 1,
        side: side,
        setType: type,
        durationSeconds: seconds,
        distanceM: metres,
      ),
  ];
}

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
    expect(of(InsightMetric.bestSet), [500]);
    expect(of(InsightMetric.reps), [5]);
  });

  test("each exercise offers the metrics that fit how it is logged: a lift's, a hold's, a run's", () {
    expect(InsightMetric.forTracking(ExerciseTracking.weightReps), [
      InsightMetric.adjustedE1rm,
      InsightMetric.e1rm,
      InsightMetric.heaviest,
      InsightMetric.bestSet,
      InsightMetric.volume,
      InsightMetric.reps,
      InsightMetric.setsPerWeek,
    ]);
    expect(InsightMetric.forTracking(ExerciseTracking.bodyweight),
        [InsightMetric.mostReps, InsightMetric.reps, InsightMetric.volume, InsightMetric.heaviest, InsightMetric.setsPerWeek]);
    expect(InsightMetric.forTracking(ExerciseTracking.duration).take(2), [InsightMetric.longestTime, InsightMetric.time]);
    expect(InsightMetric.forTracking(ExerciseTracking.cardio),
        [InsightMetric.longestDistance, InsightMetric.longestTime, InsightMetric.pace, InsightMetric.distance],
        reason: 'a run is one set however far it goes: no sets a week');
    for (final t in ExerciseTracking.values.where((t) => t != ExerciseTracking.weightReps)) {
      expect(InsightMetric.forTracking(t), isNot(contains(InsightMetric.e1rm)), reason: 'an estimated 1RM only for weight × reps');
    }

    final d = DateTime(2026, 9, 7);
    _workout(d, 'plank', [(0, 0, null), (0, 0, null)], seconds: 60);
    _workout(d.add(const Duration(days: 2)), 'plank', [(0, 0, null)], seconds: 75);
    _workout(d.add(const Duration(days: 3)), 'run', [(0, 0, null)], seconds: 1500, metres: 5000);
    List<double> of(String id, InsightMetric m) => [
          for (final p in InsightsPlus.series(exerciseId: id, metric: m, sessions: _sessions, setsBySession: _sets))
            p.value,
        ];
    expect(of('plank', InsightMetric.longestTime), [60, 75]);
    expect(of('plank', InsightMetric.time), [120, 75], reason: "the workout's holds added up");
    expect(of('plank', InsightMetric.e1rm), isEmpty, reason: 'nothing lifted');
    expect(of('run', InsightMetric.longestDistance), [5000]);
    expect(of('run', InsightMetric.pace), [300]);

    // In the lifter's units, as their page writes them.
    expect(InsightMetric.longestDistance.format(5000, WeightUnit.kg), '5 km');
    expect(InsightMetric.longestDistance.format(5000, WeightUnit.lb), '3.11 mi');
    expect(InsightMetric.longestDistance.display(5000, WeightUnit.kg), 5);
    expect(InsightMetric.pace.format(300, WeightUnit.kg), '5:00 /km');
    expect(InsightMetric.longestTime.format(90, WeightUnit.kg), '1:30');
    expect(InsightMetric.reps.format(12, WeightUnit.kg), '12 reps');
    expect(InsightMetric.setsPerWeek.format(8, WeightUnit.kg), '8 sets');
    expect(InsightMetric.adjustedE1rm.format(100, WeightUnit.lb), '220.5 lb');
    expect(InsightMetric.adjustedE1rm.display(100, WeightUnit.lb), closeTo(220.46, 0.01));
    expect(InsightMetric.longestTime.label(ExerciseTracking.duration), 'Best time');
    expect(InsightMetric.heaviest.label(ExerciseTracking.bodyweight), 'Added weight');
  });

  test('sets per week: every week from the first to the last, one without the exercise at 0; '
      'a left and right pair once, warm-ups left out', () {
    final mon = DateTime(2026, 9, 7);
    _workout(mon, 'row', [(30, 10, Side.left), (30, 10, Side.right), (30, 10, Side.left), (30, 10, Side.right)]);
    _workout(mon.add(const Duration(days: 5)), 'row', [(30, 10, Side.left), (30, 10, Side.right)]);
    _workout(mon.add(const Duration(days: 5)), 'row', [(20, 10, null)], type: SetType.warmup);
    _workout(mon.add(const Duration(days: 15)), 'row', [(30, 10, null)]);
    final points = InsightsPlus.series(
        exerciseId: 'row', metric: InsightMetric.setsPerWeek, sessions: _sessions, setsBySession: _sets);
    expect([for (final p in points) p.date], [mon, DateTime(2026, 9, 14), DateTime(2026, 9, 21)]);
    expect([for (final p in points) p.value], [3, 0, 1]);
    // Weeks from Saturday, as in Egypt: that Saturday starts a week.
    final saturdays = InsightsPlus.series(
        exerciseId: 'row',
        metric: InsightMetric.setsPerWeek,
        sessions: _sessions,
        setsBySession: _sets,
        firstWeekday: DateTime.saturday);
    expect([for (final p in saturdays) p.date], [DateTime(2026, 9, 5), DateTime(2026, 9, 12), DateTime(2026, 9, 19)]);
    expect([for (final p in saturdays) p.value], [2, 1, 1]);
  });

  test("left/right balance: each side's best a week, the weaker side and by how much; even within 10%", () {
    final mon = DateTime(2026, 9, 7);
    // Week 1: right 30 × 8 against left 30 × 10.
    _workout(mon, 'row', [(30, 10, Side.left), (30, 8, Side.right)]);
    // A heavier warm-up and a set logged without a side count for neither.
    _workout(mon.add(const Duration(days: 1)), 'row', [(50, 10, Side.right)], type: SetType.warmup);
    _workout(mon.add(const Duration(days: 1)), 'row', [(60, 10, null)]);
    // Week 2: even, the best of two workouts each side.
    _workout(mon.add(const Duration(days: 7)), 'row', [(30, 10, Side.left), (30, 9, Side.right)]);
    _workout(mon.add(const Duration(days: 9)), 'row', [(32.5, 8, Side.left), (30, 10, Side.right)]);
    // Week 3: the left only, so no week to compare.
    _workout(mon.add(const Duration(days: 14)), 'row', [(30, 10, Side.left)]);
    // Bodyweight lunges, by reps: the left behind, trained last.
    _workout(mon.add(const Duration(days: 15)), 'lunge', [(0, 9, Side.left), (0, 12, Side.right)]);
    // A lift never done one side at a time has no balance.
    _workout(mon, 'bench', [(100, 5, null)]);

    final list = InsightsPlus.balance(
      sessions: _sessions,
      setsBySession: _sets,
      trackingOf: (id) => id == 'lunge' ? ExerciseTracking.bodyweight : ExerciseTracking.weightReps,
    );
    expect(list.map((b) => b.exerciseId), ['lunge', 'row'], reason: 'the latest week first');
    final row = list[1];
    expect(row.metric, ExerciseMetric.e1rm);
    expect([for (final w in row.weeks) w.weekStart], [mon, DateTime(2026, 9, 14)]);
    final first = row.weeks.first;
    expect(first.left, closeTo(40, 0.01));
    expect(first.right, closeTo(38, 0.01));
    expect(first.weaker, isNull, reason: '5% apart is even');
    expect(row.latest.left, closeTo(41.17, 0.01), reason: '32.5 × 8 beats 30 × 10');
    expect(row.latest.right, closeTo(40, 0.01));
    expect(row.latest.weaker, isNull);

    final lunge = list.first;
    expect(lunge.metric, ExerciseMetric.mostReps);
    expect(lunge.latest.weaker, Side.left);
    expect(lunge.latest.gap, closeTo(0.25, 0.001));
    expect(SideWeek(DateTime(2026), left: 90, right: 100).weaker, Side.left, reason: '10% is the line');
    expect(SideWeek(DateTime(2026), left: 100, right: 91).weaker, isNull);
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
