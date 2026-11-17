import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../db/schema.dart';
import '../../db/sync_triggers.dart';
import 'backup_format.dart';
import 'backup_section.dart';

/// Whether a table travels in a backup.
class TableBackupPolicy {
  /// Every row, with every column but [deviceLocalColumns].
  const TableBackupPolicy.included({this.deviceLocalColumns = const {}}) : reason = null;

  /// Left out: never written, and left as it is on restore.
  const TableBackupPolicy.excluded(String this.reason) : deviceLocalColumns = const {};

  /// Why an excluded table stays behind.
  final String? reason;

  /// Columns that describe this phone rather than the lifter's data (the
  /// cloud merge's `workout_sessions.device_id`, the writer of a workout in
  /// progress). They are left out, and a restored row gets their default.
  final Set<String> deviceLocalColumns;

  bool get isIncluded => reason == null;
}

/// Rewrites rows from an older schema before they are restored: [tables]
/// maps each table to its rows, keyed by column (every table of this
/// schema that travels is there, empty if the backup's schema lacked it).
/// [createdAt] is when the backup was made. Registered under the schema
/// version it brings the rows to (`DatabaseBackupSection.upgrades`).
typedef BackupRowUpgrade = void Function(
    Map<String, List<Map<String, Object?>>> tables, DateTime createdAt);

/// The database in a backup: every table the registry (`schema.dart`) has,
/// by its policy in [BackupTables].
///
/// `database.json`: `{"schema_version": 6, "tables": {"workout_sessions":
/// {"columns": ["id", "date", ...], "rows": [["…", 1767636000000, ...]]}}}`,
/// rows in insertion (rowid) order. The rows are the raw column values, so
/// the format follows the registry and needs no per-table code.
///
/// **Exercises** are special: library rows (`is_custom = 0`) belong to the
/// bundled library, which this phone already has, possibly newer. A
/// restore adds library rows the phone lacks and copies the lifter's
/// columns (notes, photo, single side, hidden, weight step: everything but
/// [BackupTables.libraryColumns]) onto the rest; library rows the backup
/// doesn't have lose their notes, photo, hiding and step. Custom exercises
/// are replaced like any other table.
///
/// **Restore** (one transaction): children are emptied before parents
/// (the registry's reverse order), then rows are inserted parents first.
/// Before that, [prepare] checks every column, type and link between rows,
/// and the rules Dart holds for every install ([Schema.dartChecks]), so a
/// damaged backup is refused before anything changes; a row the database
/// still rejects rolls the whole restore back.
///
/// **Merge** (logging.md §12.3, one transaction): rows are added by id,
/// parents first, and a row this phone already has (by id, or by another
/// unique key such as an import key) is left as the phone has it. A
/// workout or routine the phone keeps keeps its own sets or items too: the
/// backup's are left out with it ([BackupTables.containers]). A library
/// exercise only gets the lifter's columns the phone has never set. The
/// backup's unfinished workout is left out when the phone has one open.
class DatabaseBackupSection implements BackupSection {
  DatabaseBackupSection(this._db,
      {Map<String, TableBackupPolicy>? policies, Map<int, BackupRowUpgrade>? upgrades})
      : _policies = policies ?? BackupTables.policies,
        _upgrades = upgrades ?? DatabaseBackupSection.upgrades;

  final Database _db;
  final Map<String, TableBackupPolicy> _policies;
  final Map<int, BackupRowUpgrade> _upgrades;

  static const entry = 'database.json';

  /// Rows written at an older schema, brought up to date version by
  /// version (v5 is the first schema with backups): a version whose
  /// migration changes or adds rows does the same to a backup's here.
  static const upgrades = <int, BackupRowUpgrade>{6: _toV6, 7: _toV7};

