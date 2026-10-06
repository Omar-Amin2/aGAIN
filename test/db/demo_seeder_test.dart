import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';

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

  test('the demo bench press warms up as a workout would pre-fill it', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    await DemoSeeder(h.db).seedIfEmpty(now: DateTime(2026, 9, 30));

    final items = await h.db.query('routine_exercises', where: 'exercise_id = ?',
        whereArgs: ['seed-bench-press']);
    expect(items.single['warmup_sets'], 2);
    final sets = (await SessionRepository(h.db).getAllSets())
        .where((s) => s.exerciseId == 'seed-bench-press')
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
}
