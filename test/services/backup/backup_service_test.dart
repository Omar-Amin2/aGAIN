import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/db/schema.dart';
import 'package:workout_tracker/services/backup/backup_archive.dart';
import 'package:workout_tracker/services/backup/backup_format.dart';
import 'package:workout_tracker/services/backup/backup_section.dart';
import 'package:workout_tracker/services/backup/backup_service.dart';
import 'package:workout_tracker/services/backup/database_section.dart';
import 'package:workout_tracker/services/backup/preferences_section.dart';
import 'package:workout_tracker/services/data_eraser.dart';
import 'package:workout_tracker/services/photo_service.dart';

import '../../support/harness.dart';

/// A two-exercise library on top of the core seeds.
final _library = LibrarySeed.parse('''
{"exercises": [
  {"id": "fedb-Plank", "name": "Plank", "muscle": "Core", "equipment": "Bodyweight",
   "unilateral": false, "instructions": ["Hold"], "images": ["Plank/0.jpg"],
   "level": "beginner", "mechanic": "isolation", "category": "strength"},
  {"id": "fedb-Lunge", "name": "Dumbbell Lunges", "muscle": "Legs", "equipment": "Dumbbell",
   "unilateral": true, "instructions": [], "images": [], "level": "beginner"}
],
"seeds": {}}
''');

/// Preferences that describe the phone, not the lifter: never in a
/// backup, never overwritten by one.
const _deviceLocal = <String, Object>{
  'rest.permissionAsked': true,
  'auth.currentUserId': 'u',
  'account.uid': 'firebase-uid',
  'consent.version': 2,
  BackupService.lastBackupKey: 1,
  LibrarySeed.versionKey: LibrarySeed.assetVersion,
  // P3: how this phone's workout screen was left (the plates drawing, an
  // open workout's tables) and the nudge bookkeeping.
  'session.platesExpanded': true,
  'session.order.open': '{"exercises":[]}',
  'nudge.lastShownDay': '2026-10-06',
  'nudge.lastShown': 'rating@home',
  // P4: the rest under way and an open workout's rest edits (this phone's
  // alarm, its workout), the permission flow's flags, and the nudges
  // waiting for a screen.
  'rest.active': '{"v":1,"session":"open","phase":"running","endsAt":1,"total":90}',
  'rest.sessionPlan.open': '{"v":1,"warmup":45,"plans":{}}',
  'rest.exactAsked': true,
  'rest.lateAlertSeen': true,
  'rest.permissionDeclined': true,
  'nudge.requested': ['lateRestAlerts'],
  // P7: the lock screen's taps waiting for this phone's workout, and the
  // rest generation they are checked against.
  'rest.actionQueue': ['{"a":"complete","p":"{}","t":1}'],
  'rest.generation': 12,
  // How this phone's charts were left: the lift followed, Insights+'s
  // custom chart.
  'charts.liftId': 'seed-bench-press',
  'charts.insightsMetric': 'volume',
  // The Progress tab's page this phone showed last.
  'progress.segment': 'measures',
};

/// One phone: its database, preferences, documents folder and backup
/// service.
class _Phone {
  _Phone._(this.helper, this.prefs, this.docs, this.backup);

  final DatabaseHelper helper;
  final SharedPreferences prefs;
  final Directory docs;
  final BackupService backup;

  Database get db => helper.db;
  Directory get photos => Directory(p.join(docs.path, PhotoService.folder));

  /// A phone with its own database file (in-memory databases are shared
  /// within a test) and [prefs] as its stored preferences.
  static Future<_Phone> open(String name, {Map<String, Object> prefs = const {}}) async {
    sqfliteFfiInit();
    final docs = await Directory.systemTemp.createTemp('wt_backup_$name');
    addTearDown(() => docs.delete(recursive: true));
    final helper = await DatabaseHelper.open(
        factory: databaseFactoryFfiNoIsolate,
        path: p.join(docs.path, DatabaseHelper.fileName),
        library: _library);
    addTearDown(helper.close);
    SharedPreferences.setMockInitialValues(prefs);
    final sharedPrefs = await SharedPreferences.getInstance();
    final backup = BackupService.standard(
      db: helper.db,
      prefs: sharedPrefs,
      machinePhotos: () async => Directory(p.join(docs.path, PhotoService.folder)),
      shareDirectory: () async => Directory(p.join(docs.path, 'share')),
      safetyDirectory: () async => Directory(p.join(docs.path, 'backups')),
      runInBackground: runInPlace,
    );
    return _Phone._(helper, sharedPrefs, docs, backup);
  }
}

