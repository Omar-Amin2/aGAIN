import 'package:flutter/foundation.dart';

import '../db/repositories/session_repository.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';

/// Completed sessions and their sets, used by Home, History and Trends.
///
/// [load] reads everything once, at launch. After that each change is
/// applied in place (roadmap P3 item 9): [applyFinished] reads back one
/// workout, [applyEdit] and [applyDelete] change only what was edited, so
/// finishing or correcting a workout costs the same after years of
/// history. Every change makes new lists and a new map, never mutates the
/// ones handed out.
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

  /// The workout [id], finished or not; null when there is none (or it has
  /// no sets).
  WorkoutSession? sessionById(String id) {
    for (final s in _sessions) {
      if (s.id == id) return s;
    }
    for (final s in _inProgress) {
      if (s.id == id) return s;
    }
    return null;
  }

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

  /// Reads workout [sessionId] back (its row and its sets) and puts it in
  /// place: after it was finished, linked to a routine, or changed some
  /// other way. Reads only that workout, through its index. A workout that
  /// is gone, or has no sets left, is taken out, as [load] would.
  Future<void> applyFinished(String sessionId) async {
    final session = await _repo.getSession(sessionId);
    final sets = session == null ? const <SetEntry>[] : await _repo.getSetsForSession(sessionId);
    _put(sessionId, session, sets);
  }

  /// Puts edits to workout [sessionId] in place without reading the
  /// history again: [changed] sets replace theirs (by id), [removedIds]
  /// go, and [session] replaces the workout's row when given. Its sets stay
  /// in set-number order.
  void applyEdit(
    String sessionId, {
    List<SetEntry> changed = const [],
    List<String> removedIds = const [],
    WorkoutSession? session,
  }) {
    final byId = {for (final s in changed) s.id: s};
    final removed = removedIds.toSet();
    final sets = [
      for (final s in setsFor(sessionId))
        if (!removed.contains(s.id)) byId[s.id] ?? s,
    ];
    final row = session ?? sessionById(sessionId);
    _put(sessionId, row, sets);
  }

  /// Takes workout [sessionId] out: deleted, or discarded mid-workout.
  void applyDelete(String sessionId) => _put(sessionId, null, const []);

  /// Puts [session] with [sets] in place of whatever [id] was, or takes it
  /// out when [session] is null or has no sets.
  void _put(String id, WorkoutSession? session, List<SetEntry> sets) {
    final keep = session != null && sets.isNotEmpty;
    final map = Map.of(_setsBySession)..remove(id);
    if (keep) {
      // By set number, as [load] reads them; the two sides of a set keep
      // their order (a stable sort).
      final indexed = [...sets.indexed]
        ..sort((a, b) {
          final bySet = a.$2.setNumber.compareTo(b.$2.setNumber);
          return bySet != 0 ? bySet : a.$1.compareTo(b.$1);
        });
      map[id] = [for (final (_, s) in indexed) s];
    }
    List<WorkoutSession> without(List<WorkoutSession> list) => [
          for (final s in list)
            if (s.id != id) s,
        ];
    var finished = without(_sessions);
    var open = without(_inProgress);
    if (keep) {
      if (session.isFinished) {
        finished = _inserted(finished, session);
      } else {
        open = _inserted(open, session);
      }
    }
    _sessions = finished;
    _inProgress = open;
    _setsBySession = map;
    notifyListeners();
  }

  /// [list] (newest first) with [s] at its place by date.
  static List<WorkoutSession> _inserted(List<WorkoutSession> list, WorkoutSession s) {
    final at = list.indexWhere((x) => x.date.isBefore(s.date));
    return [...list]..insert(at < 0 ? list.length : at, s);
  }

  Future<void> deleteSession(String id) async {
    await _repo.deleteSession(id);
    applyDelete(id);
  }

  /// Fixes a set in a finished workout.
  Future<void> updateSet(SetEntry e) async {
    await _repo.updateSet(e);
    applyEdit(e.sessionId, changed: [e]);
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
      applyDelete(e.sessionId);
      return;
    }
    applyEdit(e.sessionId, changed: renumbered, removedIds: removed);
  }

  /// Makes workout [sessionId] one of routine [routineId], named [name]
  /// ("Save as routine" on a freeform workout).
  Future<void> linkRoutine(String sessionId, String routineId, {required String name}) async {
    await _repo.linkRoutine(sessionId, routineId, name: name);
    final s = sessionById(sessionId);
    if (s == null) return;
    applyEdit(sessionId, session: s.copyWith(routineId: () => routineId, name: () => name));
  }
}
