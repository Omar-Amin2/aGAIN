import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../db/library_seed.dart';
import '../db/schema.dart';
import '../db/sync_triggers.dart';
import 'photo_service.dart';

/// One extra piece of "Erase all data".
typedef EraseStep = Future<void> Function();

/// Runs the whole erase ([erase]) inside something else: sync pauses
/// around it (`SyncController.pausedWhile`).
typedef EraseGuard = Future<void> Function(Future<void> Function() erase);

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
/// machine photos and every preference are deleted (except those under a
/// [keepPreferences] prefix), and each registered [addStep] runs.
///
/// What it leaves: the exercise demo images (`DemoService`'s cache of the
/// public library, not the lifter's data), anything in the cloud, and the
/// optional account and the store's purchase, whose preferences
/// `AppStorage.register` keeps.
///
/// Other storage registers a step in `AppStorage.register` rather than
/// editing this class: P2's Hive boxes (`favorites`, `progress_photos`) and
/// the progress photo folder do, and any sync cache will
/// (`AppStorage.entries` lists them, and its test fails until each is
/// registered). Sync's [beforeDatabase] step (`AppStorage.register`'s
/// `sync`) stops it and drops its bookkeeping before anything is deleted,
/// so erasing this phone never deletes anything in the account.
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
  final _guards = <EraseGuard>[];
  final _keptPrefixes = <String>{};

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

  /// Runs every later [eraseAll] inside [guard] (the first added is the
  /// outermost), steps included: sync stops for the whole erase.
  void addGuard(EraseGuard guard) => _guards.add(guard);

  /// Keeps the preferences whose key starts with [prefix] through the
  /// erase: state another part of the app owns about something the erase
  /// leaves alone, such as the account.
  void keepPreferences(String prefix) => _keptPrefixes.add(prefix);

  /// Whether the erase keeps the preference [key].
  bool keepsPreference(String key) => _keptPrefixes.any(key.startsWith);

  /// Erases everything. If the database can't be erased nothing else is
  /// touched and the error is rethrown. Otherwise every later step runs even
  /// if one fails, and the failures are reported together as an
  /// [EraseIncompleteException].
  Future<void> eraseAll() async {
    var run = _eraseAll;
    for (final guard in _guards.reversed) {
      final inner = run;
      run = () => guard(inner);
    }
    await run();
  }

  Future<void> _eraseAll() async {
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
      if (_keptPrefixes.isEmpty) {
        await _prefs.clear();
      } else {
        for (final key in _prefs.getKeys().toList()) {
          if (!keepsPreference(key)) await _prefs.remove(key);
        }
      }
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
  ///
  /// The sync triggers are off meanwhile: deleting with them on would leave
  /// a tombstone for every row, and the next sync would delete the whole
  /// account (critic E10). `sync_state`'s one row stays (this install's id
  /// and its clock, which must never go back); the account it names is the
  /// sync step's to drop, and the pull starts over.
  Future<void> _eraseDatabase(LibrarySeed library) async {
    final known = [for (final t in Schema.tables.reversed) t.name];
    final present = {
      for (final r in await _db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name NOT LIKE 'sqlite_%' AND name <> 'android_metadata'"))
        r['name'] as String,
    };
    await _db.transaction((txn) => SyncTracking.untracked(txn, () async {
          for (final table in [...known.where(present.contains), ...present.difference({...known})]) {
            if (table == syncStateTable) continue;
            await txn.delete(table);
          }
          if (present.contains(syncStateTable)) {
            await txn.update(syncStateTable, {'last_pulled_head': null}, where: 'id = 1');
          }
          final batch = txn.batch();
          DatabaseHelper.addSeedRows(batch, library);
          await batch.commit(noResult: true);
        }));
  }

  /// The table the erase empties of nothing but its pull state.
  static const syncStateTable = 'sync_state';
}