/// A row in every table, an Arabic name, and edits to library rows.
Future<void> _fill(_Phone phone) async {
  final db = phone.db;
  await db.insert('programs', {'id': 'p', 'template_id': 't', 'name': 'Starter', 'started_at': 1});
  await db.insert('routines', {'id': 'r', 'name': 'Legs', 'created_at': 1, 'program_id': 'p'});
  await db.insert('routines', {'id': 'r2', 'name': 'دفع', 'created_at': 2, 'position': 1});
  await db.insert('exercises', {
    'id': 'mine', 'name': 'ضغط لاندماين', 'muscle_group': 'Shoulders',
    'equipment_type': 'Barbell', 'is_custom': 1, 'notes': 'Tall chest',
    'machine_photo_url': p.join(PhotoService.folder, 'mine.jpg'),
    // v6: a custom exercise sets all of its own metadata.
    'tracking': 'bodyweight', 'bodyweight_factor': 0.65, 'load_count': 2,
    'primary_muscles': '["shoulders"]', 'secondary_muscles': '["triceps"]', 'unit_override': 'lb',
  });
  await db.insert('routine_exercises', {
    'id': 'i', 'routine_id': 'r', 'exercise_id': 'mine', 'target_sets': 3, 'target_reps': 5,
    'target_weight': 40.5, 'order_in_routine': 0, 'set_rest_seconds': '[60,null,90]',
    'superset_group': 0, 'set_plan': '[{"reps":5,"amrap":true}]', 'training_max_kg': 100.0,
  });
  await db.insert('routine_exercises', {
    'id': 'hold', 'routine_id': 'r', 'exercise_id': 'fedb-Plank', 'target_sets': 3,
    'target_reps': 0, 'target_weight': 0, 'order_in_routine': 1, 'target_duration_seconds': 45,
  });
  await db.insert('workout_sessions',
      {'id': 's', 'date': 1000, 'finished_at': 2000, 'routine_id': 'r', 'name': 'Legs'});
  await db.insert('workout_sessions', {'id': 'binned', 'date': 1, 'finished_at': 2, 'deleted_at': 3});
  await db.insert('workout_sessions', {'id': 'open', 'date': 5000});
  for (final s in ['s', 'binned']) {
    await db.insert('set_entries', {
      'id': '$s-1', 'session_id': s, 'exercise_id': 'mine', 'actual_reps': 5,
      'actual_weight': 40, 'set_number': 1, 'rpe': 8.5, 'side': 'left', 'logged_at': 1500,
    });
  }
  await db.insert('goals', {
    'id': 'g', 'type': 'targetOneRepMax', 'target_value': 100, 'target_exercise_id': 'mine',
  });
  await db.insert('goals', {'id': 'g2', 'type': 'weeklySessionCount', 'target_value': 3});
  await db.insert('import_batches', {
    'id': 'b', 'source': 'strong', 'imported_at': 1, 'file_name': 'strong.csv',
    'created_exercise_ids': '["mine"]',
  });
  await db.insert('workout_sessions', {
    'id': 'imported', 'date': 1, 'finished_at': 2, 'import_source': 'strong',
    'import_key': 'strong:x', 'import_batch': 'b', 'notes': 'From Strong\nline 2',
  });
  await db.insert('set_entries', {
    'id': 'imported-1', 'session_id': 'imported', 'exercise_id': 'fedb-Plank', 'actual_reps': 5,
    'actual_weight': 0, 'set_number': 1, 'superset_group': 0, 'set_type': 'warmup',
  });
  // A hold and a run: v6's timed and distance sets.
  await db.insert('set_entries', {
    'id': 'imported-2', 'session_id': 'imported', 'exercise_id': 'fedb-Plank', 'actual_reps': 0,
    'actual_weight': 0, 'set_number': 2, 'duration_seconds': 60,
  });
  await db.insert('set_entries', {
    'id': 'imported-3', 'session_id': 'imported', 'exercise_id': 'fedb-Lunge', 'actual_reps': 0,
    'actual_weight': 0, 'set_number': 1, 'duration_seconds': 1500, 'distance_m': 5000.0,
  });
  await db.insert('body_measurements',
      {'id': 'bm1', 'measured_at': 1000, 'kind': 'weight', 'value': 80.5, 'note': 'Morning'});
  await db.insert('body_measurements', {'id': 'bm2', 'measured_at': 2000, 'kind': 'bodyFat', 'value': 18.0});
  await db.insert('checkins', {'id': 'ck', 'link_id': 'c_u', 'submitted_at': 3000, 'weight_kg': 80, 'note': 'ok'});
  await db.insert('exercise_aliases',
      {'source': 'strong', 'external_name': 'Landmine Press (Barbell)', 'exercise_id': 'mine'});
  await db.insert('user_profile', {'id': 1, 'height_cm': 180.5, 'weight_kg': 80});
  // Sync's bookkeeping (v7), which describes this install and never travels.
  await db.update('sync_state', {'device_id': 'install-a', 'owner_uid': 'u1', 'last_pulled_head': 7});
  await db.insert('sync_outbox', {'entity': 'set', 'entity_id': 's-1', 'queued_at': 1});
  await db.insert('sync_tombstones', {'entity': 'set', 'entity_id': 'gone', 'deleted_at': 2});
  await db.insert('sync_cursors', {'collection': 'sets', 'server_micros': 9});
  await db.insert('sync_parked', {'entity': 'set', 'entity_id': 'p1', 'doc': '{}', 'doc_updated_at': 1,
    'waiting_entity': 'session', 'waiting_id': 'x', 'parked_at': 1});
  // The lifter's edits to library rows, and a hidden library exercise.
  await db.update('exercises', {
    'notes': 'Elbows in', 'machine_photo_url': p.join(PhotoService.folder, 'bench.jpg'),
    'is_unilateral': 1, 'weaker_side': 'left', 'weight_step_kg': 1.25,
    'load_count': 2, 'unit_override': 'lb',
  }, where: 'id = ?', whereArgs: ['seed-bench-press']);
  await db.update('exercises', {'archived_at': 5, 'is_unilateral': 0},
      where: 'id = ?', whereArgs: ['fedb-Lunge']);

  phone.photos.createSync(recursive: true);
  File(p.join(phone.photos.path, 'mine.jpg')).writeAsBytesSync([1, 2, 3, 255]);
  File(p.join(phone.photos.path, 'bench.jpg')).writeAsBytesSync(List.filled(5000, 7));
}

const _portable = <String, Object>{
  'profile.displayName': 'منى',
  'settings.unit': 'lb',
  'settings.weekStart': DateTime.saturday,
  'settings.restAlerts': false,
  // P3's settings travel: they are the lifter's choices.
  'settings.prefillFrom': 'routineTarget',
  // The rating scale picked, where P5a keeps it (`TrainingProfile`), and
  // an older build's key for it, which travels too until a launch moves it.
  'training.effortScale': 'rir',
  'settings.effortScale': 'simple',
  // P4's switches: rest timers, the lock-screen countdown, keeping the
  // screen awake in a workout and the one-line rest bar.
  'settings.restTimersEnabled': false,
  'settings.restLockScreen': false,
  'settings.keepScreenAwake': false,
  'settings.compactRestBar': true,
  // P7: the rest-over sound and vibration.
  'settings.restSound': 'round_bell',
  'settings.restVibrate': false,
  // P8: whether body weight counts in volume.
  'settings.bodyweightInVolume': false,
  'training.level': 'beginner',
  'training.onboardedAt': 1,
  'training.restCompoundSeconds': 150,
  // The flags core's overrides travel with the level they override.
  'training.flag.restControls': false,
  'training.flag.formCues': true,
  // P5a's answers, the gym's steps and the level-up prompt's state: the
  // lifter's, like the level.
  'training.daysPerWeek': 4,
  'training.equipment': 'dumbbells',
  'training.dumbbellStepKg': 2.0,
  'training.machineStepKg': 2.5,
  'training.suggestOwnRoutines': true,
  'training.levelUp.count.beginner': 1,
  'training.levelUp.snoozedUntil': 5,
};

/// Every backed-up table's rows by primary key, the photos and the
/// portable preferences: what a restore must reproduce.
Future<Map<String, Object?>> _snapshot(_Phone phone) async {
  final tables = <String, Object?>{};
  for (final t in Schema.tables) {
    if (!BackupTables.policies[t.name]!.isIncluded) continue;
    final key = t.name == 'exercise_aliases' ? 'source, external_name' : 'id';
    tables[t.name] = await phone.db.query(t.name, orderBy: key);
  }
  final photos = phone.photos.existsSync()
      ? {
          for (final f in phone.photos.listSync().whereType<File>())
            p.basename(f.path): f.readAsBytesSync(),
        }
      : const {};
  final prefs = {
    for (final k in phone.prefs.getKeys())
      if (const PreferencePolicy().isPortable(k)) k: phone.prefs.get(k),
  };
  return {'tables': tables, 'photos': photos, 'prefs': prefs};
}

Future<Uint8List> _bytes(BackupFile b) => b.file.readAsBytes();

/// A backup zip written from [manifest] and [entries] as they are.
Uint8List _zip(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final MapEntry(key: name, value: data) in entries.entries) {
    archive.add(ArchiveFile.bytes(name, data));
  }
  return ZipEncoder().encodeBytes(archive);
}

/// [backup]'s entries, decoded, so a test can change one and write a
/// consistent (checksummed) file again with [_rewrite].
Map<String, Object?> _entries(Uint8List backup) {
  final zip = ZipDecoder().decodeBytes(backup);
  return {
    for (final f in zip)
      f.name: f.name.endsWith('.json') ? jsonDecode(utf8.decode(f.content)) : f.content,
  };
}