  /// v7's backfills (`SyncTriggers.backfills`) on an older backup's rows:
  /// each row gets the version the migration gives it, so a restore onto a
  /// phone that backs up uploads it and an edit made since on another phone
  /// still wins. Where the migration uses the upgrade time, the backup's
  /// own time stands in, as for v6's weight. A library exercise nobody
  /// changed stays at 0.
  static void _toV7(Map<String, List<Map<String, Object?>>> tables, DateTime createdAt) {
    final made = math.max(1, createdAt.millisecondsSinceEpoch);
    int latest(Iterable<Object?> times) => times.whereType<int>().fold(1, math.max);
    void stamp(String table, int Function(Map<String, Object?> row) at) {
      for (final r in tables[table] ?? const <Map<String, Object?>>[]) {
        r[Schema.syncedColumn] = at(r);
      }
    }

    stamp('exercises', (r) {
      final touched = r['is_custom'] == 1 ||
          r['is_unilateral'] == 1 ||
          ['notes', 'weaker_side', 'archived_at', 'weight_step_kg', 'unit_override']
              .any((c) => r[c] != null);
      return touched ? made : 0;
    });
    stamp('programs', (r) => latest([r['started_at'], r['archived_at']]));
    stamp('routines', (r) => latest([r['created_at']]));
    stamp('workout_sessions', (r) => latest([r['date'], r['finished_at'], r['deleted_at']]));
    final started = {for (final w in tables['workout_sessions'] ?? const []) w['id']: w['date']};
    stamp('set_entries', (r) => latest([r['logged_at'] ?? started[r['session_id']]]));
    for (final table in ['goals', 'body_measurements', 'user_profile']) {
      stamp(table, (_) => made);
    }
  }

  /// v6's migration on a v5 backup's rows: every exercise gets the
  /// lifter's two new columns as `ADD COLUMN` gave them (one load per
  /// dumbbell, no unit of its own), so a restore sets them on this phone's
  /// library rows rather than keeping this phone's; then the data step
  /// (`DatabaseHelper.dataSteps`): a blank name or negative duration from a
  /// v1-origin phone is repaired, and the profile's body weight becomes a
  /// weight measurement dated when the backup was made. Its id is derived
  /// from that date, so merging the same backup twice adds it once.
  static void _toV6(Map<String, List<Map<String, Object?>>> tables, DateTime createdAt) {
    for (final r in tables['exercises'] ?? const <Map<String, Object?>>[]) {
      r.putIfAbsent('load_count', () => 1);
      r.putIfAbsent('unit_override', () => null);
    }
    for (final c in Schema.dartChecks) {
      for (final r in tables[c.table] ?? const <Map<String, Object?>>[]) {
        if (r.containsKey(c.column) && !c.holds(r[c.column])) r[c.column] = c.repairValue;
      }
    }
    final measurements = tables['body_measurements'];
    final weight = tables['user_profile']?.firstOrNull?['weight_kg'];
    // body_measurements' CHECK (value > 0 AND value < 1000); the profile
    // allows more, and one refused row would fail the whole restore.
    if (measurements == null || weight is! num || weight <= 0 || weight >= 1000) return;
    final ms = createdAt.millisecondsSinceEpoch;
    measurements.add({
      'id': const Uuid().v5(Namespace.url.value, 'workout-tracker:backup-profile-weight:$ms'),
      'measured_at': ms,
      'kind': 'weight',
      'value': weight.toDouble(),
      'note': null,
    });
  }

  /// Rows per insert batch.
  static const _chunk = 500;

  @override
  String get id => 'database';
  @override
  String get label => 'Workouts and routines';
  @override
  int get version => 1;
  @override
  bool get isRequired => true;

  /// The registry's tables that travel, in creation (parent-first) order.
  List<TableDef> get _included => [
        for (final t in Schema.tables)
          if (_policies[t.name]?.isIncluded ?? false) t,
      ];

  /// The columns of [t] that travel at [version].
  List<ColumnDef> _columns(TableDef t, int version) {
    final local = _policies[t.name]!.deviceLocalColumns;
    return [for (final c in t.columnsAt(version)) if (!local.contains(c.name)) c];
  }

  @override
  Future<List<BackupCount>> export(BackupWriter out) async {
    // One transaction, so a workout saved meanwhile is in the backup whole
    // or not at all.
    final tables = await _db.transaction((txn) async => {
          for (final t in _included)
            t.name: await _readTable(txn, t),
        });
    out.addJson(entry, {'schema_version': Schema.version, 'tables': tables});
    return _count((table, [where]) {
      final rows = tables[table]?['rows'] as List<List<Object?>>? ?? const [];
      if (where == null) return rows.length;
      final columns = tables[table]!['columns'] as List<String>;
      return rows.where((row) => where({for (final (i, c) in columns.indexed) c: row[i]})).length;
    });
  }

