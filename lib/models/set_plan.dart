import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';

/// One working set of a [SetPlan]: its reps and its load.
///
/// 5/3/1's week one is `65% × 5, 75% × 5, 85% × 5+`: three sets with a
/// [percent] of the training max, the last one [amrap].
@immutable
class PlannedSet {
  const PlannedSet({required this.reps, this.percent, this.amrap = false})
      : assert(reps >= 1 && reps <= SetPlan.maxReps),
        assert(percent == null || (percent > 0 && percent <= SetPlan.maxPercent));

  /// Reps to do; with [amrap], the fewest ("5+": as many as possible, at
  /// least 5).
  final int reps;

  /// The load as a percentage of the item's training max (65 for 65%);
  /// null means the item's own target weight.
  final double? percent;

  /// As many reps as possible, [reps] or more: shown "5+".
  final bool amrap;

  /// "5", or "5+" for an AMRAP set.
  String get repsLabel => amrap ? '$reps+' : '$reps';

  /// The load of this set for a training max of [trainingMaxKg], before
  /// rounding to what the plates allow (the caller snaps it to its step).
  /// Null without a [percent] or a training max.
  double? weightKg(double? trainingMaxKg) {
    final p = percent;
    if (p == null || trainingMaxKg == null || trainingMaxKg <= 0) return null;
    return trainingMaxKg * p / 100;
  }

  /// `{"reps": 5, "pct": 85, "amrap": true}`; `pct` and `amrap` only when
  /// set. A whole percentage is written without a decimal.
  Map<String, Object?> toJson() => {
        'reps': reps,
        if (percent case final p?) 'pct': p == p.roundToDouble() ? p.toInt() : p,
        if (amrap) 'amrap': true,
      };

  /// Reads [toJson]'s output; null for anything else. Keys it doesn't know
  /// (from a newer build) are ignored.
  static PlannedSet? fromJson(Object? json) {
    if (json is! Map) return null;
    final reps = json['reps'];
    final pct = json['pct'];
    final amrap = json['amrap'];
    if (reps is! num || reps != reps.roundToDouble()) return null;
    if (reps < 1 || reps > SetPlan.maxReps) return null;
    if (pct != null && (pct is! num || !pct.isFinite || pct <= 0 || pct > SetPlan.maxPercent)) {
      return null;
    }
    if (amrap != null && amrap is! bool) return null;
    return PlannedSet(
      reps: reps.toInt(),
      percent: (pct as num?)?.toDouble(),
      amrap: amrap == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PlannedSet && other.reps == reps && other.percent == percent && other.amrap == amrap;

  @override
  int get hashCode => Object.hash(reps, percent, amrap);

  @override
  String toString() =>
      'PlannedSet(${percent == null ? '' : '$percent% × '}$repsLabel)';
}

/// A routine item's plan set by set (roadmap P8): reps per working set,
/// AMRAP sets ("5+") and loads as percentages of the item's training max
/// (`routine_exercises.training_max_kg`). What 5/3/1 and GZCLP need, which
/// one weight × reps for every set can't say.
///
/// Set k of the plan is working set k (warm-ups and drop sets aren't
/// counted, as for per-set rest); working sets past the plan use the
/// item's own targets, or today's set before them when a training-max item
/// has no weight of its own (F256). Stored as `routine_exercises.set_plan`, a JSON list
/// of [PlannedSet.toJson] ([encode]); null when the item has no plan.
///
/// The data model and its codec only: the builder, the set table and the
/// fixed 5/3/1 and GZCLP templates that read it come with their screens.
@immutable
class SetPlan {
  SetPlan(List<PlannedSet> sets) : sets = List.unmodifiable(sets);

  final List<PlannedSet> sets;

  /// Most sets a plan holds, and the most reps and percentage one set can
  /// plan (a 105% single is a real thing; 200% is a typo).
  static const maxSets = 20;
  static const maxReps = 999;
  static const maxPercent = 200.0;

  int get length => sets.length;
  bool get isEmpty => sets.isEmpty;

  /// The plan for working set [k] (1-based); null past the end of the plan.
  PlannedSet? forSet(int k) => k >= 1 && k <= sets.length ? sets[k - 1] : null;

  /// Whether some set is "as many as possible".
  bool get hasAmrap => sets.any((s) => s.amrap);

  /// Whether some set's load comes from the training max.
  bool get usesTrainingMax => sets.any((s) => s.percent != null);

  /// "5 · 5 · 5+".
  String get repsSummary => sets.map((s) => s.repsLabel).join(' · ');

  /// [repsSummary] as a line of the app shows it: in Arabic each "5+" is
  /// kept left to right ([ltrIsolate]), not drawn "+5", while the sets keep
  /// their right-to-left order (F257). Data and tests read [repsSummary].
  String get shownRepsSummary => sets.map((s) => s.amrap ? ltrIsolate(s.repsLabel) : s.repsLabel).join(' · ');

  List<Map<String, Object?>> toJson() => [for (final s in sets) s.toJson()];

  /// The column's JSON: `[{"reps":5,"pct":65},{"reps":5,"pct":75},
  /// {"reps":5,"pct":85,"amrap":true}]`.
  String encode() => jsonEncode(toJson());

  /// Reads [toJson]'s output: null unless it is a list of 1 to [maxSets]
  /// sets that [PlannedSet.fromJson] reads. A plan with one bad set is no
  /// plan at all, rather than a shorter one whose sets have moved: the item
  /// then falls back to its own targets.
  static SetPlan? fromJson(Object? json) {
    if (json is! List || json.isEmpty || json.length > maxSets) return null;
    final sets = <PlannedSet>[];
    for (final s in json) {
      final planned = PlannedSet.fromJson(s);
      if (planned == null) return null;
      sets.add(planned);
    }
    return SetPlan(sets);
  }

  /// Reads `set_plan`. Never throws: SQL NULL, malformed JSON or anything
  /// [fromJson] refuses is null.
  static SetPlan? decode(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      return fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) => other is SetPlan && listEquals(other.sets, sets);

  @override
  int get hashCode => Object.hashAll(sets);

  @override
  String toString() => 'SetPlan($sets)';
}
