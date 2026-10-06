import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../config/rest_limits.dart';
import '../db/repositories/session_repository.dart';
import '../models/exercise.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';

/// One exercise card in the active session, with the pre-filled "next set"
/// draft so logging is a single tap when nothing changes.
class SessionExercise {
  SessionExercise({
    required this.exercise,
    this.target,
    required this.draftReps,
    required this.draftWeight,
    required this.restSeconds,
  });

  final Exercise exercise;

  /// Rest started after each logged set; adjustable mid-workout.
  int restSeconds;
  final RoutineExercise? target;

  /// Every logged entry. A single-side set is two entries (left and right)
  /// that share a set number.
  final List<SetEntry> sets = [];

  int draftReps;

  /// Kilograms.
  double draftWeight;

  /// Entries grouped by set number, in order.
  List<List<SetEntry>> get groups {
    final map = <int, List<SetEntry>>{};
    for (final s in sets) {
      map.putIfAbsent(s.setNumber, () => []).add(s);
    }
    final keys = map.keys.toList()..sort();
    return [for (final k in keys) map[k]!];
  }

  /// A set counts once it has no side, or both sides are logged.
  int get completedSets => groups
      .where((g) => g.any((s) => s.side == null) || g.map((s) => s.side).toSet().length == 2)
      .length;

  bool get targetMet => target != null && completedSets >= target!.targetSets;

  /// Set number and side the next tap will log. For single-side exercises
  /// this alternates weaker side first, then the other side, per set.
  ({int setNumber, Side? side}) nextSlot({required bool unilateral, Side? weakerSide}) {
    final gs = groups;
    if (!unilateral) return (setNumber: (gs.isEmpty ? 0 : gs.last.first.setNumber) + 1, side: null);
    final first = weakerSide ?? Side.left;
    if (gs.isNotEmpty) {
      final last = gs.last;
      final sides = last.map((s) => s.side).toSet();
      if (sides.length == 1 && sides.single != null) {
        final other = sides.single == Side.left ? Side.right : Side.left;
        return (setNumber: last.first.setNumber, side: other);
      }
    }
    return (setNumber: (gs.isEmpty ? 0 : gs.last.first.setNumber) + 1, side: first);
  }
}

/// A set [ActiveSessionController.logNext] has put on screen, and how its
/// write went.
class LogOutcome {
  const LogOutcome._({this.entry, this.restSeconds, required this.saved});

  /// The new entry, or null when the draft was invalid and nothing was logged.
  final SetEntry? entry;

  /// Rest to start now, or null: no rest after the first side of a
  /// single-side set, because the other side comes straight after.
  final int? restSeconds;

  /// Completes with null once the set is stored, or with a message to show
  /// when it wasn't (the set has then been taken back off the screen).
  final Future<String?> saved;
}

/// Drives a workout in progress. The session row is written when the workout
/// starts and each set is written as it is logged, so nothing is lost if the
/// app is closed mid-workout; such a session can be resumed later.
class ActiveSessionController extends ChangeNotifier {
  ActiveSessionController._(this._repo, this.session, this.title, this.exercises);

  static const _uuid = Uuid();

  final SessionRepository _repo;
  final WorkoutSession session;
  final String title;
  final List<SessionExercise> exercises;
  final Map<String, SetEntry> _lastSets = {};

  /// Rest for an exercise that has no routine target (freeform, added
  /// mid-workout, or found only in the sets of a resumed workout).
  int Function(Exercise exercise) _restFor = _fallbackRest;
  bool _closed = false;

  /// Exercises with a set being written; a second tap meanwhile is ignored.
  final Set<SessionExercise> _inFlight = {};

  /// Inserts still running, by entry id. Each completes with whether the set
  /// was stored.
  final Map<String, Future<bool>> _pendingSaves = {};

  /// Bumped per rating, by entry id, so a failed rating only rolls back if
  /// no newer one has replaced it.
  final Map<String, int> _ratingVersions = {};

  /// The RPE last known to be in the database, by entry id, for entries
  /// that have been rated. A failed rating rolls back to it, not to what was
  /// on screen, which may have been another rating still being written.
  final Map<String, double?> _storedRpe = {};

  bool get isFreeform => session.routineId == null;
  int get totalSets => exercises.fold(0, (n, e) => n + e.completedSets);
  bool get hasEntries => exercises.any((e) => e.sets.isNotEmpty);
  double get totalVolume => exercises.fold(
      0.0, (v, e) => v + e.sets.fold(0.0, (w, s) => w + s.volume));

  static int _fallbackRest(Exercise _) => RestLimits.fallback;

