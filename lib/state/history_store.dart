import 'package:flutter/foundation.dart';

import '../db/repositories/session_repository.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';

/// Completed sessions and their sets, used by Home, History and Trends.
///
/// Workouts in Recently deleted are only in [recentlyDeleted]: [sessions],
/// [inProgress] and [allSets] leave them out, so nothing built on them
/// (Home, History, Trends, goals) counts them.
class HistoryStore extends ChangeNotifier {
  HistoryStore(this._repo);

  final SessionRepository _repo;

  List<WorkoutSession> _sessions = const [];
  List<WorkoutSession> _inProgress = const [];
  List<WorkoutSession> _deleted = const [];
  Map<String, List<SetEntry>> _setsBySession = const {};
  bool _loaded = false;

  /// Finished workouts, newest first.
  List<WorkoutSession> get sessions => _sessions;

  /// Workouts that were interrupted before being finished (resumable).
  List<WorkoutSession> get inProgress => _inProgress;

  /// Workouts in Recently deleted, most recently deleted first. Each stays
  /// for [SessionRepository.deletedRetention], then the startup purge
  /// removes it.
  List<WorkoutSession> get recentlyDeleted => _deleted;

  /// Sets by session id, for every workout above, those in
  /// [recentlyDeleted] included.
  Map<String, List<SetEntry>> get setsBySession => _setsBySession;
  Iterable<SetEntry> get allSets =>
      _sessions.expand((s) => _setsBySession[s.id] ?? const <SetEntry>[]);
  bool get loaded => _loaded;

  List<SetEntry> setsFor(String sessionId) => _setsBySession[sessionId] ?? const [];

  Future<void> load() async {
    final sessions = await _repo.getSessions();
    final deleted = await _repo.getDeletedSessions();
    final sets = await _repo.getAllSets();
    final map = <String, List<SetEntry>>{};
    for (final s in sets) {
      map.putIfAbsent(s.sessionId, () => []).add(s);
    }
    // Only sessions with at least one logged set count.
    final withSets = sessions.where((s) => map.containsKey(s.id));
    _sessions = withSets.where((s) => s.isFinished).toList();
    _inProgress = withSets.where((s) => !s.isFinished).toList();
    _deleted = deleted.where((s) => map.containsKey(s.id)).toList();
    _setsBySession = map;
    _loaded = true;
    notifyListeners();
  }

  /// Deletes a workout. A finished one moves to Recently deleted with its
  /// sets, so [restoreSession] can bring it back; an unfinished one (Home's
  /// Discard) is deleted for good.
  Future<void> deleteSession(String id) async {
    if (_inProgress.any((s) => s.id == id)) {
      await _repo.deleteSession(id);
    } else {
      await _repo.softDeleteSession(id);
    }
    await load();
  }

  /// Puts a workout from Recently deleted back in History.
  Future<void> restoreSession(String id) async {
    await _repo.restoreSession(id);
    await load();
  }

  /// Removes a workout from Recently deleted for good, with its sets.
  Future<void> deleteForever(String id) async {
    if (!_deleted.any((s) => s.id == id)) return;
    await _repo.deleteSession(id);
    await load();
  }

  /// The finished workout [id], or null if there is none.
  WorkoutSession? find(String id) {
    for (final s in _sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Moves a finished workout to [start] and/or gives it [durationSeconds];
  /// its end and its sets move with it (`SessionRepository.updateTiming`).
  Future<void> updateTiming(String id, {DateTime? start, int? durationSeconds}) async {
    await _repo.updateTiming(id, start: start, durationSeconds: durationSeconds);
    await load();
  }

  /// Fixes a set in a finished workout.
  Future<void> updateSet(SetEntry e) async {
    await _repo.updateSet(e);
    await load();
  }

  /// Removes a whole set (both sides for single-side sets) from a finished
  /// workout. Deleting its last set moves the whole workout, that set
  /// included, to Recently deleted instead, so a restore brings it back as
  /// it was.
  Future<void> deleteSet(SetEntry e) async {
    final all = setsFor(e.sessionId).where((s) => s.exerciseId == e.exerciseId).toList();
    final removed = all.where((s) => s.setNumber == e.setNumber).map((s) => s.id).toList();
    if (setsFor(e.sessionId).length == removed.length) {
      await _repo.softDeleteSession(e.sessionId);
    } else {
      final renumbered = [
        for (final s in all)
          if (s.setNumber > e.setNumber) s.copyWith(setNumber: s.setNumber - 1),
      ];
      await _repo.deleteSets(removed, renumbered);
    }
    await load();
  }
}