  Future<Map<String, Object>> _readTable(DatabaseExecutor txn, TableDef t) async {
    final columns = [for (final c in _columns(t, Schema.version)) c.name];
    final rows = await txn.query(t.name, columns: columns, orderBy: 'rowid');
    return {
      'columns': columns,
      'rows': [
        for (final r in rows)
          [
            for (final c in columns) _jsonValue(t.name, c, r[c]),
          ],
      ],
    };
  }

  static Object? _jsonValue(String table, String column, Object? v) {
    if (v == null || v is num || v is String) return v;
    // No BLOB column exists; one added later needs an encoding here.
    throw StateError('$table.$column holds a ${v.runtimeType}, which backups can\'t store');
  }

  @override
  Future<List<BackupCount>> currentCounts() async {
    Future<int> count(String sql) async => Sqflite.firstIntValue(await _db.rawQuery(sql))!;
    return [
      BackupCount('workouts', 'Workouts',
          await count('SELECT COUNT(*) FROM workout_sessions '
              'WHERE finished_at IS NOT NULL AND deleted_at IS NULL')),
      BackupCount('deleted', 'In Recently deleted',
          await count('SELECT COUNT(*) FROM workout_sessions WHERE deleted_at IS NOT NULL')),
      // Not a row of the preview: its warning says it instead.
      BackupCount('in_progress', 'Workout in progress',
          await count('SELECT COUNT(*) FROM workout_sessions '
              'WHERE finished_at IS NULL AND deleted_at IS NULL'),
          shown: false),
      BackupCount('sets', 'Sets', await count('SELECT COUNT(*) FROM set_entries')),
      BackupCount('routines', 'Routines', await count('SELECT COUNT(*) FROM routines')),
      BackupCount('custom_exercises', 'Custom exercises',
          await count('SELECT COUNT(*) FROM exercises WHERE is_custom = 1')),
      BackupCount('goals', 'Goals', await count('SELECT COUNT(*) FROM goals')),
      BackupCount('measurements', 'Body measurements',
          await count('SELECT COUNT(*) FROM body_measurements')),
    ];
  }

  /// The same figures as [currentCounts], from a backup's rows: [count]
  /// gives a table's rows, or those that pass `where`.
  static List<BackupCount> _count(
      int Function(String table, [bool Function(Map<String, Object?> row)? where]) count) {
    return [
      BackupCount('workouts', 'Workouts',
          count('workout_sessions', (r) => r['finished_at'] != null && r['deleted_at'] == null)),
      BackupCount('deleted', 'In Recently deleted',
          count('workout_sessions', (r) => r['deleted_at'] != null)),
      BackupCount('in_progress', 'Workout in progress',
          count('workout_sessions', (r) => r['finished_at'] == null && r['deleted_at'] == null),
          shown: false),
      BackupCount('sets', 'Sets', count('set_entries')),
      BackupCount('routines', 'Routines', count('routines')),
      BackupCount('custom_exercises', 'Custom exercises',
          count('exercises', (r) => r['is_custom'] == 1)),
      BackupCount('goals', 'Goals', count('goals')),
      BackupCount('measurements', 'Body measurements', count('body_measurements')),
    ];
  }

  /// [_count] over rows keyed by column.
  static List<BackupCount> _countRows(Map<String, List<Map<String, Object?>>> tables) =>
      _count((table, [where]) => (tables[table] ?? const []).where(where ?? (_) => true).length);