  static SessionExercise _fromItem(Exercise e, RoutineExercise item) => SessionExercise(
        exercise: e,
        target: item,
        draftReps: item.targetReps,
        draftWeight: item.targetWeight,
        restSeconds: item.restSeconds,
      );

  static Future<ActiveSessionController> start({
    required SessionRepository repo,
    Routine? routine,
    List<RoutineExercise> items = const [],
    required Map<String, Exercise> library,
    Map<String, SetEntry> lastSetByExercise = const {},
    int Function(Exercise exercise) restFor = _fallbackRest,
  }) async {
    final session = WorkoutSession(
      id: _uuid.v4(),
      date: clock.now(),
      durationSeconds: 0,
      routineId: routine?.id,
      name: routine?.name,
    );
    await repo.insertSession(session);

    final exercises = <SessionExercise>[
      for (final item in items)
        if (library[item.exerciseId] != null) _fromItem(library[item.exerciseId]!, item),
    ];
    final c = ActiveSessionController._(
        repo, session, routine?.name ?? 'Freeform workout', exercises);
    c._lastSets.addAll(lastSetByExercise);
    c._restFor = restFor;
    return c;
  }

  /// Rebuilds an interrupted workout: the routine's exercises (if the routine
  /// still exists) plus any other exercise that already has sets.
  static ActiveSessionController resume({
    required SessionRepository repo,
    required WorkoutSession session,
    required List<SetEntry> sets,
    Routine? routine,
    List<RoutineExercise> items = const [],
    required Map<String, Exercise> library,
    Map<String, SetEntry> lastSetByExercise = const {},
    int Function(Exercise exercise) restFor = _fallbackRest,
  }) {
    final exercises = <SessionExercise>[
      for (final item in items)
        if (library[item.exerciseId] != null) _fromItem(library[item.exerciseId]!, item),
    ];
    final sorted = [...sets]..sort((a, b) => a.setNumber.compareTo(b.setNumber));
    for (final s in sorted) {
      var ex = exercises.where((x) => x.exercise.id == s.exerciseId).firstOrNull;
      if (ex == null) {
        final e = library[s.exerciseId];
        if (e == null) continue;
        ex = SessionExercise(
          exercise: e,
          draftReps: s.actualReps,
          draftWeight: s.actualWeight,
          restSeconds: restFor(e),
        );
        exercises.add(ex);
      }
      ex.sets.add(s);
      // Carry on from the last logged numbers.
      ex.draftReps = s.actualReps;
      ex.draftWeight = s.actualWeight;
    }
    final c = ActiveSessionController._(
        repo, session, routine?.name ?? 'Freeform workout', exercises);
    c._lastSets.addAll(lastSetByExercise);
    c._restFor = restFor;
    return c;
  }

  void addExercise(Exercise e) {
    if (exercises.any((x) => x.exercise.id == e.id)) return;
    final last = _lastSets[e.id];
    exercises.add(SessionExercise(
      exercise: e,
      draftReps: last?.actualReps ?? 10,
      draftWeight: last?.actualWeight ?? 0,
      restSeconds: _restFor(e),
    ));
    notifyListeners();
  }

  void setRest(SessionExercise e, int seconds) {
    e.restSeconds = seconds;
    notifyListeners();
  }

  void removeExercise(SessionExercise e) {
    if (e.sets.isNotEmpty) return;
    exercises.remove(e);
    notifyListeners();
  }

  void updateDraft(SessionExercise e, {int? reps, double? weight}) {
    if (reps != null) e.draftReps = reps;
    if (weight != null) e.draftWeight = weight;
    notifyListeners();
  }

