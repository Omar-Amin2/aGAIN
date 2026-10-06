import 'package:flutter/foundation.dart';

import '../db/repositories/session_repository.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';

/// Completed sessions and their sets, used by Home, History and Trends.
class HistoryStore extends ChangeNotifier {
  HistoryStore(this._repo);

  final SessionRepository _repo;

  List<WorkoutSession> _sessions = const [];
  List<WorkoutSession> _inProgress = const [];
  Map<String, List<SetEntry>> _setsBySession = const {};
  bool _loaded = false;

  /// Finished workouts, newest first.
  List<WorkoutSession> get sessions => _sessions;

  /// Workouts that were interrupted before being finished (resumable).
  List<WorkoutSession> get inProgress => _inProgress;
  Map<String, List<SetEntry>> get setsBySession => _setsBySession;
  Iterable<SetEntry> get allSets =>
      _sessions.expand((s) => _setsBySession[s.id] ?? const <SetEntry>[]);
  bool get loaded => _loaded;

  List<SetEntry> setsFor(String sessionId) => _setsBySession[sessionId] ?? const [];

  Future<void> load() async {
    final sessions = await _repo.getSessions();
    final sets = await _repo.getAllSets();
    final map = <String, List<SetEntry>>{};
    for (final s in sets) {
      map.putIfAbsent(s.sessionId, () => []).add(s);
    }
    // Only sessions with at least one logged set count.
    final withSets = sessions.where((s) => map.containsKey(s.id));
    _sessions = withSets.where((s) => s.isFinished).toList();
    _inProgress = withSets.where((s) => !s.isFinished).toList();
    _setsBySession = map;
    _loaded = true;
    notifyListeners();
  }

  Future<void> deleteSession(String id) async {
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
  /// workout; deleting the last set deletes the workout.
  Future<void> deleteSet(SetEntry e) async {
    final all = setsFor(e.sessionId).where((s) => s.exerciseId == e.exerciseId).toList();
    final removed = all.where((s) => s.setNumber == e.setNumber).map((s) => s.id).toList();
    final renumbered = [
      for (final s in all)
        if (s.setNumber > e.setNumber) s.copyWith(setNumber: s.setNumber - 1),
    ];
    await _repo.deleteSets(removed, renumbered);
    if (setsFor(e.sessionId).length == removed.length) {
      await _repo.deleteSession(e.sessionId);
    }
    await load();
  }
}
