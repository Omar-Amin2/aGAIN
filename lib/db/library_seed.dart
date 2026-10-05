import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import '../models/exercise.dart';

/// The bundled exercise library (free-exercise-db, public domain), generated
/// by `tool/import_exercises.py` into `assets/data/exercises.json`.
class LibrarySeed {
  const LibrarySeed(this.exercises, this.seedDetails);

  static const asset = 'assets/data/exercises.json';

  final List<Exercise> exercises;

  /// Instructions and demo frames for the original seed exercises, keyed by
  /// their existing IDs (routines already reference those).
  final Map<String, ({List<String> instructions, List<String> images})> seedDetails;

  static const empty = LibrarySeed([], {});

  static Future<LibrarySeed> load([AssetBundle? bundle]) async {
    final raw = await (bundle ?? rootBundle).loadString(asset);
    return parse(raw);
  }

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
        ),
    ];
    final seeds = {
      for (final entry in (json['seeds'] as Map<String, dynamic>).entries)
        entry.key: (
          instructions: strings(entry.value['instructions']),
          images: strings(entry.value['images']),
        ),
    };
    return LibrarySeed(exercises, seeds);
  }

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
}
