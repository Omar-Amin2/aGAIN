// A workout's own notes (hevy-reference H12, H13; `workout_sessions.notes`,
// v5): written during the workout through the controller, kept in the
// workout's row, so they survive the app being closed (resume), the finish,
// History's edits, a backup and its restore, and our CSV export.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/export/csv_export_service.dart';
import 'package:workout_tracker/services/export/workout_csv.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';

import '../support/harness.dart';

void main() {
  late Directory docs;
  late DatabaseHelper helper;
  late FlakySessionRepository repo;
  late Map<String, Exercise> library;

  setUp(() async {
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('wt_notes');
    addTearDown(() => docs.delete(recursive: true));
    // A file, so a backup restores into it as on a phone.
    helper = await DatabaseHelper.open(
        factory: databaseFactoryFfiNoIsolate, path: p.join(docs.path, DatabaseHelper.fileName));
    addTearDown(helper.close);
    repo = FlakySessionRepository(helper.db);
    library = {for (final e in await ExerciseRepository(helper.db).getAll()) e.id: e};
  });

  Future<ActiveSessionController> workoutWithASet() async {
    final c = await ActiveSessionController.start(repo: repo, library: library);
    final squat = c.addExercise(library['seed-back-squat']!);
    c.updateDraft(squat, reps: 5, weight: 100);
    expect(await c.logNext(squat)!.saved, isNull);
    return c;
  }

  Future<ActiveSessionController> reopen(ActiveSessionController c) async {
    await c.idle;
    final id = c.session.id;
    return ActiveSessionController.resume(
      repo: repo,
      session: (await repo.getSession(id))!,
      sets: [for (final s in await repo.getAllSets()) if (s.sessionId == id) s],
      library: library,
    );
  }

  test('notes are saved as typed, trimmed, and come back when the workout is reopened', () async {
    final c = await workoutWithASet();
    expect(c.notes, isNull);
    expect(await c.setNotes('  Felt strong, left knee a bit sore  '), isNull);
    expect(c.notes, 'Felt strong, left knee a bit sore');
    expect(c.session.notes, c.notes);
    expect((await repo.getSession(c.session.id))!.notes, 'Felt strong, left knee a bit sore');

    final back = await reopen(c);
    expect(back.notes, 'Felt strong, left knee a bit sore', reason: 'the app was closed mid-workout');
    expect(await back.setNotes('   '), isNull, reason: 'blank clears them');
    expect(back.notes, isNull);
    expect((await repo.getSession(c.session.id))!.notes, isNull);
  });

  test('a failed write puts the notes back and says so; a newer note is never undone', () async {
    final c = await workoutWithASet();
    expect(await c.setNotes('First'), isNull);
    repo.failNotes = true;
    expect(await c.setNotes('Second'), 'Couldn\'t save the note. Please try again.');
    expect(c.notes, 'First');
    repo.failNotes = false;
    expect(await c.setNotes('Third'), isNull);
    expect((await repo.getSession(c.session.id))!.notes, 'Third');
  });

  test('notes survive the finish, History\'s edit, a backup and its restore, and the CSV export', () async {
    final c = await workoutWithASet();
    expect(await c.setNotes('Paused reps, 2 s'), isNull);
    expect(await c.finish(), isTrue);
    final id = c.session.id;

    final history = HistoryStore(SessionRepository(helper.db));
    await history.load();
    expect(history.find(id)!.notes, 'Paused reps, 2 s');
    await history.updateNotes(id, 'Paused reps, 2 s. Belt on the top set.');
    expect(history.find(id)!.notes, 'Paused reps, 2 s. Belt on the top set.');

    final prefs = await SharedPreferences.getInstance();
    final backup = BackupService.standard(
      db: helper.db,
      prefs: prefs,
      machinePhotos: () async => Directory(p.join(docs.path, PhotoService.folder)),
      shareDirectory: () async => Directory(p.join(docs.path, 'share')),
      safetyDirectory: () async => Directory(p.join(docs.path, 'backups')),
      runInBackground: runInPlace,
    );
    final file = await backup.createBackup();
    await history.updateNotes(id, null);
    expect((await repo.getSession(id))!.notes, isNull);
    await backup.restore(await backup.inspect(await file.file.readAsBytes()));
    expect((await repo.getSession(id))!.notes, 'Paused reps, 2 s. Belt on the top set.',
        reason: 'the backup has the workout\'s row');

    final csv = WorkoutCsv.encode(await CsvExportService(helper.db).loadWorkouts(), CsvFormat.full);
    expect(utf8.decode(csv), contains('Paused reps, 2 s. Belt on the top set.'));
  });

  test('History\'s write fails: the store keeps what it had', () async {
    final c = await workoutWithASet();
    expect(await c.finish(), isTrue);
    final history = HistoryStore(repo);
    await history.load();
    repo.failNotes = true;
    await expectLater(history.updateNotes(c.session.id, 'Nope'), throwsStateError);
    expect(history.find(c.session.id)!.notes, isNull);
  });
}
