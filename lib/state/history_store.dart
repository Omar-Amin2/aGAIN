import 'dart:async';

import 'package:flutter/foundation.dart';

import '../db/repositories/session_repository.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../services/health_exporter.dart';
import '../l10n/l10n.dart';

/// Completed sessions and their sets, used by Home, History and Trends.
///
/// Workouts in Recently deleted are only in [recentlyDeleted]: [sessions],
/// [inProgress] and [allSets] leave them out, so nothing built on them
/// (Home, History, Trends, goals) counts them.
///
/// [load] reads everything once, at launch. After that each change is
/// applied in place (roadmap P3 item 9): [applyFinished] reads back one
/// workout, [applyEdit] and [applyDelete] change only what was edited, so
/// finishing or correcting a workout costs the same after years of
/// history. Every change makes new lists and a new map, never mutates the
/// ones handed out.
class HistoryStore extends ChangeNotifier {
  HistoryStore(this._repo, {Set<String> awaitingSet = const {}, Set<String> withExercises = const {}})
      : _awaitingSet = awaitingSet,
        _withExercises = withExercises;

  final SessionRepository _repo;

  /// The health app's copy of the finished workouts (P8, opt-in), told when
  /// one is deleted or brought back (F272): the app's `appProviders` sets
  /// it. Null without one.
  HealthExport? health;

  /// Takes finished workout [id]'s copy out of the health app, and puts it
  /// back when it is restored ([HealthExport.remove], [HealthExport.restore]):
  /// in the background, as Health is a copy.
  void _withdraw(String id) {
    final h = health;
    if (h != null) unawaited(h.remove(id));
  }

  void _putBack(String id) {
    final h = health;
    final s = sessionById(id);
    if (h == null || s == null || !s.isFinished) return;
    // Health shows neither the title nor the totals: the time is what counts.
    unawaited(h.restore(HealthWorkout.of(s, title: s.name ?? tr('Workout'))));
  }

  /// Open workouts that count with no set stored yet: one whose set the
  /// lock screen took while the app was closed, kept at launch
  /// (`RestStore.workoutsAwaitingSet`), so the workout bar can resume it
  /// and the replay logs that set. Every other workout counts only with a
  /// set, but for those in [_withExercises].
  final Set<String> _awaitingSet;

  /// Open workouts that count with no set stored yet too: put together
  /// (their saved tables list exercises, `SessionLayoutStore.withExercises`)
  /// when the app was closed on them, minimised or not, so the workout bar
  /// can resume them as they were left (UX round 2: minimising never ends a
  /// workout, and nor does the app being closed).
  final Set<String> _withExercises;

  /// Whether open workout [s] counts with no set stored yet.
  bool _awaits(WorkoutSession s) =>
      !s.isFinished && !s.isDeleted && (_awaitingSet.contains(s.id) || _withExercises.contains(s.id));

  /// Whether open workout [sessionId] has no set stored yet but one from
  /// the lock screen waiting ([HistoryStore.new]'s `awaitingSet`): the
  /// workout bar says so instead of "No sets yet".
  bool awaitsLockScreenSet(String sessionId) =>
      _awaitingSet.contains(sessionId) && setsFor(sessionId).isEmpty && _inProgress.any((s) => s.id == sessionId);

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

