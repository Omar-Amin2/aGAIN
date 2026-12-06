// Golden tests for the Strong / Hevy parser on the fixtures in
// test/fixtures/import (built from the headers in logging.md §11.1 and the
// reference parser's tests in tool/data/csvref), plus the reference's own
// cases ported one for one.
//
// After a deliberate parser change, regenerate the goldens with
//   UPDATE_GOLDENS=1 flutter test test/services/import/workout_csv_parser_test.dart
// and review the diff.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/import/imported_workout.dart';
import 'package:workout_tracker/services/import/workout_csv_parser.dart';
import 'package:workout_tracker/utils/units.dart';

const _fixtures = 'test/fixtures/import';

ParsedWorkoutCsv _fixture(String name) =>
    WorkoutCsvParser.parse(File('$_fixtures/$name').readAsStringSync().replaceAll('\r\n', '\n'));

void main() {
  group('golden', () {
    for (final name in [
      'hevy_sample.csv',
      'hevy_kg.csv',
      'hevy_lbs.csv',
      'strong_classic.csv',
      'strong_6x_semicolon.csv',
      'strong_legacy_units.csv',
    ]) {
      test(name, () {
        final actual = const JsonEncoder.withIndent('  ').convert(_fixture(name).toJson());
        final golden = File('$_fixtures/${name.replaceFirst('.csv', '.golden.json')}');
        if (Platform.environment['UPDATE_GOLDENS'] == '1') {
          golden.writeAsStringSync('$actual\n');
        }
        expect(actual, golden.readAsStringSync().replaceAll('\r\n', '\n').trimRight());
      });
    }
  });

  // The reference parser's tests (tool/data/csvref/workout-csv.test.ts).
  group('Strong (reference)', () {
    final parsed = _fixture('strong_classic.csv');
    final [push, legs, pull] = parsed.workouts;

    test('detects the format and groups rows into workouts and exercises', () {
      expect(parsed.source, ImportSource.strong);
      expect(parsed.workouts, hasLength(3));
      expect(push.name, 'Push Day');
      expect(push.startedAt, DateTime(2024, 1, 15, 7, 5, 12));
      expect(push.endedAt, DateTime(2024, 1, 15, 8, 10, 12));
      expect(push.exercises.map((e) => e.name), ['Bench Press (Barbell)', 'Plank']);
      expect(legs.notes, 'Heavy day');
    });

    test('keeps every set with its kind, weight, reps, RPE and time, skipping rest-timer rows',
        () {
      final bench = push.exercises.first;
      expect(bench.notes, 'Set 1: Felt good, easy', reason: 'the warm-up\'s note, with its set');
      expect([for (final s in bench.sets) (s.type, s.weight, s.weightUnit, s.reps, s.rpe)], [
        (SetType.warmup, 60.0, null, 10, null),
        (SetType.normal, 100.0, null, 5, 8.0),
        (SetType.normal, 100.0, null, 5, 8.5),
      ]);
      expect(push.exercises[1].sets.single.durationSeconds, 60);
      expect(parsed.skipped.notSets, 1, reason: 'the Rest Timer row; the Note row is kept');
    });

    test('a Note row becomes its exercise\'s note', () {
      final pulldown = pull.exercises.firstWhere((e) => e.name == 'Lat Pulldown (Cable)');
      expect(pulldown.notes, 'Slow negatives');
      expect(pulldown.sets, hasLength(2), reason: 'the Note row is no set');
    });

    test('drop and failure sets, a quoted multi-line note and a distance row', () {
      expect(pull.notes, 'Gym was busy.\nShort rests, "no" chalk.');
      expect([for (final e in pull.exercises) for (final s in e.sets) s.type], [
        SetType.normal, SetType.drop, SetType.normal, SetType.failure, SetType.normal, //
      ]);
      final run = pull.exercises.last.sets.single;
      expect((run.distance, run.durationSeconds, run.reps), (5.0, 1800, null));
      expect(parsed.needsWeightUnit, isTrue, reason: 'classic Strong files have no unit');
      expect(parsed.unitSample?.exercise, 'Bench Press (Barbell)');
      expect(parsed.skipped.firstBadDate, 'not a date');
      expect(parsed.skipped.empty, 1, reason: 'the row without an exercise name');
    });

    test('reads the older semicolon layout with a per-row weight unit and decimal commas', () {
      final [workout] = _fixture('strong_legacy_units.csv').workouts;
      final deadlift = workout.exercises.first.sets.single;
      expect((deadlift.weight, deadlift.weightUnit), (102.5, WeightUnit.kg));
      expect(workout.exercises[1].sets.single.weightUnit, WeightUnit.lb);
      expect(workout.endedAt, DateTime(2020, 3, 1, 10, 50));
    });
  });

  group('Strong 6', () {
    final parsed = _fixture('strong_6x_semicolon.csv');

    test('units come from the header, durations are seconds, decimal commas read', () {
      expect(parsed.format, 'Strong 6');
      expect(parsed.needsWeightUnit, isFalse);
      final [first, second, third] = parsed.workouts;
      expect(first.durationSeconds, 3900);
      final bench = first.exercises.first.sets[1];
      expect((bench.weight, bench.weightUnit, bench.rpe), (82.5, WeightUnit.kg, 8.0));
      final row = first.exercises[1].sets.single;
      expect((row.distance, row.distanceUnit, row.durationSeconds),
          (2000.0, DistanceUnit.m, 480));
      expect(second.exercises.single.sets.single.rpe, 8.5);
      expect(third.exercises.single.name, 'Plank');
    });

    test('"Workout #" groups workouts but is never their title', () {
      expect(parsed.workouts.map((w) => w.name), ['Upper A', 'Upper A', 'Upper A']);
      expect(parsed.workouts.map((w) => w.key), [
        'strong:2025-03-01T10:00:00|Upper A',
        'strong:2025-03-03T18:15:00|Upper A',
        'strong:2025-03-03T18:15:00|Upper A|2',
      ], reason: 'two workouts in the same minute keep apart');
    });
  });

  group('Hevy (reference)', () {
    final parsed = _fixture('hevy_kg.csv');
    final [upper, legs] = parsed.workouts;

    test('detects the format, the unit from the column name, and set types', () {
      expect(parsed.source, ImportSource.hevy);
      expect(upper.startedAt, DateTime(2024, 1, 15, 7, 5));
      expect(upper.endedAt, DateTime(2024, 1, 15, 8, 10));
      final [bench, row, pushdown] = upper.exercises;
      expect(bench.sets.map((s) => s.type), [SetType.warmup, SetType.normal]);
      final working = bench.sets[1];
      expect((working.weight, working.weightUnit, working.reps, working.rpe),
          (80.0, WeightUnit.kg, 5, 9.0));
      expect(row.sets.single.type, SetType.failure);
      expect(pushdown.sets.single.type, SetType.drop);
      expect(bench.supersetKey, '0');
      expect(row.supersetKey, '0');
      expect(pushdown.supersetKey, isNull);
    });

    test('full month names, quoted multi-line notes, Arabic names, distance and time', () {
      expect(legs.startedAt, DateTime(2024, 1, 17, 18, 30));
      expect(legs.notes, 'Quads "on fire".\nNext time: more depth');
      expect(legs.exercises.map((e) => e.name), contains('سكوات بلغاري'));
      final run = legs.exercises.firstWhere((e) => e.name == 'Running (Treadmill)').sets.single;
      expect((run.distance, run.distanceUnit, run.durationSeconds), (3.2, DistanceUnit.km, 1200));
      expect(parsed.skipped.empty, 1, reason: 'a plank row with 0 seconds tracked nothing');
    });

    test('pounds and miles from the column names, and AM/PM times', () {
      final lbs = _fixture('hevy_lbs.csv');
      final [push, pull] = lbs.workouts;
      expect(push.startedAt, DateTime(2025, 2, 3, 7, 5));
      expect(pull.startedAt, DateTime(2025, 2, 4, 12, 40));
      expect(pull.endedAt, DateTime(2025, 2, 4, 13, 30));
      expect(push.exercises.first.sets.first.weightUnit, WeightUnit.lb);
      expect(push.exercises[1].sets.single.distanceUnit, DistanceUnit.mi);
    });

    test("the shipped sample: one workout of four exercises, set_index ignored", () {
      final [workout] = _fixture('hevy_sample.csv').workouts;
      expect(workout.name, 'Morning workout');
      expect(workout.endedAt, DateTime(2025, 12, 22, 8, 37));
      expect([for (final e in workout.exercises) (e.name, e.sets.single.weight, e.sets.single.reps)],
          [
            ('Pull Up (Assisted)', 21.0, 10),
            ('Leg Press (Machine)', 90.0, 12),
            ('Crunch (Weighted)', 10.0, 15),
            ('Seated Shoulder Press (Machine)', 25.0, 8),
          ]);
      expect(workout.exercises.map((e) => e.sets.single.rpe), [8.5, 7.5, 8.0, 9.0]);
    });
  });

  group('errors', () {
    test("rejects files that aren't a Strong or Hevy export", () {
      expect(() => WorkoutCsvParser.parse(''), throwsA(isA<WorkoutCsvException>()));
      expect(() => WorkoutCsvParser.parse('foo,bar\n1,2'),
          throwsA(isA<WorkoutCsvException>()
              .having((e) => e.message, 'message', WorkoutCsvParser.notAnExport)));
    });

    test('a file whose dates are all unreadable names the first one', () {
      // Months the import has no names for (CJK writes them with digits).
      const chinese = '"title","start_time","end_time","exercise_title","set_type","weight_kg","reps"\n'
          '"Push","2025年12月22日 08:00","2025年12月22日 09:00","Bench","normal","60","5"\n';
      expect(() => WorkoutCsvParser.parse(chinese),
          throwsA(isA<WorkoutCsvException>()
              .having((e) => e.kind, 'kind', WorkoutCsvError.badDate)
              .having((e) => e.badDate, 'badDate', '2025年12月22日 08:00')
              .having((e) => e.datesNotEnglish, 'datesNotEnglish', isTrue)
              .having((e) => e.message, 'message', contains('"2025年12月22日 08:00"'))));
    });

    test('the kinds of file it turns away, for the screen to word', () {
      expect(() => WorkoutCsvParser.parse(''),
          throwsA(isA<WorkoutCsvException>().having((e) => e.kind, 'kind', WorkoutCsvError.empty)));
      expect(() => WorkoutCsvParser.parse('foo,bar\n1,2'),
          throwsA(isA<WorkoutCsvException>()
              .having((e) => e.kind, 'kind', WorkoutCsvError.notAnExport)
              .having((e) => e.datesNotEnglish, 'datesNotEnglish', isFalse)));
    });

    test('a bad byte becomes a replacement character instead of failing the file', () {
      final bytes = utf8.encode('Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n'
          '2024-01-15 07:05:12,Push,Bench X,1,60,5\n');
      bytes[bytes.length - 12] = 0xFF; // inside "Bench X"
      final [workout] = WorkoutCsvParser.parseBytes(bytes).workouts;
      expect(workout.exercises.single.name, contains('�'));
    });
  });

  group('values', () {
    test('durations', () {
      expect(WorkoutCsvParser.parseDurationSeconds('1h 5m'), 3900);
      expect(WorkoutCsvParser.parseDurationSeconds('45m'), 2700);
      expect(WorkoutCsvParser.parseDurationSeconds('1h'), 3600);
      expect(WorkoutCsvParser.parseDurationSeconds('1h 5m 10s'), 3910);
      expect(WorkoutCsvParser.parseDurationSeconds('90'), 90);
      expect(WorkoutCsvParser.parseDurationSeconds('90.4'), 90);
      expect(WorkoutCsvParser.parseDurationSeconds(''), isNull);
      expect(WorkoutCsvParser.parseDurationSeconds('soon'), isNull);
    });

    test('numbers: decimal commas, and 0 means not tracked', () {
      expect(WorkoutCsvParser.parseNumber('62,5'), 62.5);
      expect(WorkoutCsvParser.parseNumber('62.5'), 62.5);
      expect(WorkoutCsvParser.parseNumber(''), isNull);
      expect(WorkoutCsvParser.parseNumber('abc'), isNull);
      expect(WorkoutCsvParser.positive('0'), isNull);
      expect(WorkoutCsvParser.positive('-5'), isNull);
    });

    test('dates are local times, and impossible ones are refused', () {
      expect(WorkoutCsvParser.parseStrongDate('2024-01-15 07:05'), DateTime(2024, 1, 15, 7, 5));
      expect(WorkoutCsvParser.parseStrongDate('2024-02-30 07:05:00'), isNull);
      expect(WorkoutCsvParser.parseStrongDate('2024-13-01 07:05:00'), isNull);
      expect(WorkoutCsvParser.parseHevyDate('5 Sept 2025, 18:00'), DateTime(2025, 9, 5, 18));
      expect(WorkoutCsvParser.parseHevyDate('5 Sep 2025, 12:15 AM'), DateTime(2025, 9, 5, 0, 15));
      expect(WorkoutCsvParser.parseHevyDate('5 Sep 2025, 12:15 PM'), DateTime(2025, 9, 5, 12, 15));
      expect(WorkoutCsvParser.parseHevyDate('5 Sep 2025, 13:15 PM'), isNull);
      expect(WorkoutCsvParser.parseHevyDate('2025-09-05 18:00:00'), DateTime(2025, 9, 5, 18),
          reason: "Strong's format is accepted too");
    });

    test("Hevy's months in the languages it runs in, from the platform's own names", () {
      final cases = {
        '22 déc. 2025, 08:00': DateTime(2025, 12, 22, 8), // French
        '3 juin 2025, 08:00': DateTime(2025, 6, 3, 8),
        '3 juil. 2025, 08:00': DateTime(2025, 7, 3, 8), // "jui" alone would be either
        '22. Dez. 2025, 08:00': DateTime(2025, 12, 22, 8), // German
        '1 März 2025, 07:30': DateTime(2025, 3, 1, 7, 30),
        '22 dic 2025, 08:00': DateTime(2025, 12, 22, 8), // Spanish, Italian
        '22 ene. 2025, 8:00 p. m.': DateTime(2025, 1, 22, 20),
        '22 дек. 2025 г., 08:00': DateTime(2025, 12, 22, 8), // Russian
        '22 Ara 2025, 08:00': DateTime(2025, 12, 22, 8), // Turkish
        '٢٢ ديسمبر ٢٠٢٥, ٠٨:٠٠': DateTime(2025, 12, 22, 8), // Arabic, its own digits
        '22\u00a0Dec\u00a02025, 08:00': DateTime(2025, 12, 22, 8), // no-break spaces
      };
      for (final MapEntry(key: text, value: at) in cases.entries) {
        expect(WorkoutCsvParser.parseHevyDate(text), at, reason: text);
      }
      expect(WorkoutCsvParser.parseHevyDate('22 Foo 2025, 08:00'), isNull);
    });

    test('no month name stands for two months, nor for another than English reads it as', () {
      final english = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
      for (final MapEntry(key: token, value: month) in WorkoutCsvParser.foreignMonths.entries) {
        expect(month, inInclusiveRange(1, 12), reason: token);
        if (token.length >= 3 && english.contains(token.substring(0, 3))) {
          expect(english.indexOf(token.substring(0, 3)) + 1, month,
              reason: '$token is read by its English first letters');
        }
      }
      expect(WorkoutCsvParser.foreignMonths['décembre'], 12);
    });

    test('set kinds', () {
      expect(['1', '12', 'W', 'w', 'D', 'F', 'Rest Timer', 'Note', '']
          .map(WorkoutCsvParser.strongSetType), [
        SetType.normal, SetType.normal, SetType.warmup, SetType.warmup, SetType.drop,
        SetType.failure, null, null, null, //
      ]);
      expect(['normal', 'warmup', 'dropset', 'failure', 'superset?']
          .map(WorkoutCsvParser.hevySetType), [
        SetType.normal, SetType.warmup, SetType.drop, SetType.failure, SetType.normal, //
      ]);
    });

    test('"Left side" and "Right side" rows become the two sides of one set', () {
      const csv = 'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,'
          'Seconds,Notes,Workout Notes,RPE\r\n'
          '2026-01-05 18:00:00,Legs,45m,Split Squat,1,20,8,0,0,Left side,,\r\n'
          '2026-01-05 18:00:00,Legs,45m,Split Squat,1,20,7,0,0,Right side,,\r\n';
      final e = WorkoutCsvParser.parse(csv).workouts.single.exercises.single;
      expect(e.sets.map((s) => (s.side, s.reps)), [(Side.left, 8), (Side.right, 7)]);
      expect(e.notes, isNull, reason: 'the side markers are not notes');
    });

    test('every set\'s note is kept, with its set\'s number', () {
      const csv = 'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,'
          'Seconds,Notes,Workout Notes,RPE\n'
          '2026-01-05 18:00:00,Push,45m,Bench Press (Barbell),W,40,10,0,0,,,\n'
          '2026-01-05 18:00:00,Push,45m,Bench Press (Barbell),1,100,5,0,0,paused,,\n'
          '2026-01-05 18:00:00,Push,45m,Bench Press (Barbell),2,100,5,0,0,,,\n'
          '2026-01-05 18:00:00,Push,45m,Bench Press (Barbell),3,100,5,0,0,belt on,,\n'
          '2026-01-05 18:00:00,Push,45m,Bench Press (Barbell),4,100,4,0,0,belt on,,\n'
          '2026-01-05 18:00:00,Push,45m,Bench Press (Barbell),Note,0,0,0,0,Arch more,,\n'
          '2026-01-05 18:00:00,Push,45m,Dip,1,0,10,0,0,same,,\n'
          '2026-01-05 18:00:00,Push,45m,Dip,2,0,10,0,0,same,,\n';
      final parsed = WorkoutCsvParser.parse(csv);
      final [bench, dip] = parsed.workouts.single.exercises;
      // Set numbers as the import gives them: the warm-up is set 1.
      expect(bench.notes, 'Set 2: paused · Sets 4, 5: belt on · Arch more');
      expect(dip.notes, 'same', reason: 'a note on every set is the exercise\'s');
      expect(parsed.skipped.notSets, 0);
    });

    test('a Note row with no text is left out, as a rest timer is', () {
      const csv = 'Date,Workout Name,Exercise Name,Set Order,Weight,Reps,Notes\n'
          '2026-01-05 18:00:00,Push,Bench Press (Barbell),1,100,5,\n'
          '2026-01-05 18:00:00,Push,Bench Press (Barbell),Note,0,0,\n';
      final parsed = WorkoutCsvParser.parse(csv);
      expect(parsed.workouts.single.exercises.single.notes, isNull);
      expect(parsed.skipped.notSets, 1);
    });
  });

  group('counts', () {
    test('reps between 0 and 0.5 are "not tracked", not a set of 0 reps', () {
      const csv = 'Date,Workout Name,Exercise Name,Set Order,Weight,Reps,Seconds\n'
          '2026-01-05 18:00:00,Push,Bench Press (Barbell),1,100,0.3,\n'
          '2026-01-05 18:00:00,Push,Bench Press (Barbell),2,100,0.5,\n'
          '2026-01-05 18:00:00,Push,Plank,1,0,0,0.2\n';
      final parsed = WorkoutCsvParser.parse(csv);
      final [bench] = parsed.workouts.single.exercises;
      expect([for (final s in bench.sets) s.reps], [null, 1], reason: '0.5 rounds to 1');
      expect(parsed.skipped.empty, 1, reason: 'the plank row has nothing left');
    });
  });

  group('our own format', () {
    String row(String card, int set, {String occurrence = ''}) =>
        'w1,Push,2026-01-05T18:00:00+00:00,2026-01-05T19:00:00+00:00,3600,seed-bench-press,'
        'Barbell Bench Press,Chest,Barbell,$occurrence,$set,normal,,5,100';
    const header = 'workout_id,workout_name,start_time,end_time,active_seconds,exercise_id,'
        'exercise_name,muscle_group,equipment,occurrence,set_number,set_type,side,reps,weight_kg';

    test('the same exercise twice stays two cards (occurrence)', () {
      final csv = [
        header,
        row('a', 1, occurrence: '0'),
        row('a', 2, occurrence: '0'),
        row('b', 1, occurrence: '1'),
      ].join('\n');
      final exercises = WorkoutCsvParser.parse(csv).workouts.single.exercises;
      expect([for (final e in exercises) (e.occurrence, e.sets.length)], [(0, 2), (1, 1)]);
    });

    test('a file without the column: a set number seen again starts the next card', () {
      final csv = [
        header.replaceFirst(',occurrence', ''),
        for (final set in [1, 2, 1, 2, 3]) row('', set).replaceFirst(',,$set,', ',$set,'),
      ].join('\n');
      final exercises = WorkoutCsvParser.parse(csv).workouts.single.exercises;
      expect([for (final e in exercises) (e.occurrence, e.sets.length)], [(0, 2), (1, 3)]);
    });
  });
}
