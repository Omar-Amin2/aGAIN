import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import 'sync_triggers.dart';

/// What the asset adds to one of the original seed exercises: how-to
/// details and the dataset's metadata.
typedef SeedDetails = ({
  List<String> instructions,
  List<String> images,
  String? level,
  String? mechanic,
  String? category,
});

/// What the asset says about how an exercise is logged and what it trains
/// (schema v6; logging.md §2.5): the columns [LibrarySeed.applyMetadata]
/// writes besides level, mechanic and category. `load_count` and
/// `unit_override` aren't here: they are the lifter's.
typedef LibraryProfile = ({
  ExerciseTracking tracking,
  double bodyweightFactor,
  List<String> primaryMuscles,
  List<String> secondaryMuscles,
});

/// The bundled exercise library (free-exercise-db, public domain), generated
/// by `tool/import_exercises.py` into `assets/data/exercises.json`.
class LibrarySeed {
  const LibrarySeed(this.exercises, this.seedDetails, {this.profiles = const {}});

  static const asset = 'assets/data/exercises.json';

  /// The version of [asset]. Raise it whenever the importer regenerates the
  /// asset: on the next launch every install applies the new rows and
  /// metadata once ([refresh]), without a schema bump.
  ///
  /// 1: level, mechanic and category (schema v4).
  /// 2: tracking, bodyweight factor, load count and muscles (schema v6).
  static const assetVersion = 2;

  /// Pref holding the [assetVersion] last applied to the app's database.
  static const versionKey = 'library.assetVersion';

  final List<Exercise> exercises;

  /// Instructions, demo frames and metadata for the original seed
  /// exercises, keyed by their existing IDs (routines already reference
  /// those).
  final Map<String, SeedDetails> seedDetails;

  /// Tracking, bodyweight factor and muscles for the library and seed
  /// exercises the asset has them for, by id. Rows of an asset from before
  /// v6 have none.
  final Map<String, LibraryProfile> profiles;

  static const empty = LibrarySeed([], {});

  bool get isEmpty => exercises.isEmpty && seedDetails.isEmpty;

  static Future<LibrarySeed> load([AssetBundle? bundle]) async {
    final raw = await (bundle ?? rootBundle).loadString(asset);
    return parse(raw);
  }

  /// Reads the asset. Rows from before the metadata keys existed parse with
  /// null metadata, and without a [LibraryProfile].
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
          loadCount: e['loadCount'] == 2 ? 2 : 1,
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
    final profiles = <String, LibraryProfile>{
      for (final e in json['exercises'] as List)
        e['id'] as String: ?_profile(e as Map<String, dynamic>),
      for (final MapEntry(key: id, value: d) in (json['seeds'] as Map<String, dynamic>).entries)
        id: ?_profile(d as Map<String, dynamic>),
    };
    return LibrarySeed([for (final e in exercises) _withProfile(e, profiles[e.id])], seeds,
        profiles: profiles);
  }

  /// [e] with [profile]'s columns, so the rows [applyTo] inserts are whole.
  static Exercise _withProfile(Exercise e, LibraryProfile? profile) => profile == null
      ? e
      : e.copyWith(
          tracking: profile.tracking,
          bodyweightFactor: profile.bodyweightFactor,
          primaryMuscles: profile.primaryMuscles,
          secondaryMuscles: profile.secondaryMuscles,
        );

  /// A row's [LibraryProfile]: null without a `tracking` the table accepts
  /// (an asset from before v6, or a kind this build doesn't know, which
  /// would fail the whole library update). A factor outside 0–1 is brought
  /// into it; muscles that aren't names are dropped.
  static LibraryProfile? _profile(Map<String, dynamic> row) {
    final tracking = ExerciseTracking.fromDbName(row['tracking']);
    if (tracking == null) return null;
    final factor = row['bwFactor'];
    List<String> muscles(Object? v) =>
        v is List ? List.unmodifiable(v.whereType<String>()) : const <String>[];
    return (
      tracking: tracking,
      bodyweightFactor: factor is num && factor.isFinite ? factor.toDouble().clamp(0.0, 1.0) : 0.0,
      primaryMuscles: muscles(row['primary']),
      secondaryMuscles: muscles(row['secondary']),
    );
  }

  /// [value] when it is one of [allowed], otherwise null. The column's CHECK
  /// would reject anything else, and one rejected row would fail the whole
  /// library update.
  static String? _oneOf(Object? value, List<String> allowed) =>
      value is String && allowed.contains(value) ? value : null;

  /// Adds library exercises the database doesn't have yet and fills in
  /// how-to details for seed exercises. Never overwrites the lifter's data.
  ///
  /// A library row sync made as a stand-in (another phone's newer library
  /// had it first: `instructions` NULL, money.md §3.6 step 6) gets the
  /// library's name, muscle, equipment and how-to details, so it ends up as
  /// a fresh install has it; the lifter's columns stay.
  void applyTo(Batch batch) {
    for (final e in exercises) {
      final row = e.toMap();
      batch.insert('exercises', row, conflictAlgorithm: ConflictAlgorithm.ignore);
      batch.update(
        'exercises',
        {
          for (final c in const [
            'name',
            'muscle_group',
            'equipment_type',
            'instructions',
            'demo_images',
          ])
            c: row[c],
        },
        where: 'id = ? AND is_custom = 0 AND instructions IS NULL',
        whereArgs: [e.id],
      );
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

  /// Writes the dataset's metadata onto the library and seed exercises
  /// already in the database: level, mechanic and category (v4), and the
  /// [profiles]' tracking, bodyweight factor and muscles (v6), one UPDATE
  /// per row. Only those columns: the lifter's notes, photo, single-side
  /// setup, load count and unit stay as they are. Exercises the lifter
  /// created (`is_custom = 1`) are never touched, and neither are columns
  /// the asset has nothing for (the v4 three of a pre-v4 asset, the v6 ones
  /// of a pre-v6 asset), so an older asset can't erase what a newer one
  /// wrote.
  void applyMetadata(Batch batch) {
    String? names(List<String> list) => list.isEmpty ? null : jsonEncode(list);
    void update(String id, String? level, String? mechanic, String? category) {
      final profile = profiles[id];
      final values = <String, Object?>{
        if (level != null || mechanic != null || category != null) ...{
          'level': level,
          'mechanic': mechanic,
          'category': category,
        },
        if (profile != null) ...{
          'tracking': profile.tracking.dbName,
          'bodyweight_factor': profile.bodyweightFactor,
          'primary_muscles': names(profile.primaryMuscles),
          'secondary_muscles': names(profile.secondaryMuscles),
        },
      };
      if (values.isEmpty) return;
      batch.update('exercises', values, where: 'id = ? AND is_custom = 0', whereArgs: [id]);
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
  ///
  /// The sync triggers are off meanwhile ([SyncTracking]): the library is
  /// the same on every phone, so a refresh is nobody's change, and with
  /// them on it would queue all 866 rows.
  Future<bool> refresh(Database db, SharedPreferences prefs, {bool alreadyApplied = false}) async {
    if (isEmpty || (prefs.getInt(versionKey) ?? 0) >= assetVersion) return false;
    if (!alreadyApplied) {
      final batch = db.batch();
      SyncTracking.pauseIn(batch);
      applyTo(batch);
      applyMetadata(batch);
      SyncTracking.resumeIn(batch);
      await batch.commit(noResult: true);
    }
    await prefs.setInt(versionKey, assetVersion);
    return !alreadyApplied;
  }
}
