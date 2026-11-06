import 'package:sqflite/sqflite.dart';

import '../../models/checkin.dart';

/// The check-ins the lifter answered (`checkins`, schema v9). Created once;
/// the sync triggers queue each insert.
class CheckinRepository {
  CheckinRepository(this._db);
  final DatabaseExecutor _db;

  static const table = 'checkins';

  /// Saves [c]. Throws an [ArgumentError], writing nothing, for a shape a
  /// document may not have ([Checkin.isValid]). Saving an id twice keeps the
  /// first (a check-in is created once).
  Future<void> insert(Checkin c) async {
    if (!c.isValid) throw ArgumentError.value(c, 'c', 'not a check-in the account accepts');
    await _db.insert(table, c.toRow(), conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Every check-in, newest first (the later saved first on a tie).
  Future<List<Checkin>> all() async {
    final rows = await _db.query(table, orderBy: 'submitted_at DESC, rowid DESC');
    return [for (final r in rows) Checkin.fromRow(r)];
  }
}
