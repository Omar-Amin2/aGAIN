import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/db/database_helper.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/cloud/cloud_data_eraser.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/firestore_sync_remote.dart';
import 'package:workout_tracker/services/cloud/sync_models.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';

/// Every column the registry knows at any version, with a sample value.
Object? sample(SyncField f, int i) => switch (f.type) {
  SyncFieldType.text => '${f.name}-$i',
  SyncFieldType.integer => 1000 + i,
  SyncFieldType.real => 12.5 + i,
  SyncFieldType.boolean => i.isEven,
  SyncFieldType.json => [1, null, 3 + i],
};

Object? sampleColumn(SyncField f, int i) => switch (f.type) {
  SyncFieldType.boolean => i.isEven ? 1 : 0,
  SyncFieldType.json => '[1,null,${3 + i}]',
  _ => sample(f, i),
};

void main() {
  sqfliteFfiInit();

  group('registry vs the live SQLite schema (critic E8)', () {
    late DatabaseHelper helper;
    late Database db;

    setUp(() async {
      helper = await DatabaseHelper.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      db = helper.db;
    });
    tearDown(() => helper.close());

    Future<Map<String, String>> columns(String table) async => {
      for (final c in await db.rawQuery('PRAGMA table_info($table)')) c['name'] as String: (c['type'] as String).toUpperCase(),
    };

    test('every table is synced or listed as local-only', () async {
      final tables = (await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'"))
          .map((r) => r['name'] as String);
      final childTables = {for (final s in SyncSchema.entities) ?s.children?.table};
      for (final t in tables) {
        expect(
          SyncSchema.forTable(t) != null || childTables.contains(t) || SyncSchema.localOnlyTables.containsKey(t),
          isTrue,
          reason: 'Table $t is neither synced in SyncSchema nor in localOnlyTables',
        );
      }
    });

    test('every column of a synced table is synced, bookkeeping or local-only with a reason', () async {
      for (final spec in SyncSchema.entities) {
        final cols = await columns(spec.table);
        if (cols.isEmpty) continue; // the table arrives in a later migration (checked below)
        for (final c in cols.keys) {
          final known =
              SyncSchema.bookkeepingColumns.contains(c) ||
              spec.fields.any((f) => f.column == c) ||
              spec.localOnly.containsKey(c);
          expect(known, isTrue, reason: '${spec.table}.$c is not in SyncSchema; sync it or mark it local-only');
        }
        final child = spec.children;
        if (child == null) continue;
        for (final c in (await columns(child.table)).keys) {
          final known =
              SyncSchema.bookkeepingColumns.contains(c) ||
              c == child.parentColumn ||
              child.fields.any((f) => f.column == c);
          expect(known, isTrue, reason: '${child.table}.$c is not in SyncSchema');
        }
      }
    });

    test('every field up to this schema version has its column, with a matching type', () async {
      const version = DatabaseHelper.schemaVersion;
      String affinity(SyncFieldType t) => switch (t) {
        SyncFieldType.text || SyncFieldType.json => 'TEXT',
        SyncFieldType.integer || SyncFieldType.boolean => 'INTEGER',
        SyncFieldType.real => 'REAL',
      };
      for (final spec in SyncSchema.entities) {
        final cols = await columns(spec.table);
        final due = spec.fieldsAt(version).toList();
        if (cols.isEmpty) {
          expect(due, isEmpty, reason: '${spec.table} should exist at v$version');
          continue;
        }
        for (final f in due) {
          expect(cols[f.column], affinity(f.type), reason: '${spec.table}.${f.column}');
        }
        final child = spec.children;
        if (child == null) continue;
        final childCols = await columns(child.table);
        for (final f in child.fields.where((f) => f.since <= version)) {
          expect(childCols[f.column], affinity(f.type), reason: '${child.table}.${f.column}');
        }
      }
    });

    test("the app's own rows survive row → document → row (v${DatabaseHelper.schemaVersion} columns)", () async {
      final rows = <SyncEntity, Map<String, Object?>>{
        SyncEntity.exercise: const Exercise(
          id: 'u-1',
          name: 'Cable Fly',
          muscleGroup: 'Chest',
          equipmentType: 'Cable',
          notes: 'slow',
          isUnilateral: true,
          weakerSide: Side.left,
        ).toMap(),
        SyncEntity.routine: Routine(id: 'r1', name: 'Push', createdAt: DateTime(2026, 9, 1)).toMap(),
        SyncEntity.session: WorkoutSession(
          id: 's1',
          date: DateTime(2026, 10, 1, 18),
          durationSeconds: 3600,
          routineId: 'r1',
          finishedAt: DateTime(2026, 10, 1, 19),
        ).toMap(),
        SyncEntity.set: const SetEntry(
          id: 'e1',
          sessionId: 's1',
          exerciseId: 'u-1',
          actualReps: 8,
          actualWeight: 22.5,
          setNumber: 2,
          rpe: 8.5,
          side: Side.right,
        ).toMap(),
        SyncEntity.goal: const Goal(
          id: 'g1',
          type: GoalType.targetOneRepMax,
          targetValue: 140,
          targetExerciseId: 'u-1',
        ).toMap(),
        SyncEntity.profile: const UserProfile(heightCm: 180, weightKg: 82.5).toMap(),
      };
      final item = const RoutineExercise(
        id: 'i1',
        routineId: 'r1',
        exerciseId: 'u-1',
        targetSets: 3,
        targetReps: 10,
        targetWeight: 20,
        orderInRoutine: 0,
        restSeconds: 75,
      ).toMap();

      for (final MapEntry(key: entity, value: row) in rows.entries) {
        final spec = SyncSchema.of(entity);
        await db.insert(spec.table, row);
        if (entity == SyncEntity.routine) await db.insert('routine_exercises', item);
        final stored = (await db.query(spec.table, where: 'id = ?', whereArgs: [row['id']])).single;
        final children = entity == SyncEntity.routine ? await db.query('routine_exercises') : null;

        final fields = SyncCodec.rowToFields(spec, stored, childRows: children);
        final pulled = _throughFirestore(spec, row['id'].toString(), fields);
        final back = SyncCodec.fieldsToRow(spec, pulled);
        for (final f in spec.fieldsAt(DatabaseHelper.schemaVersion)) {
          expect(back[f.column], stored[f.column], reason: '${spec.table}.${f.column}');
        }
        if (entity == SyncEntity.routine) {
          final backItems = SyncCodec.fieldsToChildRows(spec, 'r1', pulled)!;
          expect(backItems.single, children!.single, reason: 'routine item kept its id and every column');
        }
      }
    });
  });

  group('round trip at every version (critic E8)', () {
    test('every field of every entity, including later migrations', () {
      for (final spec in SyncSchema.entities) {
        final row = <String, Object?>{
          for (final (i, f) in spec.fields.indexed) f.column: sampleColumn(f, i),
        };
        final child = spec.children;
        final childRows = child == null
            ? null
            : [
                for (final n in [0, 1])
                  {
                    'id': 'item-$n',
                    child.parentColumn: 'p1',
                    for (final (i, f) in child.fields.indexed)
                      f.column: f.name == child.orderField ? n : sampleColumn(f, i + n),
                  },
              ];
        final fields = SyncCodec.rowToFields(spec, row, childRows: childRows);
        final pulled = _throughFirestore(spec, 'p1', fields);
        expect(SyncCodec.fieldsToRow(spec, pulled), row, reason: spec.table);
        if (child != null) {
          expect(SyncCodec.fieldsToChildRows(spec, 'p1', pulled), childRows, reason: child.table);
        }
      }
    });

    test('a document from an older app version never clears a column it lacks', () {
      final spec = SyncSchema.of(SyncEntity.set);
      final row = SyncCodec.fieldsToRow(spec, SyncCodec.fromRemote(spec, {'reps': 5, 'weightKg': 100}));
      expect(row, {'actual_reps': 5, 'actual_weight': 100.0});
    });

    test('values of the wrong type are dropped, never stored', () {
      final spec = SyncSchema.of(SyncEntity.set);
      final clean = SyncCodec.fromRemote(spec, {
        'reps': '5',
        'weightKg': 100,
        'rpe': double.nan,
        'setNumber': 2.0,
        'side': 7,
        'stranger': true,
      });
      expect(clean, {'weightKg': 100.0, 'setNumber': 2});
    });
  });

  group('registry rules', () {
    test("the triggers' UPDATE OF lists cover every synced column (E8's missing set_type etc.)", () {
      expect(
        SyncSchema.of(SyncEntity.set).trackedColumns(6),
        containsAll(['actual_reps', 'actual_weight', 'rpe', 'set_number', 'side', 'set_type', 'exercise_id',
            'duration_seconds', 'distance_m', 'superset_group', 'effort', 'logged_at']),
      );
      expect(
        SyncSchema.of(SyncEntity.routine).trackedChildColumns(6),
        containsAll(['routine_id', 'target_reps_max', 'target_rpe', 'progression', 'warmup_sets',
            'set_rest_seconds', 'next_rest_seconds', 'superset_group', 'set_plan', 'training_max_kg',
            'target_duration_seconds', 'target_distance_m']),
      );
      // logging.md §2 types: superset groups are numbers; timed and cardio
      // targets come with P8's rebuild of routine_exercises.
      final item = {for (final f in SyncSchema.of(SyncEntity.routine).children!.fields) f.column: f};
      expect(item['superset_group']!.type, SyncFieldType.integer);
      expect(item['target_duration_seconds']!.type, SyncFieldType.integer);
      expect(item['target_distance_m']!.type, SyncFieldType.real);
      expect(item['target_duration_seconds']!.since, 6);
      expect(SyncSchema.of(SyncEntity.set).fields.firstWhere((f) => f.column == 'superset_group').type, SyncFieldType.integer);
      expect(SyncSchema.of(SyncEntity.routine).trackedColumns(4), containsAll(['position', 'program_id', 'program_day']));
      expect(SyncSchema.of(SyncEntity.session).trackedColumns(3), isNot(contains('device_id')));
      expect(SyncSchema.of(SyncEntity.session).trackedColumns(7), contains('device_id'));
      expect(SyncSchema.of(SyncEntity.session).trackedColumns(7), isNot(contains('last_active_at')));
    });

    test("v5 (p6-data's import, notes, supersets, folders) is placed", () {
      // The import helpers stay on the phone that imported.
      expect(SyncSchema.localOnlyTables.keys, containsAll(['import_batches', 'exercise_aliases']));
      final session = SyncSchema.of(SyncEntity.session);
      expect(session.trackedColumns(5), containsAll(['import_source', 'import_key', 'notes']));
      // It points at a local-only row, so another phone's foreign key would
      // refuse the workout.
      expect(session.trackedColumns(7), isNot(contains('import_batch')));
      expect(session.localOnly, contains('import_batch'));
      final row = {'id': 's', 'date': 1, 'import_source': 'strong', 'import_key': 'k', 'import_batch': 'b'};
      final fields = SyncCodec.rowToFields(session, row);
      expect(fields, {'date': 1, 'importSource': 'strong', 'importKey': 'k'});
      expect(SyncCodec.fieldsToRow(session, {...fields, 'importBatch': 'b'}), isNot(contains('import_batch')),
          reason: "a newer app's field never reaches the column");
      expect(SyncSchema.of(SyncEntity.routine).trackedColumns(5), contains('folder'));
      expect(SyncSchema.of(SyncEntity.routine).trackedChildColumns(5), contains('superset_group'));
      expect(SyncSchema.of(SyncEntity.set).trackedColumns(5), contains('superset_group'));
      // Recently deleted is a synced field; deleting for good is a tombstone.
      final deletedAt = session.field('deletedAt')!;
      expect((deletedAt.column, deletedAt.sticky), ('deleted_at', false));
    });

    test('v6 (P8 data) is placed: body measurements stay on the phone until P9', () {
      expect(SyncSchema.localOnlyTables, contains('body_measurements'));
      expect(SyncSchema.forTable('body_measurements'), isNull);
      final exercise = SyncSchema.of(SyncEntity.exercise);
      expect(exercise.trackedColumns(6), containsAll(['tracking', 'bodyweight_factor', 'load_count',
          'primary_muscles', 'secondary_muscles', 'unit_override']));
      expect(exercise.trackedColumns(5), isNot(contains('tracking')));
    });

    test('programs are an entity, pulled before the routines that point at them', () {
      final order = SyncSchema.entities.map((s) => s.entity).toList();
      expect(order, contains(SyncEntity.program));
      for (final spec in SyncSchema.entities) {
        for (final f in [...spec.refFields, ...?spec.children?.fields.where((f) => f.ref != null)]) {
          expect(
            order.indexOf(f.ref!.target),
            lessThan(order.indexOf(spec.entity)),
            reason: '${spec.entity.key}.${f.name} points at ${f.ref!.target.key}, which must be pulled first',
          );
        }
      }
    });

    test('child references are exercises with placeholders (the engine relies on it)', () {
      for (final spec in SyncSchema.entities) {
        for (final f in spec.children?.fields ?? const <SyncField>[]) {
          if (f.ref == null) continue;
          expect(f.ref!.whenMissing, MissingParent.placeholder);
          expect(f.ref!.whenDeleted, DeletedParent.placeholder);
        }
      }
    });

    test('only the profile needs the body-data consent, and it lives in meta/profile', () {
      final body = SyncSchema.entities.where((s) => s.bodyData).toList();
      expect(body.map((s) => s.entity), [SyncEntity.profile]);
      expect(SyncSchema.forDoc('meta', 'profile')?.entity, SyncEntity.profile);
      expect(SyncSchema.forDoc('meta', 'device_abc'), isNull);
      expect(SyncSchema.forDoc('meta', 'settings'), isNull);
      expect(SyncSchema.forDoc('sets', 'x')?.entity, SyncEntity.set);
    });

    test('collections match firestore.rules, the fake and the account eraser', () {
      final rules = File('firestore.rules').readAsStringSync();
      final match = RegExp(
        r'function syncedCollection\(collection\) \{\s*return collection in\s*\[([^\]]*)\]',
      ).firstMatch(rules)!;
      final allowed = RegExp(r"'([a-z_]+)'").allMatches(match.group(1)!).map((m) => m.group(1)).toSet();
      expect(allowed, containsAll(SyncSchema.collections));
      expect(FakeSyncRemote.syncedCollections.toSet(), allowed);
      expect(FirestoreDataEraser.collections.toSet(), allowed);
    });

    test('documents stay inside the rules: at most 64 fields with bookkeeping', () {
      for (final spec in SyncSchema.entities) {
        final docFields = spec.fields.length + (spec.children == null ? 0 : 1) + spec.copiedFields.length;
        expect(docFields + FirestoreSyncFormat.bookkeeping.length, lessThanOrEqualTo(64), reason: spec.table);
      }
    });
  });
}

/// What a pulled copy of [fields] looks like after a push and a pull through
/// the Firestore format (Firestore keeps doubles and ints apart, and drops
/// nothing it was given).
Map<String, Object?> _throughFirestore(SyncEntitySpec spec, String id, Map<String, Object?> fields) {
  final write = RemoteWrite.put(collection: spec.collection, id: id, fields: fields, updatedAt: 5, deviceId: 'd');
  final stored = {
    ...FirestoreSyncFormat.documentData(write, 'server-time'),
    'serverUpdatedAt': FirestoreSyncFormat.timestamp(1000),
  };
  final doc = FirestoreSyncFormat.docFrom(spec.collection, id, stored)!;
  return SyncCodec.fromRemote(spec, doc.data);
}
