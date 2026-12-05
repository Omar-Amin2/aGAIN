// A merge restore adds the programs the phone lacks as they were, so a
// backup taken while another plan ran brings a second running program.
// Only one may run (ProgramRepository's rule, kept by enroll): once the
// routines reload, as the Backup screen does after a merge, the newest
// runs and the other has ended.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/next_workout.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/routine_sections.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../../support/harness.dart';

/// One phone with its own database file, its routines and a backup service.
class _Phone {
  _Phone._(this.helper, this.routines, this.backup);

  final DatabaseHelper helper;
  final RoutineStore routines;
  final BackupService backup;

  static Future<_Phone> open(String name) async {
    sqfliteFfiInit();
    final docs = await Directory.systemTemp.createTemp('wt_program_merge_$name');
    addTearDown(() => docs.delete(recursive: true));
    final helper = await DatabaseHelper.open(
        factory: databaseFactoryFfiNoIsolate,
        path: p.join(docs.path, DatabaseHelper.fileName),
        library: bundledLibrary);
    addTearDown(helper.close);
    SharedPreferences.setMockInitialValues(const {});
    final backup = BackupService.standard(
      db: helper.db,
      prefs: await SharedPreferences.getInstance(),
      machinePhotos: () async => Directory(p.join(docs.path, PhotoService.folder)),
      shareDirectory: () async => Directory(p.join(docs.path, 'share')),
      safetyDirectory: () async => Directory(p.join(docs.path, 'backups')),
      runInBackground: runInPlace,
    );
    final routines = RoutineStore(RoutineRepository(helper.db));
    await routines.load();
    return _Phone._(helper, routines, backup);
  }

  Future<InstalledProgram> install(ProgramTemplate template) async {
    final library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
    return ProgramInstaller(routines: routines, findExercise: (id) => library[id])
        .install(template, WeightUnit.kg);
  }
}

/// The rows a restore must bring back for programs, their days and items,
/// and the body measurements, by id.
Future<Map<String, List<Map<String, Object?>>>> _rows(_Phone phone) async => {
      for (final t in ['programs', 'routines', 'routine_exercises', 'body_measurements'])
        t: await phone.helper.db.query(t, orderBy: 'id'),
    };