  @override
  Future<PreparedSection> prepare(BackupReader backup, {required int version}) async {
    final from = backup.schemaVersion;
    final json = backup.json(entry);
    if (json is! Map<String, Object?> || json['tables'] is! Map<String, Object?>) {
      throw const BackupDamagedException('database: no tables');
    }
    if (json['schema_version'] != from) {
      throw BackupDamagedException('database: schema ${json['schema_version']} vs $from');
    }
    final tables = _parse(json['tables'] as Map<String, Object?>, from);
    final created = backup.manifest['created_at_ms'];
    final createdAt = DateTime.fromMillisecondsSinceEpoch(created is int ? created : 0);
    for (var v = from + 1; v <= Schema.version; v++) {
      _upgrades[v]?.call(tables, createdAt);
    }
    final library = {
      for (final r in await _db.query('exercises', columns: ['id'], where: 'is_custom = 0'))
        r['id'] as String,
    };
    _checkLinks(tables, library);
    return PreparedSection(_countRows(tables), () => _restore(tables),
        merge: () => _merge(tables), removes: await _replaceRemoves(tables));
  }

  /// What a restore of [tables] takes off this phone for good: finished
  /// workouts (not in Recently deleted) the backup has under neither their
  /// id nor their import key (the key a merge matches by, so a Strong import
  /// both hold under different ids isn't counted), and routines by id.
  Future<List<BackupCount>> _replaceRemoves(Map<String, List<Map<String, Object?>>> tables) async {
    String? key(Map<String, Object?> r) =>
        r['import_key'] == null ? null : '${r['import_source']}\u0000${r['import_key']}';
    final backup = tables['workout_sessions']!;
    final ids = {for (final r in backup) r['id']};
    final keys = {for (final r in backup) ?key(r)};
    final workouts = await _db.query('workout_sessions',
        columns: ['id', 'import_source', 'import_key'],
        where: 'finished_at IS NOT NULL AND deleted_at IS NULL');
    final routines = {for (final r in tables['routines']!) r['id']};
    return [
      BackupCount('workouts', 'Workouts',
          workouts.where((r) => !ids.contains(r['id']) && !keys.contains(key(r))).length),
      BackupCount('routines', 'Routines', [
        for (final r in await _db.query('routines', columns: ['id']))
          if (!routines.contains(r['id'])) r,
      ].length),
    ];
  }

  /// The backup's rows by table, every value checked against the registry:
  /// known tables and columns, the right types, nothing missing that the
  /// backup's schema had.
  Map<String, List<Map<String, Object?>>> _parse(Map<String, Object?> json, int from) {
    final registry = {for (final t in Schema.tables) t.name: t};
    final result = <String, List<Map<String, Object?>>>{};
    for (final MapEntry(key: name, value: table) in json.entries) {
      final def = registry[name];
      if (def == null) throw BackupDamagedException('database: unknown table $name');
      if (!(_policies[name]?.isIncluded ?? false)) continue;
      if (table is! Map<String, Object?> || table['columns'] is! List || table['rows'] is! List) {
        throw BackupDamagedException('database: $name is malformed');
      }
      final known = {for (final c in _columns(def, Schema.version)) c.name: c};
      final columns = <ColumnDef>[];
      for (final c in table['columns'] as List) {
        final col = known[c];
        if (col == null) throw BackupDamagedException('database: unknown column $name.$c');
        columns.add(col);
      }
      final present = {for (final c in columns) c.name};
      if (present.length != columns.length) {
        throw BackupDamagedException('database: $name lists a column twice');
      }
      for (final c in _columns(def, from)) {
        if (!present.contains(c.name)) {
          throw BackupDamagedException('database: $name.${c.name} is missing');
        }
      }
      final rows = <Map<String, Object?>>[];
      for (final r in table['rows'] as List) {
        if (r is! List || r.length != columns.length) {
          throw BackupDamagedException('database: a row of $name is malformed');
        }
        final row = <String, Object?>{};
        for (final (i, c) in columns.indexed) {
          row[c.name] = _checked(name, c, r[i]);
        }
        rows.add(row);
      }
      result[name] = rows;
    }
    for (final t in _included) {
      if (t.since <= from && !result.containsKey(t.name)) {
        throw BackupDamagedException('database: table ${t.name} is missing');
      }
      result.putIfAbsent(t.name, () => []);
    }
    return result;
  }

