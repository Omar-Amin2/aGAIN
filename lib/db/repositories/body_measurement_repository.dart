import 'package:sqflite/sqflite.dart';

import '../../models/body_measurement.dart';
import '../../models/bodyweight_timeline.dart';
import 'profile_repository.dart';

/// Body weight, tape measurements and InBody scans (`body_measurements`,
/// logging.md §16):
/// the reads and writes the Measures screen and bodyweight volume build on.
/// Values are stored metric ([MeasurementKind.unit]); the screens convert.
class BodyMeasurementRepository {
  BodyMeasurementRepository(this._db);
  final DatabaseExecutor _db;

  static const table = 'body_measurements';

  /// Saves a new measurement. Throws an [ArgumentError] for a value the
  /// table refuses ([MeasurementKind.accepts]), before writing.
  Future<void> insert(BodyMeasurement m) async {
    _check(m);
    await _db.insert(table, m.toMap());
  }

  /// Corrects a measurement: its kind, value, day or note. Returns whether
  /// there was one with that id. Throws as [insert] does.
  Future<bool> update(BodyMeasurement m) async {
    _check(m);
    final n = await _db.update(table, m.toMap()..remove('id'), where: 'id = ?', whereArgs: [m.id]);
    return n > 0;
  }

  /// Saves an InBody scan's rows as one ([BodyMeasurement.scanId]), in one
  /// batch: all of them or, when one is refused, none. With [replacing],
  /// the scan's rows that aren't in [rows] go (a value cleared on its
  /// check screen); the others are updated in place, so their ids, and
  /// what sync knows of them, stay.
  Future<void> saveScan(List<BodyMeasurement> rows, {String? replacing}) async {
    rows.forEach(_check);
    final batch = _db.batch();
    if (replacing != null) {
      final kept = [for (final m in rows) m.id];
      batch.delete(table,
          where: 'scan_id = ?${kept.isEmpty ? '' : ' AND id NOT IN (${List.filled(kept.length, '?').join(', ')})'}',
          whereArgs: [replacing, ...kept]);
    }
    for (final m in rows) {
      batch.insert(table, m.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
      batch.update(table, m.toMap()..remove('id'), where: 'id = ?', whereArgs: [m.id]);
    }
    await batch.commit(noResult: true);
  }

  /// Deletes the scan [scanId]'s rows; returns how many.
  Future<int> deleteScan(String scanId) => _db.delete(table, where: 'scan_id = ?', whereArgs: [scanId]);

  /// Returns whether there was one with that id.
  Future<bool> delete(String id) async =>
      await _db.delete(table, where: 'id = ?', whereArgs: [id]) > 0;

  /// The measurement [id]; null when there is none.
  Future<BodyMeasurement?> find(String id) async {
    final rows = await _db.query(table, where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : BodyMeasurement.fromMap(rows.single);
  }

  /// Measurements of [kind] (every kind when null) taken from [from] to
  /// [to] (both included, either open), newest first; [newestFirst] false
  /// gives oldest first, as a chart reads them. Measurements on the same
  /// moment come in the order they were saved. A kind is read through
  /// `idx_body_measurements_kind_date`.
  Future<List<BodyMeasurement>> list({
    MeasurementKind? kind,
    DateTime? from,
    DateTime? to,
    bool newestFirst = true,
    int? limit,
  }) async {
    final where = [
      if (kind != null) 'kind = ?',
      if (from != null) 'measured_at >= ?',
      if (to != null) 'measured_at <= ?',
    ];
    final order = newestFirst ? 'DESC' : 'ASC';
    final rows = await _db.query(
      table,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: [
        ?kind?.dbName,
        ?from?.millisecondsSinceEpoch,
        ?to?.millisecondsSinceEpoch,
      ],
      orderBy: 'measured_at $order, rowid $order',
      limit: limit,
    );
    return [for (final r in rows) ?BodyMeasurement.fromMap(r)];
  }

  /// The newest measurement of [kind] taken at or before the moment [at]
  /// (any time when null); null when there is none. A moment, not a day:
  /// the body weight of a day is [weightTimeline]'s.
  Future<BodyMeasurement?> latest(MeasurementKind kind, {DateTime? at}) async =>
      (await list(kind: kind, to: at, limit: 1)).firstOrNull;

  /// Every weigh-in, as the body-weight timeline of bodyweight volume reads
  /// them (logging.md §16.1), with Settings' body weight
  /// (`user_profile.weight_kg`) for when there is none.
  Future<BodyweightTimeline> weightTimeline() async => BodyweightTimeline(
        await list(kind: MeasurementKind.weight, newestFirst: false),
        profileWeightKg: await profileWeightKg(),
      );

  /// Settings' body weight from before the Measures screen
  /// (`user_profile.weight_kg`, kg): the timeline's fallback when there is
  /// no weigh-in. Nothing writes it any more; null when there is none.
  Future<double?> profileWeightKg() async {
    final profile = await _db.query(ProfileRepository.table, columns: ['weight_kg'], limit: 1);
    return profile.isEmpty ? null : (profile.single['weight_kg'] as num?)?.toDouble();
  }

  /// The newest measurement of each kind that has one.
  Future<Map<MeasurementKind, BodyMeasurement>> latestPerKind() async {
    final rows = await _db.rawQuery(latestPerKindSql);
    final latest = [for (final r in rows) ?BodyMeasurement.fromMap(r)];
    return {for (final m in latest) m.kind: m};
  }

  /// One row per kind: its newest measurement (the latest saved on a tie).
  /// No window functions: Android 5's SQLite has none.
  static const latestPerKindSql = 'SELECT * FROM $table m WHERE m.rowid = '
      '(SELECT n.rowid FROM $table n WHERE n.kind = m.kind '
      'ORDER BY n.measured_at DESC, n.rowid DESC LIMIT 1)';

  static void _check(BodyMeasurement m) {
    if (!m.isValid) {
      final below = m.kind == MeasurementKind.bmr ? '10000' : '1000';
      throw ArgumentError.value(m.value, 'value',
          '${m.kind.label} must be above 0 and below $below${m.kind == MeasurementKind.bodyFat ? ', at most 75%' : ''}');
    }
  }
}
