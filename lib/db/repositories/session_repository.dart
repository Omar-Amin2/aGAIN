import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../models/exercise.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../models/workout_session.dart';
import '../schema.dart';

/// One exercise's sets of one side, load and reps in finished workouts
/// ([SessionRepository.setBestsFor]): how many there were, the day of the
/// first, and for timed sets (0 reps) the longest time and distance.
typedef SetBest = ({
  Side? side,
  int reps,
  double weightKg,
  DateTime firstDone,
  int count,
  int? maxSeconds,
  double? maxMetres,
});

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

  /// The sets of one session, in set-number order: what HistoryStore reads
  /// again after one workout changes, through `idx_set_entries_session`.
  Future<List<SetEntry>> getSetsForSession(String sessionId) async {
    final rows = await _db.query(
      sets,
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'set_number',
    );
    return rows.map(SetEntry.fromMap).toList();
  }

  /// Makes a workout one of routine [routineId] (a freeform workout saved as
  /// a routine), under the routine's [name], so it counts as that
  /// routine's last workout for "last done" and for prefill.
  Future<void> linkRoutine(String sessionId, String routineId, {required String name}) =>
      _db.update(
        sessions,
        {'routine_id': routineId, 'name': name},
        where: 'id = ?',
        whereArgs: [sessionId],
      );

  /// Saves a new session. A session is active from its start, so
  /// `last_active_at` defaults to [WorkoutSession.date]. A negative
  /// duration throws an [ArgumentError] ([Schema.dartChecks]).
  Future<void> insertSession(WorkoutSession s) async {
    final row = {
      ...s.toMap(),
      'last_active_at': (s.lastActiveAt ?? s.date).millisecondsSinceEpoch,
    };
    Schema.checkRow(sessions, row);
    await _db.insert(sessions, row);
  }

  /// The session [id] as stored now; null when there is none.
  Future<WorkoutSession?> getSession(String id) async {
    final rows = await _db.query(sessions, where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : WorkoutSession.fromMap(rows.single);
  }

  /// Marks a session finished after [seconds] of working out. A finished
  /// workout is never paused: an open pause is cleared, and [pausedSeconds]
  /// (the paused time, that pause included) is saved when given.
  ///
  /// In the same transaction, so a workout is never left half saved:
  /// - [start] moves it there (a past workout logged from History's
  ///   calendar, H19), ending at `start + seconds`, its sets' `logged_at`
  ///   and its `last_active_at` shifted with it, as [updateTiming] moves a
  ///   finished one;
  /// - [occurrences] (set id → card) puts sets on another card of their
  ///   exercise (`set_entries.occurrence`: the finish closes the gaps a
  ///   card taken out of the workout left).
  Future<void> finishSession(String sessionId, int seconds, DateTime finishedAt,
      {int? pausedSeconds, DateTime? start, Map<String, int> occurrences = const {}}) async {
    Schema.checkRow(sessions, {'duration_seconds': seconds});
    final ms = finishedAt.millisecondsSinceEpoch;
    if (start == null && occurrences.isEmpty) {
      await _db.rawUpdate(
        'UPDATE $sessions SET duration_seconds = ?, finished_at = ?, paused_at = NULL, '
        'paused_seconds = COALESCE(?, paused_seconds), '
        'last_active_at = MAX(COALESCE(last_active_at, 0), ?) WHERE id = ?',
        [seconds, ms, pausedSeconds, ms, sessionId],
      );
      return;
    }
    await _db.transaction((txn) async {
      for (final MapEntry(key: id, value: occurrence) in occurrences.entries) {
        await txn.update(sets, {'occurrence': occurrence},
            where: 'id = ? AND session_id = ?', whereArgs: [id, sessionId]);
      }
      if (start == null) {
        await txn.rawUpdate(
          'UPDATE $sessions SET duration_seconds = ?, finished_at = ?, paused_at = NULL, '
          'paused_seconds = COALESCE(?, paused_seconds), '
          'last_active_at = MAX(COALESCE(last_active_at, 0), ?) WHERE id = ?',
          [seconds, ms, pausedSeconds, ms, sessionId],
        );
        return;
      }
      final rows = await txn.query(sessions, columns: ['date'], where: 'id = ?', whereArgs: [sessionId]);
      if (rows.isEmpty) return;
      final to = start.millisecondsSinceEpoch;
      final shift = to - (rows.single['date']! as int);
      await txn.rawUpdate(
        'UPDATE $sessions SET date = ?, duration_seconds = ?, finished_at = ?, paused_at = NULL, '
        'paused_seconds = COALESCE(?, paused_seconds), '
        'last_active_at = MAX(COALESCE(last_active_at, 0), ?) + ? WHERE id = ?',
        [to, seconds, to + seconds * Duration.millisecondsPerSecond, pausedSeconds, ms, shift, sessionId],
      );
      if (shift != 0) {
        await txn.rawUpdate(
            'UPDATE $sets SET logged_at = logged_at + ? '
            'WHERE session_id = ? AND logged_at IS NOT NULL',
            [shift, sessionId]);
      }
    });
  }

  /// Saves a workout's pause state: the open pause ([pausedAt], null while
  /// running) and the paused time before it. With [lastActiveAt] it also
  /// marks the workout active then (never earlier than it was). Each call
  /// writes the whole state, so a later one corrects an earlier one that
  /// failed.
  Future<void> updateClock(String id, {required DateTime? pausedAt, required int pausedSeconds, DateTime? lastActiveAt}) {
    if (pausedSeconds < 0) {
      throw ArgumentError.value(pausedSeconds, 'pausedSeconds', 'must not be negative');
    }
    final active = lastActiveAt?.millisecondsSinceEpoch;
    return _db.rawUpdate(
      'UPDATE $sessions SET paused_at = ?, paused_seconds = ?, '
      'last_active_at = CASE WHEN ? IS NULL THEN last_active_at '
      'ELSE MAX(COALESCE(last_active_at, 0), ?) END WHERE id = ?',
      [pausedAt?.millisecondsSinceEpoch, pausedSeconds, active, active, id],
    );
  }

  /// Marks a workout active at [at] (the app was left mid-workout), never
  /// earlier than it was. Only `last_active_at` changes: it is local to this
  /// phone, so a touch never makes the session sync.
  Future<void> touchSession(String id, DateTime at) => _db.rawUpdate(
        'UPDATE $sessions SET last_active_at = MAX(COALESCE(last_active_at, 0), ?) WHERE id = ?',
        [at.millisecondsSinceEpoch, id],
      );

  /// Moves the start of a workout in progress to [start] (the lifter
  /// started the timer late), with its paused time now [pausedSeconds] when
  /// given (`SessionClock.moveStart`). Unlike [updateTiming], its sets keep
  /// their log times: they happened when they happened.
  Future<void> updateStart(String id, DateTime start, {int? pausedSeconds}) {
    if (pausedSeconds != null && pausedSeconds < 0) {
      throw ArgumentError.value(pausedSeconds, 'pausedSeconds', 'must not be negative');
    }
    return _db.rawUpdate(
      'UPDATE $sessions SET date = ?, paused_seconds = COALESCE(?, paused_seconds), '
      'last_active_at = MAX(COALESCE(last_active_at, 0), ?) WHERE id = ?',
      [start.millisecondsSinceEpoch, pausedSeconds, start.millisecondsSinceEpoch, id],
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

  /// Saves a workout's notes (H12, H13: the lifter's own, for this one
  /// workout), or clears them with null. Notes are trimmed, and blank ones
  /// are stored as none.
  Future<void> updateNotes(String id, String? notes) => _db.update(
        sessions,
        {'notes': cleanNotes(notes)},
        where: 'id = ?',
        whereArgs: [id],
      );

  /// Renames a freeform or imported workout (History's workout sheet):
  /// trimmed, and back to no name ("Freeform workout") when blank, as
  /// [cleanNotes] stores notes.
  Future<void> updateName(String id, String? name) => _db.update(
        sessions,
        {'name': cleanNotes(name)},
        where: 'id = ?',
        whereArgs: [id],
      );

  /// [notes] as stored: trimmed, null when blank.
  static String? cleanNotes(String? notes) {
    final text = notes?.trim();
    return text == null || text.isEmpty ? null : text;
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
  /// rating the set just logged): its numbers, time and distance included.
  /// The time and distance are encoded as [SetEntry.toMap] writes them (0
  /// as NULL), so "not timed" is stored one way here too.
  Future<void> updateSet(SetEntry e) {
    final m = e.toMap();
    return _db.update(
      sets,
      {
        'actual_reps': e.actualReps,
        'actual_weight': e.actualWeight,
        'rpe': e.rpe,
        'set_type': e.setType.dbName,
        'effort': e.effort?.name,
        'duration_seconds': m['duration_seconds'],
        'distance_m': m['distance_m'],
      },
      where: 'id = ?',
      whereArgs: [e.id],
    );
  }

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

  /// Sets each entry of [groups] (by id) in its superset: the group id,
  /// or null for none (`superset_group`, logging.md §15.1), in one
  /// transaction. The workout writes it when a card joins or leaves a
  /// superset, and at the finish numbers its groups 0, 1, 2… in card order.
  Future<void> updateSupersetGroups(Map<String, int?> groups) {
    if (groups.isEmpty) return Future.value();
    return _db.transaction((txn) async {
      for (final MapEntry(key: id, value: group) in groups.entries) {
        await txn.update(sets, {'superset_group': group}, where: 'id = ?', whereArgs: [id]);
      }
    });
  }

  /// Puts back entries [deleteSets] removed (Undo in the workout and in
  /// History), with their ids, types, ratings and log times, after moving
  /// [renumbered] to their new set numbers, in one transaction. Unlike
  /// [insertSet] it leaves `last_active_at` alone: putting a set back isn't
  /// activity. Signed in, under the ids [restoreIds] gives them. Returns the
  /// entries as written.
  Future<List<SetEntry>> restoreSets(List<SetEntry> entries, List<SetEntry> renumbered) async {
    final back = await restoreIds(entries);
    await putBackSets(back, renumbered);
    return back;
  }

  /// [entries], deleted by [deleteSets], under the ids they go back with.
  /// Signed in, the Undo wins over its own delete ([forgetDeletes]); when
  /// that delete reached the account already, final there, they come back
  /// under new ids (sets are append-only). Waits for a sync under way. The
  /// live workout asks this before it shows them again, so what is done to
  /// them next names them as the database does.
  Future<List<SetEntry>> restoreIds(List<SetEntry> entries) async {
    final asWere = entries.isEmpty || (await forgetDeletes?.call([for (final e in entries) e.id]) ?? true);
    return asWere ? entries : [for (final e in entries) e.copyWith(id: const Uuid().v4())];
  }

  /// The write of [restoreSets], for entries [restoreIds] has named.
  Future<void> putBackSets(List<SetEntry> entries, List<SetEntry> renumbered) {
    return _db.transaction((txn) async {
      for (final s in renumbered) {
        await txn.update(
          sets,
          {'set_number': s.setNumber},
          where: 'id = ?',
          whereArgs: [s.id],
        );
      }
      for (final e in entries) {
        await txn.insert(sets, e.copyWith(loggedAt: () => e.loggedAt ?? clock.now()).toMap());
      }
    });
  }

  /// Set by sync (`SyncController`): before sets are written back
  /// ([restoreIds]), forgets their deletes that never left this phone,
  /// which the next push would otherwise send, deleting them again. False
  /// when one reached the account already (`SyncEngine.forgetUnsentDeletes`).
  Future<bool> Function(List<String> setIds)? forgetDeletes;

  /// The sets of each exercise in [exerciseIds] from the [maxSessions] most
  /// recent finished, non-deleted workouts that include it: "last time"
  /// for prefill. With [routineId], only workouts of that routine count;
  /// without it, none of [skipRoutines]' (a program's deload days,
  /// `SessionPlanner.load`). Each list is newest workout first, and within
  /// a workout in the order the sets were logged. Exercises with no such
  /// history are left out.
  ///
  /// Reads only those workouts' rows of the exercise, through
  /// `idx_set_entries_exercise_logged`, so the cost doesn't grow with the
  /// length of the history.
  Future<Map<String, List<SetEntry>>> recentSetsFor(Set<String> exerciseIds,
      {int maxSessions = 6, String? routineId, Set<String> skipRoutines = const {}}) async {
    final result = <String, List<SetEntry>>{};
    if (maxSessions <= 0) return result;
    final skip = routineId == null ? [...skipRoutines] : const <String>[];
    for (final exerciseId in exerciseIds) {
      final recent = [
        for (final r in await _db.rawQuery(
          routineId != null
              ? recentRoutineSessionsSql
              : skip.isEmpty
                  ? recentSessionsSql
                  : recentSessionsSkippingSql(skip.length),
          [exerciseId, ?routineId, ...skip, maxSessions],
        ))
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

  /// [recentSessionsSql] for one routine's workouts. Arguments: the exercise
  /// id, the routine id, then the limit.
  @visibleForTesting
  static const recentRoutineSessionsSql = 'SELECT id FROM $sessions '
      'WHERE finished_at IS NOT NULL AND deleted_at IS NULL '
      'AND id IN (SELECT session_id FROM $sets WHERE exercise_id = ?) '
      'AND routine_id = ? '
      'ORDER BY date DESC, id LIMIT ?';

  /// [recentSessionsSql] without the workouts of [skipCount] routines.
  /// Arguments: the exercise id, the routine ids, then the limit.
  @visibleForTesting
  static String recentSessionsSkippingSql(int skipCount) => 'SELECT id FROM $sessions '
      'WHERE finished_at IS NOT NULL AND deleted_at IS NULL '
      'AND id IN (SELECT session_id FROM $sets WHERE exercise_id = ?) '
      'AND (routine_id IS NULL OR routine_id NOT IN (${List.filled(skipCount, '?').join(', ')})) '
      'ORDER BY date DESC, id LIMIT ?';

  /// [recentSetsFor]'s read of one exercise's sets in [sessionCount]
  /// workouts. Arguments: the exercise id, then the session ids.
  @visibleForTesting
  static String recentSetsSql(int sessionCount) => 'SELECT * FROM $sets '
      'WHERE exercise_id = ? AND session_id IN (${List.filled(sessionCount, '?').join(', ')}) '
      'ORDER BY logged_at, set_number';

  /// What personal records are measured against (`PrBaseline.load`): per
  /// exercise in [exerciseIds], its sets of [types] in finished, non-deleted
  /// workouts (dated [until] or before, when given), grouped by side, reps
  /// and load, each with the date of the first such workout and how many
  /// sets there were. Years of history come back as a few dozen rows per
  /// exercise.
  Future<Map<String, List<SetBest>>> setBestsFor(Set<String> exerciseIds,
      {required Set<SetType> types, DateTime? until}) async {
    final result = <String, List<SetBest>>{};
    if (types.isEmpty) return result;
    final names = [for (final t in types) t.dbName];
    for (final exerciseId in exerciseIds) {
      final rows = await _db.rawQuery(setBestsSql(names.length, until: until != null),
          [exerciseId, ...names, ?until?.millisecondsSinceEpoch]);
      if (rows.isEmpty) continue;
      result[exerciseId] = [
        for (final r in rows)
          (
            side: Side.fromName(r['side'] as String?),
            reps: r['actual_reps'] as int,
            weightKg: (r['actual_weight'] as num).toDouble(),
            firstDone: DateTime.fromMillisecondsSinceEpoch(r['first_done'] as int),
            count: r['n'] as int,
            maxSeconds: (r['max_seconds'] as num?)?.toInt(),
            maxMetres: (r['max_m'] as num?)?.toDouble(),
          ),
      ];
    }
    return result;
  }

  /// [setBestsFor]'s read of one exercise. Arguments: the exercise id, then
  /// [typeCount] set type names, then with [until] the latest date.
  @visibleForTesting
  static String setBestsSql(int typeCount, {bool until = false}) =>
      'SELECT s.side, s.actual_reps, s.actual_weight, MIN(w.date) AS first_done, COUNT(*) AS n, '
      'MAX(s.duration_seconds) AS max_seconds, MAX(s.distance_m) AS max_m '
      'FROM $sets s JOIN $sessions w ON w.id = s.session_id '
      'WHERE s.exercise_id = ? AND w.finished_at IS NOT NULL AND w.deleted_at IS NULL '
      'AND s.set_type IN (${List.filled(typeCount, '?').join(', ')}) '
      '${until ? 'AND w.date <= ? ' : ''}'
      'GROUP BY s.side, s.actual_reps, s.actual_weight';

  /// How long a workout with nothing logged is kept before
  /// [pruneEmptySessions] may remove it (money.md §3.4).
  static const emptySessionGrace = Duration(hours: 1);

  /// Removes workouts that were started more than [emptySessionGrace] ago
  /// and never had a set logged (e.g. the app was killed mid-workout before
  /// logging anything). A prune is a delete, so with backup on it reaches
  /// the account; each guard below keeps it to workouts nobody else has:
  /// - **Only this phone's** ([deviceId], this install's id): a workout
  ///   another phone writes can arrive before its sets, and pruning it here
  ///   would delete it there too. A session with no writer counts as this
  ///   phone's, the rule `SyncSchema.isWrittenHere` states; without
  ///   [deviceId] (the install id couldn't be read) only those go.
  /// - **Only unfinished ones**: a finished workout is history, even if
  ///   its sets haven't arrived yet.
  /// - **Not during a download**: while the phone is bound to an account
  ///   whose first full download hasn't finished (after a sign-in, "Erase
  ///   all data" or a restore), this phone's own workouts may be here
  ///   without their sets, which come in a later collection. Nothing is
  ///   pruned until the download is complete.
  /// - **Not the open ones in [keep]**: a workout whose set the lock screen
  ///   took while the app was closed, logged once it is opened again
  ///   (`RestStore.workoutsAwaitingSet`), and one with exercises put
  ///   together (UX round 2).
  Future<int> pruneEmptySessions({String? deviceId, DateTime? now, Set<String> keep = const {}}) {
    final before = (now ?? clock.now()).subtract(emptySessionGrace).millisecondsSinceEpoch;
    return _db.delete(
      sessions,
      where: [
        'finished_at IS NULL',
        'date < ?',
        'id NOT IN (SELECT DISTINCT session_id FROM $sets)',
        if (deviceId == null) 'device_id IS NULL' else '(device_id IS NULL OR device_id = ?)',
        'NOT EXISTS (SELECT 1 FROM sync_state WHERE owner_uid IS NOT NULL AND last_pulled_head IS NULL)',
        if (keep.isNotEmpty) 'id NOT IN (${List.filled(keep.length, '?').join(', ')})',
      ].join(' AND '),
      whereArgs: [before, ?deviceId, ...keep],
    );
  }

  /// Makes [deviceId] the phone that writes workout [sessionId] while it is
  /// in progress: when it starts, and "Continue here" on a workout another
  /// phone was logging (money.md §3.6). An ordinary tracked edit, so the
  /// other phone learns of it at its next sync.
  Future<void> setWriter(String sessionId, String deviceId) => _db.update(
        sessions,
        {'device_id': deviceId},
        where: 'id = ? AND device_id IS NOT ?',
        whereArgs: [sessionId, deviceId],
      );

  /// Gives sets new numbers ([numbers]: set id → number), in one
  /// transaction: the numbering two phones' sets of one workout get on
  /// Finish (`finishNumbers`).
  Future<void> setNumbers(Map<String, int> numbers) {
    if (numbers.isEmpty) return Future.value();
    return _db.transaction((txn) async {
      for (final MapEntry(key: id, value: n) in numbers.entries) {
        await txn.update(sets, {'set_number': n}, where: 'id = ?', whereArgs: [id]);
      }
    });
  }

  /// Moves the workouts of routine [from] to routine [to] (a duplicate
  /// routine removed after a merge keeps its history with the one kept).
  Future<int> relinkRoutine(String from, String to) => _db.update(
        sessions,
        {'routine_id': to},
        where: 'routine_id = ?',
        whereArgs: [from],
      );
}
