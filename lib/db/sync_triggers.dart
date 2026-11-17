import 'package:sqflite/sqflite.dart';

import '../services/cloud/sync_schema.dart';

/// The v7 change-tracking triggers, generated from the sync registry
/// (`SyncSchema`, critic E8), so no write path can be forgotten: the
/// repositories, cascades, the importer and any later code are all covered
/// (money.md §3.4).
///
/// For every synced table:
/// - **insert and update** stamp the row's `updated_at` with the hybrid
///   clock, guest or not, and queue it in `sync_outbox` while an account is
///   attached. The stamp is `HybridClock.stamp` in SQL:
///   `MAX(MAX(MIN(hlc + 1, NOW + 43200000), NOW), OLD.updated_at + 1)`
///   (0 for an insert), and `sync_state.hlc` rises to it;
/// - **update** fires only `AFTER UPDATE OF` the synced columns
///   ([SyncEntitySpec.trackedColumns]), and only when one of them really
///   changed (`OLD.x IS NOT NEW.x`): a heartbeat such as `last_active_at`
///   stamps nothing, the triggers' own `SET updated_at` never fires them
///   again, and a save that changes nothing (a routine opened and saved
///   as it was) makes no new version that could beat another phone's real
///   edit;
/// - **delete** always records a tombstone (stamped the same way, past the
///   version it deletes), so a delete made while signed out isn't undone at
///   the next sign-in, and queues it while attached. Foreign-key cascades
///   fire the children's triggers, so a deleted workout's sets get theirs.
///
/// Special cases:
/// - an exercise insert is tracked only `WHEN NEW.is_custom = 1`: the
///   bundled library (866 rows) is never queued;
/// - routine items (`routine_exercises`) are part of their routine's
///   document: each of their writes stamps and queues the routine;
/// - a single-row table (the profile) has no delete trigger: its document
///   is never tombstoned, so it can always be written again.
///
/// Everything is off while `sync_state.applying_remote` is 1: the sync
/// engine's own writes (`SqliteSyncStore`), a restore, "Erase all data",
/// the library refresh and the demo seeder run that way ([SyncTracking]).
///
/// Only SQL that Android 5's SQLite runs: no UPSERT, window functions or
/// JSON1 (the migration test checks every statement).
///
/// A later version that syncs a new column drops and recreates the triggers
/// in its migration ([drop], then [create] at that version); the parity test
/// fails otherwise, because a fresh install's triggers list the column.
class SyncTriggers {
  SyncTriggers._();

  /// The device time in epoch milliseconds (money.md §3.4's `NOW`).
  static const nowSql = "CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)";

  /// `HybridClock.ceiling` in milliseconds: a local tick never runs further
  /// ahead of the device clock (a test checks they agree).
  static const ceilingMs = 43200000;

  /// True while the app's writes are tracked.
  static const tracking = '(SELECT applying_remote FROM sync_state WHERE id = 1) = 0';

  /// True while an account is attached (the outbox fills only then).
  static const _attached = '(SELECT owner_uid FROM sync_state WHERE id = 1) IS NOT NULL';

  static const _hlc = '(SELECT hlc FROM sync_state WHERE id = 1)';

  /// The one `sync_state` row every v7 database has. The device id is
  /// filled in by the engine from the install id kept outside the database
  /// (critic E9).
  static const stateRow = 'INSERT INTO sync_state (id) VALUES (1)';

  /// The triggers' name prefix.
  static const prefix = 'sync_';

  /// Every trigger at [version] (7 and later), as `CREATE TRIGGER`
  /// statements, in registry order. [now] stands in for [nowSql]; tests
  /// pass a fake clock's time.
  static List<String> create(int version, {String now = nowSql}) {
    assert(version >= 7, 'change tracking starts at v7');
    final out = <String>[];
    for (final spec in SyncSchema.entities) {
      // A table a later migration adds has no synced column yet.
      if (spec.fieldsAt(version).isEmpty) continue;
      out.addAll(_entity(spec, version, now));
      if (spec.children case final c?) out.addAll(_children(spec, c, version, now));
    }
    return out;
  }

  /// `DROP TRIGGER` for every trigger [create] makes.
  static List<String> drop(int version) => [
        for (final sql in create(version)) 'DROP TRIGGER IF EXISTS ${nameOf(sql)}',
      ];

  /// The trigger name in a `CREATE TRIGGER` statement.
  static String nameOf(String createSql) =>
      RegExp(r'^CREATE TRIGGER (\w+)').firstMatch(createSql)![1]!;