Future<Uint8List> _rewrite(Directory dir, Map<String, Object?> entries,
    {Map<String, Object?> Function(Map<String, Object?> manifest)? manifest}) async {
  final m = Map<String, Object?>.from(entries[BackupFormat.manifestName]! as Map)..remove('files');
  final path = p.join(dir.path, 'rewritten${BackupFormat.extension}');
  BackupArchive.write(path, manifest?.call(m) ?? m, [
    for (final MapEntry(key: name, value: v) in entries.entries)
      if (name != BackupFormat.manifestName && name != BackupFormat.markerName)
        v is Uint8List ? BackupEntry.bytes(name, v) : BackupEntry.json(name, v!),
  ]);
  return File(path).readAsBytes();
}

void main() {
  group('round trip', () {
    test('back up, change everything, restore: the data is as it was', () async {
      final phone = await _Phone.open('a', prefs: {..._portable, ..._deviceLocal});
      await _fill(phone);
      for (final t in Schema.tables) {
        expect(await phone.db.query(t.name), isNotEmpty, reason: '_fill covers ${t.name}');
      }
      final before = await _snapshot(phone);
      final backup = await phone.backup.createBackup();
      expect(p.basename(backup.file.path), startsWith('workout_tracker_'));
      expect(p.extension(backup.file.path), BackupFormat.extension);
      expect(backup.count('workouts'), 2);
      expect(backup.count('machine_photos'), 2);

      // Afterwards the lifter changes everything.
      await phone.db.delete('set_entries');
      await phone.db.delete('workout_sessions');
      await phone.db.update('exercises', {'notes': 'Changed'}, where: "id = 'mine'");
      await phone.db.update('exercises', {'notes': null, 'is_unilateral': 0, 'weaker_side': null},
          where: "id = 'seed-bench-press'");
      await phone.db.update('exercises', {'notes': 'New note'}, where: "id = 'fedb-Plank'");
      await phone.db.insert('exercises', {
        'id': 'later', 'name': 'Later', 'muscle_group': 'Back', 'equipment_type': 'Cable',
        'is_custom': 1,
      });
      await phone.db.insert('routines', {'id': 'r3', 'name': 'New', 'created_at': 9});
      await phone.prefs.setString('settings.unit', 'kg');
      await phone.prefs.setString('settings.theme', 'ocean');
      await phone.prefs.remove('training.level');
      await phone.prefs.setBool('rest.permissionAsked', false);
      File(p.join(phone.photos.path, 'mine.jpg')).deleteSync();
      File(p.join(phone.photos.path, 'later.jpg')).writeAsBytesSync([9]);

      final preview = await phone.backup.inspect(await _bytes(backup), fileName: 'x.wtbackup');
      expect(preview.backupCount('workouts'), 2);
      expect(preview.currentCount('workouts'), 0);
      expect(preview.backupCount('deleted'), 1);
      expect(preview.backupCount('custom_exercises'), 1);
      expect(preview.currentCount('custom_exercises'), 2);
      // Restored, so counted: the preview has a row for them.
      expect(preview.backupCount('measurements'), 2);
      expect(preview.currentCount('measurements'), 2);
      expect(preview.skipped, isEmpty);
      expect(preview.kept, isEmpty);
      final tombstones = await phone.db.query('sync_tombstones', orderBy: 'entity, entity_id');
      final safety = await phone.backup.restore(preview);

      expect(await _snapshot(phone), before);
      expect(await phone.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      // Library rows keep what the library gave them.
      final plank = (await phone.db.query('exercises', where: "id = 'fedb-Plank'")).single;
      expect(plank['instructions'], '["Hold"]');
      expect(plank['notes'], isNull, reason: 'the backup had no note on it');
      // What describes this phone stays the phone's.
      expect(phone.prefs.getBool('rest.permissionAsked'), isFalse);
      expect(phone.prefs.getString('account.uid'), 'firebase-uid');
      expect(phone.prefs.getInt(LibrarySeed.versionKey), LibrarySeed.assetVersion);
      final sync = (await phone.db.query('sync_state')).single;
      expect((sync['device_id'], sync['owner_uid'], sync['applying_remote']), ('install-a', 'u1', 0),
          reason: "this install's link to the account");
      // A replace-restore with the triggers off: the rows it removed (the
      // custom exercise and routine made after the backup) are no deletes
      // to upload. The sync engine's step queues what it restored.
      expect(await phone.db.query('sync_tombstones', orderBy: 'entity, entity_id'), tombstones);
      expect([for (final r in await phone.db.query('sync_tombstones')) r['entity_id']],
          isNot(anyOf(contains('later'), contains('r3'))));
      // The safety copy holds the data from just before.
      expect(await phone.backup.safetyCopies(), [isA<File>().having((f) => f.path, 'path', safety.path)]);
      final undo = await phone.backup.inspect(await safety.readAsBytes());
      expect(undo.backupCount('workouts'), 0);
      expect(undo.backupCount('custom_exercises'), 2);
    });

    test('restored on a new phone, it matches the old one', () async {
      final old = await _Phone.open('old', prefs: {..._portable, ..._deviceLocal});
      await _fill(old);
      final before = await _snapshot(old);
      final backup = await old.backup.createBackup();
      final bytes = await _bytes(backup);

      final fresh = await _Phone.open('new', prefs: {'rest.permissionAsked': true});
      await fresh.backup.restore(await fresh.backup.inspect(bytes));
      expect(await _snapshot(fresh), before);
      expect(fresh.prefs.getBool('rest.permissionAsked'), isTrue);
      expect(fresh.prefs.getKeys().where((k) => k.startsWith('rest.')), ['rest.permissionAsked'],
          reason: "the old phone's rest and flags stay there");
      expect(fresh.prefs.getBool('settings.restTimersEnabled'), isFalse, reason: 'the switches travel');
      expect(fresh.prefs.containsKey('account.uid'), isFalse, reason: 'device-local, never sent');
      expect(fresh.prefs.containsKey('auth.currentUserId'), isFalse);
      final sync = (await fresh.db.query('sync_state')).single;
      expect((sync['device_id'], sync['owner_uid']), (null, null), reason: "the old phone's install and account stay there");
      expect(await fresh.db.query('sync_tombstones'), isEmpty);
    });

    test('the file holds no device-local preference, table or password hash', () async {
      final phone = await _Phone.open('a', prefs: {..._portable, ..._deviceLocal});
      await _fill(phone);
      // A table outside the registry.
      await phone.db.execute('CREATE TABLE some_cache (id INTEGER PRIMARY KEY, device_id TEXT)');
      await phone.db.insert('some_cache', {'id': 1, 'device_id': 'install-123'});
      // A workout in progress, written by this install (v7's device_id).
      await phone.db.update('workout_sessions', {'device_id': 'install-a'}, where: "id = 'open'");
      final entries = _entries(await _bytes(await phone.backup.createBackup()));

      final prefs = [
        for (final e in (entries[PreferencesBackupSection.entry]! as Map)['entries'] as List)
          (e as Map)['key'],
      ];
      expect(prefs, unorderedEquals(_portable.keys));
      final tables = ((entries[DatabaseBackupSection.entry]! as Map)['tables'] as Map).keys;
      expect(tables, isNot(contains('users')));
      for (final t in ['sync_state', 'sync_outbox', 'sync_tombstones', 'sync_cursors', 'sync_parked', 'some_cache']) {
        expect(tables, isNot(contains(t)));
      }
      final json = jsonEncode(entries[DatabaseBackupSection.entry]);
      expect(json, isNot(contains('install-123')));
      expect(json, isNot(contains('install-a')), reason: "neither the install id nor a workout's writer travels");
      final sessions = (entries[DatabaseBackupSection.entry]! as Map)['tables']['workout_sessions'] as Map;
      expect(sessions['columns'], isNot(contains('device_id')));
      expect(sessions['columns'], contains('updated_at'), reason: 'a row keeps its sync version');

      // Restoring leaves the phone's own tables as they were.
      await phone.backup.restore(await phone.backup.inspect(await _bytes(await phone.backup.createBackup())));
      expect(await phone.db.query('some_cache'), [{'id': 1, 'device_id': 'install-123'}]);
      expect((await phone.db.query('sync_state')).single['device_id'], 'install-a');
    });

    test('every registry table has a backup policy', () {
      expect(BackupTables.policies.keys, unorderedEquals([for (final t in Schema.tables) t.name]),
          reason: 'a new table must decide whether it travels (BackupTables)');
      final exercises = Schema.tables.firstWhere((t) => t.name == 'exercises');
      final names = {for (final c in exercises.columns) c.name};
      expect(names.containsAll(BackupTables.libraryColumns), isTrue);
    });

    test('a backup without photos keeps the phone\'s photos', () async {
      final phone = await _Phone.open('a', prefs: _portable);
      await _fill(phone);
      final entries = _entries(await _bytes(await phone.backup.createBackup()))
        ..removeWhere((name, _) => name.startsWith('files/') || name == 'machine_photos.json');
      final bytes = await _rewrite(phone.docs, entries, manifest: (m) {
        (m['sections']! as Map).remove('machine_photos');
        return m;
      });

      final preview = await phone.backup.inspect(bytes);
      expect(preview.kept, ['Machine photos']);
      await phone.backup.restore(preview);
      expect(File(p.join(phone.photos.path, 'bench.jpg')).existsSync(), isTrue);
    });

    test('safety copies keep the newest three', () async {
      final phone = await _Phone.open('a', prefs: _portable);
      await _fill(phone);
      final bytes = await _bytes(await phone.backup.createBackup());
      var now = DateTime(2026, 10, 6, 18);
      for (var i = 0; i < 5; i++) {
        await FakeClock(now).run(() async => phone.backup.restore(await phone.backup.inspect(bytes)));
        now = now.add(const Duration(minutes: 1));
      }
      final names = [for (final f in await phone.backup.safetyCopies()) p.basename(f.path)];
      expect(names, [
        'pre-restore_2026-10-06_180400.wtbackup',
        'pre-restore_2026-10-06_180300.wtbackup',
        'pre-restore_2026-10-06_180200.wtbackup',
      ]);
      await phone.backup.clear();
      expect(await phone.backup.safetyCopies(), isEmpty);
    });
  });

  group('merge (logging.md §12.3)', () {
    test('merging a backup into the phone it came from ignores every duplicate', () async {
      final phone = await _Phone.open('a', prefs: {..._portable, ..._deviceLocal});
      await _fill(phone);
      final before = await _snapshot(phone);
      final bytes = await _bytes(await phone.backup.createBackup());
      final result = await phone.backup.merge(await phone.backup.inspect(bytes));
      expect(await _snapshot(phone), before);
      expect((result.count('workouts'), result.count('routines'), result.count('sets')), (0, 0, 0));
      expect([for (final f in await phone.backup.safetyCopies()) f.path], [result.safetyCopy.path]);
      expect(await phone.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test('adds what the phone lacks and keeps everything it has', () async {
      final old = await _Phone.open('old', prefs: {..._portable, ..._deviceLocal});
      await _fill(old);
      final bytes = await _bytes(await old.backup.createBackup());

      final phone = await _Phone.open('new', prefs: {'settings.unit': 'kg'});
      final db = phone.db;
      // The phone's own data, and its own version of workout 's'.
      await db.insert('workout_sessions', {'id': 's', 'date': 1000, 'finished_at': 3000, 'name': 'Mine'});
      await db.insert('set_entries', {
        'id': 'my-set', 'session_id': 's', 'exercise_id': 'seed-back-squat', 'actual_reps': 3,
        'actual_weight': 140, 'set_number': 1,
      });
      await db.insert('routines', {'id': 'r', 'name': 'My legs', 'created_at': 1});
      await db.update('exercises', {'notes': 'My cue'}, where: "id = 'seed-bench-press'");
      phone.photos.createSync(recursive: true);
      File(p.join(phone.photos.path, 'bench.jpg')).writeAsBytesSync([42]);

      final result = await phone.backup.merge(await phone.backup.inspect(bytes));
      expect(result.count('workouts'), 1, reason: "'imported'; 's' was here");
      expect(result.count('deleted'), 1, reason: "'binned'");
      expect(result.count('routines'), 1, reason: "'r2'; 'r' was here");
      expect(result.count('custom_exercises'), 1);
      expect(result.count('measurements'), 2);

      // The phone's workout 's' and routine 'r' are as they were, with
      // their own sets and items.
      final s = (await db.query('workout_sessions', where: "id = 's'")).single;
      expect((s['name'], s['finished_at']), ('Mine', 3000));
      expect([for (final r in await db.query('set_entries', where: "session_id = 's'")) r['id']],
          ['my-set']);
      expect((await db.query('routines', where: "id = 'r'")).single['name'], 'My legs');
      expect(await db.query('routine_exercises', where: "routine_id = 'r'"), isEmpty,
          reason: "the backup's items of a routine the phone kept stay out");
      // What it lacked is there.
      expect(await db.query('set_entries', where: "session_id = 'imported'"), hasLength(3));
      expect((await db.query('exercises', where: "id = 'mine'")).single['name'], 'ضغط لاندماين');
      expect(await db.query('goals'), hasLength(2));
      expect(await db.query('exercise_aliases'), hasLength(1));
      // Library rows: only what the phone never set.
      final bench = (await db.query('exercises', where: "id = 'seed-bench-press'")).single;
      expect(bench['notes'], 'My cue');
      expect(bench['machine_photo_url'], p.join(PhotoService.folder, 'bench.jpg'));
      expect(bench['weight_step_kg'], 1.25);
      // Photos: the missing one added, the phone's own untouched.
      expect(File(p.join(phone.photos.path, 'bench.jpg')).readAsBytesSync(), [42]);
      expect(File(p.join(phone.photos.path, 'mine.jpg')).readAsBytesSync(), [1, 2, 3, 255]);
      // Settings: the phone's kept, the ones it never set added.
      expect(phone.prefs.getString('settings.unit'), 'kg');
      expect(phone.prefs.getInt('settings.weekStart'), DateTime.saturday);
      expect(phone.prefs.containsKey('rest.permissionAsked'), isFalse, reason: 'device-local');
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test('a workout this phone has under another id (its import key) stays out, sets and all',
        () async {
      final old = await _Phone.open('old', prefs: _portable);
      await _fill(old);
      final bytes = await _bytes(await old.backup.createBackup());
      final phone = await _Phone.open('new');
      await phone.db.insert('workout_sessions', {
        'id': 'mine', 'date': 1, 'finished_at': 2, 'import_source': 'strong',
        'import_key': 'strong:x',
      });
      await phone.backup.merge(await phone.backup.inspect(bytes));
      expect(await phone.db.query('workout_sessions', where: "id = 'imported'"), isEmpty);
      expect(await phone.db.query('set_entries', where: "id = 'imported-1'"), isEmpty);
      expect(await phone.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test('the backup\'s unfinished workout stays out while one is open here', () async {
      final old = await _Phone.open('old', prefs: _portable);
      await _fill(old);
      final bytes = await _bytes(await old.backup.createBackup());

      final busy = await _Phone.open('busy');
      await busy.db.insert('workout_sessions', {'id': 'mine-open', 'date': 9000});
      await busy.backup.merge(await busy.backup.inspect(bytes));
      expect([
        for (final r in await busy.db.query('workout_sessions', where: 'finished_at IS NULL'))
          r['id'],
      ], ['mine-open']);

      final idle = await _Phone.open('idle');
      await idle.backup.merge(await idle.backup.inspect(bytes));
      expect(await idle.db.query('workout_sessions', where: "id = 'open'"), hasLength(1));
    });
  });

  group('weekly copies (logging.md §12.4)', () {
    test('one a week at most, the newest four kept, and none for an empty phone', () async {
      final empty = await _Phone.open('empty');
      expect(await empty.backup.writeWeeklyCopyIfDue(), isNull, reason: 'nothing to keep');

      final phone = await _Phone.open('a', prefs: _portable);
      await _fill(phone);
      Future<File?> at(int day) =>
          FakeClock(DateTime(2026, 10, day, 9)).run(phone.backup.writeWeeklyCopyIfDue);
      expect(await at(6), isNotNull);
      expect(await at(12), isNull, reason: 'not a week yet');
      // Calendar weeks (a clock change falls in between).
      for (var week = 1; week <= 5; week++) {
        expect(await at(6 + 7 * week), isNotNull, reason: 'week $week');
      }
      final names = [for (final f in await phone.backup.weeklyCopies()) p.basename(f.path)];
      expect(names, [
        'weekly_2026-11-10_090000.wtbackup',
        'weekly_2026-11-03_090000.wtbackup',
        'weekly_2026-10-27_090000.wtbackup',
        'weekly_2026-10-20_090000.wtbackup',
      ]);
      // Not a safety copy, not a backup the nudge counts, and it restores.
      expect(await phone.backup.safetyCopies(), isEmpty);
      expect(phone.backup.lastBackupAt.value, isNull);
      final preview =
          await phone.backup.inspect(await (await phone.backup.weeklyCopies()).first.readAsBytes());
      expect(preview.backupCount('workouts'), 2);
      await phone.backup.clear();
      expect(await phone.backup.weeklyCopies(), isEmpty);
    });

    test('the Home nudge: 10 workouts, no backup file for 30 days, closed for 30 days', () async {
      final phone = await _Phone.open('a');
      final backup = phone.backup;
      final now = DateTime(2026, 10, 6);
      expect(backup.shouldNudge(workouts: 9, now: now), isFalse);
      expect(backup.shouldNudge(workouts: 10, now: now), isTrue, reason: 'never backed up');
      backup.lastBackupAt.value = now.subtract(const Duration(days: 29));
      expect(backup.shouldNudge(workouts: 50, now: now), isFalse);
      backup.lastBackupAt.value = now.subtract(const Duration(days: 30));
      expect(backup.shouldNudge(workouts: 50, now: now), isTrue);
      await FakeClock(now).run(backup.dismissNudge);
      expect(phone.prefs.getInt(BackupService.nudgeDismissedKey), now.millisecondsSinceEpoch);
      expect(backup.shouldNudge(workouts: 50, now: now.add(const Duration(days: 29))), isFalse);
      expect(backup.shouldNudge(workouts: 50, now: now.add(const Duration(days: 30))), isTrue);
    });

    test("the Home nudge counts a restored file and the account's last sync as backups", () async {
      final phone = await _Phone.open('a');
      final backup = phone.backup;
      final now = DateTime(2026, 10, 6);
      expect(backup.shouldNudge(workouts: 50, now: now), isTrue);
      final synced = now.subtract(const Duration(days: 3));
      expect(backup.shouldNudge(workouts: 50, cloudBackedUpAt: synced, now: now), isFalse);
      expect(
          backup.shouldNudge(
              workouts: 50, cloudBackedUpAt: now.subtract(const Duration(days: 30)), now: now),
          isTrue,
          reason: 'a cloud backup broken for 30 days brings the card back');

      await FakeClock(now).run(backup.markCoveredByFile);
      expect(phone.prefs.getInt(BackupService.coveredKey), now.millisecondsSinceEpoch);
      expect(backup.lastBackupAt.value, isNull, reason: '"Last backup" is only this phone\'s files');
      expect(backup.shouldNudge(workouts: 50, now: now.add(const Duration(days: 29))), isFalse);
      expect(backup.shouldNudge(workouts: 50, now: now.add(const Duration(days: 30))), isTrue);
      await backup.clear();
      expect(backup.fileCoveredAt.value, isNull);
    });
  });

  test('entry names stay inside their folder', () {
    for (final ok in ['database.json', 'files/machine_photos/seed-bench-press_1.jpg', 'a/b/c']) {
      expect(BackupFormat.isSafeEntryName(ok), isTrue, reason: ok);
    }
    for (final bad in ['', '/etc/passwd', '../x', 'files/../../x', 'a//b', './a', r'a\b', 'a/']) {
      expect(BackupFormat.isSafeEntryName(bad), isFalse, reason: bad);
    }
  });

  test('erasing the phone deletes the safety copies and the last backup date', () async {
    final phone = await _Phone.open('a', prefs: _portable);
    await _fill(phone);
    final backup = await phone.backup.createBackup();
    await phone.backup.markBackedUp(backup);
    expect(phone.backup.lastBackupAt.value, backup.createdAt);
    await phone.backup.restore(await phone.backup.inspect(await _bytes(backup)));
    expect(await phone.backup.safetyCopies(), hasLength(1));

    final eraser = DataEraser(
        db: phone.db,
        prefs: phone.prefs,
        photos: PhotoService.forTesting(phone.docs),
        loadLibrary: () async => _library)
      ..addStep('backups', phone.backup.clear);
    await eraser.eraseAll();
    expect(await phone.backup.safetyCopies(), isEmpty);
    expect(phone.backup.lastBackupAt.value, isNull);
    expect(phone.prefs.containsKey(BackupService.lastBackupKey), isFalse);
    expect(Directory(p.join(phone.docs.path, 'share')).existsSync(), isFalse);
  });

  group('rejects', () {
    late _Phone phone;
    late Map<String, Object?> before;

    setUp(() async {
      phone = await _Phone.open('a', prefs: _portable);
      await _fill(phone);
      before = await _snapshot(phone);
    });

    Future<void> expectRejected(Uint8List bytes, Matcher error) async {
      await expectLater(phone.backup.inspect(bytes), throwsA(error));
      expect(await _snapshot(phone), before, reason: 'nothing changed');
      expect(await phone.backup.safetyCopies(), isEmpty);
    }

    test('a file that is not a backup', () async {
      await expectRejected(
          Uint8List.fromList(utf8.encode('Date,Workout Name,Exercise Name\n')), isA<NotABackupException>());
      await expectRejected(Uint8List.fromList(List.generate(4000, (i) => i * 7 % 256)),
          isA<NotABackupException>());
      await expectRejected(Uint8List(0), isA<NotABackupException>());
      // Another app's zip.
      await expectRejected(_zip({'hello.txt': utf8.encode('hi')}), isA<NotABackupException>());
      await expectRejected(
          _zip({
            BackupFormat.manifestName: utf8.encode(jsonEncode({'format': 'other_app', 'version': 1})),
          }),
          isA<NotABackupException>());
    });

    test('a damaged backup', () async {
      final good = await _bytes(await phone.backup.createBackup());
      // Cut short, as by an interrupted download.
      await expectRejected(Uint8List.sublistView(good, 0, good.length ~/ 2),
          isA<BackupDamagedException>());
      // One byte changed inside an entry.
      final flipped = Uint8List.fromList(good)..[good.length ~/ 3] ^= 0xFF;
      await expectRejected(flipped, isA<BackupDamagedException>());
      // An entry swapped for other content: the checksum no longer matches.
      final zip = ZipDecoder().decodeBytes(good);
      final swapped = Archive();
      for (final f in zip) {
        swapped.add(f.name == DatabaseBackupSection.entry
            ? ArchiveFile.bytes(f.name, utf8.encode('{"schema_version":5,"tables":{}}'))
            : ArchiveFile.bytes(f.name, f.content));
      }
      await expectRejected(ZipEncoder().encodeBytes(swapped), isA<BackupDamagedException>());
    });

    test('rows that do not fit, before anything is replaced', () async {
      final entries = _entries(await _bytes(await phone.backup.createBackup()));
      Future<Uint8List> withTables(void Function(Map<String, Object?> tables) change) {
        final copy = jsonDecode(jsonEncode(entries[DatabaseBackupSection.entry])) as Map<String, Object?>;
        change(copy['tables']! as Map<String, Object?>);
        return _rewrite(phone.docs, {...entries, DatabaseBackupSection.entry: copy});
      }

      List<Object?> sets(Map<String, Object?> t) => (t['set_entries']! as Map)['rows'] as List;
      int col(Map<String, Object?> t, String table, String column) =>
          ((t[table]! as Map)['columns'] as List).indexOf(column);

      // A set of a workout the backup doesn't have.
      await expectRejected(
          await withTables((t) => (sets(t).first as List)[col(t, 'set_entries', 'session_id')] = 'gone'),
          isA<BackupRestoreFailedException>()
              .having((e) => e.table, 'table', 'set_entries')
              .having((e) => e.rowId, 'rowId', isNotNull));
      // A column this app doesn't have.
      await expectRejected(
          await withTables((t) => ((t['goals']! as Map)['columns'] as List)[0] = 'colour'),
          isA<BackupDamagedException>());
      // Text where a number belongs.
      await expectRejected(
          await withTables((t) => (sets(t).first as List)[col(t, 'set_entries', 'actual_reps')] = 'five'),
          isA<BackupDamagedException>());
      // A table this app doesn't know.
      await expectRejected(
          await withTables((t) => t['mystery'] = {'columns': <String>[], 'rows': <Object>[]}),
          isA<BackupDamagedException>());
      // A whole table missing.
      await expectRejected(await withTables((t) => t.remove('routines')), isA<BackupDamagedException>());
      // A blank name, which a v1-origin phone's exercises table can't refuse
      // itself (Schema.dartChecks).
      await expectRejected(
          await withTables((t) {
            final exercises = t['exercises']! as Map;
            final columns = exercises['columns'] as List;
            final mine = (exercises['rows'] as List)
                .cast<List<Object?>>()
                .firstWhere((r) => r[columns.indexOf('id')] == 'mine');
            mine[columns.indexOf('name')] = '  ';
          }),
          isA<BackupRestoreFailedException>()
              .having((e) => e.table, 'table', 'exercises')
              .having((e) => e.rowId, 'rowId', 'mine'));
      // A photo stored outside its folder.
      final evil = {...entries, 'files/machine_photos/../../evil.jpg': Uint8List(1)};
      await expectLater(_rewrite(phone.docs, evil), throwsArgumentError, reason: 'never written');
      final m = jsonDecode(jsonEncode(entries[BackupFormat.manifestName])) as Map<String, Object?>;
      (m['files']! as Map)['../evil.jpg'] = {'sha256': 'x', 'size': 1};
      await expectRejected(
          _zip({
            for (final MapEntry(:key, :value) in entries.entries)
              if (key != BackupFormat.manifestName)
                key: value is Uint8List ? value : utf8.encode(jsonEncode(value)),
            BackupFormat.manifestName: utf8.encode(jsonEncode(m)),
            '../evil.jpg': [1],
          }),
          isA<BackupDamagedException>());
    });

    test('a row the database refuses rolls the whole restore back', () async {
      final entries = _entries(await _bytes(await phone.backup.createBackup()));
      final copy = jsonDecode(jsonEncode(entries[DatabaseBackupSection.entry])) as Map<String, Object?>;
      final sets = ((copy['tables']! as Map)['set_entries']! as Map);
      final reps = (sets['columns'] as List).indexOf('actual_reps');
      // A set of 0 reps with no time or distance: the metric CHECK.
      ((sets['rows'] as List).first as List)[reps] = 0;
      final bytes = await _rewrite(phone.docs, {...entries, DatabaseBackupSection.entry: copy});

      final preview = await phone.backup.inspect(bytes);
      await expectLater(phone.backup.restore(preview),
          throwsA(isA<BackupRestoreFailedException>().having((e) => e.table, 'table', 'set_entries')));
      expect(await _snapshot(phone), before);
      expect(await phone.backup.safetyCopies(), hasLength(1), reason: 'taken first, kept');
    });
  });

  group('versions', () {
    late _Phone phone;
    late Map<String, Object?> entries;

    setUp(() async {
      phone = await _Phone.open('a', prefs: _portable);
      await _fill(phone);
      entries = _entries(await _bytes(await phone.backup.createBackup()));
    });

    Future<Uint8List> withManifest(void Function(Map<String, Object?> m) change) =>
        _rewrite(phone.docs, entries, manifest: (m) {
          final copy = jsonDecode(jsonEncode(m)) as Map<String, Object?>;
          change(copy);
          return copy;
        });

    test('the manifest names what made it', () {
      final m = entries[BackupFormat.manifestName]! as Map<String, Object?>;
      expect(m['format'], BackupFormat.id);
      expect(m['version'], BackupFormat.version);
      expect(m['schema_version'], Schema.version);
      expect((m['sections']! as Map).keys, ['database', 'preferences', 'machine_photos']);
      expect(m['created_at'], matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$')));
    });

    test('a newer container, schema or section is refused: update the app', () async {
      final tooNew = isA<BackupTooNewException>()
          .having((e) => e.message, 'message', contains('Update the app'));
      await expectLater(phone.backup.inspect(await withManifest((m) => m['version'] = 2)),
          throwsA(tooNew));
      await expectLater(
          phone.backup.inspect(await withManifest((m) => m['schema_version'] = Schema.version + 1)),
          throwsA(tooNew));
      await expectLater(
          phone.backup.inspect(
              await withManifest((m) => ((m['sections']! as Map)['preferences'] as Map)['version'] = 2)),
          throwsA(tooNew));
    });

    test('a schema older than any backup is damaged', () async {
      await expectLater(
          phone.backup.inspect(await withManifest((m) => m['schema_version'] = 4)),
          throwsA(isA<BackupDamagedException>()));
    });

    test('a section this app does not know is skipped and named', () async {
      final bytes = await _rewrite(phone.docs, {...entries, 'favorites.json': {'value': ['x']}},
          manifest: (m) => m..['sections'] = {...m['sections']! as Map, 'favorites': {'version': 1}});
      final preview = await phone.backup.inspect(bytes);
      expect(preview.skipped, ['favorites']);
      await phone.backup.restore(preview);
    });

    test('a registered section restores after the database, and its failure is reported', () async {
      Object? box = ['seed-bench-press'];
      phone.backup.addSection(JsonBackupSection(
        id: 'favorites',
        label: 'Favourite exercises',
        countLabel: 'Favourites',
        read: () async => box,
        write: (json) async => box = json,
        count: (json) => (json! as List).length,
      ));
      final bytes = await _bytes(await phone.backup.createBackup());
      box = const <String>[];
      final preview = await phone.backup.inspect(bytes);
      expect(preview.sections.map((s) => s.section.id),
          ['database', 'preferences', 'machine_photos', 'favorites']);
      await phone.backup.restore(preview);
      expect(box, ['seed-bench-press']);

      final failing = await _Phone.open('b', prefs: _portable);
      failing.backup.addSection(JsonBackupSection(
        id: 'favorites',
        label: 'Favourite exercises',
        countLabel: 'Favourites',
        read: () async => const <String>[],
        write: (_) async => throw const FileSystemException('locked'),
        count: (json) => (json! as List).length,
      ));
      await expectLater(
          failing.backup.restore(await failing.backup.inspect(bytes)),
          throwsA(isA<RestoreIncompleteException>()
              .having((e) => e.failedSteps, 'failedSteps', ['Favourite exercises'])));
      expect(await failing.db.query('workout_sessions'), hasLength(4), reason: 'the database is in');
    });

    test('a step before the restore that fails stops it', () async {
      final bytes = await _bytes(await phone.backup.createBackup());
      final ran = <String>[];
      phone.backup
        ..addStep('sync paused', () async => throw StateError('offline'), beforeRestore: true)
        ..addStep('sync resumed', () async => ran.add('after'));
      await phone.db.delete('goals');
      final preview = await phone.backup.inspect(bytes);
      await expectLater(phone.backup.restore(preview), throwsStateError);
      expect(await phone.db.query('goals'), isEmpty, reason: 'nothing restored');
      expect(await phone.backup.safetyCopies(), isEmpty);
      expect(ran, isEmpty);
    });
  });

  test('a v6 backup restores with the versions v7 gives its rows, and leaves no tombstones', () async {
    final old = await _Phone.open('old', prefs: _portable);
    await _fill(old);
    await old.db.insert('exercises',
        {'id': 'fedb-Plain', 'name': 'Plain', 'muscle_group': 'Back', 'equipment_type': 'Cable'});
    await old.db.insert('set_entries', {'id': 'unlogged', 'session_id': 'open', 'exercise_id': 'mine',
      'actual_reps': 5, 'actual_weight': 40, 'set_number': 1});
    final entries = _entries(await _bytes(await old.backup.createBackup()));
    final created = (entries[BackupFormat.manifestName]! as Map)['created_at_ms'] as int;
    // As a v6 build wrote it: no updated_at anywhere.
    final json = jsonDecode(jsonEncode(entries[DatabaseBackupSection.entry])) as Map<String, Object?>;
    for (final table in (json['tables']! as Map<String, Object?>).values.cast<Map<String, Object?>>()) {
      final columns = table['columns'] as List;
      final at = columns.indexOf('updated_at');
      if (at < 0) continue;
      table['columns'] = [...columns]..removeAt(at);
      table['rows'] = [for (final r in (table['rows'] as List).cast<List<Object?>>()) [...r]..removeAt(at)];
    }
    final bytes = await _rewrite(old.docs, {...entries, DatabaseBackupSection.entry: {...json, 'schema_version': 6}},
        manifest: (m) => m..['schema_version'] = 6);

    final phone = await _Phone.open('new');
    await phone.backup.restore(await phone.backup.inspect(bytes));
    Future<Object?> version(String table, Object id) async =>
        (await phone.db.query(table, where: 'id = ?', whereArgs: [id])).single['updated_at'];
    // What the v7 migration gives the same rows, with the backup's time
    // where the migration has the upgrade's.
    expect(await version('routines', 'r'), 1, reason: 'its creation');
    expect(await version('programs', 'p'), 1);
    expect(await version('workout_sessions', 's'), 2000, reason: 'its finish');
    expect(await version('workout_sessions', 'binned'), 3, reason: 'its deletion');
    expect(await version('workout_sessions', 'open'), 5000, reason: 'its start');
    expect(await version('set_entries', 's-1'), 1500, reason: 'when it was logged');
    expect(await version('set_entries', 'unlogged'), 5000, reason: "its workout's start");
    expect(await version('exercises', 'mine'), created, reason: 'custom');
    expect(await version('exercises', 'seed-bench-press'), created, reason: "the lifter's notes on it");
    expect(await version('exercises', 'fedb-Plain'), 0, reason: 'nobody changed it');
    for (final (table, id) in [('goals', 'g'), ('body_measurements', 'bm1'), ('user_profile', 1)]) {
      expect(await version(table, id), created, reason: table);
    }
    expect(await phone.db.query('sync_tombstones'), isEmpty);
    expect(await phone.db.query('sync_outbox'), isEmpty);
  });

  group('v6', () {
    /// [entries] as a v5 build wrote them: no body_measurements table and
    /// no v6 column, the schema version 5.
    Map<String, Object?> asV5(Map<String, Object?> entries,
        {void Function(Map<String, Object?> tables)? change}) {
      final json = jsonDecode(jsonEncode(entries[DatabaseBackupSection.entry])) as Map<String, Object?>;
      final tables = json['tables']! as Map<String, Object?>..remove('body_measurements');
      for (final t in Schema.tables) {
        // A table a later version made (v9's check-ins) isn't in a v5 file.
        if (!t.existsAt(5)) tables.remove(t.name);
        final table = tables[t.name] as Map<String, Object?>?;
        if (table == null) continue;
        final v5 = {for (final c in t.columnsAt(5)) c.name};
        final columns = table['columns'] as List;
        final keep = [for (final (i, c) in columns.indexed) if (v5.contains(c)) i];
        table['columns'] = [for (final i in keep) columns[i]];
        table['rows'] = [
          for (final r in (table['rows'] as List).cast<List<Object?>>()) [for (final i in keep) r[i]],
        ];
      }
      // The v6 rows a v5 phone couldn't have.
      final sets = tables['set_entries']! as Map<String, Object?>;
      final reps = (sets['columns'] as List).indexOf('actual_reps');
      sets['rows'] = [
        for (final r in (sets['rows'] as List).cast<List<Object?>>())
          if ((r[reps] as int) > 0) r,
      ];
      final items = tables['routine_exercises']! as Map<String, Object?>;
      final targetReps = (items['columns'] as List).indexOf('target_reps');
      items['rows'] = [
        for (final r in (items['rows'] as List).cast<List<Object?>>())
          if ((r[targetReps] as int) > 0) r,
      ];
      change?.call(tables);
      return {...entries, DatabaseBackupSection.entry: {...json, 'schema_version': 5}};
    }

    test('a v5 backup restores: the rows upgraded and the profile weight a measurement', () async {
      final old = await _Phone.open('old', prefs: _portable);
      await _fill(old);
      final entries = _entries(await _bytes(await old.backup.createBackup()));
      final created = (entries[BackupFormat.manifestName]! as Map)['created_at_ms'] as int;
      final bytes = await _rewrite(
          old.docs,
          asV5(entries, change: (tables) {
            // From a v1-origin phone: a blank routine name its table took.
            final routines = tables['routines']! as Map<String, Object?>;
            final columns = routines['columns'] as List;
            for (final r in (routines['rows'] as List).cast<List<Object?>>()) {
              if (r[columns.indexOf('id')] == 'r2') r[columns.indexOf('name')] = '';
            }
          }),
          manifest: (m) => m..['schema_version'] = 5);

      final phone = await _Phone.open('new');
      final preview = await phone.backup.inspect(bytes);
      expect(preview.schemaVersion, 5);
      await phone.backup.restore(preview);

      final weight = (await phone.db.query('body_measurements')).single;
      expect({...weight}..remove('id'),
          {'measured_at': created, 'kind': 'weight', 'value': 80.0, 'note': null, 'scan_id': null, 'updated_at': created},
          reason: "the profile's 80 kg, dated when the backup was made");
      expect((await phone.db.query('routines', where: "id = 'r2'")).single['name'], 'Unnamed routine');
      // The v6 columns take their defaults.
      final mine = (await phone.db.query('exercises', where: "id = 'mine'")).single;
      expect((mine['tracking'], mine['load_count'], mine['unit_override']), ('weightReps', 1, null));
      final set = (await phone.db.query('set_entries', where: "id = 's-1'")).single;
      expect((set['actual_reps'], set['duration_seconds'], set['distance_m']), (5, null, null));
      expect(await phone.db.query('set_entries'), hasLength(3));
      expect(await phone.db.query('user_profile'),
          [{'id': 1, 'height_cm': 180.5, 'weight_kg': 80.0, 'updated_at': created}]);
      expect(await phone.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

      // Merged in again, it adds no second measurement: the id comes from
      // the backup's date.
      await phone.backup.merge(await phone.backup.inspect(bytes));
      expect(await phone.db.query('body_measurements'), hasLength(1));
    });

    test('a v5 backup without a weight, or with one no measurement takes, adds none', () async {
      final old = await _Phone.open('old', prefs: _portable);
      await _fill(old);
      final entries = _entries(await _bytes(await old.backup.createBackup()));
      for (final weight in [null, 1200.0]) {
        final bytes = await _rewrite(
            old.docs,
            asV5(entries, change: (tables) {
              final profile = tables['user_profile']! as Map<String, Object?>;
              final at = (profile['columns'] as List).indexOf('weight_kg');
              ((profile['rows'] as List).single as List)[at] = weight;
            }),
            manifest: (m) => m..['schema_version'] = 5);
        final phone = await _Phone.open('new-$weight');
        await phone.backup.restore(await phone.backup.inspect(bytes));
        expect(await phone.db.query('body_measurements'), isEmpty, reason: '$weight');
        expect((await phone.db.query('user_profile')).single['weight_kg'], weight);
      }
    });

    test("a v5 backup restored puts this phone's load counts back to one per dumbbell",
        () async {
      final old = await _Phone.open('old', prefs: _portable);
      await _fill(old);
      final bytes = await _rewrite(old.docs, asV5(_entries(await _bytes(await old.backup.createBackup()))),
          manifest: (m) => m..['schema_version'] = 5);
      final phone = await _Phone.open('new');
      await phone.db.update('exercises', {'load_count': 2, 'unit_override': 'lb'},
          where: "id IN ('seed-bench-press', 'fedb-Dumbbell_Lunges')");
      await phone.backup.restore(await phone.backup.inspect(bytes));
      for (final r in await phone.db.query('exercises',
          where: "id IN ('seed-bench-press', 'fedb-Dumbbell_Lunges', 'mine')")) {
        expect((r['load_count'], r['unit_override']), (1, null),
            reason: "${r['id']}: what a v5 phone had (replace, not merge)");
      }
      // Merged instead, this phone's own setting stays: the backup had none.
      await phone.db.update('exercises', {'load_count': 2}, where: "id = 'seed-bench-press'");
      await phone.backup.merge(await phone.backup.inspect(bytes));
      expect((await phone.db.query('exercises', where: "id = 'seed-bench-press'")).single['load_count'],
          2);
    });

    test("library rows keep the library's tracking and muscles; the lifter's load count travels",
        () async {
      final phone = await _Phone.open('a', prefs: _portable);
      await _fill(phone);
      final bytes = await _bytes(await phone.backup.createBackup());
      // As if a newer library arrived, and the lifter changed their mind.
      await phone.db.update('exercises', {
        'tracking': 'duration', 'primary_muscles': '["abdominals"]', 'load_count': 1,
        'unit_override': null,
      }, where: "id = 'seed-bench-press'");
      await phone.backup.restore(await phone.backup.inspect(bytes));
      final bench = (await phone.db.query('exercises', where: "id = 'seed-bench-press'")).single;
      expect((bench['tracking'], bench['primary_muscles']), ('duration', '["abdominals"]'));
      expect((bench['load_count'], bench['unit_override']), (2, 'lb'));
      final mine = (await phone.db.query('exercises', where: "id = 'mine'")).single;
      expect((mine['tracking'], mine['bodyweight_factor'], mine['secondary_muscles']),
          ('bodyweight', 0.65, '["triceps"]'), reason: 'a custom exercise is the lifter\'s');
      expect([for (final r in await phone.db.query('body_measurements', orderBy: 'measured_at')) r['id']],
          ['bm1', 'bm2']);
    });
  });
}
