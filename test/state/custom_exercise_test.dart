import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/export/workout_csv.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/library_store.dart';
import 'package:workout_tracker/widgets/custom_exercise_actions.dart';

import '../support/harness.dart';

void main() {
  late Database db;
  late LibraryStore library;
  late Directory docs;

  setUp(() async {
    db = (await openTestDatabase()).db;
    docs = await Directory.systemTemp.createTemp('wt_custom');
    addTearDown(() => docs.delete(recursive: true));
    library = LibraryStore(ExerciseRepository(db), PhotoService.forTesting(docs));
    await library.load();
  });

  Future<Exercise> custom(String name) =>
      library.addCustom(name: name, muscleGroup: MuscleGroups.back, equipmentType: 'Cable');

  Future<void> logWorkout(String exerciseId, {String id = 's'}) async {
    final sessions = SessionRepository(db);
    final date = DateTime(2026, 9, 1, 18);
    await sessions.insertSession(WorkoutSession(id: id, date: date, durationSeconds: 0));
    await sessions.insertSet(SetEntry(
        id: '$id-1', sessionId: id, exerciseId: exerciseId, actualReps: 10, actualWeight: 30,
        setNumber: 1));
    await sessions.finishSession(id, 600, date.add(const Duration(minutes: 10)));
  }

  test('a hidden exercise leaves search and the picker but stays in history', () async {
    final row = await custom('Meadows Row');
    await logWorkout(row.id);
    await library.setHidden(row.id, true);

    expect(library.search(query: 'meadows'), isEmpty);
    expect(library.search().map((e) => e.id), isNot(contains(row.id)));
    expect(library.search(query: 'meadows', hidden: true).map((e) => e.name), ['Meadows Row']);
    expect(library.hiddenExercises.map((e) => e.id), [row.id]);
    expect(library.find(row.id)?.name, 'Meadows Row', reason: 'History and charts look it up');

    final history = HistoryStore(SessionRepository(db));
    await history.load();
    expect(history.allSets.single.exerciseId, row.id);

    // Stored, and back on show.
    final reloaded = LibraryStore(ExerciseRepository(db), PhotoService.forTesting(docs));
    await reloaded.load();
    expect(reloaded.find(row.id)!.isArchived, isTrue);
    await library.setHidden(row.id, false);
    expect(library.search(query: 'meadows').map((e) => e.id), [row.id]);
    expect(library.hiddenExercises, isEmpty);
  });

  test('updateCustom trims the name, keeps the list in order and stores it', () async {
    final e = await custom('Zercher Hold');
    await library.updateCustom(e.id, name: '  Anderson Squat ');
    expect(library.find(e.id)!.name, 'Anderson Squat');
    final names = library.all.map((x) => x.name.toLowerCase()).toList();
    expect(names, [...names]..sort());
    final stored = await ExerciseRepository(db).getAll();
    expect(stored.firstWhere((x) => x.id == e.id).name, 'Anderson Squat');
    expect(library.find(e.id)!.muscleGroup, MuscleGroups.back, reason: 'not given: kept');
  });

  test('updateCustom changes the muscle group and equipment (an import\'s guess fixed)',
      () async {
    final e = await custom('Cable Kickback');
    await library.updateCustom(e.id, muscleGroup: MuscleGroups.arms, equipmentType: 'Band');
    final stored = (await ExerciseRepository(db).getAll()).firstWhere((x) => x.id == e.id);
    expect((stored.name, stored.muscleGroup, stored.equipmentType),
        ('Cable Kickback', MuscleGroups.arms, 'Band'));
    expect(library.find(e.id)!.muscleGroup, MuscleGroups.arms);
    expect(library.search(muscleGroup: MuscleGroups.arms).map((x) => x.id), contains(e.id));
  });

  // logging.md §13.2 and §19.2: the form's optional Main muscle fills
  // `primary_muscles`, so hard sets and the map count it by muscle.
  test('a main muscle is stored as the primary muscle, changed, cleared and otherwise kept',
      () async {
    Future<Exercise> stored(String id) async =>
        (await ExerciseRepository(db).getAll()).firstWhere((x) => x.id == id);
    final sled = await library.addCustom(
        name: 'Sled Push', muscleGroup: MuscleGroups.legs, equipmentType: 'Other', mainMuscle: Muscle.quadriceps);
    expect(sled.primaryMuscles, ['quadriceps']);
    expect((await stored(sled.id)).primaryMuscles, ['quadriceps']);
    expect(StatsService.hardSetShares(sled), {MuscleBucket.quads: 1},
        reason: 'not "Legs (unspecified)"');
    expect(sled.hasMuscleData, isTrue);

    final plain = await custom('Rope Climb');
    expect(plain.primaryMuscles, isEmpty);
    expect((await stored(plain.id)).primaryMuscles, isEmpty);
    expect(StatsService.hardSetShares(plain), {MuscleBucket.back: 1}, reason: 'by its group');

    // Changed: the one picked replaces it. A rename alone keeps it.
    await library.updateCustom(sled.id, mainMuscle: Muscle.glutes);
    expect(library.find(sled.id)!.primaryMuscles, ['glutes']);
    await library.updateCustom(sled.id, name: 'Prowler Push');
    expect((await stored(sled.id)).primaryMuscles, ['glutes']);
    expect((await stored(sled.id)).name, 'Prowler Push');

    // An imported one's secondary muscles stay when its main one changes.
    await db.update('exercises', {'secondary_muscles': '["hamstrings"]'},
        where: 'id = ?', whereArgs: [sled.id]);
    await library.load();
    await library.updateCustom(sled.id, clearMainMuscle: true);
    final cleared = await stored(sled.id);
    expect(cleared.primaryMuscles, isEmpty);
    expect(cleared.secondaryMuscles, ['hamstrings']);
    expect(library.find(sled.id)!.primaryMuscles, isEmpty);
    expect((await db.query('exercises', where: 'id = ?', whereArgs: [sled.id])).single['primary_muscles'],
        isNull, reason: 'none is NULL, as a fresh row');
  });

  test('updateCustom refuses blank, overlong and unknown values, and library exercises',
      () async {
    final e = await custom('Zercher Hold');
    expect(() => library.updateCustom(e.id, name: '   '), throwsArgumentError);
    expect(() => library.updateCustom(e.id, name: 'x' * (LibraryStore.maxNameLength + 1)),
        throwsArgumentError);
    await library.updateCustom(e.id, name: 'x' * LibraryStore.maxNameLength);
    expect(() => library.updateCustom(e.id, muscleGroup: 'Neck'), throwsArgumentError);
    expect(() => library.updateCustom(e.id, equipmentType: 'Sandbag'), throwsArgumentError);
    expect(() => library.updateCustom('seed-back-squat', name: 'My squat'), throwsArgumentError,
        reason: 'library exercises come with the library');
    expect(library.find('seed-back-squat')!.name, 'Back Squat');
  });

  test('addCustom keeps updateCustom\'s rules: blank, overlong and another custom name refused', () async {
    final row = await custom('Meadows Row');
    expect(() => library.addCustom(name: '  ', muscleGroup: 'Back', equipmentType: 'Barbell'), throwsArgumentError);
    expect(() => library.addCustom(name: 'x' * (LibraryStore.maxNameLength + 1), muscleGroup: 'Back',
        equipmentType: 'Barbell'), throwsArgumentError);
    // Counted as the name field counts: 80 emoji are 80 characters.
    await library.addCustom(name: '💪' * LibraryStore.maxNameLength, muscleGroup: 'Back', equipmentType: 'Barbell');
    await library.setHidden(row.id, true);
    await expectLater(library.addCustom(name: ' MEADOWS row', muscleGroup: 'Back', equipmentType: 'Barbell'),
        throwsA(isA<DuplicateExerciseNameException>().having((x) => x.existing.id, 'existing', row.id)),
        reason: 'a hidden one counts');
  });

  test('a name it already has stays: an import\'s long name, or a duplicate made before', () async {
    final long = 'x' * (LibraryStore.maxNameLength + 10);
    for (final (id, name) in [('long', long), ('a', 'Cable Fly'), ('b', 'Cable Fly')]) {
      await db.insert('exercises',
          {'id': id, 'name': name, 'muscle_group': 'Chest', 'equipment_type': 'Cable', 'is_custom': 1});
    }
    await library.load();
    await library.updateCustom('long', name: long, muscleGroup: 'Back');
    expect(library.find('long')!.muscleGroup, 'Back');
    await library.updateCustom('b', name: 'Cable Fly', equipmentType: 'Machine');
    expect(library.find('b')!.equipmentType, 'Machine');
    expect(() => library.updateCustom('long', name: '${long}y'), throwsArgumentError);
  });

  test('another custom exercise\'s name is blocked; a library name only warns', () async {
    final row = await custom('Meadows Row');
    final other = await custom('Seal Row');
    await expectLater(library.updateCustom(other.id, name: ' meadows ROW '),
        throwsA(isA<DuplicateExerciseNameException>()
            .having((x) => x.existing.id, 'existing', row.id)));
    expect(library.find(other.id)!.name, 'Seal Row', reason: 'nothing saved');
    expect(library.customNamed('MEADOWS row', exceptId: other.id)?.id, row.id);
    expect(library.customNamed('Meadows Row', exceptId: row.id), isNull, reason: 'its own name');

    // Its own name in another case is fine.
    await library.updateCustom(row.id, name: 'meadows row');
    expect(library.find(row.id)!.name, 'meadows row');

    // The library's name is allowed (the form warns first).
    expect(library.libraryNamed('back squat')?.id, 'seed-back-squat');
    await library.updateCustom(other.id, name: 'Back Squat');
    expect(library.find(other.id)!.name, 'Back Squat');
  });

  test('a new name reaches History and the export (they look exercises up by id)', () async {
    final e = await custom('Zercher Hold');
    await logWorkout(e.id);
    await library.updateCustom(e.id, name: 'Zercher Carry');
    final history = HistoryStore(SessionRepository(db));
    await history.load();
    expect(library.find(history.allSets.single.exerciseId)!.name, 'Zercher Carry');
    final workouts = await CsvExportService(db).loadWorkouts();
    expect(workouts.single.exercises.single.name, 'Zercher Carry');
    final rows = WorkoutCsv.rows(workouts, CsvFormat.full);
    expect(rows[1][WorkoutCsv.fullHeader.indexOf('exercise_name')], 'Zercher Carry');
  });

  test('an unused custom exercise is deleted, with its photo', () async {
    final e = await custom('Band Pull-Apart');
    final relative = p.join(PhotoService.folder, 'band.jpg');
    Directory(p.join(docs.path, PhotoService.folder)).createSync();
    final photo = File(p.join(docs.path, relative))..writeAsStringSync('jpeg');
    await library.setPhoto(e.id, relative);

    expect((await library.usage(e.id)).isUsed, isFalse);
    await library.deleteCustom(e.id);
    expect(library.find(e.id), isNull);
    expect((await ExerciseRepository(db).getAll()).any((x) => x.id == e.id), isFalse);
    expect(photo.existsSync(), isFalse);
  });

  test('deleting an exercise that is used anywhere is blocked', () async {
    final logged = await custom('Logged');
    final binned = await custom('Binned');
    final planned = await custom('Planned');
    final goal = await custom('Goal');
    await logWorkout(logged.id);
    await logWorkout(binned.id, id: 'deleted');
    await SessionRepository(db).softDeleteSession('deleted');
    await RoutineRepository(db).save(Routine(id: 'r', name: 'Back', createdAt: DateTime(2026)), [
      RoutineExercise(
          id: 'i', routineId: 'r', exerciseId: planned.id, targetSets: 3, targetReps: 10,
          targetWeight: 20, orderInRoutine: 0),
    ]);
    await GoalRepository(db).insert(Goal(
        id: 'g', type: GoalType.targetOneRepMax, targetValue: 50, targetExerciseId: goal.id));

    for (final (e, usage) in [
      (logged, 'workouts 1'),
      (binned, 'workouts 1'),
      (planned, 'routines 1'),
      (goal, 'goals 1'),
    ]) {
      await expectLater(
          library.deleteCustom(e.id), throwsA(isA<ExerciseInUseException>()), reason: e.name);
      expect(library.find(e.id), isNotNull, reason: e.name);
      final u = await library.usage(e.id);
      expect(
          [
            if (u.workouts > 0) 'workouts ${u.workouts}',
            if (u.routines > 0) 'routines ${u.routines}',
            if (u.goals > 0) 'goals ${u.goals}',
          ],
          [usage],
          reason: e.name);
    }
    expect((await ExerciseRepository(db).getAll()).where((x) => x.isCustom), hasLength(4));
  });

  test('library exercises are never deleted', () async {
    await library.deleteCustom('seed-back-squat');
    expect(library.find('seed-back-squat'), isNotNull);
    expect(await ExerciseRepository(db).deleteCustom('seed-back-squat'), isFalse);
  });

  test('usage reads as a sentence', () {
    expect(CustomExerciseMenu.describeUsage(const ExerciseReferences(workouts: 3)), '3 workouts');
    expect(CustomExerciseMenu.describeUsage(const ExerciseReferences(workouts: 1, routines: 2)),
        '1 workout and 2 routines');
    expect(
        CustomExerciseMenu.describeUsage(const ExerciseReferences(workouts: 2, routines: 1, goals: 1)),
        '2 workouts, 1 routine and 1 goal');
  });
}
