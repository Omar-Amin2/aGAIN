import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../db/library_seed.dart';
import '../db/schema.dart';
import 'photo_service.dart';

/// One extra piece of "Erase all data".
typedef EraseStep = Future<void> Function();

/// Thrown when the database was erased but some later step failed; the
/// app still restarts empty, and trying again finishes the rest.
class EraseIncompleteException implements Exception {
  const EraseIncompleteException(this.failedSteps);
  final List<String> failedSteps;

  @override
  String toString() => 'EraseIncompleteException(${failedSteps.join(', ')})';
}

/// "Erase all data on this phone" (Settings › Data): the phone ends up as a
/// fresh install. Every table is emptied and the library re-seeded, the
/// machine photos and every preference are deleted, and each registered
/// [addStep] runs.
///
/// What it leaves: the exercise demo images (`DemoService`'s cache of the
/// public library, not the lifter's data) and anything in the cloud.
///
/// Storage added by later work registers a step in `AppStorage.register`
/// rather than editing this class: P2's Hive boxes (`favorites`,
/// `progress_photos`) and their photo files, and any sync cache
/// (`AppStorage.entries` lists them, and its test fails until each is
/// registered). Sync must also register a [beforeDatabase] step that stops
/// it pushing what follows, so erasing this phone never deletes anything in
/// the account.
class DataEraser {
  DataEraser({
    required Database db,
    required SharedPreferences prefs,
    required PhotoService photos,
    Future<LibrarySeed> Function()? loadLibrary,
  })  : _db = db,
        _prefs = prefs,
        _photos = photos,
        _loadLibrary = loadLibrary ?? LibrarySeed.load;

  final Database _db;
  final SharedPreferences _prefs;
  final PhotoService _photos;
  final Future<LibrarySeed> Function() _loadLibrary;

  final _before = <(String, EraseStep)>[];
  final _after = <(String, EraseStep)>[];

  /// The built-in steps' names, for error reports.
  static const photosStep = 'machine photos';
  static const preferencesStep = 'preferences';

  /// Every step's name in the order [eraseAll] runs them, the built-in
  /// photo and preference steps included (the database comes before them).
  List<String> get stepNames => [
        for (final (name, _) in _before) name,
        photosStep,
        preferencesStep,
        for (final (name, _) in _after) name,
      ];

  /// Adds [step], named [name] for error reports. Steps run in the order
  /// they were added: [beforeDatabase] ones before anything is erased (a
  /// failure there stops the erase), the others after the database and
  /// preferences.
  void addStep(String name, EraseStep step, {bool beforeDatabase = false}) =>
      (beforeDatabase ? _before : _after).add((name, step));

  /// Erases everything. If the database can't be erased nothing else is
  /// touched and the error is rethrown. Otherwise every later step runs even
  /// if one fails, and the failures are reported together as an
  /// [EraseIncompleteException].
  Future<void> eraseAll() async {
    for (final (_, step) in _before) {
      await step();
    }
    final library = await _loadLibrary();
    await _eraseDatabase(library);

    final failed = <String>[];
    Future<void> attempt(String name, Future<void> Function() step) async {
      try {
        await step();
      } catch (e) {
        debugPrint('Erase: $name failed: $e');
        failed.add(name);
      }
    }

    await attempt(photosStep, _photos.deleteAll);
    await attempt(preferencesStep, () async {
      await _prefs.clear();
      // The library just applied is current: don't apply it again at the
      // next launch.
      if (!library.isEmpty) await _prefs.setInt(LibrarySeed.versionKey, LibrarySeed.assetVersion);
    });
    for (final (name, step) in _after) {
      await attempt(name, step);
    }
    if (failed.isNotEmpty) throw EraseIncompleteException(failed);
  }

  /// Empties every table in one transaction and seeds the exercises a fresh
  /// install starts with. Children go before parents (the registry's
  /// reverse order), so foreign keys never block it. A table outside the
  /// registry is emptied last.
  Future<void> _eraseDatabase(LibrarySeed library) async {
    final known = [for (final t in Schema.tables.reversed) t.name];
    final present = {
      for (final r in await _db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' AND name <> 'android_metadata'"))
        r['name'] as String,
    };
    await _db.transaction((txn) async {
      for (final table in [...known.where(present.contains), ...present.difference({...known})]) {
        await txn.delete(table);
      }
      final batch = txn.batch();
      DatabaseHelper.addSeedRows(batch, library);
      await batch.commit(noResult: true);
    });
  }
}
