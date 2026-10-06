import 'dart:math' as math;

import '../db/repositories/session_repository.dart';
import '../models/exercise.dart';
import '../models/set_entry.dart';
import '../models/set_type.dart';

/// Where a set sits, for lining it up with another workout: its kind
/// ([SetClass]), its place among the sets of that kind (1-based), and its
/// side. Warm-ups are numbered apart from working sets, so adding a warm-up
/// never shifts "working set 2" onto another set.
class SetSlot {
  const SetSlot({required this.setNumber, required this.type, required this.ordinal, this.side})
    : assert(ordinal >= 1);

  /// The set's place in today's table, 1..n.
  final int setNumber;
  final SetType type;

  /// 1-based among the sets of [setClass] before and including this one.
  final int ordinal;

  /// Left or right for a single-side set; null otherwise.
  final Side? side;

  SetClass get setClass => type.setClass;

  @override
  String toString() =>
      'SetSlot(#$setNumber ${type.name} ${setClass.name}$ordinal ${side?.name ?? ''})';
}

/// The entry of [sets] (one exercise's sets in one workout) at the
/// [ordinal]-th set of [setClass], on [side]. Sets count in set-number
/// order; the two sides of a single-side set share a number and count once.
/// When the sides don't match (the exercise was done two-sided then, or
/// one-sided now) any entry of that set stands in, a two-sided one first.
SetEntry? entryAt(Iterable<SetEntry> sets, SetClass setClass, int ordinal, {Side? side}) {
  if (ordinal < 1) return null;
  final byNumber = <int, List<SetEntry>>{};
  for (final s in sets) {
    byNumber.putIfAbsent(s.setNumber, () => []).add(s);
  }
  final numbers = byNumber.keys.toList()..sort();
  var seen = 0;
  for (final n in numbers) {
    final group = byNumber[n]!;
    if (group.first.setType.setClass != setClass) continue;
    if (++seen < ordinal) continue;
    return group.where((s) => s.side == side).firstOrNull ??
        group.where((s) => s.side == null).firstOrNull ??
        group.first;
  }
  return null;
}

/// [sets] (of one or more workouts) with each exercise's cards numbered as
/// one table. An imported workout can have an exercise twice (Strong's and
/// Hevy's cards, [SetEntry.occurrence]), each card numbered from 1, while a
/// workout here has one card per exercise and tells its sets apart by
/// number. So each later card's sets follow the earlier cards' (as a custom
/// exercise's merge numbers them, `ExerciseRepository.mergeCustom`), and
/// none hides another's: Repeat workout, PREVIOUS and Save as routine keep
/// both blocks. The order of [sets] is kept.
List<SetEntry> numberedAsOneCard(Iterable<SetEntry> sets) {
  final list = sets.toList();
  if (list.every((s) => s.occurrence == 0)) return list;
  // The last set number of each card.
  final last = <(String, String, int), int>{};
  for (final s in list) {
    final card = (s.sessionId, s.exerciseId, s.occurrence);
    last[card] = math.max(last[card] ?? 0, s.setNumber);
  }
  int before(SetEntry s) => [
        for (final MapEntry(key: (session, exercise, occurrence), value: n) in last.entries)
          if (session == s.sessionId && exercise == s.exerciseId && occurrence < s.occurrence) n,
      ].fold(0, (a, b) => a + b);
  return [
    for (final s in list) s.occurrence == 0 ? s : s.copyWith(setNumber: s.setNumber + before(s)),
  ];
}

/// One exercise's sets in the workout it was last done in, its cards (if
/// an import had it twice) numbered as one ([numberedAsOneCard]).
class PreviousSession {
  PreviousSession({required this.sessionId, required List<SetEntry> sets, this.fromRoutine = false})
    : sets = List.unmodifiable(
          numberedAsOneCard(sets)..sort((a, b) => a.setNumber.compareTo(b.setNumber)));

  final String sessionId;

  /// In set-number order.
  final List<SetEntry> sets;

  /// Whether it was a workout of the routine being started (rather than the
  /// newest workout anywhere).
  final bool fromRoutine;

  /// When the first of these sets was logged.
  DateTime? get date {
    DateTime? first;
    for (final s in sets) {
      final at = s.loggedAt;
      if (at != null && (first == null || at.isBefore(first))) first = at;
    }
    return first;
  }

  /// The set at [ordinal] of [setClass] on [side]; see [entryAt].
  SetEntry? slot(SetClass setClass, int ordinal, {Side? side}) =>
      entryAt(sets, setClass, ordinal, side: side);

