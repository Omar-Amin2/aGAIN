import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/db/repositories/import_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';

import '../support/harness.dart';

void main() {
  sqfliteFfiInit();

  test('the demo lifter is named and past Welcome at Intermediate, with no account', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsController(prefs);
    final training = TrainingProfile(prefs);

    expect(
        await DemoSeeder(h.db)
            .seedIfEmpty(now: DateTime(2026, 9, 30), settings: settings, training: training),
        isTrue);

    expect(settings.displayName, 'Alex Demo');
    expect(prefs.getString(SettingsController.displayNameKey), 'Alex Demo');
    expect(training.isOnboarded, isTrue);
    expect(training.level, ExperienceLevel.intermediate);
    expect(await h.db.query('users'), isEmpty, reason: 'no sign-up');
    expect(prefs.getKeys().where((k) => k.startsWith('auth.')), isEmpty);

    final routines = await RoutineRepository(h.db).getAll();
    expect([for (final r in routines) (r.name, r.position)],
        [('Push Day', 0), ('Leg Day', 1), ('Pull Day', 2)],
        reason: 'listed in the order the demo trains them');
  });

  test('the demo lifter has starred exercises, so Favorites is not empty', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    final favorites = await openTestFavorites();
    expect(await DemoSeeder(h.db).seedIfEmpty(now: DateTime(2026, 9, 30), favorites: favorites),
        isTrue);
    // Without the bundled asset the lunge isn't in the library, so it is
    // skipped rather than starred as an orphan.
    expect(favorites.ids, {'seed-bench-press', 'seed-back-squat'});

    await favorites.toggle('seed-back-squat');
    await DemoSeeder(h.db).seedIfEmpty(favorites: favorites);
    expect(favorites.ids, {'seed-bench-press'}, reason: 'a second run stars nothing again');
  });

  test('the demo bench press warms up as a workout would pre-fill it', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    await DemoSeeder(h.db).seedIfEmpty(now: DateTime(2026, 9, 30));

    final items = await h.db.query('routine_exercises', where: 'exercise_id = ?',
        whereArgs: ['seed-bench-press']);
    expect(items.single['warmup_sets'], 2);
    // Recently deleted's short duplicate (main's demo) has no warm-ups and
    // isn't one of the eight Push Days.
    final repo = SessionRepository(h.db);
    final live = {for (final s in await repo.getSessions()) s.id};
    final sets = (await repo.getAllSets())
        .where((s) => s.exerciseId == 'seed-bench-press' && live.contains(s.sessionId))
        .toList();
    final bySession = <String, List<SetEntry>>{};
    for (final s in sets) {
      bySession.putIfAbsent(s.sessionId, () => []).add(s);
    }
    expect(bySession, hasLength(8), reason: 'one Push Day a week');
    for (final session in bySession.values) {
      session.sort((a, b) => a.setNumber.compareTo(b.setNumber));
      expect(session.map((s) => s.setType),
          [SetType.warmup, SetType.warmup, ...List.filled(4, SetType.normal)]);
      final working = session[2].actualWeight;
      // 40% and 80% of the working weight, to the nearest 2.5, never below the bar.
      expect(session[0].actualWeight, greaterThanOrEqualTo(20));
      expect(session[1].actualWeight, closeTo(working * 0.8, 1.25));
      expect((session[0].actualReps, session[1].actualReps), (10, 3));
    }
  });

  test('a second run changes nothing, the profile included', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsController(prefs);
    final training = TrainingProfile(prefs);
    await DemoSeeder(h.db).seedIfEmpty();
    await settings.setDisplayName('Mona');

    expect(await DemoSeeder(h.db).seedIfEmpty(settings: settings, training: training), isFalse);
    expect(settings.displayName, 'Mona');
    expect(training.isOnboarded, isFalse);
  });

  test('the demo has one workout in Recently deleted, which History leaves out', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    final now = DateTime(2026, 9, 30);
    await DemoSeeder(h.db).seedIfEmpty(now: now);
    final repo = SessionRepository(h.db);
    final deleted = (await repo.getDeletedSessions()).single;
    expect(deleted.isFinished, isTrue);
    expect(deleted.deletedAt!.isAfter(deleted.date), isTrue);
    expect(await repo.purgeDeleted(now: now), 0, reason: 'well inside the 30 days');
    expect((await repo.getSessions()).map((s) => s.id), isNot(contains(deleted.id)));
  });

  test('the demo\'s first week came from a Strong import, which can be undone', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    await DemoSeeder(h.db).seedIfEmpty(now: DateTime(2026, 9, 30));
    final sessions = await SessionRepository(h.db).getSessions();
    final imported = sessions.where((s) => s.isImported).toList();
    expect(imported, hasLength(3));
    expect(imported.map((s) => s.importSource).toSet(), {'strong'});
    expect(imported.every((s) => s.importKey!.startsWith('strong:')), isTrue);
    final oldest = sessions.reduce((a, b) => a.date.isBefore(b.date) ? a : b);
    expect((oldest.isImported, oldest.notes), (true, 'First week back. Kept it light.'));

    final imports = ImportRepository(h.db);
    final batch = (await imports.summaries()).single;
    expect((batch.workouts, batch.batch.fileName), (3, 'strong_workouts.csv'));
    await imports.undo(batch.batch.id);
    expect(await SessionRepository(h.db).getSessions(), hasLength(21));
    expect(await RoutineRepository(h.db).getAll(), hasLength(3), reason: 'not created by it');
  });

  test('the demo lifter has weighed in every other week, this morning last', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    final now = DateTime(2026, 9, 30, 12);
    await DemoSeeder(h.db).seedIfEmpty(now: now);
    final body = BodyMeasurementRepository(h.db);
    final weights = await body.list(kind: MeasurementKind.weight, newestFirst: false);
    expect(weights.map((m) => m.value), DemoSeeder.weighIns);
    expect(weights.last.measuredAt, DateTime(2026, 9, 30, 7, 30));
    expect(weights.first.measuredAt, DateTime(2026, 8, 19, 7, 30), reason: 'six weeks before');
    expect((await body.latestPerKind()).keys, [MeasurementKind.weight]);
  });
}
