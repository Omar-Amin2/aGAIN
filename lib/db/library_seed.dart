import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/exercise.dart';

/// What the asset adds to one of the original seed exercises: how-to
/// details and the dataset's metadata.
typedef SeedDetails = ({
  List<String> instructions,
  List<String> images,
  String? level,
  String? mechanic,
  String? category,
});

/// The bundled exercise library (free-exercise-db, public domain), generated
/// by `tool/import_exercises.py` into `assets/data/exercises.json`.
class LibrarySeed {
  const LibrarySeed(this.exercises, this.seedDetails);

  static const asset = 'assets/data/exercises.json';

  /// The version of [asset]. Raise it whenever the importer regenerates the
  /// asset: on the next launch every install applies the new rows and
  /// metadata once ([refresh]), without a schema bump.
  ///
  /// 1: level, mechanic and category (schema v4).
  static const assetVersion = 1;

  /// Pref holding the [assetVersion] last applied to the app's database.
  static const versionKey = 'library.assetVersion';

  final List<Exercise> exercises;

  /// Instructions, demo frames and metadata for the original seed
  /// exercises, keyed by their existing IDs (routines already reference
  /// those).
  final Map<String, SeedDetails> seedDetails;

  static const empty = LibrarySeed([], {});

  bool get isEmpty => exercises.isEmpty && seedDetails.isEmpty;

  static Future<LibrarySeed> load([AssetBundle? bundle]) async {
    final raw = await (bundle ?? rootBundle).loadString(asset);
    return parse(raw);
  }

  /// Reads the asset. Rows from before the metadata keys existed parse with
  /// null metadata.
  static LibrarySeed parse(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    List<String> strings(Object? v) => List<String>.from(v as List);
    final exercises = [
      for (final e in json['exercises'] as List)
        Exercise(
          id: e['id'] as String,
          name: e['name'] as String,
          muscleGroup: e['muscle'] as String,
          equipmentType: e['equipment'] as String,
          isUnilateral: e['unilateral'] as bool,
          instructions: strings(e['instructions']),
          demoImages: strings(e['images']),
          level: _oneOf(e['level'], Exercise.levels),
          mechanic: _oneOf(e['mechanic'], Exercise.mechanics),
          category: e['category'] as String?,
        ),
    ];
    final seeds = <String, SeedDetails>{
      for (final MapEntry(key: id, value: d) in (json['seeds'] as Map<String, dynamic>).entries)
        id: (
          instructions: strings(d['instructions']),
          images: strings(d['images']),
          level: _oneOf(d['level'], Exercise.levels),
          mechanic: _oneOf(d['mechanic'], Exercise.mechanics),
          category: d['category'] as String?,
        ),
    };
    return LibrarySeed(exercises, seeds);
  }

  /// [value] when it is one of [allowed], otherwise null. The column's CHECK
  /// would reject anything else, and one rejected row would fail the whole
  /// library update.
  static String? _oneOf(Object? value, List<String> allowed) =>
      value is String && allowed.contains(value) ? value : null;

  /// Adds library exercises the database doesn't have yet and fills in
  /// how-to details for seed exercises. Never overwrites the lifter's data.
  void applyTo(Batch batch) {
    for (final e in exercises) {
      batch.insert('exercises', e.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    seedDetails.forEach((id, d) {
      batch.update(
        'exercises',
        {
          'instructions': jsonEncode(d.instructions),
          'demo_images': jsonEncode(d.images),
        },
        where: 'id = ? AND instructions IS NULL',
        whereArgs: [id],
      );
    });
  }

  /// Writes the dataset's level, mechanic and category onto the library and
  /// seed exercises already in the database. Only those three columns: the
  /// lifter's notes, photo and single-side setup stay as they are. Exercises
  /// the lifter created (`is_custom = 1`) are never touched, and neither are
  /// rows the asset has no metadata for (an asset from before v4), so an
  /// older asset can't erase what a newer one wrote.
  void applyMetadata(Batch batch) {
    void update(String id, String? level, String? mechanic, String? category) {
      if (level == null && mechanic == null && category == null) return;
      batch.update(
        'exercises',
        {'level': level, 'mechanic': mechanic, 'category': category},
        where: 'id = ? AND is_custom = 0',
        whereArgs: [id],
      );
    }

    for (final e in exercises) {
      update(e.id, e.level, e.mechanic, e.category);
    }
    seedDetails.forEach((id, d) => update(id, d.level, d.mechanic, d.category));
  }

  /// Brings [db] up to this library once per [assetVersion]: unless [prefs]
  /// shows this version (or a newer one) was applied, it runs [applyTo] and
  /// [applyMetadata] in one transaction, then records the version. With
  /// [alreadyApplied] (opening the database just did both) it only records
  /// it. Returns whether it wrote to [db].
  Future<bool> refresh(Database db, SharedPreferences prefs, {bool alreadyApplied = false}) async {
    if (isEmpty || (prefs.getInt(versionKey) ?? 0) >= assetVersion) return false;
    if (!alreadyApplied) {
      final batch = db.batch();
      applyTo(batch);
      applyMetadata(batch);
      await batch.commit(noResult: true);
    }
    await prefs.setInt(versionKey, assetVersion);
    return !alreadyApplied;
  }
}
