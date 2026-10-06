import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../models/set_entry.dart';
import '../../models/workout_session.dart';

class SessionRepository {
  SessionRepository(this._db);
  final Database _db;

  static const sessions = 'workout_sessions';
  static const sets = 'set_entries';

  /// How long a deleted workout stays in Recently deleted before
  /// [purgeDeleted] removes it for good.
  static const deletedRetention = Duration(days: 30);

  /// Every workout, finished or not, except those in Recently deleted;
  /// newest first.
  Future<List<WorkoutSession>> getSessions() async {
    final rows = await _db.query(sessions, where: 'deleted_at IS NULL', orderBy: 'date DESC');
    return rows.map(WorkoutSession.fromMap).toList();
  }

  /// The workouts in Recently deleted, most recently deleted first.
  Future<List<WorkoutSession>> getDeletedSessions() async {
    final rows = await _db.query(sessions,
        where: 'deleted_at IS NOT NULL', orderBy: 'deleted_at DESC, date DESC');
    return rows.map(WorkoutSession.fromMap).toList();
  }

  Future<List<SetEntry>> getAllSets() async {
    final rows = await _db.query(sets, orderBy: 'session_id, set_number');
    return rows.map(SetEntry.fromMap).toList();
  }

  /// Saves a new session. A session is active from its start, so
  /// `last_active_at` defaults to [WorkoutSession.date].
  Future<void> insertSession(WorkoutSession s) => _db.insert(sessions, {
        ...s.toMap(),
        'last_active_at': (s.lastActiveAt ?? s.date).millisecondsSinceEpoch,
      });

  Future<void> finishSession(String sessionId, int seconds, DateTime finishedAt) {
    final ms = finishedAt.millisecondsSinceEpoch;
    return _db.rawUpdate(
      'UPDATE $sessions SET duration_seconds = ?, finished_at = ?, '
      'last_active_at = MAX(COALESCE(last_active_at, 0), ?) WHERE id = ?',
      [seconds, ms, ms, sessionId],
    );
  }

