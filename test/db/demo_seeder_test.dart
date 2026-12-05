import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/repositories/body_measurement_repository.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/import_repository.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/rest_plan.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/routine_sections.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/services/stats/volume_rules.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/rest_plan_strip.dart';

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
    expect(prefs.getKeys().where((k) => k.startsWith('auth.') || k.startsWith('account.')), isEmpty,
        reason: 'no sign-up');

    final routines = await RoutineRepository(h.db).getAll();
    expect([for (final r in routines) (r.name, r.position)],
        [('Push Day', 0), ('Leg Day', 1), ('Pull Day', 2)],
        reason: 'listed in the order the demo trains them');
    // A folder and a day in none, no program: the first load files them,
    // Upper body as a program of its name and Leg Day in My workouts (owner,
    // 4 Dec), none running (Up next waits for one). Until then, apart.
    expect([for (final r in routines) r.folder], ['Upper body', null, 'Upper body']);
    final sections = RoutineSection.group(routines, await ProgramRepository(h.db).getAll());
    expect([for (final s in sections) s.label], ['My workouts · 3']);
    expect(await h.db.query('programs'), isEmpty);
    expect((training.daysPerWeek, training.equipment), (4, EquipmentAccess.gym));
    final weekly = (await h.db.query('goals', where: "type = 'weeklySessionCount'")).single;
    expect(weekly['target_value'], 4, reason: 'the goal follows the days answered');
  });

  test("the demo lifter said yes to suggestions: Push Day's lifts have a plan from the history",
      () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    SharedPreferences.setMockInitialValues({});
    final training = TrainingProfile(await SharedPreferences.getInstance());
    final now = DateTime(2026, 9, 30);
    await DemoSeeder(h.db).seedIfEmpty(now: now, training: training);
    expect((training.suggestOwnRoutines, training.suggestOwnRoutinesAsked), (true, true),
        reason: 'the summary has nothing to ask');

    final push = (await RoutineRepository(h.db).getAll()).firstWhere((r) => r.name == 'Push Day');
    final items = await RoutineRepository(h.db).getItems(push.id);
    expect(items.first.progression, isNull, reason: "the lifter's own routine follows the level");
    final library = {for (final e in await ExerciseRepository(h.db).getAll()) e.id: e};
    final plans = await SessionPlanner.load(SessionRepository(h.db),
        items: items, library: library, settings: training.progressionSettings(WeightUnit.kg), now: now);
    final bench = plans[items.first.id];
    expect(bench, isNotNull, reason: 'a chip, Use and Why? in the demo workout');
    expect(bench!.suggestion.rule, ProgressionRule.doubleProgression);
    expect(bench.suggestion.basis, isNotEmpty, reason: 'read from the eight weeks');
    expect(bench.applied, isFalse, reason: 'an Intermediate uses it with Use');
    expect(plans.keys, containsAll([for (final i in items) i.id]));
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
    // P4's per-set rest, read back through the model as a workout does.
    final bench = RoutineExercise.fromMap(items.single);
    expect(bench.rest, const RestPlan(defaultSeconds: 180, overrides: [null, null, 210], nextSeconds: 150));
    expect(restSummary(bench.rest, bench.targetSets), 'Rest 3:00 · 1 custom');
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

  test('the demo lifter has weighed in every other week, this morning last, and measured '
      'their waist once', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    final now = DateTime(2026, 9, 30, 12);
    await DemoSeeder(h.db).seedIfEmpty(now: now);
    final body = BodyMeasurementRepository(h.db);
    final weights = await body.list(kind: MeasurementKind.weight, newestFirst: false);
    expect(weights.map((m) => m.value), DemoSeeder.weighIns);
    expect(weights.last.measuredAt, DateTime(2026, 9, 30, 7, 30));
    expect(weights.first.measuredAt, DateTime(2026, 8, 19, 7, 30), reason: 'six weeks before');
    final latest = await body.latestPerKind();
    expect(latest.keys, unorderedEquals([MeasurementKind.weight, MeasurementKind.waist]));
    expect(latest[MeasurementKind.waist]!.value, DemoSeeder.waistCm);
    expect(latest[MeasurementKind.waist]!.measuredAt, DateTime(2026, 8, 19, 7, 35),
        reason: 'measured with the first weigh-in');
  });

  // P8: bodyweight volume has a bodyweight lift to count (roadmap §2: the
  // demo follows each phase's features).
  test('Pull Day ends with pull-ups at body weight, whose volume counts the weigh-in of the day',
      () async {
    final h = await openTestDatabase(library: bundledLibrary);
    final now = DateTime(2026, 9, 30, 12);
    await DemoSeeder(h.db).seedIfEmpty(now: now);
    final exercises = {for (final e in await ExerciseRepository(h.db).getAll()) e.id: e};
    final pullUp = exercises[DemoSeeder.pullUpId]!;
    expect((pullUp.tracking, pullUp.bodyweightFactor), (ExerciseTracking.bodyweight, 1.0));

    final pull = (await RoutineRepository(h.db).getAll()).firstWhere((r) => r.name == 'Pull Day');
    final items = await RoutineRepository(h.db).getItems(pull.id);
    expect(items.last.exerciseId, DemoSeeder.pullUpId);
    expect((items.last.targetWeight, items.last.warmupSets), (0.0, 0));

    final repo = SessionRepository(h.db);
    final sessions = await repo.getSessions();
    final all = await repo.getAllSets();
    final pullUps = [for (final s in all) if (s.exerciseId == DemoSeeder.pullUpId) s];
    expect(pullUps, hasLength(8 * 3), reason: 'three sets on each of the eight Pull Days');
    expect(pullUps.every((s) => s.actualWeight == 0 && s.rpe == null && s.setType == SetType.normal), isTrue);
    expect({for (final s in pullUps) s.actualReps}, {5, 6, 7, 8, 9}, reason: 'climbing over the weeks');

    // The last Pull Day: every pull-up rep moves the body weight of that day.
    final timeline = await BodyMeasurementRepository(h.db).weightTimeline();
    final rules = VolumeRules(exercises: exercises, bodyweight: timeline);
    final last = sessions
        .where((s) => s.routineId == pull.id)
        .reduce((a, b) => a.date.isAfter(b.date) ? a : b);
    final sets = [for (final s in all) if (s.sessionId == last.id && s.exerciseId == DemoSeeder.pullUpId) s];
    final reps = sets.fold(0, (n, s) => n + s.actualReps);
    expect(StatsService.totalVolume(sets, rules: rules, on: last.date), closeTo(reps * timeline.at(last.date)!, 1e-9));
    expect(StatsService.totalVolume(sets), 0, reason: 'reps × weight alone counts nothing');
  });

  // The merge of main into p8: P4's per-set rest and P5a's folder and goal
  // on the same database as P8's weigh-ins, every row by v6's rules.
  test("both sides' demo content on one database: rest, folders, weigh-ins, and every set "
      'and item counted by reps', () async {
    final h = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(h.close);
    final now = DateTime(2026, 9, 30, 12);
    await DemoSeeder(h.db).seedIfEmpty(now: now);
    expect(await h.db.getVersion(), DatabaseHelper.schemaVersion);

    final routines = RoutineRepository(h.db);
    final push = (await routines.getAll()).firstWhere((r) => r.name == 'Push Day');
    expect(push.folder, DemoSeeder.upperFolder);
    final bench = (await routines.getItems(push.id)).first;
    expect([bench.rest.overrides, bench.nextRestSeconds], [[null, null, 210], 150]);
    for (final row in await h.db.query('routine_exercises')) {
      expect(row['target_reps'] as int, greaterThan(0));
      expect([row['target_duration_seconds'], row['target_distance_m'], row['set_plan']],
          [null, null, null]);
    }
    final sets = await h.db.query('set_entries');
    expect(sets, isNotEmpty);
    for (final row in sets) {
      expect(row['actual_reps'] as int, greaterThan(0));
      expect([row['duration_seconds'], row['distance_m']], [null, null]);
    }
    // Every demo workout has a body weight for bodyweight volume (§16.1):
    // the first weigh-in for those before it.
    final timeline = await BodyMeasurementRepository(h.db).weightTimeline();
    for (final s in await SessionRepository(h.db).getSessions()) {
      expect(timeline.at(s.date), isNotNull, reason: '${s.date}');
    }
    expect(timeline.at(now), DemoSeeder.weighIns.last);
  });
}