  /// [v] if it has the column's type. NOT NULL, CHECKs and links are the
  /// database's and [_checkLinks]'s to judge.
  static Object? _checked(String table, ColumnDef c, Object? v) {
    if (v == null) return null;
    final type = c.sql.split(' ').first;
    final ok = switch (type) {
      'TEXT' => v is String,
      'INTEGER' => v is int,
      'REAL' => v is num,
      _ => v is num || v is String,
    };
    if (!ok) throw BackupDamagedException('database: $table.${c.name} has a ${v.runtimeType}');
    return type == 'REAL' ? (v as num).toDouble() : v;
  }

  static final _references = RegExp(r'REFERENCES (\w+)\((\w+)\)');

  /// Every id is unique within its table, and every link (`REFERENCES` in
  /// the registry) points at a row of the backup, or at a library exercise
  /// this phone has. A backup that fails is damaged: refused before the
  /// safety copy, with the row named.
  void _checkLinks(Map<String, List<Map<String, Object?>>> tables, Set<String> library) {
    // What a fresh install's CHECKs refuse, a v1-origin phone refuses here.
    for (final t in _included) {
      for (final r in tables[t.name]!) {
        if (Schema.violation(t.name, r) case final c?) {
          throw BackupRestoreFailedException('${c.column} breaks ${c.check}',
              table: t.name, rowId: r['id'] == null ? null : '${r['id']}');
        }
      }
    }
    final ids = <String, Set<Object?>>{};
    for (final t in _included) {
      if (!t.columns.any((c) => c.name == 'id')) continue;
      final seen = <Object?>{};
      for (final r in tables[t.name]!) {
        if (!seen.add(r['id'])) {
          throw BackupRestoreFailedException('duplicate id', table: t.name, rowId: '${r['id']}');
        }
      }
      ids[t.name] = seen;
    }
    // Library rows stay; the phone's custom exercises are replaced.
    ids['exercises'] = {...ids['exercises'] ?? const {}, ...library};
    for (final r in tables['exercises']!) {
      if (r['is_custom'] == 1 && library.contains(r['id'])) {
        throw BackupRestoreFailedException('a custom exercise has a library id',
            table: 'exercises', rowId: '${r['id']}');
      }
    }
    for (final t in _included) {
      for (final c in _columns(t, Schema.version)) {
        final m = _references.firstMatch(c.sql);
        if (m == null || !(_policies[m.group(1)]?.isIncluded ?? false)) continue;
        final targets = m.group(2) == 'id' ? ids[m.group(1)] : null;
        if (targets == null) continue;
        for (final r in tables[t.name]!) {
          final v = r[c.name];
          if (v != null && !targets.contains(v)) {
            throw BackupRestoreFailedException('${c.name} $v has no ${m.group(1)} row',
                table: t.name, rowId: r['id'] == null ? null : '${r['id']}');
          }
        }
      }
    }
  }

