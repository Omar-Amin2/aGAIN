// Volume by how an exercise is logged (logging.md §17): bodyweight work
// counts the lifter's body weight on the day, assisted work takes the
// assistance off it, a weight per dumbbell counts twice, warm-ups, holds and
// runs add nothing, and Settings' switch turns the body weight off (§17.6).
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/bodyweight_timeline.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats/volume_rules.dart';
import 'package:workout_tracker/services/stats_service.dart';

const _pullUp = Exercise(
  id: 'pullup',
  name: 'Pull-up',
  muscleGroup: MuscleGroups.back,
  equipmentType: 'Bodyweight',
  tracking: ExerciseTracking.bodyweight,
  bodyweightFactor: 1,
);
const _pushUp = Exercise(
  id: 'pushup',
  name: 'Push-up',
  muscleGroup: MuscleGroups.chest,
  equipmentType: 'Bodyweight',
  tracking: ExerciseTracking.bodyweight,
  bodyweightFactor: 0.65,
);
const _crunch = Exercise(
  id: 'crunch',
  name: 'Crunch',
  muscleGroup: MuscleGroups.core,
  equipmentType: 'Bodyweight',
  tracking: ExerciseTracking.bodyweight,
);
const _assisted = Exercise(
  id: 'assisted',
  name: 'Assisted Pull-up',
  muscleGroup: MuscleGroups.back,
  equipmentType: 'Machine',
  tracking: ExerciseTracking.assisted,
  bodyweightFactor: 1,
);
const _curl = Exercise(
  id: 'curl',
  name: 'Dumbbell Curl',
  muscleGroup: MuscleGroups.arms,
  equipmentType: 'Dumbbell',
  loadCount: 2,
);
const _bench = Exercise(id: 'bench', name: 'Bench', muscleGroup: MuscleGroups.chest, equipmentType: 'Barbell');
const _plank = Exercise(
  id: 'plank',
  name: 'Plank',
  muscleGroup: MuscleGroups.core,
  equipmentType: 'Bodyweight',
  tracking: ExerciseTracking.duration,
);
const _run = Exercise(
  id: 'run',
  name: 'Run',
  muscleGroup: MuscleGroups.legs,
  equipmentType: 'Other',
  tracking: ExerciseTracking.cardio,
);

final _all = {for (final e in [_pullUp, _pushUp, _crunch, _assisted, _curl, _bench, _plank, _run]) e.id: e};

var _n = 0;
SetEntry _set(String exercise, int reps, double kg,
        {SetType type = SetType.normal, String session = 's', int? seconds, double? meters}) =>
    SetEntry(
      id: 'set-${_n++}',
      sessionId: session,
      exerciseId: exercise,
      actualReps: reps,
      actualWeight: kg,
      setNumber: 1,
      setType: type,
      durationSeconds: seconds,
      distanceM: meters,
    );

BodyMeasurement _weighIn(double kg, DateTime at) =>
    BodyMeasurement(id: 'w-$kg', kind: MeasurementKind.weight, value: kg, measuredAt: at);

