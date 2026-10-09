import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/config/timed_sets.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/export/workout_csv.dart';
import 'package:workout_tracker/services/import/import_service.dart';
import 'package:workout_tracker/utils/csv.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

void main() {
  late Database db;
  late SessionRepository sessions;
  late Directory dir;

  setUp(() async {
    db = (await openTestDatabase()).db;
    sessions = SessionRepository(db);
    dir = await Directory.systemTemp.createTemp('wt_export');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
  });

  final start = DateTime(2026, 9, 29, 18, 2, 11);

  /// A finished workout of [sets] (bench press unless the set says
  /// otherwise), lasting 65 minutes.
  Future<void> workout(String id, List<SetEntry> sets,
      {DateTime? at, String? name, String? routineId, bool finished = true}) async {
    final date = at ?? start;
    await sessions.insertSession(WorkoutSession(
        id: id, date: date, durationSeconds: 0, name: name, routineId: routineId));
    for (final s in sets) {
      await sessions.insertSet(s);
    }
    if (finished) {
      await sessions.finishSession(id, 65 * 60, date.add(const Duration(minutes: 65)));
    }
  }

  SetEntry set(String session, int n,
          {String exercise = 'seed-bench-press',
          int reps = 5,
          double kg = 100,
          SetType type = SetType.normal,
          Side? side,
          double? rpe,
          Effort? effort,
          int minute = 0}) =>
      SetEntry(
        id: '$session-$exercise-$n-${side?.name ?? ''}',
        sessionId: session,
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: kg,
        setNumber: n,
        setType: type,
        side: side,
        rpe: rpe,
        effort: effort,
        loggedAt: start.add(Duration(minutes: minute)),
      );

  CsvExportService service() =>
      CsvExportService(db, directory: () async => dir, runInBackground: runInPlace);

  /// The file's text after its UTF-8 BOM, which it must start with.
  Future<String> text(File file) async {
    final bytes = await file.readAsBytes();
    expect(bytes.take(3), [0xEF, 0xBB, 0xBF], reason: 'UTF-8 BOM');
    return utf8.decode(bytes.sublist(3));
  }

  /// The export split into records, checked to end every record in CRLF.
  Future<List<List<String>>> exported(CsvFormat format, {WeightUnit unit = WeightUnit.kg}) async {
    final export = await service().export(format, unit: unit);
    final raw = await text(export.file);
    final rows = Csv.decode(raw);
    expect(Csv.encode(rows, withBom: false), raw, reason: 'CRLF after every record');
    return rows;
  }

  test('the full header is exact', () async {
    await workout('w', [set('w', 1)]);
    final file = (await service().export(CsvFormat.full, unit: WeightUnit.kg)).file;
    final firstLine = (await text(file)).split('\r\n').first;
    expect(
        firstLine,
        'workout_id,workout_name,start_time,end_time,active_seconds,routine_name,'
        'workout_notes,exercise_id,exercise_name,muscle_group,equipment,occurrence,tracking,'
        'superset_group,set_number,set_type,side,reps,weight_kg,weight_lb,duration_seconds,'
        'distance_m,rpe,effort,logged_at');
  });

  test('the Strong-compatible header is exact', () async {
    await workout('w', [set('w', 1)]);
    final file = (await service().export(CsvFormat.strong, unit: WeightUnit.kg)).file;
    final firstLine = (await text(file)).split('\r\n').first;
    expect(firstLine,
        'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,'
        'Notes,Workout Notes,RPE');
  });

  test('only finished workouts are exported, and none from Recently deleted', () async {
    await workout('done', [set('done', 1)]);
    await workout('open', [set('open', 1)], at: start.add(const Duration(days: 1)), finished: false);
    await workout('binned', [set('binned', 1)], at: start.add(const Duration(days: 2)));
    await sessions.softDeleteSession('binned');
    final rows = await exported(CsvFormat.full);
    expect(rows.skip(1).map((r) => r[0]).toSet(), {'done'});
    final export = await service().export(CsvFormat.strong, unit: WeightUnit.kg);
    expect((export.workouts, export.rows), (1, 1));
  });

  test('a name with commas, quotes and a line break is quoted and survives', () async {
    const tricky = 'Push, "heavy"\nday';
    await workout('w', [set('w', 1)], name: tricky);
    final full = await exported(CsvFormat.full);
    expect(full[1][1], tricky);
    final strong = await exported(CsvFormat.strong);
    expect(strong[1][1], tricky);
    final raw = await text((await service().export(CsvFormat.full, unit: WeightUnit.kg)).file);
    expect(raw, contains(',"Push, ""heavy""\nday",'));
  });

  test('an Arabic exercise name survives, in both formats', () async {
    const arabic = 'ضغط البنش بالدمبل';
    await ExerciseRepository(db).insert(const Exercise(
        id: 'ar', name: arabic, muscleGroup: MuscleGroups.chest, equipmentType: 'Dumbbell',
        isCustom: true));
    await workout('w', [set('w', 1, exercise: 'ar', kg: 22.5)]);
    final full = await exported(CsvFormat.full);
    expect(full[1][full[0].indexOf('exercise_name')], arabic);
    final strong = await exported(CsvFormat.strong);
    expect(strong[1][3], arabic);
  });

  test('full rows carry every stored detail, with offset times', () async {
    await RoutineRepository(db).save(Routine(id: 'r', name: 'Upper', createdAt: DateTime(2026)), [
      const RoutineExercise(
          id: 'i', routineId: 'r', exerciseId: 'seed-bench-press', targetSets: 3,
          targetReps: 5, targetWeight: 100, orderInRoutine: 0),
    ]);
    await workout('w', [
      set('w', 1, type: SetType.warmup, kg: 60, minute: 1),
      set('w', 2, kg: 102.5, rpe: 8.5, minute: 4),
      set('w', 3, kg: 102.5, effort: Effort.hard, minute: 7),
    ], name: 'Upper', routineId: 'r');
    final rows = await exported(CsvFormat.full);
    final h = rows.first;
    Map<String, String> at(int i) => {for (var c = 0; c < h.length; c++) h[c]: rows[i][c]};
    final warmup = at(1), rpe = at(2), effort = at(3);
    expect(rows, hasLength(4));
    expect(warmup['workout_id'], 'w');
    expect(warmup['workout_name'], 'Upper');
    expect(warmup['routine_name'], 'Upper');
    expect(warmup['active_seconds'], '3900');
    expect(warmup['exercise_id'], 'seed-bench-press');
    expect(warmup['exercise_name'], 'Barbell Bench Press');
    expect(warmup['muscle_group'], 'Chest');
    expect(warmup['equipment'], 'Barbell');
    expect(warmup['occurrence'], '0');
    expect(warmup['set_type'], 'warmup');
    expect((warmup['set_number'], warmup['reps'], warmup['weight_kg']), ('1', '5', '60'));
    expect(warmup['weight_lb'], '132.28');
    expect((rpe['rpe'], rpe['effort'], rpe['weight_kg']), ('8.5', '', '102.5'));
    expect((effort['rpe'], effort['effort']), ('', 'hard'));
    expect(warmup['tracking'], 'weightReps', reason: "the exercise's (schema v6)");
    for (final empty in ['workout_notes', 'superset_group', 'side', 'duration_seconds',
      'distance_m']) {
      expect(warmup[empty], '', reason: empty);
    }

    final iso = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$');
    for (final key in ['start_time', 'end_time', 'logged_at']) {
      expect(warmup[key], matches(iso), reason: key);
    }
    DateTime parsed(String key) => DateTime.parse(warmup[key]!).toLocal();
    expect(parsed('start_time'), start, reason: 'the same instant');
    expect(parsed('end_time'), start.add(const Duration(minutes: 65)));
    expect(parsed('logged_at'), start.add(const Duration(minutes: 1)));
  });

  test('Strong rows: set order letters, working ordinals, sides, units and zeros', () async {
    await ExerciseRepository(db).insert(const Exercise(
        id: 'lunge', name: 'Dumbbell Lunge', muscleGroup: MuscleGroups.legs,
        equipmentType: 'Dumbbell', isUnilateral: true, isCustom: true));
    await workout('w', [
      set('w', 1, type: SetType.warmup, kg: 60, minute: 1),
      set('w', 2, kg: 100, rpe: 8, minute: 2),
      set('w', 3, kg: 100, minute: 3),
      set('w', 4, type: SetType.drop, kg: 80, minute: 4),
      set('w', 5, type: SetType.failure, kg: 70, minute: 5),
      // Logged right then left: the export puts left first.
      set('w', 1, exercise: 'lunge', kg: 20, side: Side.right, minute: 7),
      set('w', 1, exercise: 'lunge', kg: 20, side: Side.left, minute: 6),
      set('w', 2, exercise: 'lunge', kg: 20, side: Side.left, minute: 8),
      set('w', 2, exercise: 'lunge', kg: 20, side: Side.right, minute: 9),
    ]);
    final rows = await exported(CsvFormat.strong, unit: WeightUnit.lb);
    expect(rows, hasLength(10));
    expect(rows[1].sublist(0, 3), ['2026-09-29 18:02:11', WorkoutCsv.freeformName, '1h 5m']);
    expect([for (final r in rows.skip(1)) r[4]], ['W', '1', '2', 'D', 'F', '1', '1', '2', '2']);
    expect({for (final r in rows.skip(1)) r[3]}, {'Barbell Bench Press', 'Dumbbell Lunge'});
    expect([for (final r in rows.skip(6)) r[9]],
        ['Left side', 'Right side', 'Left side', 'Right side']);
    expect(rows[2].sublist(5), ['220.46', '5', '0', '0', '', '', '8'],
        reason: 'weight in lb, 0 for distance and seconds, RPE as logged');
    expect(rows[3][11], '', reason: 'no RPE');
  });

  test('the workout title falls back to the routine, then "Freeform workout"', () async {
    await RoutineRepository(db).save(Routine(id: 'r', name: 'Legs', createdAt: DateTime(2026)), [
      const RoutineExercise(
          id: 'i', routineId: 'r', exerciseId: 'seed-back-squat', targetSets: 3,
          targetReps: 5, targetWeight: 100, orderInRoutine: 0),
    ]);
    await workout('a', [set('a', 1)], routineId: 'r');
    await workout('b', [set('b', 1)], at: start.add(const Duration(days: 1)));
    final strong = await exported(CsvFormat.strong);
    expect([strong[1][1], strong[2][1]], ['Legs', 'Freeform workout']);
    final full = await exported(CsvFormat.full);
    expect([full[1][1], full[2][1]], ['', ''], reason: 'the raw title: none was stored');
    expect([full[1][5], full[2][5]], ['Legs', '']);
  });

  test('workouts are oldest first, cards in the order they were first logged', () async {
    await workout('later', [set('later', 1)], at: start.add(const Duration(days: 3)));
    await workout('earlier', [
      set('earlier', 1, exercise: 'seed-back-squat', minute: 1),
      set('earlier', 1, minute: 2),
      set('earlier', 2, exercise: 'seed-back-squat', minute: 3),
    ]);
    final rows = await exported(CsvFormat.full);
    final setNumber = WorkoutCsv.fullHeader.indexOf('set_number');
    expect([for (final r in rows.skip(1)) '${r[0]} ${r[7]} ${r[setNumber]}'], [
      'earlier seed-back-squat 1',
      'earlier seed-back-squat 2',
      'earlier seed-bench-press 1',
      'later seed-bench-press 1',
    ]);
  });

  test('the file is named for the format and day, and replaces older exports', () async {
    await workout('w', [set('w', 1)]);
    final day = DateTime(2026, 10, 6, 9);
    final full = await withClock(Clock.fixed(day),
        () => service().export(CsvFormat.full, unit: WeightUnit.kg));
    expect(full.file.path, endsWith('${Platform.pathSeparator}workout_tracker_2026-10-06.csv'));
    final strong = await withClock(Clock.fixed(day),
        () => service().export(CsvFormat.strong, unit: WeightUnit.kg));
    expect(strong.file.path, endsWith('workout_tracker_strong_2026-10-06.csv'));
    expect(full.file.existsSync(), isFalse, reason: 'each export clears the folder');
    await service().clear();
    expect(dir.existsSync(), isFalse);
  });

  test('the file is built on another isolate (Isolate.run)', () async {
    await workout('w', [set('w', 1)]);
    final export = await CsvExportService(db, directory: () async => dir)
        .export(CsvFormat.strong, unit: WeightUnit.kg);
    expect(Csv.decode(await text(export.file)), hasLength(2));
  });

  test('no workouts gives a file with just the header', () async {
    final rows = await exported(CsvFormat.full);
    expect(rows, [WorkoutCsv.fullHeader]);
  });

  test('number and duration formats', () {
    expect(WorkoutCsv.decimal(100, 3), '100');
    expect(WorkoutCsv.decimal(102.5, 3), '102.5');
    expect(WorkoutCsv.decimal(45.359237, 3), '45.359');
    expect(WorkoutCsv.decimal(0, 2), '0');
    expect(WorkoutCsv.decimal(-0.001, 2), '0');
    expect(WorkoutCsv.strongDuration(0), '0m');
    expect(WorkoutCsv.strongDuration(45 * 60), '45m');
    expect(WorkoutCsv.strongDuration(65 * 60 + 20), '1h 5m');
    expect(WorkoutCsv.strongDuration(120 * 60), '2h');
    expect(WorkoutCsv.strongDate(DateTime(2024, 1, 5, 7, 5, 2)), '2024-01-05 07:05:02');
  });

  test('workout notes and superset groups (schema v5) are in both formats', () async {
    await workout('w', [
      set('w', 1).copyWith(supersetGroup: () => 0),
      set('w', 1, exercise: 'seed-seated-cable-row', minute: 1).copyWith(supersetGroup: () => 0),
      set('w', 2, minute: 2),
    ]);
    await db.update('workout_sessions', {'notes': 'Felt "fast", short rests'},
        where: 'id = ?', whereArgs: ['w']);

    final full = await exported(CsvFormat.full);
    final header = full.first;
    Map<String, String> row(List<String> r) => {for (var i = 0; i < header.length; i++) header[i]: r[i]};
    final rows = full.skip(1).map(row).toList();
    expect(rows.map((r) => r['workout_notes']).toSet(), {'Felt "fast", short rests'});
    expect([for (final r in rows) (r['exercise_id'], r['set_number'], r['superset_group'])], [
      ('seed-bench-press', '1', '0'),
      ('seed-bench-press', '2', ''),
      ('seed-seated-cable-row', '1', '0'),
    ]);

    final strong = await exported(CsvFormat.strong);
    expect(strong.skip(1).map((r) => r[10]).toSet(), {'Felt "fast", short rests'},
        reason: 'Workout Notes');
  });

  group('timed and distance sets (schema v6)', () {
    /// A hold of 45 s with 10 kg on, and a 5.2 km run in 25:30, as custom
    /// exercises nothing in the library matches.
    Future<void> holdAndRun() async {
      final exercises = ExerciseRepository(db);
      await exercises.insert(const Exercise(id: 'hold', name: 'Zorblax Hold',
          muscleGroup: MuscleGroups.core, equipmentType: 'Bodyweight', isCustom: true,
          tracking: ExerciseTracking.duration));
      await exercises.insert(const Exercise(id: 'run', name: 'Quux Trek',
          muscleGroup: MuscleGroups.legs, equipmentType: 'Other', isCustom: true,
          tracking: ExerciseTracking.cardio));
      await workout('w', [
        set('w', 1, exercise: 'hold', reps: 0, kg: 10, minute: 1).copyWith(durationSeconds: () => 45),
        set('w', 1, exercise: 'run', reps: 0, kg: 0, minute: 5)
            .copyWith(durationSeconds: () => 1530, distanceM: () => 5200),
      ], name: 'Conditioning');
    }

    test('the full format fills tracking, duration_seconds and distance_m', () async {
      await holdAndRun();
      final rows = await exported(CsvFormat.full);
      final h = rows.first;
      Map<String, String> at(int i) => {for (var c = 0; c < h.length; c++) h[c]: rows[i][c]};
      final hold = at(1), run = at(2);
      expect([hold['tracking'], hold['reps'], hold['weight_kg'], hold['duration_seconds'],
        hold['distance_m']], ['duration', '0', '10', '45', '']);
      expect([run['tracking'], run['reps'], run['duration_seconds'], run['distance_m']],
          ['cardio', '0', '1530', '5200']);
    });

    test('Strong rows put the distance in km or miles and the time in Seconds', () async {
      await holdAndRun();
      final kg = await exported(CsvFormat.strong);
      expect(kg[1].sublist(5, 9), ['10', '0', '0', '45'], reason: 'weight, reps, distance, seconds');
      expect(kg[2].sublist(5, 9), ['0', '0', '5.2', '1530'], reason: 'km in a kg file');
      final lb = await exported(CsvFormat.strong, unit: WeightUnit.lb);
      expect(lb[2][7], '3.231', reason: 'miles in a lb file');
    });

    test('both formats import back with the same time and distance', () async {
      // As the importer will once the tracking UI lands ([TimedSets]).
      TimedSets.enabled = true;
      addTearDown(() => TimedSets.enabled = false);
      await holdAndRun();
      final workouts = await CsvExportService(db).loadWorkouts();
      for (final format in CsvFormat.values) {
        // Another phone: a second database file (a second in-memory open
        // would be this test's own).
        final phone = await Directory.systemTemp.createTemp('wt_other_phone');
        addTearDown(() => phone.deleteSync(recursive: true));
        final helper = await DatabaseHelper.open(
            factory: databaseFactoryFfiNoIsolate,
            path: '${phone.path}/phone.db',
            library: LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync()));
        addTearDown(helper.close);
        final other = helper.db;
        final importer = ImportService(other, runInBackground: runInPlace);
        final p = await importer.preview(
            await importer.read(WorkoutCsv.encode(workouts, format)),
            await ExerciseRepository(other).getAll());
        final report = await importer.run(ImportPlan(preview: p, choices: const {}));
        expect((report.workouts, report.sets, report.setsKeptInNotes), (1, 2, 0),
            reason: format.name);
        final sets = await SessionRepository(other).getAllSets()
          ..sort((a, b) => a.loggedAt!.compareTo(b.loggedAt!));
        expect([for (final s in sets) (s.actualReps, s.actualWeight, s.durationSeconds)],
            [(0, 10.0, 45), (0, 0.0, 1530)], reason: format.name);
        expect(sets.last.distanceM, closeTo(5200, 1e-6), reason: format.name);
        expect((await other.query('workout_sessions')).single['notes'], isNull,
            reason: '${format.name}: nothing kept in the notes');
        final created = {
          for (final e in await ExerciseRepository(other).getAll())
            if (e.isCustom) e.name: e.tracking,
        };
        expect(created, {'Zorblax Hold': ExerciseTracking.duration,
          'Quux Trek': ExerciseTracking.cardio}, reason: format.name);
      }
    });
  });
}