  /// Moves a session to [start] and/or gives it [durationSeconds] (editing
  /// a past workout's date and length). A finished session's end moves with
  /// them (`finished_at = start + duration`). Moving the start shifts its
  /// sets' `logged_at` and its `last_active_at` by the same amount, so they
  /// stay inside the workout. Does nothing for an unknown id.
  Future<void> updateTiming(String id, {DateTime? start, int? durationSeconds}) {
    if (durationSeconds != null && durationSeconds < 0) {
      throw ArgumentError.value(durationSeconds, 'durationSeconds', 'must not be negative');
    }
    return _db.transaction((txn) async {
      final rows = await txn.query(sessions, where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return;
      final old = WorkoutSession.fromMap(rows.single);
      final date = start ?? old.date;
      final duration = durationSeconds ?? old.durationSeconds;
      final shift = date.millisecondsSinceEpoch - old.date.millisecondsSinceEpoch;
      await txn.update(
        sessions,
        {
          'date': date.millisecondsSinceEpoch,
          'duration_seconds': duration,
          if (old.isFinished)
            'finished_at': date.millisecondsSinceEpoch + duration * Duration.millisecondsPerSecond,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (shift != 0) {
        await txn.rawUpdate(
            'UPDATE $sessions SET last_active_at = last_active_at + ? '
            'WHERE id = ? AND last_active_at IS NOT NULL',
            [shift, id]);
        await txn.rawUpdate(
            'UPDATE $sets SET logged_at = logged_at + ? '
            'WHERE session_id = ? AND logged_at IS NOT NULL',
            [shift, id]);
      }
    });
  }

  /// Deletes a session for good; its sets cascade. History moves finished
  /// workouts to Recently deleted with [softDeleteSession] instead.
  Future<void> deleteSession(String sessionId) =>
      _db.delete(sessions, where: 'id = ?', whereArgs: [sessionId]);

  /// Moves a workout to Recently deleted (`deleted_at` = [at], now by
  /// default). Its sets stay, so [restoreSession] brings it back whole. A
  /// workout already there keeps its first deletion time.
  Future<void> softDeleteSession(String sessionId, {DateTime? at}) => _db.update(
        sessions,
        {'deleted_at': (at ?? clock.now()).millisecondsSinceEpoch},
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [sessionId],
      );

  /// Puts a workout from Recently deleted back in History.
  Future<void> restoreSession(String sessionId) => _db.update(
        sessions,
        {'deleted_at': null},
        where: 'id = ?',
        whereArgs: [sessionId],
      );

  /// Removes the workouts that have been in Recently deleted for longer
  /// than [deletedRetention] (as of [now], the clock by default), with their
  /// sets. Runs at startup. Returns how many were removed.
  Future<int> purgeDeleted({DateTime? now}) {
    final cutoff = (now ?? clock.now()).subtract(deletedRetention);
    return _db.delete(
      sessions,
      where: 'deleted_at IS NOT NULL AND deleted_at <= ?',
      whereArgs: [cutoff.millisecondsSinceEpoch],
    );
  }

  /// Saves a logged set and marks its session active at that moment, in one
  /// transaction. A set without [SetEntry.loggedAt] is stamped with now.
  Future<void> insertSet(SetEntry e) {
    final loggedAt = e.loggedAt ?? clock.now();
    return _db.transaction((txn) async {
      await txn.insert(sets, e.copyWith(loggedAt: () => loggedAt).toMap());
      // Never moves back: a set added later to an older moment (editing
      // history) doesn't make the workout look idle.
      await txn.rawUpdate(
        'UPDATE $sessions SET last_active_at = MAX(COALESCE(last_active_at, 0), ?) '
        'WHERE id = ?',
        [loggedAt.millisecondsSinceEpoch, e.sessionId],
      );
    });
  }

  /// Corrects a logged set (used when editing a finished workout, and for
  /// rating the set just logged).
  Future<void> updateSet(SetEntry e) => _db.update(
        sets,
        {
          'actual_reps': e.actualReps,
          'actual_weight': e.actualWeight,
          'rpe': e.rpe,
          'set_type': e.setType.dbName,
          'effort': e.effort?.name,
        },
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

  /// The sets of each exercise in [exerciseIds] from the [maxSessions] most
  /// recent finished, non-deleted workouts that include it: "last time"
  /// for prefill. Each list is newest workout first, and within a workout
  /// in the order the sets were logged. Exercises with no such history are
  /// left out.
  ///
  /// Reads only those workouts' rows of the exercise, through
  /// `idx_set_entries_exercise_logged`, so the cost doesn't grow with the
  /// length of the history.
  Future<Map<String, List<SetEntry>>> recentSetsFor(Set<String> exerciseIds,
      {int maxSessions = 6}) async {
    final result = <String, List<SetEntry>>{};
    if (maxSessions <= 0) return result;
    for (final exerciseId in exerciseIds) {
      final recent = [
        for (final r in await _db.rawQuery(recentSessionsSql, [exerciseId, maxSessions]))
          r['id'] as String,
      ];
      if (recent.isEmpty) continue;
      final rows = await _db.rawQuery(recentSetsSql(recent.length), [exerciseId, ...recent]);
      final bySession = {for (final id in recent) id: <SetEntry>[]};
      for (final e in rows.map(SetEntry.fromMap)) {
        bySession[e.sessionId]!.add(e);
      }
      result[exerciseId] = [for (final id in recent) ...bySession[id]!];
    }
    return result;
  }

  /// [recentSetsFor]'s workouts of one exercise, newest first. Arguments:
  /// the exercise id, then the limit.
  @visibleForTesting
  static const recentSessionsSql = 'SELECT id FROM $sessions '
      'WHERE finished_at IS NOT NULL AND deleted_at IS NULL '
      'AND id IN (SELECT session_id FROM $sets WHERE exercise_id = ?) '
      'ORDER BY date DESC, id LIMIT ?';

  /// [recentSetsFor]'s read of one exercise's sets in [sessionCount]
  /// workouts. Arguments: the exercise id, then the session ids.
  @visibleForTesting
  static String recentSetsSql(int sessionCount) => 'SELECT * FROM $sets '
      'WHERE exercise_id = ? AND session_id IN (${List.filled(sessionCount, '?').join(', ')}) '
      'ORDER BY logged_at, set_number';

  /// Removes sessions that were started but never had a set logged
  /// (e.g. the app was killed mid-workout before logging anything).
  Future<int> pruneEmptySessions() => _db.delete(
        sessions,
        where: 'id NOT IN (SELECT DISTINCT session_id FROM $sets)',
      );
}