void main() {
  // The merge of main into p8: P5a's programs, P4's rest and schema v6's
  // columns in one v6 database, through a backup to another phone.
  test("a v6 phone's program with P4's rest and v6's plan, time and weigh-ins restores "
      'and merges as it was', () async {
    final old = await _Phone.open('v6');
    final installed = await old.install(StarterPrograms.starterFullBody);
    final dayA = installed.days.first;
    final items = old.routines.itemsFor(dayA.id);
    // P4: per-set rest and → Next on the leg press; P8: a 5/3/1-like plan
    // on a training max on the chest press, and a timed hold in place of
    // the crunch (reps 0, 45 s), as a newer build or a later chunk writes.
    await old.routines.save(dayA, [
      items[0].copyWith(setRestOverrides: const [null, 150], nextRestSeconds: () => 0),
      items[1].copyWith(
        setPlan: () => SetPlan(const [
          PlannedSet(reps: 5, percent: 65),
          PlannedSet(reps: 5, percent: 75),
          PlannedSet(reps: 5, percent: 85, amrap: true),
        ]),
        trainingMaxKg: () => 30,
      ),
      ...items.sublist(2, items.length - 1),
      items.last.copyWith(targetReps: 0, targetRepsMax: () => null, targetDurationSeconds: () => 45),
    ]);
    // A plan from a newer build this one can't read keeps its text.
    await old.helper.db.update('routine_exercises', {'set_plan': '[{"reps":1,"pct":250}]'},
        where: 'id = ?', whereArgs: [items[2].id]);
    await BodyMeasurementRepository(old.helper.db).insert(BodyMeasurement(
        id: 'w1', kind: MeasurementKind.weight, value: 81.1, measuredAt: DateTime(2026, 10, 1, 7)));
    final before = await _rows(old);
    expect(before['routine_exercises']!.map((r) => r['set_rest_seconds']), contains('[null,150]'));
    expect(before['routine_exercises']!.map((r) => r['target_duration_seconds']), contains(45));
    final bytes = await (await old.backup.createBackup()).file.readAsBytes();

    final restored = await _Phone.open('restored');
    await restored.backup.restore(await restored.backup.inspect(bytes));
    expect(await _rows(restored), before);
    await restored.routines.load();
    expect(restored.routines.activeProgram?.id, installed.program.id);
    expect(restored.routines.routinesIn(installed.program.id).map((r) => r.id),
        installed.days.map((r) => r.id));

    final merged = await _Phone.open('merged');
    await merged.backup.merge(await merged.backup.inspect(bytes));
    expect(await _rows(merged), before);
    // Saved again on the restored phone, untouched: every v6 value stays.
    final day = restored.routines.find(dayA.id)!;
    await restored.routines.save(day, restored.routines.itemsFor(day.id));
    expect(await _rows(restored), before);
  });

  test('merging a backup that ran another plan leaves one running: the newest', () async {
    final old = await _Phone.open('old');
    final theirs = await old.install(StarterPrograms.starterFullBody);
    final bytes = await (await old.backup.createBackup()).file.readAsBytes();

    final phone = await _Phone.open('new');
    // Later than the backup's: this phone's plan is the newer one.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final mine = await phone.install(StarterPrograms.dumbbellBasics);
    expect(mine.program.startedAt.isAfter(theirs.program.startedAt), isTrue);

    await phone.backup.merge(await phone.backup.inspect(bytes));
    final running = await phone.helper.db.query('programs', where: 'archived_at IS NULL');
    expect(running, hasLength(2), reason: 'what the merge itself leaves');

    await phone.routines.load();
    expect(phone.routines.programs.where((p) => p.isActive).map((p) => p.id), [mine.program.id]);
    expect(phone.routines.activeProgram?.id, mine.program.id);
    final ended = phone.routines.findProgram(theirs.program.id)!;
    expect(ended.archivedAt, mine.program.startedAt, reason: 'ended when the newer one started');
    expect(await phone.helper.db.query('programs', where: 'archived_at IS NULL'), hasLength(1));

    // The Routines tab: one "Your plan", the merged one as an ended plan
    // with its days.
    final sections = RoutineSection.group(phone.routines.routines, phone.routines.programs);
    final programs = [for (final s in sections) if (s.program != null) s.program!];
    expect(programs.map((p) => (p.id, p.isActive)),
        [(mine.program.id, true), (theirs.program.id, false)]);
    expect(phone.routines.routinesIn(theirs.program.id), hasLength(2));
  });

  // UX round 1: the lifter's own program is a programs row with its days
  // per week in `template_id` and its days the lifter's routines; a backup
  // carries all of it, and the restored phone rotates through it.
  test("the lifter's own program restores and merges as it was, running, its days in order",
      () async {
    final old = await _Phone.open('custom');
    for (final (id, name) in [('legs', 'Legs'), ('pull', 'Pull'), ('push', 'Push')]) {
      await old.routines.save(Routine(id: id, name: name, createdAt: DateTime(2026)), [
        RoutineExercise(id: '$id-1', routineId: id, exerciseId: 'seed-back-squat', targetSets: 3,
            targetReps: 5, targetWeight: 100, orderInRoutine: 0,
            setRestOverrides: const [null, 150]),
      ]);
    }
    await old.routines.save(
        Routine(id: 'arms', name: 'Arms', createdAt: DateTime(2026), folder: 'Summer'), const []);
    final made = await old.routines.createProgram('PPL', ['pull', 'push', 'legs'], daysPerWeek: 3);
    // Renamed and a day taken out, as the editor does.
    await old.routines.updateProgram(made.copyWith(name: 'Pull Push'), ['pull', 'push']);
    final before = await _rows(old);
    // Beside it, the programs the lifter's routines are filed in (My
    // workouts, Summer).
    expect(before['programs']!.singleWhere((p) => p['id'] == made.id)['template_id'], 'custom:3');
    final bytes = await (await old.backup.createBackup()).file.readAsBytes();

    for (final how in ['restore', 'merge']) {
      final phone = await _Phone.open('custom_$how');
      final backup = await phone.backup.inspect(bytes);
      how == 'restore' ? await phone.backup.restore(backup) : await phone.backup.merge(backup);
      expect(await _rows(phone), before, reason: how);
      await phone.routines.load();
      final program = phone.routines.activeProgram!;
      expect((program.id, program.name, program.isCustom, program.daysPerWeek),
          (made.id, 'Pull Push', true, 3), reason: how);
      expect(phone.routines.routinesIn(made.id).map((r) => (r.id, r.programDay)),
          [('pull', 0), ('push', 1)], reason: how);
      expect(phone.routines.find('legs')!.programId, ProgramRepository.holdingId(null), reason: how);
      expect(phone.routines.find('arms')!.folder, 'Summer', reason: how);
      // Up next: day 1 first.
      final next = NextWorkout.resolve(
        routines: phone.routines.routines,
        withExercises: {
          for (final r in phone.routines.routines)
            if (phone.routines.itemsFor(r.id).isNotEmpty) r.id,
        },
        sessions: const [],
        now: DateTime.now(),
        activeProgramId: program.id,
      );
      expect(next?.routine.id, 'pull', reason: how);
    }
  });
}