  /// Adds the backup's rows this phone lacks (see the class comment) and
  /// returns what was added.
  Future<List<BackupCount>> _merge(Map<String, List<Map<String, Object?>>> tables) async {
    final exercises = Schema.tables.firstWhere((t) => t.name == 'exercises');
    // The lifter's nullable columns on a library row: set where the phone
    // has nothing.
    final lifterColumns = [
      for (final c in _columns(exercises, Schema.version))
        if (!BackupTables.libraryColumns.contains(c.name) && !c.sql.contains('NOT NULL')) c.name,
    ];
    final added = <String, List<Map<String, Object?>>>{};
    // With the sync triggers off (critic E10): the rows keep the versions
    // they had, and the restore records no change of its own. The sync
    // engine's after-restore step then queues everything for a merge with
    // the account by the usual rules.
    await _db.transaction((txn) => SyncTracking.untracked(txn, () async {
      // Per table: ids on the phone once the table is done, and the
      // backup's ids that were left out (the phone's row kept, or one
      // whose link went nowhere).
      final present = <String, Set<Object?>>{};
      final left = <String, Set<Object?>>{};
      final open = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM workout_sessions '
              'WHERE finished_at IS NULL AND deleted_at IS NULL'))! >
          0;
      for (final t in _included) {
        final hasId = t.columns.any((c) => c.name == 'id');
        final existing = <Object?>{
          if (hasId) for (final r in await txn.query(t.name, columns: ['id'])) r['id'],
        };
        final links = [
          for (final c in _columns(t, Schema.version))
            if (_references.firstMatch(c.sql) case final m?
                when _policies[m.group(1)]?.isIncluded ?? false)
              (
                column: c.name,
                parent: m.group(1)!,
                owned: BackupTables.containers.contains(m.group(1)) &&
                    c.sql.contains('ON DELETE CASCADE'),
              ),
        ];
        final skipped = left[t.name] = {};
        final candidates = <Map<String, Object?>>[];
        final batch = txn.batch();
        for (final r in tables[t.name]!) {
          final id = r['id'];
          final keep = hasId && existing.contains(id);
          final orphan = links.any((l) {
            final v = r[l.column];
            if (v == null) return false;
            if (l.owned && (left[l.parent]?.contains(v) ?? false)) return true;
            return !(present[l.parent]?.contains(v) ?? true);
          });
          final openWorkout = t.name == 'workout_sessions' &&
              open &&
              r['finished_at'] == null &&
              r['deleted_at'] == null;
          if (t.name == 'exercises' && r['is_custom'] != 1) {
            // A library row: added if the phone lacks it; otherwise only
            // what the lifter never set here.
            if (!keep) batch.insert('exercises', r, conflictAlgorithm: ConflictAlgorithm.ignore);
            final mine = [for (final c in lifterColumns) if (r[c] != null) c];
            if (keep && mine.isNotEmpty) {
              batch.rawUpdate(
                  'UPDATE exercises SET ${mine.map((c) => '$c = COALESCE($c, ?)').join(', ')} '
                  'WHERE id = ?',
                  [for (final c in mine) r[c], id]);
            }
            continue;
          }
          if (keep || orphan || openWorkout) {
            if (hasId) skipped.add(id);
            continue;
          }
          batch.insert(t.name, r, conflictAlgorithm: ConflictAlgorithm.ignore);
          candidates.add(r);
        }
        try {
          await batch.commit(noResult: true);
        } on DatabaseException catch (e) {
          throw BackupRestoreFailedException('$e', table: t.name);
        }
        if (!hasId) continue;
        // A row another unique key turned away (an import key the phone
        // has under another id) isn't there: its children are left out.
        final now = {for (final r in await txn.query(t.name, columns: ['id'])) r['id']};
        added[t.name] = [for (final r in candidates) if (now.contains(r['id'])) r];
        skipped.addAll([for (final r in candidates) if (!now.contains(r['id'])) r['id']]);
        present[t.name] = now;
      }
      final broken = await txn.rawQuery('PRAGMA foreign_key_check');
      if (broken.isNotEmpty) {
        throw BackupRestoreFailedException('foreign key check: ${broken.first}',
            table: '${broken.first['table']}');
      }
    }));
    return [
      for (final c in _countRows(added))
        if (c.key != 'in_progress') c,
    ];
  }

  Future<void> _restore(Map<String, List<Map<String, Object?>>> tables) async {
    final exercises = Schema.tables.firstWhere((t) => t.name == 'exercises');
    final lifterColumns = [
      for (final c in _columns(exercises, Schema.version))
        if (!BackupTables.libraryColumns.contains(c.name)) c,
    ];
    // With the sync triggers off, as for a merge: replacing everything with
    // them on would turn every row removed into a tombstone, and the next
    // sync would delete those workouts from the account (critic E10).
    await _db.transaction((txn) => SyncTracking.untracked(txn, () async {
      for (final t in _included.reversed) {
        if (t.name == 'exercises') {
          await txn.delete('exercises', where: 'is_custom = 1');
          // What the lifter set on library rows, except NOT NULL columns
          // with a library value (single side), which a backup row sets.
          // Their sync version goes with it: a row the backup lacks is back
          // to nobody's change.
          final reset = {
            for (final c in lifterColumns)
              if (!c.sql.contains('NOT NULL')) c.name: null,
            Schema.syncedColumn: 0,
          };
          if (reset.isNotEmpty) await txn.update('exercises', reset);
        } else {
          await txn.delete(t.name);
        }
      }
      for (final t in _included) {
        final rows = tables[t.name]!;
        for (var start = 0; start < rows.length; start += _chunk) {
          final chunk = rows.sublist(start, (start + _chunk).clamp(0, rows.length));
          final batch = txn.batch();
          for (final r in chunk) {
            if (t.name == 'exercises' && r['is_custom'] != 1) {
              // A library row: added if this phone lacks it, then only the
              // lifter's columns copied.
              batch.insert('exercises', r, conflictAlgorithm: ConflictAlgorithm.ignore);
              final mine = {
                for (final c in lifterColumns)
                  if (r.containsKey(c.name)) c.name: r[c.name],
              };
              if (mine.isNotEmpty) {
                batch.update('exercises', mine, where: 'id = ?', whereArgs: [r['id']]);
              }
            } else {
              batch.insert(t.name, r);
            }
          }
          try {
            await batch.commit(noResult: true);
          } on DatabaseException catch (e) {
            throw BackupRestoreFailedException('$e', table: t.name);
          }
        }
      }
      final broken = await txn.rawQuery('PRAGMA foreign_key_check');
      if (broken.isNotEmpty) {
        throw BackupRestoreFailedException('foreign key check: ${broken.first}',
            table: '${broken.first['table']}');
      }
    }));
  }
}