void main() {
  final day = DateTime(2026, 9, 10, 18);
  final timeline = BodyweightTimeline([_weighIn(80, DateTime(2026, 9, 1, 7))]);
  final rules = VolumeRules(exercises: _all, bodyweight: timeline);

  group('effectiveLoadKg and volumeKg (§17)', () {
    test('pull-ups with a body weight logged count it, plus any added weight', () {
      expect(VolumeRules.effectiveLoadKg(_set('pullup', 10, 0), _pullUp, 80), 80);
      expect(VolumeRules.volumeKg(_set('pullup', 10, 0), _pullUp, 80), 800);
      expect(VolumeRules.volumeKg(_set('pullup', 5, 10), _pullUp, 80), 450, reason: '(80 + 10) × 5');
      expect(rules.setVolumeKg(_set('pullup', 10, 0), on: day), 800);
    });

    test('push-ups count 65% of the body weight', () {
      expect(VolumeRules.volumeKg(_set('pushup', 20, 0), _pushUp, 80), closeTo(20 * 52, 1e-9));
    });

    test('without a body weight only the added weight counts', () {
      expect(VolumeRules.volumeKg(_set('pullup', 10, 0), _pullUp, null), 0);
      expect(VolumeRules.volumeKg(_set('pullup', 5, 10), _pullUp, null), 50);
      final none = VolumeRules(exercises: _all, bodyweight: BodyweightTimeline(const []));
      expect(none.setVolumeKg(_set('pullup', 5, 10), on: day), 50);
      expect(const VolumeRules(exercises: {'pullup': _pullUp}).setVolumeKg(_set('pullup', 10, 0), on: day), 0,
          reason: 'no timeline at all');
    });

    test('a bodyweight exercise with no share (a crunch) never adds body weight', () {
      expect(VolumeRules.volumeKg(_set('crunch', 20, 0), _crunch, 80), 0);
      expect(VolumeRules.volumeKg(_set('crunch', 10, 5), _crunch, 80), 50);
    });

    test('assisted work takes the assistance off the body weight', () {
      expect(VolumeRules.effectiveLoadKg(_set('assisted', 8, 20), _assisted, 80), 60);
      expect(VolumeRules.volumeKg(_set('assisted', 8, 20), _assisted, 80), 480);
      expect(VolumeRules.volumeKg(_set('assisted', 8, 90), _assisted, 80), 0, reason: 'never below 0');
      expect(VolumeRules.effectiveLoadKg(_set('assisted', 8, 20), _assisted, null), isNull,
          reason: 'no body weight to take the help from');
      expect(VolumeRules.volumeKg(_set('assisted', 8, 20), _assisted, null), 0);
      expect(VolumeRules.effectiveLoadKg(_set('assisted', 8, 20), _assisted.copyWith(bodyweightFactor: 0), 80),
          isNull);
    });

    test('load_count 2 counts a weight per dumbbell twice', () {
      expect(VolumeRules.volumeKg(_set('curl', 10, 20), _curl, 80), 400);
      expect(VolumeRules.volumeKg(_set('curl', 10, 20), _curl.copyWith(loadCount: 1), 80), 200);
      expect(VolumeRules.effectiveLoadKg(_set('curl', 10, 20), _curl, 80), 20, reason: 'the load stays per dumbbell');
    });

    test('warm-ups give 0; drop and failure sets count', () {
      expect(VolumeRules.volumeKg(_set('bench', 10, 60, type: SetType.warmup), _bench, 80), 0);
      expect(VolumeRules.volumeKg(_set('pullup', 10, 0, type: SetType.warmup), _pullUp, 80), 0);
      expect(VolumeRules.volumeKg(_set('bench', 10, 60, type: SetType.drop), _bench, 80), 600);
      expect(VolumeRules.volumeKg(_set('bench', 10, 60, type: SetType.failure), _bench, 80), 600);
    });

    test('a hold or a run adds no load volume', () {
      expect(VolumeRules.effectiveLoadKg(_set('plank', 0, 10, seconds: 60), _plank, 80), isNull);
      expect(VolumeRules.volumeKg(_set('plank', 0, 10, seconds: 60), _plank, 80), 0);
      expect(VolumeRules.volumeKg(_set('run', 0, 0, seconds: 1500, meters: 5000), _run, 80), 0);
    });

    test('weight and reps count as logged; an exercise the rules don\'t know too', () {
      expect(rules.setVolumeKg(_set('bench', 5, 100), on: day), 500);
      expect(rules.setVolumeKg(_set('mystery', 5, 100), on: day), 500);
      expect(VolumeRules.plain.setVolumeKg(_set('pullup', 10, 0), on: day), 0,
          reason: 'without exercises, reps × weight as before v6');
      expect(VolumeRules.plain.setVolumeKg(_set('curl', 10, 20)), 200);
    });
  });

  group('the body weight of the workout\'s day', () {
    final weighIns = BodyweightTimeline([
      _weighIn(80, DateTime(2026, 9, 1, 7)),
      _weighIn(78, DateTime(2026, 9, 20, 7)),
    ], profileWeightKg: 90);
    final byDay = VolumeRules(exercises: _all, bodyweight: weighIns);
    double pullUps(DateTime on) => byDay.setVolumeKg(_set('pullup', 10, 0), on: on);

    test('the latest weigh-in on or before the day, else the earliest after it', () {
      expect(pullUps(DateTime(2026, 9, 10)), 800);
      expect(pullUps(DateTime(2026, 9, 20, 6, 30)), 780, reason: 'a weigh-in counts for its whole day');
      expect(pullUps(DateTime(2026, 9, 25)), 780);
      expect(pullUps(DateTime(2026, 8, 1)), 800, reason: 'before the first weigh-in, the first');
      expect(byDay.bodyweightOn(DateTime(2026, 9, 25)), 78);
    });

    test('the profile weight stands in when there are no weigh-ins', () {
      final profile = VolumeRules(exercises: _all, bodyweight: BodyweightTimeline(const [], profileWeightKg: 75));
      expect(profile.setVolumeKg(_set('pullup', 10, 0), on: day), 750);
    });

    test('without a day, no body weight is counted', () {
      expect(byDay.setVolumeKg(_set('pullup', 10, 0)), 0);
      expect(byDay.setVolumeKg(_set('pullup', 5, 10)), 50);
    });

    test('totals weigh each workout on its own day', () {
      final sessions = [
        WorkoutSession(id: 'a', date: DateTime(2026, 9, 10, 18), durationSeconds: 60),
        WorkoutSession(id: 'b', date: DateTime(2026, 9, 22, 18), durationSeconds: 60),
      ];
      final sets = {
        'a': [_set('pullup', 10, 0, session: 'a'), _set('bench', 5, 100, session: 'a')],
        'b': [_set('pullup', 10, 0, session: 'b')],
      };
      expect(
          StatsService.historyVolume(sessions: sessions, setsBySession: sets, rules: byDay), 800 + 500 + 780);
      expect(StatsService.totalVolume(sets['a']!, rules: byDay, on: sessions[0].date), 1300);
      expect(StatsService.totalVolume(sets['a']!), 500, reason: 'plain rules: reps × weight');
      final weeks = StatsService.weeklyVolume(
          sessions: sessions, setsBySession: sets, now: DateTime(2026, 9, 23), weeks: 3, rules: byDay);
      expect(weeks.map((w) => w.volume), [1300, 0, 780]);
      final groups = StatsService.volumeByMuscleGroup(sets.values.expand((s) => s), _all,
          rules: byDay, sessionDates: {for (final s in sessions) s.id: s.date});
      expect({for (final g in groups) g.key: g.value}, {MuscleGroups.back: 1580, MuscleGroups.chest: 500});
    });

    test('a deleted workout adds nothing to the history\'s volume', () {
      final sessions = [
        WorkoutSession(id: 'a', date: day, durationSeconds: 60),
        WorkoutSession(id: 'gone', date: day, durationSeconds: 60, deletedAt: day),
      ];
      final sets = {
        'a': [_set('bench', 5, 100, session: 'a')],
        'gone': [_set('bench', 5, 100, session: 'gone')],
      };
      expect(StatsService.historyVolume(sessions: sessions, setsBySession: sets, rules: rules), 500);
    });
  });

  group('Settings\' "Count body weight in volume" switched off', () {
    final off = VolumeRules(exercises: _all, bodyweight: timeline, countBodyweight: false);

    test('bodyweight work counts only its added weight, assisted work nothing', () {
      expect(off.setVolumeKg(_set('pullup', 10, 0), on: day), 0);
      expect(off.setVolumeKg(_set('pullup', 5, 10), on: day), 50);
      expect(off.setVolumeKg(_set('assisted', 8, 20), on: day), 0);
      expect(off.bodyweightOn(day), isNull);
    });

    test('everything else is unchanged', () {
      expect(off.setVolumeKg(_set('bench', 5, 100), on: day), 500);
      expect(off.setVolumeKg(_set('curl', 10, 20), on: day), 400);
    });
  });

  test('the rule each bodyweight exercise\'s details say (§17.2)', () {
    expect(VolumeRules.bodyweightRule(_pullUp), 'Counts 100% of your body weight plus added weight');
    expect(VolumeRules.bodyweightRule(_pushUp), 'Counts 65% of your body weight plus added weight');
    expect(VolumeRules.bodyweightRule(_crunch), startsWith('Counts only added weight'));
    expect(VolumeRules.bodyweightRule(_assisted), 'Counts 100% of your body weight minus the assistance');
    expect(VolumeRules.bodyweightRule(_assisted.copyWith(bodyweightFactor: 0)), startsWith('Counts no volume'));
    expect(VolumeRules.bodyweightRule(_bench), isNull);
    expect(VolumeRules.bodyweightRule(_plank), isNull);
  });
}
