// A merge restore adds the programs the phone lacks as they were, so a
// backup taken while another plan ran brings a second running program.
// Only one may run (ProgramRepository's rule, kept by enroll): once the
// routines reload, as the Backup screen does after a merge, the newest
// runs and the other has ended.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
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

void main() {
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
}
