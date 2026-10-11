// The exercise detail's numbers: the rep-max table to 20 reps (logging.md
// §18.1, §18.3: "at least r reps" so it never goes up, rows 13–20 from
// high-rep sets, estimates only where no set reached, warm-ups and drops
// left out), and ExerciseStats' metrics, series and records by tracking.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/bodyweight_timeline.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/stats/exercise_stats.dart';
import 'package:workout_tracker/services/stats/volume_rules.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/utils/units.dart';

const _squat = Exercise(id: 'squat', name: 'Squat', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell');

var _n = 0;
SetEntry _set(String session, int reps, double kg,
        {String exercise = 'squat', SetType type = SetType.normal, int number = 1, int? seconds, double? meters}) =>
    SetEntry(
      id: 'set-${_n++}',
      sessionId: session,
      exerciseId: exercise,
      actualReps: reps,
      actualWeight: kg,
      setNumber: number,
      setType: type,
      durationSeconds: seconds,
      distanceM: meters,
    );

WorkoutSession _session(String id, DateTime date, {DateTime? deletedAt}) =>
    WorkoutSession(id: id, date: date, durationSeconds: 3600, finishedAt: date, deletedAt: deletedAt);

List<RepMaxRow> _table(Map<String, List<SetEntry>> sets, {List<WorkoutSession>? sessions}) =>
    StatsService.repMaxTable(
      exerciseId: 'squat',
      sessions: sessions ??
          [for (final (i, id) in sets.keys.indexed) _session(id, DateTime(2026, 9, 1 + i))],
      setsBySession: sets,
    );

void main() {
  group('the rep-max table (§18)', () {
    test('row r is the heaviest set of at least r reps, so it never goes up', () {
      final rows = _table({
        'a': [_set('a', 3, 120), _set('a', 5, 110), _set('a', 8, 90)],
      });
      expect([for (final r in rows.take(8)) r.loadKg], [120, 120, 120, 110, 110, 90, 90, 90]);
      expect([for (final r in rows.take(8)) r.fromReps], [3, 3, 3, 5, 5, 8, 8, 8]);
      for (var i = 1; i < rows.length; i++) {
        expect(rows[i].loadKg, lessThanOrEqualTo(rows[i - 1].loadKg), reason: 'row ${i + 1}');
      }
      expect(rows.first.reps, 1);
      expect(rows.first.date, DateTime(2026, 9, 1));
    });

    test('rows 13 to 20 come from high-rep sets, not estimates', () {
      final rows = _table({
        'a': [_set('a', 5, 100)],
        'b': [_set('b', 15, 60)],
        'c': [_set('c', 20, 40)],
      });
      expect(rows, hasLength(20));
      expect([for (final r in rows.sublist(12, 15)) (r.loadKg, r.fromReps)], [(60, 15), (60, 15), (60, 15)]);
      expect([for (final r in rows.sublist(15)) (r.loadKg, r.fromReps)],
          [(40, 20), (40, 20), (40, 20), (40, 20), (40, 20)]);
      expect(rows.where((r) => r.isEstimate), isEmpty);
      expect(rows[14].date, DateTime(2026, 9, 2));
    });

    test('estimates fill only the rows no set reached, from the best e1RM, never above the row before', () {
      final rows = _table({
        'a': [_set('a', 5, 100)],
      });
      expect(rows, hasLength(20));
      expect(rows.take(5).every((r) => !r.isEstimate && r.loadKg == 100), isTrue);
      final e1rm = 100 * (1 + 5 / 30);
      for (final r in rows.skip(5)) {
        expect(r.isEstimate, isTrue, reason: '${r.reps} reps');
        expect(r.fromReps, isNull);
        expect(r.date, isNull);
        expect(r.loadKg, closeTo(e1rm / (1 + r.reps / 30), 1e-9));
      }
      expect(rows[5].loadKg, lessThan(100));
    });

    test('an estimate is capped by the row above it', () {
      // 1 × 100 (e1RM 100) and 3 × 98 (e1RM 107.8): row 4's estimate,
      // 107.8 / (1 + 4/30) = 95.1, is below 98; capped holds either way.
      final rows = _table({
        'a': [_set('a', 1, 100), _set('a', 3, 98)],
      });
      expect(rows[3].isEstimate, isTrue);
      expect(rows[3].loadKg, lessThanOrEqualTo(rows[2].loadKg));
    });

    test('warm-ups and drop sets are left out; failure sets count', () {
      final rows = _table({
        'a': [
          _set('a', 10, 140, type: SetType.warmup),
          _set('a', 12, 130, type: SetType.drop),
          _set('a', 5, 100),
          _set('a', 6, 95, type: SetType.failure),
        ],
      });
      expect(rows.first.loadKg, 100);
      expect((rows[5].loadKg, rows[5].fromReps), (95, 6));
      expect(rows[6].isEstimate, isTrue, reason: 'no counted set of 7 reps or more');
    });

    test('other exercises and workouts in Recently deleted are left out', () {
      final rows = _table(
        {
          'a': [_set('a', 5, 100), _set('a', 5, 200, exercise: 'bench')],
          'gone': [_set('gone', 5, 150)],
        },
        sessions: [
          _session('a', DateTime(2026, 9, 1)),
          _session('gone', DateTime(2026, 9, 2), deletedAt: DateTime(2026, 9, 3)),
        ],
      );
      expect(rows.first.loadKg, 100);
    });

    test('with no weighted set there are no estimates, only the rows done', () {
      final rows = _table({
        'a': [_set('a', 12, 0)],
      });
      expect(rows, hasLength(12));
      expect(rows.every((r) => r.loadKg == 0 && !r.isEstimate), isTrue);
      expect(_table({}), isEmpty);
    });
  });

  group('ExerciseStats', () {
    final sessions = [
      _session('a', DateTime(2026, 8, 3)),
      _session('b', DateTime(2026, 9, 7)),
      _session('c', DateTime(2026, 10, 5)),
    ];
    final sets = {
      'a': [_set('a', 5, 100), _set('a', 5, 100, number: 2), _set('a', 10, 60, type: SetType.warmup)],
      'b': [_set('b', 3, 120), _set('b', 8, 90, number: 2)],
      'c': [_set('c', 5, 105), _set('c', 5, 200, exercise: 'other')],
    };
    final stats = ExerciseStats.of(exercise: _squat, sessions: sessions, setsBySession: sets);

    test('its workouts newest first, with only its sets', () {
      expect([for (final s in stats.sessions) s.session.id], ['c', 'b', 'a']);
      expect(stats.sessions.first.sets, hasLength(1));
      expect(stats.isEmpty, isFalse);
    });

    test('a series per metric, oldest first, warm-ups left out of records', () {
      List<double> values(ExerciseMetric m) => [for (final p in stats.series(m)) p.value];
      expect(values(ExerciseMetric.heaviest), [100, 120, 105]);
      expect(values(ExerciseMetric.e1rm), [closeTo(116.67, 0.01), 120 * 1.1, closeTo(122.5, 0.01)]);
      expect(values(ExerciseMetric.bestSetVolume), [500, 720, 525]);
      expect(values(ExerciseMetric.sessionVolume), [1000, 1080, 525], reason: 'warm-ups add none');
      expect(values(ExerciseMetric.sessionReps), [10, 11, 5]);
      expect(stats.series(ExerciseMetric.heaviest).first.date, DateTime(2026, 8, 3));
    });

    test('a weight-and-reps lift charts Hevy\'s five', () {
      expect(stats.metrics, [
        ExerciseMetric.heaviest,
        ExerciseMetric.e1rm,
        ExerciseMetric.bestSetVolume,
        ExerciseMetric.sessionVolume,
        ExerciseMetric.sessionReps,
      ]);
      expect([for (final m in stats.metrics) m.chipLabel(_squat.tracking)],
          ['Heaviest weight', 'e1RM', 'Best set volume', 'Session volume', 'Reps']);
    });

    test('records: the best of each and the first workout to reach it', () {
      final records = {for (final r in stats.records) r.metric: (r.value, r.date)};
      expect(records[ExerciseMetric.heaviest], (120, DateTime(2026, 9, 7)));
      expect(records[ExerciseMetric.sessionVolume], (1080, DateTime(2026, 9, 7)));
      expect(records.keys, [
        ExerciseMetric.heaviest,
        ExerciseMetric.e1rm,
        ExerciseMetric.bestSetVolume,
        ExerciseMetric.sessionVolume,
      ]);
      // A tie keeps the first.
      final tie = ExerciseStats.of(exercise: _squat, sessions: sessions, setsBySession: {
        'a': [_set('a', 5, 100)],
        'b': [_set('b', 5, 100)],
      });
      expect(tie.best(ExerciseMetric.heaviest)!.date, DateTime(2026, 8, 3));
      expect(stats.repMaxes.first.loadKg, 120);
    });

    test('bodyweight work: reps first, body weight in session volume, added weight as the heaviest', () {
      const pullUp = Exercise(
        id: 'pullup',
        name: 'Pull-up',
        muscleGroup: MuscleGroups.back,
        equipmentType: 'Bodyweight',
        tracking: ExerciseTracking.bodyweight,
        bodyweightFactor: 1,
      );
      final rules = VolumeRules(
        exercises: const {'pullup': pullUp},
        bodyweight: BodyweightTimeline([
          BodyMeasurement(id: 'w', kind: MeasurementKind.weight, value: 80, measuredAt: DateTime(2026, 8, 1)),
        ]),
      );
      final bw = ExerciseStats.of(
        exercise: pullUp,
        sessions: sessions,
        setsBySession: {
          'a': [_set('a', 10, 0, exercise: 'pullup'), _set('a', 8, 0, exercise: 'pullup', number: 2)],
          'b': [_set('b', 6, 10, exercise: 'pullup')],
        },
        rules: rules,
      );
      expect(bw.metrics, [
        ExerciseMetric.mostReps,
        ExerciseMetric.sessionReps,
        ExerciseMetric.sessionVolume,
        ExerciseMetric.heaviest,
      ]);
      expect([for (final p in bw.series(ExerciseMetric.sessionVolume)) p.value], [1440, 540]);
      expect([for (final p in bw.series(ExerciseMetric.heaviest)) p.value], [10],
          reason: 'only the workout with added weight');
      expect(ExerciseMetric.heaviest.chipLabel(pullUp.tracking), 'Added weight');
      expect(bw.repMaxes, isNotEmpty, reason: 'weighted once: a table of added weight');
      expect(bw.repMaxes.first.loadKg, 10);
      // Only the rows done: +10 kg up to 6 reps, the body alone up to 10;
      // no Epley on the added weight past them.
      expect([for (final r in bw.repMaxes) (r.reps, r.loadKg, r.fromReps)], [
        for (var r = 1; r <= 6; r++) (r, 10.0, 6),
        for (var r = 7; r <= 10; r++) (r, 0.0, 10),
      ]);
      expect(bw.repMaxes.where((r) => r.isEstimate), isEmpty);

      // One weighted set: five rows, not 20 reps "at +14 kg".
      final weighted = ExerciseStats.of(exercise: pullUp, sessions: sessions, setsBySession: {
        'a': [_set('a', 5, 20, exercise: 'pullup')],
      }, rules: rules);
      expect([for (final r in weighted.repMaxes) r.loadKg], [20, 20, 20, 20, 20]);
      expect(
          StatsService.repMaxTable(
              exerciseId: 'pullup',
              sessions: sessions,
              setsBySession: {'a': [_set('a', 5, 20, exercise: 'pullup')]},
              estimates: false),
          hasLength(5));
    });

    test('cardio: distance, time and pace; no rep-max table', () {
      const run = Exercise(
        id: 'run',
        name: 'Run',
        muscleGroup: MuscleGroups.legs,
        equipmentType: 'Other',
        tracking: ExerciseTracking.cardio,
      );
      final cardio = ExerciseStats.of(exercise: run, sessions: sessions, setsBySession: {
        'a': [_set('a', 0, 0, exercise: 'run', seconds: 1500, meters: 5000)],
        'b': [_set('b', 0, 0, exercise: 'run', seconds: 1320, meters: 4000)],
      });
      expect(cardio.metrics, [
        ExerciseMetric.longestDistance,
        ExerciseMetric.longestTime,
        ExerciseMetric.bestPace,
        ExerciseMetric.sessionDistance,
      ]);
      expect(cardio.best(ExerciseMetric.bestPace)!.value, 300, reason: '5:00 /km beats 5:30 /km');
      expect(cardio.best(ExerciseMetric.longestDistance)!.value, 5000);
      expect(cardio.repMaxes, isEmpty);
    });

    test('formats each kind of value in the lifter\'s unit', () {
      expect(ExerciseMetric.heaviest.format(100, WeightUnit.kg), '100 kg');
      expect(ExerciseMetric.heaviest.format(100, WeightUnit.lb), '220.5 lb');
      expect(ExerciseMetric.sessionReps.format(12, WeightUnit.kg), '12 reps');
      expect(ExerciseMetric.mostReps.format(1, WeightUnit.kg), '1 rep');
      expect(ExerciseMetric.longestTime.format(90, WeightUnit.kg), '1:30');
      expect(ExerciseMetric.longestDistance.format(5250, WeightUnit.kg), '5.25 km');
      expect(ExerciseMetric.longestDistance.format(800, WeightUnit.kg), '800 m');
      expect(ExerciseMetric.longestDistance.format(1609.344, WeightUnit.lb), '1 mi');
      expect(ExerciseMetric.bestPace.format(300, WeightUnit.kg), '5:00 /km');
      expect(ExerciseMetric.bestPace.format(300, WeightUnit.lb), '8:03 /mi');
    });

    test('no workouts: empty, no metrics, no records, no table', () {
      final none = ExerciseStats.of(exercise: _squat, sessions: sessions, setsBySession: const {});
      expect(none.isEmpty, isTrue);
      expect(none.metrics, isEmpty);
      expect(none.records, isEmpty);
      expect(none.repMaxes, isEmpty);
    });
  });
}
