import 'package:sqflite/sqflite.dart';

import '../../models/set_entry.dart';
import '../../models/workout_session.dart';

class SessionRepository {
  SessionRepository(this._db);
  final Database _db;

  static const sessions = 'workout_sessions';
  static const sets = 'set_entries';

  Future<List<WorkoutSession>> getSessions() async {
    final rows = await _db.query(sessions, orderBy: 'date DESC');
    return rows.map(WorkoutSession.fromMap).toList();
  }

  Future<List<SetEntry>> getAllSets() async {
    final rows = await _db.query(sets, orderBy: 'session_id, set_number');
    return rows.map(SetEntry.fromMap).toList();
  }

  Future<void> insertSession(WorkoutSession s) => _db.insert(sessions, s.toMap());

  Future<void> finishSession(String sessionId, int seconds, DateTime finishedAt) =>
      _db.update(
        sessions,
        {
          'duration_seconds': seconds,
          'finished_at': finishedAt.millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [sessionId],
      );

  /// Deletes a session; its sets cascade.
  Future<void> deleteSession(String sessionId) =>
      _db.delete(sessions, where: 'id = ?', whereArgs: [sessionId]);

  Future<void> insertSet(SetEntry e) => _db.insert(sets, e.toMap());

  /// Corrects a logged set (used when editing a finished workout).
  Future<void> updateSet(SetEntry e) => _db.update(
        sets,
        {'actual_reps': e.actualReps, 'actual_weight': e.actualWeight, 'rpe': e.rpe},
        where: 'id = ?',
        whereArgs: [e.id],
      );

  /// Deletes entries (both sides of a single-side set) and rewrites the set
  /// numbers of later sets so they stay 1..n.
  Future<void> deleteSets(List<String> setIds, List<SetEntry> renumbered) {
    return _db.transaction((txn) async {
      for (final id in setIds) {
        await txn.delete(sets, where: 'id = ?', whereArgs: [id]);
      }
      for (final s in renumbered) {
        await txn.update(
          sets,
          {'set_number': s.setNumber},
          where: 'id = ?',
          whereArgs: [s.id],
        );
      }
    });
  }

  /// Removes sessions that were started but never had a set logged
  /// (e.g. the app was killed mid-workout before logging anything).
  Future<int> pruneEmptySessions() => _db.delete(
        sessions,
        where: 'id NOT IN (SELECT DISTINCT session_id FROM $sets)',
      );
}
