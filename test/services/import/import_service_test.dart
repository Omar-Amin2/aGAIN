// The importer end to end on an in-memory database with the bundled
// library: what lands in each column, re-importing (nothing new), Undo by
// batch, alias learning, routines from frequent titles, cancelling, round
// trips through our own exports, and a 10k-row performance guard.

import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/repositories/alias_repository.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/export/workout_csv.dart';
import 'package:workout_tracker/services/import/exercise_matcher.dart';
import 'package:workout_tracker/services/import/import_service.dart';
import 'package:workout_tracker/services/import/imported_workout.dart';
import 'package:workout_tracker/services/import/workout_csv_parser.dart';
import 'package:workout_tracker/utils/units.dart';

import '../../support/harness.dart';

final _library = LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());

List<int> _fixture(String name) => File('test/fixtures/import/$name').readAsBytesSync();

void main() {
  late Database db;
  late ImportService importer;

  setUp(() async {
    db = (await openTestDatabase(library: _library)).db;
    importer = ImportService(db, runInBackground: runInPlace);
  });

  Future<List<Exercise>> library() => ExerciseRepository(db).getAll();

  Future<ImportPreview> preview(List<int> bytes) async =>
      importer.preview(await importer.read(bytes), await library());

  /// Imports [bytes] taking every proposal, with [unit] for unitless files.
  Future<ImportReport> importAll(List<int> bytes,
      {WeightUnit unit = WeightUnit.kg,
      Map<String, ExerciseChoice> choices = const {},
      bool routines = false}) async {
    final p = await preview(bytes);
    return importer.run(
      ImportPlan(preview: p, choices: choices, weightUnit: unit, createRoutines: routines),
      library: {for (final e in await library()) e.id: e},
    );
  }

  Future<int> count(String table, [String where = '1']) async =>
      (await db.rawQuery('SELECT COUNT(*) AS n FROM $table WHERE $where')).single['n'] as int;

  Future<Map<String, Object?>> sessionNamed(String name) async =>
      (await db.query('workout_sessions', where: 'name = ?', whereArgs: [name])).single;

  Future<List<SetEntry>> setsOf(String sessionId) async => [
        for (final r in await db.query('set_entries',
            where: 'session_id = ?', whereArgs: [sessionId], orderBy: 'rowid'))
          SetEntry.fromMap(r),
      ];

  group('Strong (classic, weights in the unit the lifter names)', () {
    test('every column of the workouts and sets', () async {
      final p = await preview(_fixture('strong_classic.csv'));
      expect(p.parsed.needsWeightUnit, isTrue);
      expect(p.newWorkouts, hasLength(3));
      final report = await importer.run(
          ImportPlan(preview: p, choices: const {}, weightUnit: WeightUnit.lb, fileName: 's.csv'));

      expect((report.workouts, report.duplicates, report.workoutsWithoutSets), (3, 0, 0));
      expect(report.sets, 8, reason: 'bench ×3, squat, deadlift ×2, pulldown ×2');
      expect(report.setsWithoutReps, 2, reason: 'the plank and the run, kept in notes');
      expect(report.parseSkips.total, 3, reason: 'rest timer, no name, bad date');
      expect(report.skippedRows, 3, reason: 'the sets kept in notes are not left out');

      final push = await sessionNamed('Push Day');
      expect(push['import_source'], 'strong');
      expect(push['import_key'], 'strong:2024-01-15T07:05:12|Push Day');
      expect(push['import_batch'], report.batchId);
      expect(push['date'], DateTime(2024, 1, 15, 7, 5, 12).millisecondsSinceEpoch);
      expect(push['duration_seconds'], 3900);
      expect(push['finished_at'], DateTime(2024, 1, 15, 8, 10, 12).millisecondsSinceEpoch);
      expect(push['last_active_at'], push['finished_at']);
      expect(push['routine_id'], isNull);
      expect(push['notes'],
          'Bench Press (Barbell): Set 1: Felt good, easy\n\n'
          'Sets without reps, kept as a note:\nPlank: 1:00');

      final bench = await setsOf(push['id'] as String);
      expect(bench.map((s) => s.exerciseId).toSet(), {'seed-bench-press'});
      expect([for (final s in bench) (s.setNumber, s.setType, s.actualReps, s.rpe)], [
        (1, SetType.warmup, 10, null),
        (2, SetType.normal, 5, 8.0),
        (3, SetType.normal, 5, 8.5),
      ]);
      expect(bench[1].actualWeight, closeTo(100 / 2.2046226218, 1e-9), reason: '100 lb in kg');
      expect(bench.first.loggedAt, DateTime(2024, 1, 15, 7, 5, 12));
      expect(bench.every((s) => s.side == null && s.supersetGroup == null), isTrue);

      final pull = await sessionNamed('Pull Day');
      expect(pull['notes'], startsWith('Gym was busy.\nShort rests, "no" chalk.\n\n'));
      expect(pull['notes'], endsWith('Running: 5 mi, 30:00'), reason: 'lb file: miles');
      expect((await setsOf(pull['id'] as String)).map((s) => s.setType),
          [SetType.normal, SetType.drop, SetType.normal, SetType.failure]);

      final summaries = await importer.batches();
      expect(summaries.single.batch.fileName, 's.csv');
      expect((summaries.single.workouts, summaries.single.sets), (3, 8));
      expect(summaries.single.first, DateTime(2024, 1, 15, 7, 5, 12));
    });

    test('a workout with only timed sets is left out, its sets reported', () async {
      const csv = 'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,'
          'Seconds,Notes,Workout Notes,RPE\n'
          '2024-02-01 07:00:00,Cardio,30m,Running,1,0,0,5,1800,,,\n';
      final exercises = await count('exercises');
      final report = await importAll(csv.codeUnits);
      expect((report.workouts, report.workoutsWithoutSets, report.setsInWorkoutsWithoutSets),
          (0, 1, 1));
      expect(report.setsWithoutReps, 0, reason: 'kept nowhere: its workout is left out');
      expect(report.skippedRows, 1);
      expect(report.batchId, isNull, reason: 'nothing was written, so no batch is kept');
      expect(await count('import_batches'), 0);
      expect(await count('exercises'), exercises, reason: 'nothing created for it');
    });

    test('an exercise with only timed sets creates nothing; the rest imports', () async {
      const csv = 'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,'
          'Seconds,Notes,Workout Notes,RPE\n'
          '2024-02-01 07:00:00,A,30m,Zorblax Hold,1,0,0,0,60,,,\n'
          '2024-02-01 07:00:00,A,30m,Squat (Barbell),1,100,5,0,0,,,\n';
      final p = await preview(csv.codeUnits);
      expect(p.items.map((i) => i.name), ['Squat (Barbell)'], reason: 'nothing to match');
      expect(p.setsWithoutReps, 1);
      final report = await importer.run(ImportPlan(preview: p, choices: const {}));
      expect((report.workouts, report.sets, report.exercisesCreated), (1, 1, 0));
      expect((await library()).where((e) => e.name == 'Zorblax Hold'), isEmpty);
      expect((await sessionNamed('A'))['notes'], contains('Zorblax Hold: 1:00'));
    });

    test('a fractional rep count below 1 doesn\'t stop the import', () async {
      const csv = 'Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n'
          '2024-02-01 07:00:00,A,Squat (Barbell),1,100,5\n'
          '2024-02-01 07:00:00,A,Squat (Barbell),2,100,0.3\n'
          '2024-02-02 07:00:00,B,Squat (Barbell),1,100,5\n';
      final report = await importAll(csv.codeUnits);
      expect((report.workouts, report.sets), (2, 2), reason: 'both workouts, every real set');
      expect(report.setsWithoutReps, 1, reason: 'kept in the notes as a weight-only set');
      expect((await sessionNamed('A'))['notes'], contains('Squat (Barbell): 100 kg'));
    });

    test('the review counts timed sets kept in notes apart from cardio-only workouts', () async {
      const csv = 'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,'
          'Seconds,Notes,Workout Notes,RPE\n'
          '2024-02-01 07:00:00,Run,30m,Running,1,0,0,5,1800,,,\n'
          '2024-02-01 07:00:00,Run,30m,Running,2,0,0,1,300,,,\n'
          '2024-02-02 07:00:00,Legs,30m,Squat (Barbell),1,100,5,0,0,,,\n'
          '2024-02-02 07:00:00,Legs,30m,Plank,1,0,0,0,60,,,\n';
      final p = await preview(csv.codeUnits);
      expect((p.newWorkouts.length, p.importable), (2, 1));
      expect(p.setsWithoutReps, 1, reason: 'the plank, kept in the notes');
      expect((p.workoutsWithoutSets, p.setsInWorkoutsWithoutSets), (1, 2), reason: 'the run');
      final report = await importer.run(ImportPlan(preview: p, choices: const {}));
      expect((report.workouts, report.setsWithoutReps), (1, 1));
      expect((report.workoutsWithoutSets, report.setsInWorkoutsWithoutSets), (1, 2));
      expect(report.skippedRows, 2, reason: 'the run\'s sets; the plank is in the notes');
    });

    test('impossible sets are skipped and an out-of-range RPE is dropped', () async {
      const csv = 'Date,Workout Name,Exercise Name,Set Order,Weight,Reps,RPE\n'
          '2024-02-01 07:00:00,A,Squat (Barbell),1,100,5,12\n'
          '2024-02-01 07:00:00,A,Squat (Barbell),2,100,1500,\n'
          '2024-02-01 07:00:00,A,Squat (Barbell),3,2500,5,\n';
      final report = await importAll(csv.codeUnits);
      expect((report.sets, report.setsOutOfRange, report.rpeDropped), (1, 2, 1));
      final set = (await SessionRepository(db).getAllSets()).single;
      expect((set.setNumber, set.rpe), (1, null));
    });
  });

  group('Hevy', () {
    test('supersets, Arabic names, created exercises and notes', () async {
      final report = await importAll(_fixture('hevy_kg.csv'));
      expect((report.workouts, report.sets), (2, 8));
      expect(report.rpeDropped, 1, reason: 'RPE 11');

      final upper = await sessionNamed('Upper');
      final sets = await setsOf(upper['id'] as String);
      final groups = {for (final s in sets) s.exerciseId: s.supersetGroup};
      expect(groups.values, containsAll([0, null]));
      expect(sets.where((s) => s.supersetGroup == 0).map((s) => s.exerciseId).toSet(),
          hasLength(2), reason: 'bench and row were a superset');

      final legs = await sessionNamed('Legs');
      expect(legs['duration_seconds'], 50 * 60, reason: 'end − start');
      expect(
          legs['notes'],
          'Quads "on fire".\nNext time: more depth\n\n'
          'Squat (Barbell): Belt from set 2\n\n'
          'Sets without reps, kept as a note:\nRunning (Treadmill): 3.2 km, 20:00');
      final legSets = await setsOf(legs['id'] as String);
      expect(legSets.map((s) => s.supersetGroup).toSet(), {null, 0},
          reason: 'superset ids restart at 0 in each workout');

      final arabic = (await library()).singleWhere((e) => e.name == 'سكوات بلغاري');
      expect(arabic.isCustom, isTrue);
      expect(report.exercisesCreated, greaterThanOrEqualTo(1));
      final batch = (await importer.batches()).single.batch;
      expect(batch.createdExerciseIds, contains(arabic.id));
    });

    test('pounds are stored as kilograms', () async {
      await importAll(_fixture('hevy_lbs.csv'));
      final push = await sessionNamed('Push');
      final bench = (await setsOf(push['id'] as String)).first;
      expect(WeightUnit.lb.fromKg(bench.actualWeight), closeTo(225, 1e-9));
    });
  });

  group('re-importing', () {
    test('the same file twice adds nothing the second time', () async {
      final first = await importAll(_fixture('hevy_kg.csv'));
      final before = (await count('workout_sessions'), await count('set_entries'),
          await count('exercises'), await count('exercise_aliases'));

      final again = await preview(_fixture('hevy_kg.csv'));
      expect(again.newWorkouts, isEmpty);
      expect(again.duplicates, 2);
      expect(again.items, isEmpty, reason: 'nothing to review');
      final second = await importer.run(ImportPlan(preview: again, choices: const {}));

      expect((second.workouts, second.duplicates, second.batchId), (0, 2, null));
      expect((await count('workout_sessions'), await count('set_entries'),
          await count('exercises'), await count('exercise_aliases')), before);
      expect((await importer.batches()).map((b) => b.batch.id), [first.batchId]);
    });

    test('a newer export adds only its new workouts', () async {
      await importAll(_fixture('strong_classic.csv'));
      final newer = '${File('test/fixtures/import/strong_classic.csv').readAsStringSync()}'
          '2024-01-22 07:00:00,Push Day,50m,Bench Press (Barbell),1,105,5,0,0,,,9\n';
      final report = await importAll(newer.codeUnits);
      expect((report.workouts, report.duplicates), (1, 3));
      expect(await count('workout_sessions'), 4);
    });

    test('a workout moved to Recently deleted is not imported again', () async {
      await importAll(_fixture('hevy_kg.csv'));
      final upper = await sessionNamed('Upper');
      await SessionRepository(db).softDeleteSession(upper['id'] as String);
      final report = await importAll(_fixture('hevy_kg.csv'));
      expect((report.workouts, report.duplicates), (0, 2));
    });

    test('the same workout from two apps is two workouts', () async {
      await importAll(_fixture('hevy_sample.csv'));
      final strong = 'Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n'
          '2025-12-22 08:00:00,Morning workout,Leg Press,1,90,12\n';
      expect((await importAll(strong.codeUnits)).workouts, 1);
    });
  });

  group('undo', () {
    test("removes the batch's workouts, exercises and routines, and nothing else", () async {
      // The lifter's own workout and exercise, which must survive.
      final sessions = SessionRepository(db);
      await sessions.insertSession(WorkoutSession(
          id: 'mine', date: DateTime(2026, 1, 5), durationSeconds: 60,
          finishedAt: DateTime(2026, 1, 5, 1)));
      await sessions.insertSet(const SetEntry(id: 'mine-1', sessionId: 'mine',
          exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100, setNumber: 1));
      await ExerciseRepository(db).insert(const Exercise(id: 'my-own', name: 'Landmine Press',
          muscleGroup: 'Shoulders', equipmentType: 'Barbell', isCustom: true));

      final report = await importAll(_fixture('hevy_kg.csv'), routines: true);
      final batch = (await importer.batches()).single.batch;
      expect(batch.createdExerciseIds, isNotEmpty);
      expect(await count('exercise_aliases'), greaterThan(0));

      final undone = await importer.undo(report.batchId!);
      expect(undone.workouts, 2);
      expect(undone.exercises, batch.createdExerciseIds.length);
      expect([for (final r in await db.query('workout_sessions')) r['id']], ['mine']);
      expect([for (final r in await db.query('set_entries')) r['id']], ['mine-1']);
      expect(await count('exercises', "id = 'my-own'"), 1);
      for (final id in batch.createdExerciseIds) {
        expect(await count('exercises', "id = '$id'"), 0, reason: 'created by the import');
      }
      expect(await count('exercise_aliases', 'exercise_id IN (SELECT id FROM exercises '
          'WHERE is_custom = 1)'), 0, reason: "the created exercises' aliases go with them");
      expect(await count('import_batches'), 0);
      expect(await importer.batches(), isEmpty);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test("keeps what the lifter has used since: a created exercise in a routine, a created "
        'routine with a new workout', () async {
      final report = await importAll(_routineCsv(), routines: true);
      final batch = (await importer.batches()).single.batch;
      final routineId = batch.createdRoutineIds.single;
      final created = batch.createdExerciseIds.single;
      // Used since: the routine for a workout logged here, the exercise in
      // another routine.
      await SessionRepository(db).insertSession(WorkoutSession(
          id: 'after', date: DateTime(2026, 2, 1), durationSeconds: 0, routineId: routineId));
      await RoutineRepository(db).save(Routine(id: 'r2', name: 'Mine', createdAt: DateTime(2026)), [
        RoutineExercise(id: 'i', routineId: 'r2', exerciseId: created, targetSets: 3,
            targetReps: 8, targetWeight: 20, orderInRoutine: 0),
      ]);

      final undone = await importer.undo(report.batchId!);
      expect((undone.workouts, undone.routines, undone.exercises), (6, 0, 0));
      expect(await count('routines', "id = '$routineId'"), 1);
      expect(await count('exercises', "id = '$created'"), 1);
    });

    test('an unknown batch does nothing', () async {
      final undone = await importer.undo('nope');
      expect((undone.workouts, undone.routines, undone.exercises), (0, 0, 0));
    });

    test('takes back the names it taught: a wrong match is asked about again', () async {
      // An alias from before, which the import then overwrites.
      await AliasRepository(db).saveAll(const [
        ExerciseAlias(source: 'hevy', externalName: 'Crunch (Weighted)', exerciseId: 'fedb-Plank'),
      ]);
      final p = await preview(_fixture('hevy_sample.csv'));
      final press = p.items.singleWhere((i) => i.name == 'Seated Shoulder Press (Machine)');
      final crunch = p.items.singleWhere((i) => i.name == 'Crunch (Weighted)');
      final report = await importer.run(ImportPlan(preview: p, choices: {
        // The wrong match the lifter undoes the import for.
        press.key: const UseExercise('seed-bench-press'),
        crunch.key: const UseExercise('seed-back-squat'),
      }));
      Future<Map<String, String>> aliases() async => {
            for (final a in await AliasRepository(db).getAll()) a.externalName: a.exerciseId,
          };
      expect((await aliases())['Seated Shoulder Press (Machine)'], 'seed-bench-press');
      expect((await aliases())['Crunch (Weighted)'], 'seed-back-squat');

      final undone = await importer.undo(report.batchId!);
      expect(undone.aliases, greaterThanOrEqualTo(2));
      final after = await aliases();
      expect(after.containsKey('Seated Shoulder Press (Machine)'), isFalse, reason: 'it was new');
      expect(after['Crunch (Weighted)'], 'fedb-Plank', reason: 'what it meant before');

      final again = await preview(_fixture('hevy_sample.csv'));
      final match = again.items.singleWhere((i) => i.name == 'Seated Shoulder Press (Machine)').match;
      expect((match.status, match.exercise?.id == 'seed-bench-press'), (MatchStatus.check, false),
          reason: 'not preselected as "Matched" again');
    });

    test('leaves a name changed since by a later import alone', () async {
      final first = await preview(_fixture('hevy_sample.csv'));
      final press = first.items.singleWhere((i) => i.name == 'Seated Shoulder Press (Machine)');
      final one = await importer.run(ImportPlan(
          preview: first, choices: {press.key: const UseExercise('seed-bench-press')}));
      // A later file, reviewed again: the lifter fixes the name there.
      final later = File('test/fixtures/import/hevy_sample.csv')
          .readAsStringSync()
          .replaceAll('22 Dec 2025', '29 Dec 2025');
      final second = await preview(later.codeUnits);
      final again = second.items.singleWhere((i) => i.name == 'Seated Shoulder Press (Machine)');
      await importer.run(ImportPlan(preview: second, choices: {
        again.key: const UseExercise('fedb-Machine_Shoulder_Military_Press'),
      }));

      await importer.undo(one.batchId!);
      final alias = (await AliasRepository(db).getAll())
          .singleWhere((a) => a.externalName == 'Seated Shoulder Press (Machine)');
      expect(alias.exerciseId, 'fedb-Machine_Shoulder_Military_Press');
    });
  });

  group('aliases', () {
    test('a reviewed choice is remembered, and the next file matches it by itself', () async {
      final first = await preview(_fixture('hevy_sample.csv'));
      final press = first.items.singleWhere((i) => i.name == 'Seated Shoulder Press (Machine)');
      expect(press.match.status, MatchStatus.check);
      final pullUp = first.items.singleWhere((i) => i.name == 'Pull Up (Assisted)');
      await importer.run(ImportPlan(preview: first, choices: {
        press.key: const UseExercise('fedb-Machine_Shoulder_Military_Press'),
        pullUp.key: CreateExercise(pullUp.match.suggestion.copyWith(name: 'Assisted Pull-Up Machine')),
      }));
      final created = (await library()).singleWhere((e) => e.name == 'Assisted Pull-Up Machine');
      final aliases = {
        for (final a in await AliasRepository(db).getAll()) a.externalName: (a.source, a.exerciseId),
      };
      expect(aliases['Seated Shoulder Press (Machine)'],
          ('hevy', 'fedb-Machine_Shoulder_Military_Press'));
      expect(aliases['Pull Up (Assisted)'], ('hevy', created.id));

      // Another Hevy workout with the same names, another day.
      final next = File('test/fixtures/import/hevy_sample.csv')
          .readAsStringSync()
          .replaceAll('22 Dec 2025', '29 Dec 2025');
      final second = await preview(next.codeUnits);
      expect(second.newWorkouts, hasLength(1));
      ExerciseMatch matchOf(String name) => second.items.singleWhere((i) => i.name == name).match;
      expect((matchOf('Seated Shoulder Press (Machine)').status,
          matchOf('Seated Shoulder Press (Machine)').reason,
          matchOf('Seated Shoulder Press (Machine)').exercise?.id),
          (MatchStatus.matched, MatchReason.alias, 'fedb-Machine_Shoulder_Military_Press'));
      expect(matchOf('Pull Up (Assisted)').exercise?.id, created.id);
      final report = await importer.run(ImportPlan(preview: second, choices: const {}));
      expect(report.exercisesCreated, 0, reason: 'nothing new to create');
    });

    test("a Strong file uses what was learned from Hevy, its own aliases first", () async {
      await AliasRepository(db).saveAll(const [
        ExerciseAlias(source: 'hevy', externalName: 'Bench (Fancy)', exerciseId: 'seed-leg-press'),
        ExerciseAlias(source: 'strong', externalName: 'bench (FANCY)', exerciseId: 'seed-bench-press'),
        ExerciseAlias(source: 'hevy', externalName: 'Row (Fancy)', exerciseId: 'seed-seated-cable-row'),
      ]);
      const csv = 'Date,Workout Name,Exercise Name,Set Order,Weight,Reps\n'
          '2024-02-01 07:00:00,A,Bench (Fancy),1,60,5\n'
          '2024-02-01 07:00:00,A,Row (Fancy),1,50,10\n';
      final p = await preview(csv.codeUnits);
      expect({for (final i in p.items) i.name: i.match.exercise?.id}, {
        'Bench (Fancy)': 'seed-bench-press',
        'Row (Fancy)': 'seed-seated-cable-row',
      });
    });
  });

  group('routines from frequent titles', () {
    test('a title seen 3 times becomes a routine from its latest workout; generic titles do not',
        () async {
      final p = await preview(_routineCsv());
      expect(p.routines.map((r) => (r.title, r.workouts)), [('Push Day', 3)],
          reason: '"Morning Workout" says when, not what');
      final report = await importer.run(
          ImportPlan(preview: p, choices: const {}, createRoutines: true),
          library: {for (final e in await library()) e.id: e},
          restFor: (e) => e?.isCompound ?? false ? 180 : 90);
      expect(report.routinesCreated, 1);

      final routine = (await RoutineRepository(db).getAll()).single;
      expect(routine.name, 'Push Day');
      final items = await RoutineRepository(db).getItems(routine.id);
      expect([for (final i in items) (i.exerciseId, i.targetSets, i.targetReps, i.warmupSets)], [
        ('seed-bench-press', 3, 5, 1),
        (items[1].exerciseId, 2, 12, 0),
      ]);
      expect(items.first.targetWeight, 102.5, reason: 'the most frequent weight × reps');
      expect(items.first.restSeconds, 180);
      expect(items.map((i) => i.supersetGroup), [null, null]);

      final linked = await db.query('workout_sessions', where: 'routine_id = ?', whereArgs: [routine.id]);
      expect(linked, hasLength(3));
      expect(await count('workout_sessions', "name = 'Morning Workout' AND routine_id IS NULL"), 3);
      expect((await importer.batches()).single.batch.createdRoutineIds, [routine.id]);
    });

    test('a routine with that name already is used, not copied', () async {
      await RoutineRepository(db).save(
          Routine(id: 'push', name: 'push day', createdAt: DateTime(2026)), const []);
      final report = await importAll(_routineCsv(), routines: true);
      expect((report.routinesCreated, report.routinesLinked), (0, 1));
      expect(await count('routines'), 1);
      expect(await count('workout_sessions', "routine_id = 'push'"), 3);
    });

    test('without the option nothing is filed under a routine', () async {
      await importAll(_routineCsv());
      expect(await count('routines'), 0);
      expect(await count('workout_sessions', 'routine_id IS NOT NULL'), 0);
    });
  });

  group('large files', () {
    test('progress after each chunk of 100, and Cancel stops after the current one', () async {
      final p = await preview(_bigStrongCsv(workouts: 250, setsPerWorkout: 2).codeUnits);
      final progress = <(int, int)>[];
      final cancel = ImportCancellation();
      final report = await importer.run(ImportPlan(preview: p, choices: const {}),
          onProgress: (done, total) {
        progress.add((done, total));
        if (done >= 200) cancel.cancel();
      }, cancellation: cancel);
      expect(progress, [(100, 250), (200, 250)]);
      expect((report.cancelled, report.workouts), (true, 200));
      expect(await count('workout_sessions'), 200);

      // The rest comes in on the next import, and Undo takes back either.
      final rest = await importAll(_bigStrongCsv(workouts: 250, setsPerWorkout: 2).codeUnits);
      expect((rest.workouts, rest.duplicates), (50, 200));
      await importer.undo(report.batchId!);
      expect(await count('workout_sessions'), 50);
    });

    test('10,000 rows parse and import in seconds (performance guard)', () async {
      final csv = _bigStrongCsv(workouts: 500, setsPerWorkout: 20);
      expect(csv.split('\n').where((l) => l.isNotEmpty), hasLength(10001));

      final parse = Stopwatch()..start();
      final parsed = WorkoutCsvParser.parse(csv);
      parse.stop();
      expect(parsed.setCount, 10000);

      final write = Stopwatch()..start();
      final p = await importer.preview(parsed, await library());
      final report = await importer.run(ImportPlan(preview: p, choices: const {}));
      write.stop();
      expect(report.sets, 10000);
      // Measured at ~0.06 s to parse and ~0.2 s to match and write on a
      // laptop. The limits leave room for a slow machine and still catch
      // work that grows with the square of the file.
      expect(parse.elapsed, lessThan(const Duration(seconds: 2)), reason: 'parse');
      expect(write.elapsed, lessThan(const Duration(seconds: 6)), reason: 'match and write');
    });
  });

  group('round trips through our own exports', () {
    /// Another phone: a second database (a second in-memory open would
    /// return this test's own).
    Future<Database> otherPhone() async {
      final dir = Directory.systemTemp.createTempSync('wt_other_phone');
      addTearDown(() => dir.deleteSync(recursive: true));
      final helper = await DatabaseHelper.open(
          factory: databaseFactoryFfiNoIsolate, path: '${dir.path}/phone.db', library: _library);
      addTearDown(helper.close);
      return helper.db;
    }

    /// A workout with every kind of set: warm-up, single-side, RPE, effort,
    /// a drop set, notes and a superset.
    Future<void> logWorkout(Database into) async {
      await ExerciseRepository(into).insert(const Exercise(id: 'b2d1b7a0-0c7e-4f0e-9a52-1c3f5d7e9b11',
          name: 'تمرين الضغط', muscleGroup: 'Chest', equipmentType: 'Machine', isCustom: true));
      final sessions = SessionRepository(into);
      final start = DateTime(2026, 3, 2, 18);
      await sessions.insertSession(WorkoutSession(id: 'w-1', date: start, durationSeconds: 3600,
          finishedAt: start.add(const Duration(minutes: 70)), name: 'Push', notes: 'Felt "strong", fast'));
      var n = 0;
      Future<void> set(String exercise, int number, int reps, double kg,
          {SetType type = SetType.normal, double? rpe, Effort? effort, Side? side, int? group}) =>
          sessions.insertSet(SetEntry(id: 'e${n++}', sessionId: 'w-1', exerciseId: exercise,
              actualReps: reps, actualWeight: kg, setNumber: number, setType: type, rpe: rpe,
              effort: effort, side: side, supersetGroup: group,
              loggedAt: start.add(Duration(minutes: n))));
      await set('seed-bench-press', 1, 10, 40, type: SetType.warmup, group: 0);
      await set('seed-bench-press', 2, 5, 102.5, rpe: 8.5, group: 0);
      await set('seed-seated-cable-row', 1, 12, 55, effort: Effort.hard, group: 0);
      await set('fedb-Dumbbell_Lunges', 1, 8, 20, side: Side.left);
      await set('fedb-Dumbbell_Lunges', 1, 7, 20, side: Side.right);
      await set('b2d1b7a0-0c7e-4f0e-9a52-1c3f5d7e9b11', 1, 9, 30, type: SetType.drop);
    }

    List<Object?> shape(SetEntry s) => [s.exerciseId, s.setNumber, s.setType, s.side, s.actualReps,
      s.actualWeight, s.rpe, s.effort, s.supersetGroup];

    test('full format: an export imported into an empty phone gives the same workout', () async {
      final phone = await otherPhone();
      await logWorkout(phone);
      final csv = WorkoutCsv.encode(
          await CsvExportService(phone).loadWorkouts(), CsvFormat.full);

      // A fresh phone (this test's database): nothing to review.
      final p = await preview(csv);
      expect(p.parsed.source, ImportSource.workoutTracker);
      expect(p.items.map((i) => i.match.status).toSet(), {MatchStatus.matched, MatchStatus.create});
      final report = await importer.run(ImportPlan(preview: p, choices: const {}));
      expect((report.workouts, report.sets), (1, 6));

      final original = (await phone.query('workout_sessions')).single;
      final copy = (await db.query('workout_sessions')).single;
      for (final c in ['id', 'name', 'date', 'finished_at', 'duration_seconds', 'notes']) {
        expect(copy[c], original[c], reason: c);
      }
      final custom = (await library()).singleWhere((e) => e.isCustom);
      expect((custom.id, custom.name, custom.muscleGroup, custom.equipmentType),
          ('b2d1b7a0-0c7e-4f0e-9a52-1c3f5d7e9b11', 'تمرين الضغط', 'Chest', 'Machine'));
      expect([for (final s in await setsOf('w-1')) shape(s)],
          [for (final s in await SessionRepository(phone).getAllSets()..sort((a, b) =>
              a.loggedAt!.compareTo(b.loggedAt!))) shape(s)]);
      expect((await setsOf('w-1')).first.loggedAt, DateTime(2026, 3, 2, 18, 1));

      // On the phone that wrote it, the export is already there.
      final back = ImportService(phone, runInBackground: runInPlace);
      final again = await back.preview(await back.read(csv), await ExerciseRepository(phone).getAll());
      expect((again.newWorkouts.length, again.duplicates), (0, 1));
    });

    test('full format: the same exercise twice comes back as two cards', () async {
      final phone = await otherPhone();
      final sessions = SessionRepository(phone);
      final start = DateTime(2026, 3, 2, 18);
      await sessions.insertSession(WorkoutSession(id: 'w-2', date: start, durationSeconds: 3600,
          finishedAt: start.add(const Duration(hours: 1)), name: 'Push'));
      var n = 0;
      Future<void> set(int occurrence, int number, int reps) => sessions.insertSet(SetEntry(
          id: 'o${n++}', sessionId: 'w-2', exerciseId: 'seed-bench-press', actualReps: reps,
          actualWeight: 100, setNumber: number, occurrence: occurrence,
          loggedAt: start.add(Duration(minutes: n))));
      await set(0, 1, 5);
      await set(0, 2, 5);
      await set(1, 1, 8);
      final csv = WorkoutCsv.encode(await CsvExportService(phone).loadWorkouts(), CsvFormat.full);

      await importer.run(ImportPlan(preview: await preview(csv), choices: const {}));
      final sets = await setsOf('w-2');
      expect([for (final s in sets) (s.occurrence, s.setNumber, s.actualReps)],
          [(0, 1, 5), (0, 2, 5), (1, 1, 8)]);
    });

    test('Strong-compatible format: sides, set types and weights in pounds survive', () async {
      final phone = await otherPhone();
      await logWorkout(phone);
      final csv = WorkoutCsv.encode(await CsvExportService(phone).loadWorkouts(), CsvFormat.strong,
          unit: WeightUnit.lb);
      final p = await preview(csv);
      expect(p.parsed.source, ImportSource.strong);
      await importer.run(ImportPlan(preview: p, choices: const {}, weightUnit: WeightUnit.lb));

      final session = (await db.query('workout_sessions')).single;
      expect(session['name'], 'Push');
      expect(session['notes'], 'Felt "strong", fast');
      final sets = await setsOf(session['id'] as String);
      final lunges = sets.where((s) => s.side != null).toList();
      expect([for (final s in lunges) (s.setNumber, s.side, s.actualReps)],
          [(1, Side.left, 8), (1, Side.right, 7)]);
      expect(sets.map((s) => s.setType), containsAllInOrder([SetType.warmup, SetType.normal]));
      final heavy = sets.firstWhere((s) => s.rpe == 8.5);
      expect(heavy.actualWeight, closeTo(102.5, 0.01), reason: 'through pounds and back');
    });
  });

  test('the file is parsed on another isolate in the app', () async {
    // The app's runner (Isolate.run): the parsed file must cross isolates.
    final parsed = await ImportService(db).read(_fixture('hevy_kg.csv'));
    expect(parsed.workouts, hasLength(2));
    await expectLater(ImportService(db).read(utf8.encode('not,an\nexport,file\n')),
        throwsA(isA<WorkoutCsvException>()));
  });

  test('the import time comes from the clock', () async {
    final at = DateTime(2026, 10, 6, 9, 30);
    await withClock(Clock.fixed(at), () => importAll(_fixture('hevy_sample.csv')));
    expect((await importer.batches()).single.batch.importedAt, at);
  });
}

/// Six Strong workouts: "Push Day" three times (bench with a warm-up, and
/// an exercise nothing matches) and "Morning Workout" three times.
List<int> _routineCsv() {
  final rows = <String>['Date,Workout Name,Exercise Name,Set Order,Weight,Reps'];
  for (final (day, top) in [(1, 100), (3, 100), (5, 102.5)]) {
    final date = '2024-03-0$day 18:00:00';
    rows
      ..add('$date,Push Day,Bench Press (Barbell),W,60,8')
      ..add('$date,Push Day,Bench Press (Barbell),1,$top,5')
      ..add('$date,Push Day,Bench Press (Barbell),2,$top,5')
      ..add('$date,Push Day,Bench Press (Barbell),3,${top - 2.5},5')
      ..add('$date,Push Day,Zorblax Quux (Quantum),1,20,12')
      ..add('$date,Push Day,Zorblax Quux (Quantum),2,20,12')
      ..add('2024-03-0${day + 1} 07:00:00,Morning Workout,Squat (Barbell),1,100,5');
  }
  return '${rows.join('\n')}\n'.codeUnits;
}

/// A Strong-classic file of [workouts] workouts, each with [setsPerWorkout]
/// sets over four exercises.
String _bigStrongCsv({required int workouts, required int setsPerWorkout}) {
  final out = StringBuffer(
      'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,'
      'Workout Notes,RPE\n');
  const exercises = [
    'Bench Press (Barbell)', 'Squat (Barbell)', 'Deadlift (Barbell)', 'Lat Pulldown (Cable)', //
  ];
  final start = DateTime(2020, 1, 1, 7);
  for (var w = 0; w < workouts; w++) {
    final date = WorkoutCsv.strongDate(start.add(Duration(days: w * 2)));
    for (var s = 0; s < setsPerWorkout; s++) {
      final exercise = exercises[s * exercises.length ~/ setsPerWorkout];
      out.writeln('$date,Workout ${w % 7},1h 2m,$exercise,${s + 1},${60 + s},5,0,0,,,8');
    }
  }
  return out.toString();
}