  /// The type of each set, by set number: what an exercise without a plan
  /// repeats ("W W 1 2 3").
  List<SetType> get structure {
    final types = <int, SetType>{};
    for (final s in sets) {
      types.putIfAbsent(s.setNumber, () => s.setType);
    }
    final numbers = types.keys.toList()..sort();
    return [for (final n in numbers) types[n]!];
  }
}

/// "Last time" for the exercises of a workout: per exercise, the newest
/// finished, non-deleted workout of the routine being started, or failing
/// that the newest anywhere (routine first, then global). Workouts in
/// progress never count, so a resumed workout is never its own "last time".
///
/// Built from `SessionRepository.recentSetsFor` ([load]), or from its
/// results directly ([PreviousPerformance.new]).
class PreviousPerformance {
  /// [routine] and [global] are `recentSetsFor` results: per exercise,
  /// newest workout first, each workout's sets in logged order. [routine]
  /// holds only workouts of the routine being started.
  factory PreviousPerformance({
    Map<String, List<SetEntry>> routine = const {},
    Map<String, List<SetEntry>> global = const {},
  }) {
    final sessions = <String, PreviousSession>{};
    final last = <String, SetEntry>{};
    for (final id in {...routine.keys, ...global.keys}) {
      final scoped = _newestWorkout(routine[id]);
      final any = _newestWorkout(global[id]);
      if (scoped != null) {
        sessions[id] = PreviousSession(
          sessionId: scoped.first.sessionId,
          sets: scoped,
          fromRoutine: true,
        );
      } else if (any != null) {
        sessions[id] = PreviousSession(sessionId: any.first.sessionId, sets: any);
      }
      final latest = _lastWorkingSet(global[id]) ?? _lastWorkingSet(routine[id]);
      if (latest != null) last[id] = latest;
    }
    return PreviousPerformance._(sessions, last);
  }

  const PreviousPerformance._(this._sessions, this._last);

  static const empty = PreviousPerformance._({}, {});

  final Map<String, PreviousSession> _sessions;
  final Map<String, SetEntry> _last;

  /// Reads "last time" for [exerciseIds]: the newest workout of [routineId]
  /// (when given) and the few newest anywhere.
  static Future<PreviousPerformance> load(
    SessionRepository repo, {
    required Set<String> exerciseIds,
    String? routineId,
  }) async {
    if (exerciseIds.isEmpty) return empty;
    final routine = routineId == null
        ? const <String, List<SetEntry>>{}
        : await repo.recentSetsFor(exerciseIds, maxSessions: 1, routineId: routineId);
    // A few workouts back, so "the last value anywhere" can skip a workout
    // that had only warm-ups of the exercise.
    final global = await repo.recentSetsFor(exerciseIds, maxSessions: 3);
    return PreviousPerformance(routine: routine, global: global);
  }

  /// The workout [exerciseId] was last done in, routine first; null when it
  /// has never been done.
  PreviousSession? forExercise(String exerciseId) => _sessions[exerciseId];

  /// The newest working set of [exerciseId] in any workout (or, when it has
  /// only ever had warm-ups and drops, its newest set): prefill's "last value
  /// anywhere".
  SetEntry? lastAnywhere(String exerciseId) => _last[exerciseId];

  Set<String> get exerciseIds => {..._sessions.keys, ..._last.keys};

  /// This, with [other]'s exercises added or replaced.
  PreviousPerformance merge(PreviousPerformance other) =>
      PreviousPerformance._({..._sessions, ...other._sessions}, {..._last, ...other._last});

  /// The sets of the first (newest) workout in a `recentSetsFor` list.
  static List<SetEntry>? _newestWorkout(List<SetEntry>? newestFirst) {
    if (newestFirst == null || newestFirst.isEmpty) return null;
    final id = newestFirst.first.sessionId;
    return [
      for (final s in newestFirst)
        if (s.sessionId == id) s,
    ];
  }

  /// The last logged working set of the newest workout that has one, else
  /// the newest workout's last set.
  static SetEntry? _lastWorkingSet(List<SetEntry>? newestFirst) {
    if (newestFirst == null || newestFirst.isEmpty) return null;
    final bySession = <String, List<SetEntry>>{};
    for (final s in newestFirst) {
      bySession.putIfAbsent(s.sessionId, () => []).add(s);
    }
    for (final sets in bySession.values) {
      final working = sets.where((s) => s.setType.countsTowardTarget);
      if (working.isNotEmpty) return working.last;
    }
    return bySession.values.first.last;
  }
}
