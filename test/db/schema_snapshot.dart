// Reads a database's schema back out of SQLite, so a fresh install and an
// upgraded one can be compared table by table.

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Every table's columns (`PRAGMA table_info`, in `cid` order), foreign
/// keys (`foreign_key_list`) and indexes (`index_list` with each index's
/// columns), keyed by table name.
///
/// Index positions (`seq`) and foreign key ids depend on the order things
/// were created in, which differs between a fresh and an upgraded database
/// by design, so they are left out and the lists are sorted instead.
Future<Map<String, Object?>> describeSchema(Database db) async {
  final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name");
  return {
    for (final t in tables.map((r) => r['name'] as String))
      t: {
        'columns': [
          for (final c in await db.rawQuery('PRAGMA table_info($t)'))
            [c['cid'], c['name'], c['type'], c['notnull'], c['dflt_value'], c['pk']],
        ],
        'foreignKeys': [
          for (final f in await db.rawQuery('PRAGMA foreign_key_list($t)'))
            '${f['from']} -> ${f['table']}(${f['to']}) '
                'on update ${f['on_update']} on delete ${f['on_delete']} match ${f['match']}',
        ]..sort(),
        'indexes': [
          for (final i in await db.rawQuery('PRAGMA index_list($t)'))
            '${i['name']} unique ${i['unique']} origin ${i['origin']} partial ${i['partial']} '
                'on ${[
              for (final c in await db.rawQuery("PRAGMA index_info('${i['name']}')")) c['name'],
            ].join(', ')}',
        ]..sort(),
      },
  };
}

/// The `CREATE` statements stored in `sqlite_master` (tables and indexes),
/// with whitespace normalized, keyed by name. An `ALTER TABLE ... ADD
/// COLUMN` appends its column to the stored `CREATE TABLE`, so this also
/// compares every CHECK, DEFAULT and REFERENCES clause.
///
/// A rebuilt table (`Schema.rebuilds`) was renamed into place, and SQLite
/// stores a renamed table's name quoted (`CREATE TABLE "set_entries"`);
/// the quotes are dropped, as they don't change the name.
Future<Map<String, String>> storedSql(Database db) async {
  final rows = await db.rawQuery(
      "SELECT name, sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' "
      'ORDER BY name');
  return {
    for (final r in rows)
      r['name'] as String: normalizeSql(r['sql'] as String)
          .replaceFirstMapped(RegExp(r'^CREATE TABLE "(\w+)"'), (m) => 'CREATE TABLE ${m[1]}'),
  };
}

/// [sql] with runs of whitespace collapsed and none inside parentheses or
/// before commas, so formatting differences don't count.
String normalizeSql(String sql) => sql
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'\(\s+'), '(')
    .replaceAll(RegExp(r'\s+\)'), ')')
    .replaceAll(RegExp(r'\s+,'), ',')
    .trim();