/// What each table of the registry does in a backup. Every registry table
/// is listed (a test checks): a migration that adds a table must decide
/// here whether it travels.
class BackupTables {
  BackupTables._();

  /// Tables whose rows own their children (the rows that point at them
  /// `ON DELETE CASCADE`): when a merge keeps this phone's row, the
  /// backup's children of it are left out too, so a workout never ends up
  /// with two phones' sets mixed.
  static const containers = {'workout_sessions', 'routines'};

  static const policies = <String, TableBackupPolicy>{
    'exercises': TableBackupPolicy.included(),
    'programs': TableBackupPolicy.included(),
    'routines': TableBackupPolicy.included(),
    'routine_exercises': TableBackupPolicy.included(),
    'import_batches': TableBackupPolicy.included(),
    // The writer of a workout in progress names a phone, not the lifter's
    // data: a restored workout is this phone's.
    'workout_sessions': TableBackupPolicy.included(deviceLocalColumns: {'device_id'}),
    'set_entries': TableBackupPolicy.included(),
    'goals': TableBackupPolicy.included(),
    'user_profile': TableBackupPolicy.included(),
    'exercise_aliases': TableBackupPolicy.included(),
    // The lifter's body weight and measurements (logging.md §16).
    'body_measurements': TableBackupPolicy.included(),
    // Check-ins answered for a coach (coach-4): the lifter's history, synced.
    'checkins': TableBackupPolicy.included(),
    // v7's sync bookkeeping describes this install's link to the account.
    // A restore leaves it as it is, and the sync engine's after-restore
    // step queues the restored rows itself.
    'sync_state': TableBackupPolicy.excluded(
        "this install's id, account, clock and pull state (critic E9: the id must never "
        'travel to another phone)'),
    'sync_outbox': TableBackupPolicy.excluded(
        "this install's uploads still to do; a restore queues its own rows"),
    'sync_tombstones': TableBackupPolicy.excluded(
        "this install's deletes, already on their way to the account"),
    'sync_cursors': TableBackupPolicy.excluded("how far this install has pulled"),
    'sync_parked': TableBackupPolicy.excluded("pulled documents waiting on this install"),
  };

  /// Columns of a library exercise that come with the bundled library, not
  /// from the lifter. A restore never copies them onto a library row this
  /// phone has; every other column (notes, photo, single side, hidden,
  /// weight step, and whatever later migrations add) is the lifter's.
  static const libraryColumns = {
    'id',
    'name',
    'muscle_group',
    'equipment_type',
    'instructions',
    'demo_images',
    'level',
    'mechanic',
    'category',
    'is_custom',
    // v6: what the library asset says about it (logging.md §2.4-2.5).
    // `load_count` (per dumbbell) and `unit_override` are the lifter's.
    'tracking',
    'bodyweight_factor',
    'primary_muscles',
    'secondary_muscles',
  };
}