  /// The stamp for a new version that replaces one stamped [previous].
  static String _stamp(String now, String previous) =>
      'MAX(MAX(MIN($_hlc + 1, $now + $ceilingMs), $now), $previous + 1)';

  /// Queues `(entity, id)` again with a new seq, while attached. DELETE,
  /// then INSERT, rather than `INSERT OR REPLACE`: in a trigger SQLite
  /// replaces the inner statement's conflict policy with the outer one's,
  /// so a trigger fired by a foreign-key action (ABORT) or by an `INSERT OR
  /// IGNORE` would fail or skip on a record already queued.
  /// The WHEN of an update trigger: tracking on and one of [columns]
  /// changed. `IS NOT` treats two NULLs as equal.
  static String _changed(List<String> columns) =>
      '$tracking AND (${[for (final c in columns) 'OLD.$c IS NOT NEW.$c'].join(' OR ')})';

  static List<String> _enqueue(String entity, String id, String now, {String extra = ''}) => [
        "DELETE FROM sync_outbox WHERE entity = '$entity' AND entity_id = $id AND $_attached$extra;",
        'INSERT INTO sync_outbox (entity, entity_id, queued_at) '
            "SELECT '$entity', $id, $now WHERE $_attached$extra;",
      ];

  static List<String> _entity(SyncEntitySpec spec, int version, String now) {
    final t = spec.table;
    final key = spec.entity.key;
    String id(String row) => spec.singletonId == null ? '$row.id' : "'${spec.singletonId}'";
    List<String> stampRow(String previous) => [
          'UPDATE $t SET updated_at = ${_stamp(now, previous)} WHERE rowid = NEW.rowid;',
          'UPDATE sync_state SET hlc = MAX(hlc, '
              'COALESCE((SELECT updated_at FROM $t WHERE rowid = NEW.rowid), 0)) WHERE id = 1;',
          ..._enqueue(key, id('NEW'), now),
        ];
    final insertWhen = spec.entity == SyncEntity.exercise ? 'NEW.is_custom = 1 AND $tracking' : tracking;
    return [
      _trigger('$prefix${t}_insert', 'AFTER INSERT ON $t', insertWhen, stampRow('0')),
      _trigger('$prefix${t}_update', 'AFTER UPDATE OF ${spec.trackedColumns(version).join(', ')} ON $t',
          _changed(spec.trackedColumns(version)), stampRow('OLD.updated_at')),
      if (spec.singletonId == null)
        _trigger('$prefix${t}_delete', 'AFTER DELETE ON $t', tracking, [
          // DELETE, then INSERT, for the reason [_enqueue] gives.
          "DELETE FROM sync_tombstones WHERE entity = '$key' AND entity_id = OLD.id;",
          'INSERT INTO sync_tombstones (entity, entity_id, deleted_at) '
              "VALUES ('$key', OLD.id, ${_stamp(now, 'OLD.updated_at')});",
          'UPDATE sync_state SET hlc = MAX(hlc, COALESCE((SELECT deleted_at FROM sync_tombstones '
              "WHERE entity = '$key' AND entity_id = OLD.id), 0)) WHERE id = 1;",
          ..._enqueue(key, 'OLD.id', now),
        ]),
    ];
  }

  /// A child row's writes stamp and queue its parent (routine items).
  static List<String> _children(SyncEntitySpec spec, SyncChildSpec c, int version, String now) {
    final parent = spec.table;
    final key = spec.entity.key;
    List<String> stampParent(String row, {String when = ''}) {
      final ref = '$row.${c.parentColumn}';
      return [
        'UPDATE $parent SET updated_at = ${_stamp(now, 'updated_at')} WHERE id = $ref$when;',
        'UPDATE sync_state SET hlc = MAX(hlc, '
            'COALESCE((SELECT updated_at FROM $parent WHERE id = $ref), 0)) WHERE id = 1$when;',
        ..._enqueue(key, ref, now, extra: ' AND EXISTS (SELECT 1 FROM $parent WHERE id = $ref)$when'),
      ];
    }

    final t = c.table;
    // An item moved to another routine changes both.
    const moved = ' AND OLD.routine_id <> NEW.routine_id';
    assert(c.parentColumn == 'routine_id', 'the moved check names the parent column');
    return [
      _trigger('$prefix${t}_insert', 'AFTER INSERT ON $t', tracking, stampParent('NEW')),
      _trigger('$prefix${t}_update',
          'AFTER UPDATE OF ${spec.trackedChildColumns(version).join(', ')} ON $t',
          _changed(spec.trackedChildColumns(version)), [
        ...stampParent('NEW'),
        ...stampParent('OLD', when: moved),
      ]),
      _trigger('$prefix${t}_delete', 'AFTER DELETE ON $t', tracking, stampParent('OLD')),
    ];
  }

