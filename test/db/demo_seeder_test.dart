import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/experience_level.dart';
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
