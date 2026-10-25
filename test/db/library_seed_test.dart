import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/sync_triggers.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';

/// A small asset in today's format: one library row with metadata, one
/// without (as every row was before v4), and details for two seeds.
const _asset = '''
{"source":"test",
 "seeds":{
   "seed-back-squat":{"instructions":["Brace","Squat"],"images":["S/0.jpg","S/1.jpg"],
     "level":"beginner","mechanic":"compound","category":"strength"},
   "seed-bicep-curl":{"instructions":["Curl"],"images":["C/0.jpg"],
     "level":"beginner","mechanic":"isolation","category":"strength"}},
 "exercises":[
   {"id":"fedb-Goblet_Squat","name":"Goblet Squat","muscle":"Legs","equipment":"Kettlebell",
    "unilateral":false,"instructions":["Hold"],"images":["G/0.jpg"],
    "level":"beginner","mechanic":"compound","category":"strength"},
   {"id":"fedb-Old","name":"Old Row","muscle":"Back","equipment":"Cable",
    "unilateral":false,"instructions":["Pull"],"images":[]}]}
''';

/// [_asset] in the v6 format: tracking, bodyweight factor, load count and
/// muscles on the library row and a seed. The old row still has none.
const _assetV6 = '''
{"source":"test",
 "seeds":{
   "seed-back-squat":{"instructions":["Brace","Squat"],"images":["S/0.jpg","S/1.jpg"],
     "level":"beginner","mechanic":"compound","category":"strength",
     "tracking":"weightReps","bwFactor":0,"loadCount":1,
     "primary":["quadriceps"],"secondary":["glutes","hamstrings"]}},
 "exercises":[
   {"id":"fedb-Pullups","name":"Pullups","muscle":"Back","equipment":"Bodyweight",
    "unilateral":false,"instructions":["Pull"],"images":[],
    "level":"beginner","mechanic":"compound","category":"strength",
    "tracking":"bodyweight","bwFactor":1.0,"loadCount":1,
    "primary":["lats"],"secondary":["biceps","middle back"]},
   {"id":"fedb-Old","name":"Old Row","muscle":"Back","equipment":"Cable",
    "unilateral":false,"instructions":["Pull"],"images":[]}]}
''';

/// The exercise row [id], or null.
Future<Map<String, Object?>?> _row(Database db, String id) async {
  final rows = await db.query('exercises', where: 'id = ?', whereArgs: [id]);
  return rows.isEmpty ? null : rows.single;
}

Future<int> _changes(Database db) async =>
    (await db.rawQuery('SELECT total_changes() AS n')).single['n'] as int;

