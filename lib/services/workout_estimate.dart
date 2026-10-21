import 'dart:math' as math;

import '../models/exercise.dart';
import '../models/routine_exercise.dart';
import '../models/set_type.dart';
import '../state/library_store.dart';
import '../state/training_profile.dart';
import 'rest_resolver.dart';
import '../l10n/l10n.dart';

/// How long a routine takes, roughly: Home's "5 exercises · about 45 min"
/// (roadmap §4.9). Pure, so it is easy to test.
///
/// Each set is [workSeconds] of work (twice for a single-side exercise, a
/// side each) and then the rest the workout would start after it, from the
/// same resolver ([resolveRest]): the routine's per-set rest, warm-up rest
/// and "before next exercise", with nothing after the last set. Rest timers
/// switched off in Settings still count: the lifter rests either way.
abstract final class WorkoutEstimate {
  /// Work per set (per side), the plan page's figure (`PlannedDay.estimate`).
  static const workSeconds = 40;

  /// [items] in their order; an item whose exercise [findExercise] doesn't
  /// know can't be done, so it doesn't count.
  static Duration of(
    List<RoutineExercise> items, {
    required Exercise? Function(String id) findExercise,
    RestSettings settings = const RestSettings(),
  }) {
    final rest = RestSettings(
      warmupSeconds: settings.warmupSeconds,
      beforeNextSeconds: settings.beforeNextSeconds,
      restFor: settings.restFor,
    );
    final known = [
      for (final i in items)
        if (findExercise(i.exerciseId) case final e?) (i, e),
    ];
    var seconds = 0;
    for (var n = 0; n < known.length; n++) {
      final (item, exercise) = known[n];
      final work = workSeconds * (exercise.isUnilateral ? 2 : 1);
      int after(SetType type, int k, {bool done = false}) => resolveRest(
            plan: item.rest,
            type: type,
            workingIndex: k,
            targetSets: item.targetSets,
            workoutDone: done,
            firstSideOnly: false,
            settings: rest,
            exercise: exercise,
          ).seconds;
      for (var w = 0; w < item.warmupSets; w++) {
        seconds += work + after(SetType.warmup, 0);
      }
      for (var k = 1; k <= item.targetSets; k++) {
        final last = n == known.length - 1 && k == item.targetSets;
        seconds += work + after(SetType.normal, k, done: last);
      }
    }
    return Duration(seconds: seconds);
  }

  /// [estimate] to the nearest 5 minutes, at least 5; null for nothing to
  /// do.
  static int? minutes(Duration estimate) {
    if (estimate <= Duration.zero) return null;
    return math.max(5, (estimate.inSeconds / 300).round() * 5);
  }

  /// "about 45 min"; null for nothing to do.
  static String? label(Duration estimate) {
    final m = minutes(estimate);
    return m == null ? null : tr('about {0} min', [m]);
  }

  /// [items]' "about 45 min" with Settings' rest times, as Home's
  /// next-workout card and each card on Routines show it; null for nothing
  /// to do.
  static String? labelFor(
    List<RoutineExercise> items, {
    required LibraryStore library,
    required TrainingProfile training,
  }) =>
      label(of(
        items,
        findExercise: library.find,
        settings: RestSettings(
          warmupSeconds: training.warmupRestSeconds,
          beforeNextSeconds: training.restBeforeNextSeconds,
          restFor: training.restFor,
        ),
      ));
}