  /// The workout [id], finished or not; null when there is none (or it has
  /// no sets and awaits none from the lock screen).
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
    final deleted = await _repo.getDeletedSessions();
    final sets = await _repo.getAllSets();
    final map = <String, List<SetEntry>>{};
    for (final s in sets) {
      map.putIfAbsent(s.sessionId, () => []).add(s);
    }
    // Only sessions with at least one logged set count (and an open
    // workout awaiting its lock-screen set, or put together).
    final withSets = sessions.where((s) => map.containsKey(s.id) || _awaits(s));
    _sessions = withSets.where((s) => s.isFinished).toList();
    _inProgress = withSets.where((s) => !s.isFinished).toList();
    _deleted = deleted.where((s) => map.containsKey(s.id)).toList();
    _setsBySession = map;
    _loaded = true;
    notifyListeners();
  }

  /// Reads workout [sessionId] back (its row and its sets) and puts it in
  /// place: after it was finished, linked to a routine, moved to or out of
  /// Recently deleted, or changed some other way. Reads only that workout,
  /// through its index. A workout that is gone, or has no sets left, is
  /// taken out, as [load] would.
  Future<void> applyFinished(String sessionId) async {
    final session = await _repo.getSession(sessionId);
    final sets = session == null ? const <SetEntry>[] : await _repo.getSetsForSession(sessionId);
    _put(sessionId, session, sets);
  }

  /// Reads workouts [ids] back ([applyFinished]), after something else
  /// changed their rows (a routine deleted or put back changes their
  /// `routine_id`); past [rereadLimit] of them the whole history is read
  /// once instead ([load]).
  Future<void> reread(Iterable<String> ids) async {
    final list = ids.toSet().toList();
    if (list.length > rereadLimit) return load();
    for (final id in list) {
      await applyFinished(id);
    }
  }

  /// How many workouts [reread] reads one by one.
  static const rereadLimit = 30;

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
    final row = session ?? sessionById(sessionId) ?? _deletedById(sessionId);
    _put(sessionId, row, sets);
  }

  /// Takes workout [sessionId] out: deleted for good, or discarded
  /// mid-workout.
  void applyDelete(String sessionId) => _put(sessionId, null, const []);

  /// Puts [session] with [sets] in place of whatever [id] was (in History,
  /// in progress or in Recently deleted, by its row), or takes it out when
  /// [session] is null or has no sets (unless it is open and awaits its
  /// lock-screen set or was put together, as in [load]).
  void _put(String id, WorkoutSession? session, List<SetEntry> sets) {
    final keep = session != null && (sets.isNotEmpty || _awaits(session));
    final map = Map.of(_setsBySession)..remove(id);
    if (keep && sets.isNotEmpty) {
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
    var deleted = without(_deleted);
    if (keep) {
      if (session.isDeleted) {
        deleted = _insertedDeleted(deleted, session);
      } else if (session.isFinished) {
        finished = _inserted(finished, session);
      } else {
        open = _inserted(open, session);
      }
    }
    _sessions = finished;
    _inProgress = open;
    _deleted = deleted;
    _setsBySession = map;
    notifyListeners();
  }

  /// [list] (newest first) with [s] at its place by date.
  static List<WorkoutSession> _inserted(List<WorkoutSession> list, WorkoutSession s) {
    final at = list.indexWhere((x) => x.date.isBefore(s.date));
    return [...list]..insert(at < 0 ? list.length : at, s);
  }

  /// [list] (Recently deleted's order: most recently deleted first, then
  /// newest) with [s] at its place.
  static List<WorkoutSession> _insertedDeleted(List<WorkoutSession> list, WorkoutSession s) {
    final at = list.indexWhere((x) {
      final byDeleted = x.deletedAt!.compareTo(s.deletedAt!);
      return byDeleted != 0 ? byDeleted < 0 : x.date.isBefore(s.date);
    });
    return [...list]..insert(at < 0 ? list.length : at, s);
  }

  WorkoutSession? _deletedById(String id) {
    for (final s in _deleted) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Deletes a workout. A finished one moves to Recently deleted with its
  /// sets, so [restoreSession] can bring it back; an unfinished one (a
  /// Discard) is deleted for good.
  Future<void> deleteSession(String id) async {
    if (_inProgress.any((s) => s.id == id)) {
      await _repo.deleteSession(id);
      applyDelete(id);
    } else {
      await _repo.softDeleteSession(id);
      await applyFinished(id);
      _withdraw(id);
    }
  }

  /// Puts a workout from Recently deleted back in History, and in the
  /// health app if it was taken out of it.
  Future<void> restoreSession(String id) async {
    await _repo.restoreSession(id);
    await applyFinished(id);
    _putBack(id);
  }

  /// Removes a workout from Recently deleted for good, with its sets.
  Future<void> deleteForever(String id) async {
    if (!_deleted.any((s) => s.id == id)) return;
    await _repo.deleteSession(id);
    applyDelete(id);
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
    await applyFinished(id);
  }

  /// Saves the notes of workout [id] (History's workout and the summary,
  /// H13), or clears them with null (or blank). Throws if the write fails.
  Future<void> updateNotes(String id, String? notes) async {
    final text = SessionRepository.cleanNotes(notes);
    await _repo.updateNotes(id, text);
    final s = sessionById(id) ?? _deletedById(id);
    if (s == null) return;
    applyEdit(id, session: s.copyWith(notes: () => text));
  }

  /// Renames workout [id] (History's workout sheet), or takes its name away
  /// with null (or blank). Throws if the write fails.
  Future<void> updateName(String id, String? name) async {
    final text = SessionRepository.cleanNotes(name);
    await _repo.updateName(id, text);
    final s = sessionById(id) ?? _deletedById(id);
    if (s == null) return;
    applyEdit(id, session: s.copyWith(name: () => text));
  }

  /// Fixes a set in a finished workout.
  Future<void> updateSet(SetEntry e) async {
    await _repo.updateSet(e);
    applyEdit(e.sessionId, changed: [e]);
  }

  /// Adds a set forgotten in a finished workout ([entries]: both sides of a
  /// single-side one together), or an exercise's first. Reads back only
  /// that workout ([applyFinished]): [applyEdit] puts in place sets it
  /// already has.
  Future<void> addSets(List<SetEntry> entries) async {
    if (entries.isEmpty) return;
    for (final e in entries) {
      await _repo.insertSet(e);
    }
    await applyFinished(entries.first.sessionId);
  }

  /// Removes a whole set (both sides for single-side sets) from a finished
  /// workout. Deleting its last set moves the whole workout, that set
  /// included, to Recently deleted instead, so a restore brings it back as
  /// it was. The later sets of its card ([SetEntry.card]: the same exercise
  /// twice is two cards, each numbered from 1) move up. Returns what went,
  /// for Undo ([restoreSet]).
  Future<RemovedHistorySet> deleteSet(SetEntry e) async {
    final all = setsFor(e.sessionId).where((s) => s.card == e.card).toList();
    final removed = all.where((s) => s.setNumber == e.setNumber).toList();
    if (setsFor(e.sessionId).length == removed.length) {
      await _repo.softDeleteSession(e.sessionId);
      await applyFinished(e.sessionId);
      _withdraw(e.sessionId);
      return RemovedHistorySet._(sessionId: e.sessionId, entries: removed, later: const [], workout: true);
    }
    final later = [for (final s in all) if (s.setNumber > e.setNumber) s];
    final renumbered = [for (final s in later) s.copyWith(setNumber: s.setNumber - 1)];
    await _repo.deleteSets([for (final s in removed) s.id], renumbered);
    applyEdit(e.sessionId, changed: renumbered, removedIds: [for (final s in removed) s.id]);
    return RemovedHistorySet._(sessionId: e.sessionId, entries: removed, later: later, workout: false);
  }

  /// Puts back a set [deleteSet] took out (Undo): the same entries, ids,
  /// numbers and log times, the later sets numbered as before; or, when it
  /// was the workout's last, the workout back from Recently deleted.
  Future<void> restoreSet(RemovedHistorySet removed) async {
    if (removed.workout) {
      await restoreSession(removed.sessionId);
      return;
    }
    final have = {for (final s in setsFor(removed.sessionId)) s.id};
    if (removed.entries.every((s) => have.contains(s.id))) return; // back already
    await _repo.restoreSets(removed.entries, removed.later);
    await applyFinished(removed.sessionId);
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

/// A set [HistoryStore.deleteSet] took out of a finished workout, for Undo.
class RemovedHistorySet {
  const RemovedHistorySet._({
    required this.sessionId,
    required this.entries,
    required this.later,
    required this.workout,
  });

  final String sessionId;

  /// Its entries (both sides of a single-side set), as they were.
  final List<SetEntry> entries;

  /// The card's later sets, with the numbers they had before.
  final List<SetEntry> later;

  /// It was the workout's last set: the workout went to Recently deleted.
  final bool workout;
}