void main() {
  sqfliteFfiInit();

  /// A fresh database seeded with [library] (none: just the 10 seeds,
  /// without metadata), closed when the test ends.
  Future<DatabaseHelper> openDb([LibrarySeed library = LibrarySeed.empty]) async {
    final h = await DatabaseHelper.open(
        factory: databaseFactoryFfi, path: inMemoryDatabasePath, library: library);
    addTearDown(h.close);
    return h;
  }

  /// As the app runs it (creating the database, upgrading, the refresh and
  /// the erase): with the sync triggers off, so the library is nobody's
  /// change.
  Future<void> applyMetadata(Database db, LibrarySeed library) async {
    final batch = db.batch();
    SyncTracking.pauseIn(batch);
    library.applyMetadata(batch);
    SyncTracking.resumeIn(batch);
    await batch.commit(noResult: true);
  }

  group('parse', () {
    test('reads level, mechanic and category; rows without them read as null', () {
      final seed = LibrarySeed.parse(_asset);
      final goblet = seed.exercises.first;
      expect((goblet.level, goblet.mechanic, goblet.category), ('beginner', 'compound', 'strength'));
      final old = seed.exercises.last;
      expect((old.level, old.mechanic, old.category), (null, null, null));
      final squat = seed.seedDetails['seed-back-squat']!;
      expect((squat.level, squat.mechanic, squat.category), ('beginner', 'compound', 'strength'));
      expect(squat.instructions, ['Brace', 'Squat']);
    });

    test('a level or mechanic the table would refuse reads as null', () {
      final json = jsonDecode(_asset) as Map<String, dynamic>;
      (json['exercises'] as List).first
        ..['level'] = 'pro'
        ..['mechanic'] = 'both'
        ..['category'] = 'strongman';
      (json['seeds'] as Map)['seed-bicep-curl']
        ..['level'] = 7
        ..['mechanic'] = null;
      final seed = LibrarySeed.parse(jsonEncode(json));
      final goblet = seed.exercises.first;
      expect((goblet.level, goblet.mechanic, goblet.category), (null, null, 'strongman'));
      final curl = seed.seedDetails['seed-bicep-curl']!;
      expect((curl.level, curl.mechanic, curl.category), (null, null, 'strength'));
    });

    test('the bundled asset carries the dataset metadata for every row and seed', () {
      final seed = LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());
      // free-exercise-db's 866 and the app's own five (`again-`).
      expect(seed.exercises.length, 871);
      for (final e in seed.exercises) {
        expect(Exercise.levels, contains(e.level), reason: e.id);
        expect([null, ...Exercise.mechanics], contains(e.mechanic), reason: e.id);
        expect(e.category, isNotNull, reason: e.id);
      }
      expect(seed.exercises.where((e) => e.mechanic == null), isNotEmpty,
          reason: 'stretches and cardio have no mechanic');
      expect(seed.seedDetails, hasLength(10));
      for (final MapEntry(key: id, value: d) in seed.seedDetails.entries) {
        expect((d.level, d.category), ('beginner', 'strength'), reason: id);
      }
      expect(seed.seedDetails['seed-back-squat']!.mechanic, 'compound');
      expect(seed.seedDetails['seed-bicep-curl']!.mechanic, 'isolation');
      final byId = {for (final e in seed.exercises) e.id: e};
      expect(byId['fedb-Barbell_Deadlift']!.level, 'intermediate');
      expect(byId['fedb-Goblet_Squat']!.mechanic, 'compound');
    });

    test('the getters read the real library as the plans expect', () {
      final byId = {
        for (final e in LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync()).exercises)
          e.id: e,
      };
      final deadlift = byId['fedb-Barbell_Deadlift']!;
      expect((deadlift.muscleGroup, deadlift.isLowerBody), (MuscleGroups.back, true));
      expect(byId['fedb-Dumbbell_Floor_Press']!.isLowerBody, isFalse);
      // Barbell, but the dataset says isolation.
      final curl = byId['fedb-Barbell_Curl']!;
      expect((curl.equipmentType, curl.isCompound), ('Barbell', false));
      expect(byId['fedb-Dumbbell_Bench_Press']!.isCompound, isTrue, reason: 'from metadata');
      expect(byId['fedb-Pushups']!.isBodyweight, isTrue);
      expect(byId['fedb-Bodyweight_Walking_Lunge']!.isBodyweight, isFalse,
          reason: 'the dataset files it under Other');
      final goblet = byId['fedb-Goblet_Squat']!;
      expect((goblet.equipmentType, goblet.stepEquipment), ('Kettlebell', 'Dumbbell'));
      // The dataset calls all of these compound; only the lifts rest like one.
      for (final id in ['fedb-Barbell_Full_Squat', 'fedb-Power_Clean', 'fedb-Pullups',
          'fedb-Atlas_Stones']) {
        expect(byId[id]!.isBigLift, isTrue, reason: id);
      }
      for (final id in ['fedb-Cross-Body_Crunch', 'fedb-Dead_Bug', 'fedb-Knee_Circles',
          'fedb-Groin_and_Back_Stretch', 'fedb-Front_Box_Jump', 'fedb-Prowler_Sprint']) {
        expect((byId[id]!.isCompound, byId[id]!.isBigLift), (true, false), reason: id);
      }
    });
  });

  group('applyMetadata', () {
    test("fills level, mechanic and category and leaves the lifter's data alone", () async {
      final db = (await openDb()).db;
      final lifter = {
        'notes': 'Belt on',
        'is_unilateral': 1,
        'weaker_side': 'left',
        'machine_photo_url': 'photos/rack.jpg',
      };
      await db.update('exercises', lifter, where: 'id = ?', whereArgs: ['seed-back-squat']);
      final before = (await _row(db, 'seed-back-squat'))!;
      expect(before['level'], isNull, reason: 'seeds start without metadata');

      await applyMetadata(db, LibrarySeed.parse(_asset));
      expect(await _row(db, 'seed-back-squat'), {
        ...before,
        'level': 'beginner',
        'mechanic': 'compound',
        'category': 'strength',
      });
      expect((await _row(db, 'seed-bicep-curl'))!['mechanic'], 'isolation');
      expect(await _row(db, 'fedb-Goblet_Squat'), isNull, reason: 'it adds no rows');
    });

    test("never touches the lifter's own exercises, or rows the asset has nothing for",
        () async {
      final db = (await openDb()).db;
      // A custom exercise whose id the library also uses, and a library row
      // that already has metadata the asset doesn't carry.
      await db.insert('exercises', {
        'id': 'fedb-Goblet_Squat', 'name': 'My Goblet Squat', 'muscle_group': 'Legs',
        'equipment_type': 'Dumbbell', 'is_custom': 1,
      });
      await db.insert('exercises', {
        'id': 'fedb-Old', 'name': 'Old Row', 'muscle_group': 'Back', 'equipment_type': 'Cable',
        'level': 'expert', 'mechanic': 'compound', 'category': 'strength',
      });
      final custom = await _row(db, 'fedb-Goblet_Squat');
      final old = await _row(db, 'fedb-Old');

      await applyMetadata(db, LibrarySeed.parse(_asset));
      expect(await _row(db, 'fedb-Goblet_Squat'), custom);
      expect(await _row(db, 'fedb-Old'), old, reason: 'an older asset erases nothing');
    });

    test('a fresh install has metadata on every seed and library row',
        () async {
      final db = (await openDb(LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync()))).db;
      final squat = (await _row(db, 'seed-back-squat'))!;
      expect((squat['level'], squat['mechanic'], squat['category']),
          ('beginner', 'compound', 'strength'));
      expect((await _row(db, 'fedb-Goblet_Squat'))!['level'], 'beginner');
      final missing = await db.rawQuery('SELECT id FROM exercises WHERE level IS NULL');
      expect(missing, isEmpty);
    });
  });

  group('refresh (library.assetVersion)', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('an install behind the asset gets its rows and metadata once', () async {
      final db = (await openDb()).db;
      await db.update('exercises', {'notes': 'Belt on'},
          where: 'id = ?', whereArgs: ['seed-back-squat']);
      final library = LibrarySeed.parse(_asset);

      expect(await library.refresh(db, prefs), isTrue);
      expect(prefs.getInt(LibrarySeed.versionKey), LibrarySeed.assetVersion);
      final squat = (await _row(db, 'seed-back-squat'))!;
      expect((squat['level'], squat['notes'], squat['instructions']),
          ('beginner', 'Belt on', '["Brace","Squat"]'));
      expect((await _row(db, 'fedb-Goblet_Squat'))!['mechanic'], 'compound',
          reason: 'new rows arrive with their metadata');

      final changes = await _changes(db);
      expect(await library.refresh(db, prefs), isFalse, reason: 'this version is applied');
      expect(await _changes(db), changes);
    });

    test('an older recorded version runs it again; a newer one (a later build) does not', () async {
      final db = (await openDb()).db;
      final library = LibrarySeed.parse(_asset);
      await prefs.setInt(LibrarySeed.versionKey, LibrarySeed.assetVersion - 1);
      expect(await library.refresh(db, prefs), isTrue);
      await db.update('exercises', {'level': null}, where: 'id = ?', whereArgs: ['seed-back-squat']);

      await prefs.setInt(LibrarySeed.versionKey, LibrarySeed.assetVersion + 1);
      expect(await library.refresh(db, prefs), isFalse, reason: 'a newer build already ran');
      expect((await _row(db, 'seed-back-squat'))!['level'], isNull);
    });

    test('after opening applied it, only the version is recorded', () async {
      final db = (await openDb(LibrarySeed.parse(_asset))).db;
      final changes = await _changes(db);
      expect(await LibrarySeed.parse(_asset).refresh(db, prefs, alreadyApplied: true), isFalse);
      expect(await _changes(db), changes);
      expect(prefs.getInt(LibrarySeed.versionKey), LibrarySeed.assetVersion);
    });

    test('an empty library records nothing', () async {
      final db = (await openDb()).db;
      expect(await LibrarySeed.empty.refresh(db, prefs), isFalse);
      expect(prefs.getInt(LibrarySeed.versionKey), isNull);
    });
  });

  group('schema v6 metadata', () {
    test('parse reads tracking, the factor, the load count and muscles into profiles', () {
      final seed = LibrarySeed.parse(_assetV6);
      final pullups = seed.exercises.first;
      expect((pullups.tracking, pullups.bodyweightFactor, pullups.loadCount),
          (ExerciseTracking.bodyweight, 1.0, 1));
      expect(pullups.primaryMuscles, ['lats']);
      expect(pullups.secondaryMuscles, ['biceps', 'middle back']);
      expect(seed.profiles.keys, unorderedEquals(['fedb-Pullups', 'seed-back-squat']),
          reason: 'the old row has none');
      final old = seed.exercises.last;
      expect((old.tracking, old.bodyweightFactor), (ExerciseTracking.weightReps, 0.0));
      expect(old.primaryMuscles, isEmpty);
      expect(seed.profiles['seed-back-squat']!.primaryMuscles, ['quadriceps']);
    });

    test('a tracking the table would refuse is no profile; a factor is kept in 0–1', () {
      final json = jsonDecode(_assetV6) as Map<String, dynamic>;
      (json['exercises'] as List).first
        ..['tracking'] = 'juggling'
        ..['loadCount'] = 2;
      (json['seeds'] as Map)['seed-back-squat']
        ..['bwFactor'] = 1.5
        ..['primary'] = ['quadriceps', 7];
      final seed = LibrarySeed.parse(jsonEncode(json));
      expect(seed.profiles.containsKey('fedb-Pullups'), isFalse);
      expect(seed.exercises.first.tracking, ExerciseTracking.weightReps);
      expect(seed.exercises.first.loadCount, 2, reason: 'a new row starts with it');
      final squat = seed.profiles['seed-back-squat']!;
      expect(squat.bodyweightFactor, 1.0);
      expect(squat.primaryMuscles, ['quadriceps']);
    });

    test("writes the library's columns on library and seed rows; the lifter's stay", () async {
      final db = (await openDb()).db;
      await db.insert('exercises', {
        'id': 'fedb-Pullups', 'name': 'Pullups', 'muscle_group': 'Back',
        'equipment_type': 'Bodyweight',
      });
      final lifter = {
        'notes': 'Belt on', 'is_unilateral': 1, 'weaker_side': 'left', 'load_count': 2,
        'unit_override': 'lb', 'archived_at': 5, 'weight_step_kg': 1.25,
      };
      for (final id in ['fedb-Pullups', 'seed-back-squat']) {
        await db.update('exercises', lifter, where: 'id = ?', whereArgs: [id]);
      }
      final pullups = (await _row(db, 'fedb-Pullups'))!;
      final squat = (await _row(db, 'seed-back-squat'))!;

      await applyMetadata(db, LibrarySeed.parse(_assetV6));
      expect(await _row(db, 'fedb-Pullups'), {
        ...pullups,
        'level': 'beginner', 'mechanic': 'compound', 'category': 'strength',
        'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
        'primary_muscles': '["lats"]', 'secondary_muscles': '["biceps","middle back"]',
      });
      expect(await _row(db, 'seed-back-squat'), {
        ...squat,
        'level': 'beginner', 'mechanic': 'compound', 'category': 'strength',
        'tracking': 'weightReps', 'bodyweight_factor': 0.0,
        'primary_muscles': '["quadriceps"]', 'secondary_muscles': '["glutes","hamstrings"]',
      });
    });

    test("never touches custom exercises; an asset without v6 keys erases nothing", () async {
      final db = (await openDb()).db;
      await db.insert('exercises', {
        'id': 'fedb-Pullups', 'name': 'My Pullups', 'muscle_group': 'Back',
        'equipment_type': 'Bodyweight', 'is_custom': 1, 'tracking': 'assisted',
      });
      final custom = await _row(db, 'fedb-Pullups');
      await applyMetadata(db, LibrarySeed.parse(_assetV6));
      expect(await _row(db, 'fedb-Pullups'), custom);

      await applyMetadata(db, LibrarySeed.parse(_assetV6));
      final squat = await _row(db, 'seed-back-squat');
      await applyMetadata(db, LibrarySeed.parse(_asset));
      expect(await _row(db, 'seed-back-squat'), squat, reason: 'the older asset keeps the v6 columns');
    });

    test('a fresh install has tracking and muscles on every seed and library row', () async {
      final db = (await openDb(LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync()))).db;
      expect(await db.rawQuery('SELECT id FROM exercises WHERE primary_muscles IS NULL'), isEmpty);
      final bench = (await _row(db, 'seed-bench-press'))!;
      expect((bench['tracking'], bench['primary_muscles'], bench['secondary_muscles']),
          ('weightReps', '["chest"]', '["shoulders","triceps"]'));
      final pullups = (await _row(db, 'fedb-Pullups'))!;
      expect((pullups['tracking'], pullups['bodyweight_factor'], pullups['load_count']),
          ('bodyweight', 1.0, 1));
      expect((await _row(db, 'fedb-Plank'))!['tracking'], 'duration');
    });

    test('an install that applied asset 1 gets the v6 metadata on its next launch', () async {
      SharedPreferences.setMockInitialValues({LibrarySeed.versionKey: 1});
      final prefs = await SharedPreferences.getInstance();
      // As a v5 phone upgraded to v6: the new columns at their defaults.
      final db = (await openDb()).db;
      final library = LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());
      expect(await library.refresh(db, prefs), isTrue);
      expect(prefs.getInt(LibrarySeed.versionKey), LibrarySeed.assetVersion);
      final curl = (await _row(db, 'seed-bicep-curl'))!;
      expect((curl['tracking'], curl['primary_muscles']), ('weightReps', '["biceps"]'));
      expect((await _row(db, 'fedb-Pushups'))!['bodyweight_factor'], 0.65);
    });
  });

  group('the bundled asset (schema v6)', () {
    final raw = File(LibrarySeed.asset).readAsStringSync();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final rows = [
      ...(json['exercises'] as List).cast<Map<String, dynamic>>(),
      ...(json['seeds'] as Map).values.cast<Map<String, dynamic>>(),
    ];
    const v6Keys = ['tracking', 'bwFactor', 'loadCount', 'primary', 'secondary'];

    test('has the same exercises, ids and earlier fields as the previous asset', () {
      expect(json['exercises'] as List, hasLength(871));
      expect(json['seeds'] as Map, hasLength(10));
      // The previous asset (library asset version 1) is the new one without
      // the v6 keys and the app's own rows (asset 3, after the dataset's),
      // byte for byte: its SHA-256.
      final stripped = jsonDecode(raw) as Map<String, dynamic>;
      final own = (stripped['exercises'] as List).cast<Map<String, dynamic>>().skip(866).toList();
      expect(own.map((r) => r['id']), everyElement(startsWith('again-')), reason: 'after the dataset');
      stripped['exercises'] = (stripped['exercises'] as List).take(866).toList();
      for (final r in [
        ...(stripped['exercises'] as List).cast<Map<String, dynamic>>(),
        ...(stripped['seeds'] as Map).values.cast<Map<String, dynamic>>(),
      ]) {
        for (final k in v6Keys) {
          expect(r.remove(k), isNotNull, reason: '$k on every row');
        }
      }
      expect(sha256.convert(utf8.encode(jsonEncode(stripped))).toString(),
          'c9d93d6f818d2ac62ba03b25ece242b283146e2ae8dcc12689bb80331199c7f2');
    });

    test('every row has a tracking the table accepts, a factor in 0–1 and a load count of 1 or 2',
        () {
      final trackings = {for (final t in ExerciseTracking.values) t.dbName};
      for (final r in rows) {
        final id = r['id'] ?? r['images'];
        expect(trackings, contains(r['tracking']), reason: '$id');
        expect(r['bwFactor'], allOf(greaterThanOrEqualTo(0), lessThanOrEqualTo(1)), reason: '$id');
        expect([1, 2], contains(r['loadCount']), reason: '$id');
      }
      final seed = LibrarySeed.parse(raw);
      expect(seed.profiles, hasLength(881), reason: 'parse keeps every one');
      expect({for (final r in rows) r['tracking']}, trackings, reason: 'all five are used');
      expect(rows.where((r) => (r['bwFactor'] as num) > 0).every((r) =>
          r['tracking'] == 'bodyweight' || r['tracking'] == 'assisted'), isTrue,
          reason: 'a factor only where the body is the load');
    });

    test('muscles: free-exercise-db names, on all but a few rows', () {
      const names = {
        'abdominals', 'abductors', 'adductors', 'biceps', 'calves', 'chest', 'forearms', 'glutes',
        'hamstrings', 'lats', 'lower back', 'middle back', 'neck', 'quadriceps', 'shoulders',
        'traps', 'triceps',
      };
      final withPrimary = rows.where((r) => (r['primary'] as List).isNotEmpty).length;
      expect(withPrimary / rows.length, greaterThan(0.95));
      for (final r in rows) {
        final primary = r['primary'] as List, secondary = r['secondary'] as List;
        expect(names, containsAll([...primary, ...secondary]), reason: '${r['id']}');
        expect(secondary.where(primary.contains), isEmpty, reason: '${r['id']}: listed once');
      }
    });

    test('the rules land where logging.md §2.5 and §17.2 say', () {
      final byId = {for (final e in LibrarySeed.parse(raw).exercises) e.id: e};
      (ExerciseTracking, double) of(String id) => (byId[id]!.tracking, byId[id]!.bodyweightFactor);
      expect(of('fedb-Pullups'), (ExerciseTracking.bodyweight, 1.0));
      expect(of('fedb-Ring_Dips'), (ExerciseTracking.bodyweight, 1.0), reason: 'filed under Other');
      expect(of('fedb-Pushups'), (ExerciseTracking.bodyweight, 0.65));
      expect(of('fedb-Band_Assisted_Pull-Up'), (ExerciseTracking.assisted, 1.0));
      expect(of('fedb-Plank'), (ExerciseTracking.duration, 0.0));
      expect(of('fedb-Side_Bridge'), (ExerciseTracking.duration, 0.0));
      expect(of('fedb-Rope_Jumping'), (ExerciseTracking.duration, 0.0));
      expect(of('fedb-Running_Treadmill'), (ExerciseTracking.cardio, 0.0));
      expect(of('fedb-Isometric_Wipers'), (ExerciseTracking.bodyweight, 0.0),
          reason: 'its instructions count reps');
      expect(of('fedb-Jerk_Dip_Squat'), (ExerciseTracking.weightReps, 0.0), reason: 'a barbell lift');
      expect(of('fedb-Dip_Machine'), (ExerciseTracking.weightReps, 0.0));
      expect(of('fedb-Barbell_Full_Squat'), (ExerciseTracking.weightReps, 0.0));
      // The dataset spells them with a space, or as "Chin(s)".
      for (final id in ['fedb-Weighted_Pull_Ups', 'fedb-Mixed_Grip_Chin', 'fedb-Side_To_Side_Chins',
        'fedb-Gironda_Sternum_Chins', 'fedb-Gorilla_Chin_Crunch']) {
        expect(of(id), (ExerciseTracking.bodyweight, 1.0), reason: id);
      }
      expect(of('fedb-Push_Up_to_Side_Plank'), (ExerciseTracking.bodyweight, 0.65));
      expect(of('fedb-Machine_Bench_Press'), (ExerciseTracking.weightReps, 0.0),
          reason: '"chin" inside "Machine" is no chin-up');
      expect(of('fedb-Chin_To_Chest_Stretch'), (ExerciseTracking.duration, 0.0));
      // Filed as a stretch, but its instructions count reps and the starter
      // program B3 prescribes it 2 × 8–15 (the merge of main into p8).
      expect(of('fedb-Superman'), (ExerciseTracking.bodyweight, 0.0));
      expect([
        for (final t in ExerciseTracking.values)
          byId.values.where((e) => e.tracking == t).length,
      ], [632 - 10 + 5, 102, 1, 128, 13],
          reason: 'library rows (the 10 seeds are weight × reps, and so are the app\'s own five)');
      expect(byId.values.where((e) => e.bodyweightFactor == 1.0), hasLength(21));
      expect(byId.values.where((e) => e.bodyweightFactor == 0.65), hasLength(21));
      final stretches = byId.values.where((e) => e.category == 'stretching');
      expect([for (final e in stretches) if (e.tracking != ExerciseTracking.duration) e.id],
          ['fedb-Superman'], reason: 'every other stretch is a hold');
    });
  });

  group("the app's own dumbbell versions (asset 3; owner, 25 Oct)", () {
    final library = LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());
    final byId = {for (final e in library.exercises) e.id: e};
    const own = {
      'again-Dumbbell_Romanian_Deadlift': ('Dumbbell Romanian Deadlift', 2),
      'again-Dumbbell_Front_Squat': ('Dumbbell Front Squat', 2),
      'again-Dumbbell_Hip_Thrust': ('Dumbbell Hip Thrust', 1),
      'again-Dumbbell_Good_Morning': ('Dumbbell Good Morning', 1),
      'again-Dumbbell_Sumo_Deadlift': ('Dumbbell Sumo Deadlift', 1),
    };

    test('weight per dumbbell; counted twice where one is in each hand', () {
      final rows = library.exercises.where((e) => e.id.startsWith('again-'));
      expect({for (final e in rows) e.id}, own.keys.toSet());
      own.forEach((id, want) {
        final e = byId[id]!;
        expect((e.name, e.loadCount), want, reason: id);
        expect((e.equipmentType, e.tracking, e.isCustom), ('Dumbbell', ExerciseTracking.weightReps, false),
            reason: id);
        expect(e.instructions, isNotEmpty, reason: id);
        expect(e.primaryMuscles, isNotEmpty, reason: id);
      });
    });

    test("their pictures are a dataset exercise's, so they download as the others do", () {
      final dataset = {
        for (final e in library.exercises)
          if (e.id.startsWith('fedb-')) ...e.demoImages,
      };
      for (final id in own.keys) {
        expect(byId[id]!.demoImages, hasLength(2), reason: id);
        expect(dataset, containsAll(byId[id]!.demoImages), reason: id);
      }
    });

    test('a phone on asset 2 gets them on its next launch, and nothing of the lifter\'s changes',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = (await openDb()).db;
      await library.refresh(db, prefs);
      // As a phone on asset 2: without the five, a toggle of the lifter's on.
      await prefs.setInt(LibrarySeed.versionKey, 2);
      await db.delete('exercises', where: "id LIKE 'again-%'");
      await db.update('exercises', {'load_count': 2}, where: 'id = ?', whereArgs: ['fedb-Dumbbell_Bench_Press']);
      expect(await library.refresh(db, prefs), isTrue);
      final rdl = (await _row(db, 'again-Dumbbell_Romanian_Deadlift'))!;
      expect((rdl['name'], rdl['equipment_type'], rdl['load_count'], rdl['is_custom']),
          ('Dumbbell Romanian Deadlift', 'Dumbbell', 2, 0));
      expect((await _row(db, 'fedb-Dumbbell_Bench_Press'))!['load_count'], 2, reason: "the lifter's toggle");
    });
  });
}
