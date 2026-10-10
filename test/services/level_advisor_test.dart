// Levelling up (roadmap §4.10, §4.13 `level_advisor_test`): the floors, the
// rules (stalled lifts or controls turned on by hand; RPE logged), and when
// the summary's card may show (a week at the level, 14 days apart, "Not now"
// for 28 days, at most 2 per transition, none for 8 weeks after switching
// down, never for Advanced).
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/level_advisor.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/state/training_profile.dart';

final _now = DateTime(2026, 10, 9, 18);

const _squat = 'seed-back-squat';
const _bench = 'seed-bench-press';
const _row = 'fedb-Bent_Over_Barbell_Row';

/// 3 × 5 of each lift: what a miss is measured against.
final _items = [
  for (final (i, id) in [_squat, _bench, _row].indexed)
    RoutineExercise(
      id: 'item-$id',
      routineId: 'r',
      exerciseId: id,
      targetSets: 3,
      targetReps: 5,
      targetWeight: 60,
      orderInRoutine: i,
    ),
];

/// Finished workouts, newest first, with their sets, as HistoryStore has
/// them.
class _History {
  final sessions = <WorkoutSession>[];
  final sets = <String, List<SetEntry>>{};

  /// A workout [daysAgo] days before [_now]: [lifts] gives each exercise's
  /// sets as (kg, reps), [rpe] rates every working set, [warmups] adds
  /// that many warm-ups first.
  void add(int daysAgo, Map<String, List<(double, int)>> lifts, {double? rpe, int warmups = 0}) {
    final id = 'w${sessions.length}';
    final date = _now.subtract(Duration(days: daysAgo));
    final entries = <SetEntry>[];
    for (final MapEntry(key: exercise, value: done) in lifts.entries) {
      var n = 0;
      for (var w = 0; w < warmups; w++) {
        entries.add(SetEntry(
            id: '$id-$exercise-w$w', sessionId: id, exerciseId: exercise, actualReps: 5, actualWeight: 20,
            setNumber: ++n, setType: SetType.warmup, loggedAt: date));
      }
      for (final (kg, reps) in done) {
        entries.add(SetEntry(
            id: '$id-$exercise-$n', sessionId: id, exerciseId: exercise, actualReps: reps, actualWeight: kg,
            setNumber: ++n, rpe: rpe, loggedAt: date.add(Duration(minutes: n))));
      }
    }
    sessions
      ..add(WorkoutSession(id: id, date: date, durationSeconds: 3000, finishedAt: date))
      ..sort((a, b) => b.date.compareTo(a.date));
    sets[id] = entries;
  }

  /// [count] workouts of every lift hitting 3 × 5 at 60 kg, every [every]
  /// days back from [from] days ago.
  void hits(int count, {int from = 1, int every = 4, double? rpe}) {
    for (var i = 0; i < count; i++) {
      add(from + i * every, {for (final id in [_squat, _bench, _row]) id: [(60, 5), (60, 5), (60, 5)]}, rpe: rpe);
    }
  }

  LevelReadiness? evaluate(ExperienceLevel level,
          {DateTime? since, Map<Feature, bool> overrides = const {}, EffortScale? effort}) =>
      LevelAdvisor.evaluate(
        level: level,
        since: since,
        sessions: sessions,
        setsBySession: sets,
        items: _items,
        overrides: overrides,
        chosenEffortScale: effort,
        now: _now,
      );
}

DateTime _weeksAgo(int weeks) => _now.subtract(Duration(days: weeks * 7));

/// [lift] missing its reps (3 × 4 at 60 kg) in [count] workouts, from
/// [from] days ago back.
void _misses(_History h, String lift, int count, {int from = 1}) {
  for (var i = 0; i < count; i++) {
    h.add(from + i, {lift: [(60, 4), (60, 4), (60, 4)]});
  }
}

