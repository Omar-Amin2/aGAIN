import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../config/rest_limits.dart';
import '../models/exercise.dart';
import '../models/rest_plan.dart';
import '../models/set_type.dart';

/// Why logging a set starts the rest it does, or none: what the rest bar
/// and the card's chip say, and which field of the workout's rest plan
/// "Keep 1:45" writes (roadmap §3.6, §3.9).
enum RestSource {
  /// The first side of a single-side set: the other side comes straight
  /// after (rule 1).
  firstSide,

  /// Rest timers are off in Settings (rule 2). The header's ⏱ still starts
  /// one by hand.
  timersOff,

  /// The set finished the workout: "All sets done · Finish" (rule 3).
  workoutComplete,

  /// The next row is a drop set, done straight after (Hevy's look-ahead,
  /// hevy-reference H8). Logging the drop set then rests (rule 4).
  dropNext,

  /// Another member of the set's superset is still to do in this round:
  /// it comes straight after, and the round's rest waits for the round's
  /// end (logging.md §15.4, design/rest.md §15's `supersetNext`). At the
  /// end of the round the member logged last rests its own time, by the
  /// rules below.
  supersetNext,

  /// A per-set value from the plan: the rest after working set k (rule 7).
  setOverride,

  /// The exercise's rest after each set (rules 7 and 8).
  exerciseDefault,

  /// Rest after a warm-up (rule 5).
  warmup,

  /// After the last working set, and after any extra sets: the rest before
  /// the next exercise (rule 6).
  beforeNext,

  /// The rest that applies is set to Off (rule 9).
  off,
}

/// The rest a set starts: [seconds] (0 for none) and the rule that chose it.
@immutable
class RestDecision {
  const RestDecision(this.seconds, this.source, {this.setIndex});

  /// No rest, for [source].
  const RestDecision.none(this.source)
      : seconds = 0,
        setIndex = null;

  final int seconds;
  final RestSource source;

  /// The working set k whose rest this is ("Rest 3:00 · set 3"): for
  /// [RestSource.setOverride], [RestSource.exerciseDefault],
  /// [RestSource.beforeNext] and an Off one of them. Null otherwise.
  final int? setIndex;

  bool get startsTimer => seconds > 0;

  @override
  bool operator ==(Object other) =>
      other is RestDecision && other.seconds == seconds && other.source == source && other.setIndex == setIndex;

  @override
  int get hashCode => Object.hash(seconds, source, setIndex);

  @override
  String toString() => 'RestDecision($seconds s, ${source.name}${setIndex == null ? '' : ', k=$setIndex'})';
}

/// The Settings side of rest (roadmap §3.4), read when a set is logged.
@immutable
class RestSettings {
  const RestSettings({
    this.timersEnabled = true,
    this.warmupSeconds = RestLimits.warmup,
    this.beforeNextSeconds,
    this.restFor = _fallback,
  });

  static int _fallback(Exercise? _) => RestLimits.fallback;

  /// `settings.restTimersEnabled`, the global switch.
  final bool timersEnabled;

  /// Warm-up rest: the workout's own value ("Keep" on a warm-up rest) or
  /// `training.warmupRestSeconds`.
  final int warmupSeconds;

  /// `training.restBeforeNextSeconds`: null is "Same as sets", 0 is Off.
  final int? beforeNextSeconds;

  /// `TrainingProfile.restFor`: a big lift's rest or every other
  /// exercise's, for exercises without a routine target.
  final int Function(Exercise? exercise) restFor;
}

/// The rest that logging a set starts (roadmap §3.6). The first rule that
/// matches wins:
///
/// 1. the first side of a single-side set: none;
/// 2. timers off: none;
/// 3. the set finished the workout: none;
/// H8. the next pre-allocated row is a drop set: none, they are done back
///    to back (Hevy). Logging the drop set then gets rule 4;
/// S. another member of the set's superset is still to do in this round
///    ([supersetNext]): none, it comes straight after. At the round's end
///    the set logged rests its own time, by the rules below (logging.md
///    §15.4); warm-ups and drop sets never move a round on, so the
///    controller never asks this for them;
/// 4. a drop set: the rest after its parent working set k (rules 6 to 8
///    with that k), started again;
/// 5. a warm-up: the warm-up rest, at most the exercise's own rest;
/// 6. working set k ≥ n (target met, extra sets included): the workout's
///    "→ Next" (the routine's, unless this workout changed it), else
///    Settings' "before next exercise", else the exercise's rest;
/// 7. working set k < n: the workout's value after set k (the routine's,
///    unless this workout changed it), else the exercise's rest;
/// 8. no target (freeform, added): the exercise's rest in this workout,
///    which starts as `restFor(exercise)`;
/// 9. a result of 0 is Off: none.
///
/// [plan] is the workout's rest plan for the exercise: a copy of the
/// routine item's with this workout's edits, so the routine's values are
/// in it. A value the workout cleared ("Same as set 1", "Use app setting"
/// in its rest sheet) is empty there and goes on to the next rule, never
/// back to the routine's. [workingIndex] is k, the working sets done once
/// this set is logged, and [targetSets] is n (null without a target). A
/// failure set is a working set like any other.
///
/// [supersetNext] is the controller's: the set completes a working set (a
/// single-side one once both sides are in) of a superset member, and
/// another member of its group has fewer sets done this round and work
/// left (`ActiveSessionController`'s rotation).
RestDecision resolveRest({
  required RestPlan plan,
  required SetType type,
  required int workingIndex,
  required int? targetSets,
  required bool workoutDone,
  required bool firstSideOnly,
  required RestSettings settings,
  required Exercise exercise,
  bool nextIsDrop = false,
  bool supersetNext = false,
}) {
  if (firstSideOnly) return const RestDecision.none(RestSource.firstSide);
  if (!settings.timersEnabled) return const RestDecision.none(RestSource.timersOff);
  if (workoutDone) return const RestDecision.none(RestSource.workoutComplete);
  if (nextIsDrop) return const RestDecision.none(RestSource.dropNext);
  if (supersetNext) return const RestDecision.none(RestSource.supersetNext);

  RestDecision afterWorking(int k) {
    final n = targetSets;
    if (n == null) {
      return RestDecision(plan.defaultSeconds, RestSource.exerciseDefault, setIndex: k);
    }
    if (k >= n) {
      final next = plan.nextSeconds ?? settings.beforeNextSeconds ?? plan.defaultSeconds;
      return RestDecision(next, RestSource.beforeNext, setIndex: k);
    }
    final custom = plan.overrideFor(k);
    return custom == null
        ? RestDecision(plan.defaultSeconds, RestSource.exerciseDefault, setIndex: k)
        : RestDecision(custom, RestSource.setOverride, setIndex: k);
  }

  final RestDecision d = switch (type) {
    // Restarted after the parent set's rest: drop sets carry on from it.
    SetType.drop => afterWorking(math.max(1, workingIndex)),
    SetType.warmup => RestDecision(math.min(settings.warmupSeconds, plan.defaultSeconds), RestSource.warmup),
    SetType.normal || SetType.failure => afterWorking(math.max(1, workingIndex)),
  };
  final seconds = RestLimits.clamp(d.seconds);
  if (seconds == RestLimits.off) return RestDecision(0, RestSource.off, setIndex: d.setIndex);
  return RestDecision(seconds, d.source, setIndex: d.setIndex);
}
