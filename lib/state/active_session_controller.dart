import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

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
  double? draftRpe;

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
  int _defaultRest = RoutineExercise.defaultRestSeconds;
  bool _closed = false;

  bool get isFreeform => session.routineId == null;
  int get totalSets => exercises.fold(0, (n, e) => n + e.completedSets);
  bool get hasEntries => exercises.any((e) => e.sets.isNotEmpty);
  double get totalVolume => exercises.fold(
      0.0, (v, e) => v + e.sets.fold(0.0, (w, s) => w + s.volume));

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
    int defaultRestSeconds = RoutineExercise.defaultRestSeconds,
  }) async {
    final session = WorkoutSession(
      id: _uuid.v4(),
      date: DateTime.now(),
      durationSeconds: 0,
      routineId: routine?.id,
    );
    await repo.insertSession(session);

    final exercises = <SessionExercise>[
      for (final item in items)
        if (library[item.exerciseId] != null) _fromItem(library[item.exerciseId]!, item),
    ];
    final c = ActiveSessionController._(
        repo, session, routine?.name ?? 'Freeform workout', exercises);
    c._lastSets.addAll(lastSetByExercise);
    c._defaultRest = defaultRestSeconds;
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
    int defaultRestSeconds = RoutineExercise.defaultRestSeconds,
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
          restSeconds: defaultRestSeconds,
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
    c._defaultRest = defaultRestSeconds;
    return c;
  }

  void addExercise(Exercise e) {
    if (exercises.any((x) => x.exercise.id == e.id)) return;
    final last = _lastSets[e.id];
    exercises.add(SessionExercise(
      exercise: e,
      draftReps: last?.actualReps ?? 10,
      draftWeight: last?.actualWeight ?? 0,
      restSeconds: _defaultRest,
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

  void updateDraft(SessionExercise e, {int? reps, double? weight, double? rpe, bool clearRpe = false}) {
    if (reps != null) e.draftReps = reps;
    if (weight != null) e.draftWeight = weight;
    if (clearRpe) {
      e.draftRpe = null;
    } else if (rpe != null) {
      e.draftRpe = rpe;
    }
    notifyListeners();
  }

  /// Logs the current draft into [setNumber] (and [side] for single-side
  /// exercises). Updates the UI first (so it feels instant) and rolls back
  /// if the write fails. Returns an error message, or null.
  Future<String?> logSet(SessionExercise e, {required int setNumber, Side? side}) async {
    if (e.draftReps <= 0) return 'Reps must be at least 1.';
    if (e.draftWeight < 0) return 'Weight can\'t be negative.';
    final rpe = e.draftRpe;
    if (rpe != null && (rpe < 1 || rpe > 10)) return 'RPE must be 1–10.';

    final entry = SetEntry(
      id: _uuid.v4(),
      sessionId: session.id,
      exerciseId: e.exercise.id,
      actualReps: e.draftReps,
      actualWeight: e.draftWeight,
      rpe: rpe,
      setNumber: setNumber,
      side: side,
    );
    e.sets.add(entry);
    e.draftRpe = null;
    notifyListeners();
    try {
      await _repo.insertSet(entry);
      return null;
    } catch (_) {
      e.sets.remove(entry);
      notifyListeners();
      return 'Couldn\'t save that set. Please try again.';
    }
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
  /// sets is discarded instead. Returns true if a session was saved.
  Future<bool> finish() async {
    if (_closed) return false;
    _closed = true;
    if (!hasEntries) {
      await _repo.deleteSession(session.id);
      return false;
    }
    final now = DateTime.now();
    await _repo.finishSession(session.id, now.difference(session.date).inSeconds, now);
    return true;
  }

  Future<void> discard() async {
    if (_closed) return;
    _closed = true;
    await _repo.deleteSession(session.id);
  }
}
