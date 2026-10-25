import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/utils/date_grouping.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/barbell.dart';

void main() {
  // Wednesday.
  final now = DateTime(2026, 9, 30, 18);

  WorkoutSession session(String id, DateTime date) =>
      WorkoutSession(id: id, date: date, durationSeconds: 1800);

  test("the summary's goals met: a weekly goal by the week the workout started in (F96)", () {
    const weekly = Goal(id: 'g', type: GoalType.weeklySessionCount, targetValue: 2);
    // Sunday 23:30, the week before Monday's.
    final late = session('late', DateTime(2026, 9, 27, 23, 30));
    final sessions = [session('sat', DateTime(2026, 9, 26, 10)), late, session('mon', DateTime(2026, 9, 28, 9))];
    expect(StatsService.goalsMetBy(goals: [weekly], session: late, sessions: sessions, setsBySession: const {}),
        [weekly]);
    expect(
        StatsService.goalsMetBy(goals: [weekly], session: sessions.last, sessions: sessions, setsBySession: const {}),
        isEmpty, reason: "Monday's week has one");
  });

  test("a reached 1RM goal's next target: a round step at least 2.5% up, in the lifter's unit (F96)", () {
    expect(StatsService.nextOneRepMaxTarget(100, 100, WeightUnit.kg), 102.5);
    expect(StatsService.nextOneRepMaxTarget(110, 116.7, WeightUnit.kg), 120);
    expect(WeightUnit.lb.fromKg(StatsService.nextOneRepMaxTarget(WeightUnit.lb.toKg(225), 0, WeightUnit.lb)),
        closeTo(235, 1e-6));
  });
  SetEntry s(String session, String exercise, int reps, double weight, int n) => SetEntry(
        id: '$session-$exercise-$n',
        sessionId: session,
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: weight,
        setNumber: n,
      );

  final sessions = [
    session('a', DateTime(2026, 9, 14, 9)), // 2 weeks ago
    session('b', DateTime(2026, 9, 22, 9)), // last week
    session('c', DateTime(2026, 9, 29, 9)), // this week (Tue)
  ];
  final sets = {
    'a': [s('a', 'bench', 5, 80, 1), s('a', 'squat', 5, 100, 1)],
    'b': [s('b', 'bench', 5, 82.5, 1), s('b', 'bench', 5, 80, 2)],
    'c': [s('c', 'bench', 3, 90, 1)],
  };

  test('Epley 1RM', () {
    expect(StatsService.estimatedOneRepMax(100, 1), 100);
    expect(StatsService.estimatedOneRepMax(100, 10), closeTo(133.33, 0.01));
    expect(StatsService.estimatedOneRepMax(0, 5), 0);
  });

  test('weekly volume buckets by Monday-start weeks', () {
    final weeks = StatsService.weeklyVolume(
        sessions: sessions, setsBySession: sets, now: now, weeks: 3);
    expect(weeks.map((w) => w.weekStart),
        [DateTime(2026, 9, 14), DateTime(2026, 9, 21), DateTime(2026, 9, 28)]);
    expect(weeks.map((w) => w.volume), [900, 812.5, 270]);
    expect(weeks.map((w) => w.sets), [2, 2, 1]);
    expect(weeks.map((w) => w.sessions), [1, 1, 1]);
  });

  test('weekly time trained adds up the workouts\' lengths', () {
    final timed = [
      WorkoutSession(id: 'x', date: DateTime(2026, 9, 29, 9), durationSeconds: 3000),
      WorkoutSession(id: 'y', date: DateTime(2026, 9, 30, 9), durationSeconds: 2400),
    ];
    final weeks =
        StatsService.weeklyVolume(sessions: timed, setsBySession: const {}, now: now, weeks: 2);
    expect(weeks.map((w) => w.durationSeconds), [0, 5400]);
    expect(weeks.last.sets, 0, reason: 'no sets logged');
  });

  test('volume by muscle group', () {
    final lib = {
      'bench': const Exercise(id: 'bench', name: 'Bench', muscleGroup: 'Chest', equipmentType: 'Barbell'),
      'squat': const Exercise(id: 'squat', name: 'Squat', muscleGroup: 'Legs', equipmentType: 'Barbell'),
    };
    final groups = StatsService.volumeByMuscleGroup(sets.values.expand((x) => x), lib);
    expect(groups.first.key, 'Chest');
    expect(groups.first.value, 400 + 412.5 + 400 + 270);
    expect(groups.last.key, 'Legs');
  });

  test('PRs count improvements after the baseline', () {
    final prs = StatsService.personalRecords(sessions: sessions, setsBySession: sets);
    // bench: 80x5 baseline -> 82.5x5 PR -> 80x5 no -> 90x3 PR. squat: baseline only.
    expect(prs.prEvents, 2);
    final bench = prs.records.firstWhere((r) => r.exerciseId == 'bench');
    expect(bench.bestOneRepMax, closeTo(99, 0.01));
    expect(bench.heaviestWeight, 90);
    expect(bench.achievedOn, DateTime(2026, 9, 29, 9));
  });

  test('1RM progression takes best set per session', () {
    final pts = StatsService.oneRepMaxProgression(
        exerciseId: 'bench', sessions: sessions.reversed.toList(), setsBySession: sets);
    expect(pts.map((p) => p.value.toStringAsFixed(1)), ['93.3', '96.3', '99.0']);
  });

  test('goal progress is computed from history', () {
    final weekly = StatsService.goalProgress(
      goal: const Goal(id: 'g', type: GoalType.weeklySessionCount, targetValue: 3),
      sessions: sessions,
      setsBySession: sets,
      now: now,
    );
    expect(weekly.current, 1);
    expect(weekly.fraction, closeTo(1 / 3, 1e-9));

    final oneRm = StatsService.goalProgress(
      goal: const Goal(id: 'g', type: GoalType.targetOneRepMax, targetValue: 90, targetExerciseId: 'bench'),
      sessions: sessions,
      setsBySession: sets,
      now: now,
    );
    expect(oneRm.achieved, isTrue);
    expect(oneRm.fraction, 1);
  });

  test('PRs count at most once per exercise per session', () {
    final ramp = {
      'a': [s('a', 'bench', 5, 80, 1), s('a', 'squat', 5, 100, 1)],
      // Every bench set beats the one before, and squat beats twice too.
      'b': [
        s('b', 'bench', 5, 85, 1),
        s('b', 'bench', 5, 90, 2),
        s('b', 'bench', 5, 95, 3),
        s('b', 'squat', 5, 105, 1),
        s('b', 'squat', 5, 110, 2),
      ],
      // Heavier again, once.
      'c': [s('c', 'bench', 5, 97.5, 1)],
    };
    final prs = StatsService.personalRecords(sessions: sessions, setsBySession: ramp);
    expect(prs.prEvents, 3, reason: 'bench and squat in b, bench in c');
    final bench = prs.records.firstWhere((r) => r.exerciseId == 'bench');
    expect(bench.bestOneRepMax, closeTo(97.5 * (1 + 5 / 30), 0.01));
    expect(bench.achievedOn, DateTime(2026, 9, 29, 9));
    final squat = prs.records.firstWhere((r) => r.exerciseId == 'squat');
    expect(squat.heaviestWeight, 110);
  });

  test('1RM goals ignore sets from workouts that are not finished', () {
    // HistoryStore.setsBySession also holds an interrupted workout's sets,
    // but that workout is not in the finished list.
    final withUnfinished = {
      ...sets,
      'unfinished': [s('unfinished', 'bench', 1, 120, 1)],
    };
    final oneRm = StatsService.goalProgress(
      goal: const Goal(id: 'g', type: GoalType.targetOneRepMax, targetValue: 110, targetExerciseId: 'bench'),
      sessions: sessions,
      setsBySession: withUnfinished,
      now: now,
    );
    expect(oneRm.current, closeTo(99, 0.01), reason: '90 × 3 from session c, not the 120 single');
    expect(oneRm.achieved, isFalse);
  });

  test('history grouping by day/week/month', () {
    final byWeek = groupSessions(sessions, HistoryPeriod.week, now: now);
    expect(byWeek.map((g) => g.label), ['This week', 'Last week', 'Week of Sep 14']);
    final byMonth = groupSessions(
        [...sessions, session('d', DateTime(2026, 8, 3))], HistoryPeriod.month, now: now);
    expect(byMonth.map((g) => g.label), ['This month', 'August 2026']);
    expect(byMonth.first.sessions.map((s) => s.id), ['c', 'b', 'a']);
    final byDay = groupSessions(sessions, HistoryPeriod.day, now: DateTime(2026, 9, 29, 20));
    expect(byDay.first.label, 'Today');
  });

  test('unit conversion round-trips', () {
    expect(WeightUnit.lb.toKg(WeightUnit.lb.fromKg(100)), closeTo(100, 1e-9));
    expect(WeightUnit.lb.format(100), '220.5 lb');
    expect(WeightUnit.kg.format(62.5), '62.5 kg');
    expect(formatCompact(12500), '12.5k');
  });

  test('plate math loads competition plates per side', () {
    final load = PlateMath.load(100, WeightUnit.kg);
    expect(load.perSide.map((p) => p.weight), [25, 15]);
    expect(load.unloadable, 0);
    expect(PlateMath.load(20, WeightUnit.kg).isEmptyBar, isTrue);
    expect(PlateMath.load(61, WeightUnit.kg).unloadable, closeTo(1, 1e-9));
    // 225 lb = 45 bar + 2 x 90 (45+45)
    final lb = PlateMath.load(WeightUnit.lb.toKg(225), WeightUnit.lb);
    expect(lb.perSide.map((p) => p.weight), [55, 35]);
  });

  test('the plates read on one line, bar first, counting plates on the whole bar', () {
    expect(plateSummary(75, WeightUnit.kg), '20 + 2×25 + 2×2.5');
    expect(plateSummary(100, WeightUnit.kg), '20 + 2×25 + 2×15');
    expect(plateSummary(140, WeightUnit.kg), '20 + 4×25 + 2×10');
    expect(plateSummary(20, WeightUnit.kg), 'Empty bar (20 kg)');
    expect(plateSummary(10, WeightUnit.kg), 'Lighter than the 20 kg bar');
    expect(plateSummary(61, WeightUnit.kg), '20 + 2×20 + 1 micro');
    expect(plateSummary(WeightUnit.lb.toKg(225), WeightUnit.lb), '45 + 2×55 + 2×35');
  });

  test('a left + right pair counts as one set', () {
    SetEntry e(int n, Side? side) => SetEntry(
        id: '$n$side', sessionId: 's', exerciseId: 'lunge', actualReps: 8,
        actualWeight: 20, setNumber: n, side: side);
    expect(StatsService.setCount([e(1, Side.left), e(1, Side.right), e(2, Side.left)]), 2);
  });

  test("an imported exercise's second card counts its own sets; the banner's count takes "
      'warm-ups too', () {
    SetEntry e(int n, {int card = 0, SetType type = SetType.normal}) => SetEntry(
        id: '$card-$n', sessionId: 's', exerciseId: 'bench', actualReps: 5, actualWeight: 60,
        setNumber: n, occurrence: card, setType: type);
    final twoCards = [e(1), e(2), e(3), e(1, card: 1), e(2, card: 1), e(3, card: 1)];
    expect(StatsService.setCount(twoCards), 6, reason: 'Hevy numbers each card from 1');
    final warmupsOnly = [e(1, type: SetType.warmup), e(2, type: SetType.warmup)];
    expect(StatsService.setCount(warmupsOnly), 0, reason: 'warm-ups are no working sets');
    expect(StatsService.loggedCount(warmupsOnly), 2, reason: 'but they are saved');
  });

  test('the bundled library asset parses', () {
    final seed = LibrarySeed.parse(File('assets/data/exercises.json').readAsStringSync());
    expect(seed.exercises.length, greaterThan(800));
    expect(seed.seedDetails.keys, contains('seed-back-squat'));
    expect(seed.exercises.map((e) => e.muscleGroup).toSet(), MuscleGroups.all.toSet());
    expect(seed.exercises.every((e) => e.id.startsWith('fedb-') || e.id.startsWith('again-')), isTrue,
        reason: "free-exercise-db's, then the app's own");
  });
}
