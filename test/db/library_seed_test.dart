import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/models/exercise.dart';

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

  Future<void> applyMetadata(Database db, LibrarySeed library) async {
    final batch = db.batch();
    library.applyMetadata(batch);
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
      expect(seed.exercises.length, 866);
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
}