  static String _trigger(String name, String event, String when, List<String> body) =>
      'CREATE TRIGGER $name $event WHEN $when BEGIN ${body.join(' ')} END';

  /// v7's backfills (money.md §3.4): every row the lifter made gets a
  /// version, so the first sign-in uploads it (`enqueueAll` skips rows at
  /// 0), and an older copy elsewhere never beats a newer one. The value is
  /// the latest moment the row is known to have changed (a routine's
  /// creation, a workout's start, finish or deletion, a set's logging),
  /// or the upgrade time where nothing tells. A library exercise counts as
  /// changed when the lifter set something on it; one nobody touched stays
  /// at 0 and is never uploaded. Only rows still at 0 change, so the demo
  /// seeder can run them over its own rows.
  static const backfills = [
    'UPDATE exercises SET updated_at = $nowSql WHERE updated_at = 0 AND (is_custom = 1 '
        'OR notes IS NOT NULL OR is_unilateral = 1 OR weaker_side IS NOT NULL '
        'OR archived_at IS NOT NULL OR weight_step_kg IS NOT NULL OR unit_override IS NOT NULL)',
    'UPDATE programs SET updated_at = MAX(1, started_at, COALESCE(archived_at, 0)) '
        'WHERE updated_at = 0',
    'UPDATE routines SET updated_at = MAX(1, created_at) WHERE updated_at = 0',
    'UPDATE workout_sessions SET updated_at = '
        'MAX(1, date, COALESCE(finished_at, 0), COALESCE(deleted_at, 0)) WHERE updated_at = 0',
    'UPDATE set_entries SET updated_at = MAX(1, COALESCE(logged_at, (SELECT w.date FROM '
        'workout_sessions w WHERE w.id = set_entries.session_id), 0)) WHERE updated_at = 0',
    'UPDATE goals SET updated_at = $nowSql WHERE updated_at = 0',
    'UPDATE body_measurements SET updated_at = $nowSql WHERE updated_at = 0',
    'UPDATE user_profile SET updated_at = $nowSql WHERE updated_at = 0',
  ];
}

/// Switches the change-tracking triggers off for writes that must not
/// become changes to upload or deletions: the sync engine's own writes,
/// a restore, "Erase all data", the library refresh and the demo seeder
/// (critic E10). A restore with the triggers on would turn every row it
/// replaces into a tombstone and delete the account's copy everywhere.
///
/// The flag is `sync_state.applying_remote`, set and cleared inside one
/// transaction where possible, so a crash rolls it back.
/// `DatabaseHelper` clears it on every open as well, so nothing can leave
/// tracking off for good.
class SyncTracking {
  SyncTracking._();

  static const pauseSql = 'UPDATE sync_state SET applying_remote = 1 WHERE id = 1';
  static const resumeSql = 'UPDATE sync_state SET applying_remote = 0 WHERE id = 1';
  static const resetSql =
      'UPDATE sync_state SET applying_remote = 0 WHERE id = 1 AND applying_remote <> 0';

  /// Whether tracking is off.
  static Future<bool> isPaused(DatabaseExecutor db) async {
    final rows = await db.rawQuery('SELECT applying_remote FROM sync_state WHERE id = 1');
    return rows.isNotEmpty && rows.single['applying_remote'] == 1;
  }

  /// Runs [body] inside [txn] with tracking off. Nests: an inner call
  /// leaves an outer one's pause alone.
  static Future<T> untracked<T>(Transaction txn, Future<T> Function() body) async {
    final already = await isPaused(txn);
    if (!already) await txn.rawUpdate(pauseSql);
    try {
      return await body();
    } finally {
      if (!already) await txn.rawUpdate(resumeSql);
    }
  }

  /// The same for a [Batch] committed as one transaction: [pauseSql] first,
  /// [resumeSql] last. For a batch run on its own, not inside a pause.
  static void pauseIn(Batch batch) => batch.rawUpdate(pauseSql);
  static void resumeIn(Batch batch) => batch.rawUpdate(resumeSql);

  /// Runs [body], which may run transactions of its own, with tracking off.
  /// Every write in the meantime is untracked, so it is only for work
  /// nothing else runs beside (the demo seeder, at launch).
  static Future<T> pausedWhile<T>(Database db, Future<T> Function() body) async {
    await db.rawUpdate(pauseSql);
    try {
      return await body();
    } finally {
      await db.rawUpdate(resumeSql);
    }
  }
}