  /// Logs the draft into the next slot of [e]: the next set number, or for a
  /// single-side exercise the other side of the current set. The slot is
  /// worked out now, from the sets already logged, not when the card was
  /// built. [exercise] is the exercise as currently edited (single-side
  /// and weaker side can change mid-workout); it defaults to [e]'s.
  ///
  /// The set shows at once and is rolled back if the write fails. Returns
  /// null, logging nothing, while an earlier set of [e] is still being
  /// written, so a double tap logs one set.
  LogOutcome? logNext(SessionExercise e, {Exercise? exercise}) {
    if (_inFlight.contains(e)) return null;
    final error = e.draftReps <= 0
        ? 'Reps must be at least 1.'
        : e.draftWeight < 0
            ? 'Weight can\'t be negative.'
            : null;
    if (error != null) return LogOutcome._(saved: Future.value(error));

    final ex = exercise ?? e.exercise;
    final slot = e.nextSlot(unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
    final firstSide = slot.side != null && !e.sets.any((s) => s.setNumber == slot.setNumber);
    final entry = SetEntry(
      id: _uuid.v4(),
      sessionId: session.id,
      exerciseId: e.exercise.id,
      actualReps: e.draftReps,
      actualWeight: e.draftWeight,
      setNumber: slot.setNumber,
      side: slot.side,
      loggedAt: clock.now(),
    );
    e.sets.add(entry);
    _inFlight.add(e);
    notifyListeners();

    final stored = _insert(entry).whenComplete(() {
      _inFlight.remove(e);
      _pendingSaves.remove(entry.id);
    });
    _pendingSaves[entry.id] = stored;
    return LogOutcome._(
      entry: entry,
      restSeconds: firstSide ? null : e.restSeconds,
      saved: stored.then((ok) {
        if (ok) return null;
        e.sets.removeWhere((s) => s.id == entry.id);
        notifyListeners();
        return 'Couldn\'t save that set. Please try again.';
      }),
    );
  }

  Future<bool> _insert(SetEntry entry) async {
    try {
      await _repo.insertSet(entry);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Rates the newest entry of [e] (the set just logged) with [rpe], or
  /// clears its rating when null. Updates the screen first and, if the write
  /// fails, goes back to the stored rating. If that set is still being
  /// inserted, waits for it, so the rating isn't written to a row that
  /// doesn't exist yet. Returns an error message, or null. A rating that a
  /// newer one has replaced reports nothing: the newer one decides what
  /// shows.
  Future<String?> rateLastSet(SessionExercise e, double? rpe) async {
    if (e.sets.isEmpty) return 'Log a set first.';
    if (rpe != null && (rpe < 1 || rpe > 10)) return 'RPE must be 1–10.';
    final before = e.sets.last;
    final id = before.id;
    // The first rating of an entry finds the stored value on screen: the
    // insert wrote it (or the database had it, for a resumed workout).
    _storedRpe.putIfAbsent(id, () => before.rpe);
    final version = _ratingVersions[id] = (_ratingVersions[id] ?? 0) + 1;
    _replace(e, id, (s) => s.copyWith(rpe: () => rpe));
    notifyListeners();

    // A failed insert rolls the set back and reports it already.
    if (!await (_pendingSaves[id] ?? Future.value(true))) return null;
    final rated = e.sets.where((s) => s.id == id).firstOrNull;
    if (rated == null) return null; // deleted meanwhile
    try {
      await _repo.updateSet(rated.copyWith(rpe: () => rpe));
      _storedRpe[id] = rpe;
      return null;
    } catch (_) {
      if (_ratingVersions[id] != version) return null;
      final stored = _storedRpe[id];
      _replace(e, id, (s) => s.copyWith(rpe: () => stored));
      notifyListeners();
      return 'Couldn\'t save the RPE. Please try again.';
    }
  }

  /// Swaps the entry [id] of [e] for [change] of it, if it's still there.
  void _replace(SessionExercise e, String id, SetEntry Function(SetEntry) change) {
    final i = e.sets.indexWhere((s) => s.id == id);
    if (i >= 0) e.sets[i] = change(e.sets[i]);
  }

  /// Deletes a whole set (both sides of a single-side set) and renumbers the
  /// later sets so numbers stay 1..n.
  Future<void> deleteSet(SessionExercise e, int setNumber) async {
    final removed = e.sets.where((s) => s.setNumber == setNumber).toList();
    if (removed.isEmpty) return;
    e.sets.removeWhere((s) => s.setNumber == setNumber);
    final renumbered = <SetEntry>[];
    for (var i = 0; i < e.sets.length; i++) {
      final s = e.sets[i];
      if (s.setNumber > setNumber) {
        e.sets[i] = s.copyWith(setNumber: s.setNumber - 1);
        renumbered.add(e.sets[i]);
      }
    }
    notifyListeners();
    await _repo.deleteSets([for (final s in removed) s.id], renumbered);
  }

  /// Saves the duration and marks the workout finished. A session with no
  /// sets is discarded instead. Returns true if a session was saved. Throws
  /// if the write fails; the workout then stays open, so it can be retried.
  Future<bool> finish() async {
    if (_closed) return false;
    // A set still being written decides whether there is anything to save.
    await Future.wait(_pendingSaves.values);
    if (!hasEntries) {
      await _repo.deleteSession(session.id);
      _closed = true;
      return false;
    }
    final now = clock.now();
    await _repo.finishSession(session.id, now.difference(session.date).inSeconds, now);
    _closed = true;
    return true;
  }

  /// Deletes the workout and its sets. Throws if the write fails.
  Future<void> discard() async {
    if (_closed) return;
    await Future.wait(_pendingSaves.values);
    await _repo.deleteSession(session.id);
    _closed = true;
  }
}