void main() {
  group('Beginner → Intermediate', () {
    test('ready at 6 weeks, 12 workouts and 2 stalled lifts', () {
      final h = _History()..hits(10, from: 6);
      _misses(h, _squat, 3);
      _misses(h, _bench, 3, from: 7);
      final r = h.evaluate(ExperienceLevel.beginner, since: _weeksAgo(6))!;
      expect((r.from, r.to), (ExperienceLevel.beginner, ExperienceLevel.intermediate));
      expect((r.weeks, r.workouts), (6, 16));
      expect(r.stalled, [_squat, _bench], reason: 'in routine order');
      expect((r.floorsMet, r.signalMet, r.ready), (true, true, true));
    });

    test('the floors: under 6 weeks, or under 12 workouts, is not ready whatever stalled', () {
      final h = _History()..hits(6, from: 6);
      _misses(h, _squat, 3);
      _misses(h, _bench, 3, from: 7);
      // 12 workouts, 5 weeks.
      final early = h.evaluate(ExperienceLevel.beginner, since: _now.subtract(const Duration(days: 41)))!;
      expect((early.weeks, early.workouts, early.signalMet, early.ready), (5, 12, true, false));
      // 6 weeks, but only the workouts since the level was set count: 11.
      final h2 = _History()..hits(5, from: 6);
      _misses(h2, _squat, 3);
      _misses(h2, _bench, 3, from: 7);
      h2.add(50, {_squat: [(60, 5)]});
      final few = h2.evaluate(ExperienceLevel.beginner, since: _weeksAgo(6))!;
      expect((few.weeks, few.workouts, few.ready), (6, 11, false));
    });

    test('one stalled lift is not enough; misses older than 6 weeks, or not in a row, do not count', () {
      final h = _History()..hits(12, from: 50);
      _misses(h, _squat, 3);
      expect(h.evaluate(ExperienceLevel.beginner, since: _weeksAgo(10))!.stalled, [_squat]);
      expect(h.evaluate(ExperienceLevel.beginner, since: _weeksAgo(10))!.ready, isFalse);

      // The bench's three misses were 7 weeks ago.
      _misses(h, _bench, 3, from: 45);
      expect(h.evaluate(ExperienceLevel.beginner, since: _weeksAgo(10))!.stalled, [_squat]);

      // The row missed twice, hit, missed once: no streak of 3.
      h
        ..add(20, {_row: [(60, 4), (60, 4), (60, 4)]})
        ..add(19, {_row: [(60, 4), (60, 4), (60, 4)]})
        ..add(18, {_row: [(60, 5), (60, 5), (60, 5)]})
        ..add(17, {_row: [(60, 4), (60, 4), (60, 4)]});
      expect(h.evaluate(ExperienceLevel.beginner, since: _weeksAgo(10))!.stalled, [_squat]);
    });

    test('a stall that ended in a deload still counts; short workouts are neutral', () {
      final h = _History()..hits(12, from: 50);
      // Squat: three misses at 60, the deload to 52.5, hits since.
      for (var d = 30; d > 27; d--) {
        h.add(d, {_squat: [(60, 4), (60, 4), (60, 4)]});
      }
      h
        ..add(25, {_squat: [(52.5, 5), (52.5, 5), (52.5, 5)]})
        ..add(22, {_squat: [(55, 5), (55, 5), (55, 5)]});
      // Bench: miss, a 2-set workout (neither), miss, miss.
      h
        ..add(12, {_bench: [(60, 4), (60, 4), (60, 4)]})
        ..add(11, {_bench: [(60, 5), (60, 5)]})
        ..add(10, {_bench: [(60, 3), (60, 3), (60, 3)]})
        ..add(9, {_bench: [(60, 4), (60, 4), (60, 4)]});
      final r = h.evaluate(ExperienceLevel.beginner, since: _weeksAgo(10))!;
      expect(r.stalled, [_squat, _bench]);
      expect(r.ready, isTrue);
    });

    test('or 2 Intermediate controls turned on by hand (RPE ratings count as one)', () {
      final h = _History()..hits(12, from: 2);
      final since = _weeksAgo(7);
      expect(h.evaluate(ExperienceLevel.beginner, since: since)!.ready, isFalse);
      expect(
          h.evaluate(ExperienceLevel.beginner,
              since: since, overrides: {Feature.restControls: true, Feature.strengthCharts: true})!,
          isA<LevelReadiness>()
              .having((r) => r.controls, 'controls', [Feature.restControls, Feature.strengthCharts])
              .having((r) => r.ready, 'ready', isTrue));
      final one = h.evaluate(ExperienceLevel.beginner, since: since, overrides: {Feature.setTypePicker: true})!;
      expect((one.controlsOn, one.ready), (1, false));
      final withRpe = h.evaluate(ExperienceLevel.beginner,
          since: since, overrides: {Feature.setTypePicker: true}, effort: EffortScale.rir)!;
      expect((withRpe.controlsOn, withRpe.ready), (2, true));
      // Turning Beginner's own help off isn't an Intermediate control.
      final off = h.evaluate(ExperienceLevel.beginner,
          since: since, overrides: {Feature.formCues: false, Feature.autoApplyProgression: false})!;
      expect((off.controlsOn, off.ready), (0, false));
      // Easy / Good / Hard picked is Beginner's own scale.
      expect(h.evaluate(ExperienceLevel.beginner, since: since, effort: EffortScale.simple)!.ratesInRpe, isFalse);
    });

    test('with no level date, the time counts from the first workout', () {
      final h = _History()..hits(12, from: 2, every: 4);
      final r = h.evaluate(ExperienceLevel.beginner)!;
      expect(r.since, _now.subtract(const Duration(days: 46)));
      expect((r.weeks, r.workouts), (6, 12));
      final none = _History().evaluate(ExperienceLevel.beginner)!;
      expect((none.weeks, none.workouts, none.ready), (0, 0, false));
    });
  });

  group('Intermediate → Advanced', () {
    test('ready at 16 weeks and 40 workouts with an RPE on half the working sets of 4 weeks', () {
      final h = _History()
        ..hits(30, from: 30, every: 3)
        ..hits(10, from: 1, every: 2, rpe: 8);
      final r = h.evaluate(ExperienceLevel.intermediate, since: _weeksAgo(17))!;
      expect((r.from, r.to), (ExperienceLevel.intermediate, ExperienceLevel.advanced));
      expect((r.weeks, r.workouts), (17, 40));
      expect((r.rpeSets, r.workingSets), (90, 90), reason: 'only the last 4 weeks');
      expect(r.ready, isTrue);
    });

    test('under half rated, too few weeks or workouts: not ready; warm-ups never count', () {
      final h = _History()
        ..hits(30, from: 30, every: 3)
        ..hits(5, from: 1, every: 2, rpe: 8)
        ..hits(6, from: 11, every: 2);
      final r = h.evaluate(ExperienceLevel.intermediate, since: _weeksAgo(20))!;
      expect((r.rpeSets, r.workingSets, r.ready), (45, 99, false));

      final half = _History()
        ..hits(30, from: 30, every: 3)
        ..hits(5, from: 1, every: 2, rpe: 8)
        ..hits(5, from: 11, every: 2);
      expect(half.evaluate(ExperienceLevel.intermediate, since: _weeksAgo(20))!.ready, isTrue,
          reason: 'exactly half');
      expect(half.evaluate(ExperienceLevel.intermediate, since: _weeksAgo(15))!.ready, isFalse);

      final warm = _History()..hits(39, from: 1, every: 2, rpe: 8);
      warm.add(0, {_squat: [(60, 5)]}, warmups: 3);
      final w = warm.evaluate(ExperienceLevel.intermediate, since: _weeksAgo(20))!;
      expect((w.workouts, w.workingSets - w.rpeSets), (40, 1), reason: 'the 3 warm-ups left out');
    });

    test('Advanced has nowhere to go: no readiness', () {
      final h = _History()..hits(60, from: 1, every: 2, rpe: 8);
      expect(h.evaluate(ExperienceLevel.advanced, since: _weeksAgo(40)), isNull);
    });
  });

  group('when the card may show', () {
    LevelReadiness ready({DateTime? since}) => LevelReadiness(
          from: ExperienceLevel.beginner,
          to: ExperienceLevel.intermediate,
          since: since ?? _weeksAgo(8),
          weeks: 8,
          workouts: 20,
          stalled: const [_squat, _bench],
        );

    bool may(LevelReadiness r, [LevelUpState state = const LevelUpState()]) =>
        LevelAdvisor.mayPrompt(r, state, now: _now);

    test('only when ready', () {
      expect(may(ready()), isTrue);
      expect(
          may(LevelReadiness(
              from: ExperienceLevel.beginner,
              to: ExperienceLevel.intermediate,
              since: _weeksAgo(8),
              weeks: 8,
              workouts: 20,
              stalled: const [_squat])),
          isFalse,
          reason: 'one stalled lift');
    });

    test('at least 7 days after the level was set', () {
      expect(may(ready(since: _now.subtract(const Duration(days: 6)))), isFalse);
      expect(may(ready(since: _now.subtract(const Duration(days: 7)))), isTrue);
    });

    test('at least 14 days apart', () {
      expect(may(ready(), LevelUpState(lastShownAt: _now.subtract(const Duration(days: 13)))), isFalse);
      expect(may(ready(), LevelUpState(lastShownAt: _now.subtract(const Duration(days: 14)))), isTrue);
    });

    test('"Not now" puts it off until the snooze runs out', () {
      expect(may(ready(), LevelUpState(snoozedUntil: _now.add(const Duration(days: 1)))), isFalse);
      expect(may(ready(), LevelUpState(snoozedUntil: _now)), isTrue);
      expect(LevelAdvisor.notNow, const Duration(days: 28));
    });

    test('at most 2 per transition', () {
      expect(may(ready(), const LevelUpState(shownCount: 1)), isTrue);
      expect(may(ready(), const LevelUpState(shownCount: 2)), isFalse);
    });

    test('none for 8 weeks after switching down', () {
      expect(may(ready(), LevelUpState(switchedDownAt: _now.subtract(const Duration(days: 55)))), isFalse);
      expect(may(ready(), LevelUpState(switchedDownAt: _now.subtract(const Duration(days: 56)))), isTrue);
    });
  });

  test('longestMissStreak finds a run of misses anywhere, not only the newest', () {
    final h = _History();
    for (var d = 10; d > 7; d--) {
      h.add(d, {_squat: [(60, 4), (60, 4), (60, 4)]});
    }
    h.add(2, {_squat: [(60, 5), (60, 5), (60, 5)]});
    final sessions = ProgressionService.sessionsFrom([for (final s in h.sessions) ...h.sets[s.id]!]);
    expect(ProgressionService.missStreak(sessions, sets: 3, reps: 5), 0, reason: 'the newest is a hit');
    expect(LevelAdvisor.longestMissStreak(sessions, sets: 3, reps: 5), 3);
  });

  group('TrainingProfile', () {
    test('readiness from levelSetAt (else onboarding), and the card state at the current level', () async {
      SharedPreferences.setMockInitialValues({
        'training.level': 'beginner',
        'training.levelSetAt': _weeksAgo(7).millisecondsSinceEpoch,
        'training.onboardedAt': _weeksAgo(20).millisecondsSinceEpoch,
        'training.flag.restControls': true,
        'training.flag.builderAdvanced': true,
        'training.levelUp.count.beginner': 1,
        'training.levelUp.count.intermediate': 2,
      });
      final prefs = await SharedPreferences.getInstance();
      final t = TrainingProfile(prefs);
      final h = _History()..hits(12, from: 2);
      final r = t.readiness(sessions: h.sessions, setsBySession: h.sets, items: _items, now: _now)!;
      expect((r.since, r.weeks, r.controlsOn, r.ready), (_weeksAgo(7), 7, 2, true));
      expect(t.levelUpState.shownCount, 1, reason: "Beginner's count, not Intermediate's");

      await prefs.remove('training.levelSetAt');
      expect(t.readiness(sessions: h.sessions, setsBySession: h.sets, items: _items, now: _now)!.since,
          _weeksAgo(20));
    });

    test('a switch down stamps the 8 quiet weeks; a switch up clears them; a first pick is neither', () async {
      SharedPreferences.setMockInitialValues({});
      final t = TrainingProfile(await SharedPreferences.getInstance());
      await withClock(Clock.fixed(_now), () => t.setLevel(ExperienceLevel.beginner));
      expect(t.levelSwitchedDownAt, isNull, reason: 'none was chosen before: not a switch down');
      await withClock(Clock.fixed(_now), () => t.setLevel(ExperienceLevel.advanced));
      expect(t.levelSwitchedDownAt, isNull);
      await withClock(Clock.fixed(_now), () => t.setLevel(ExperienceLevel.intermediate));
      expect(t.levelSwitchedDownAt, _now);
      expect(t.levelUpState.switchedDownAt, _now);
      await t.setLevel(ExperienceLevel.advanced);
      expect(t.levelSwitchedDownAt, isNull);
    });
  });
}
