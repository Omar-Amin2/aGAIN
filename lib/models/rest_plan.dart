import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../config/rest_limits.dart';

/// The rest a routine item plans after each of its working sets.
///
/// Working set k is the k-th set that counts toward the target (warm-ups
/// and drop sets don't). Its rest is the override for k if there is one,
/// otherwise [defaultSeconds]. The rest after the last working set (and any
/// extra sets) is the separate "→ Next" value, [nextSeconds], so it doesn't
/// move when the number of sets changes.
///
/// Stored as `routine_exercises.rest_seconds` ([defaultSeconds], the
/// "after 1" box), `set_rest_seconds` ([overrides] as JSON, see
/// [encodeOverrides]) and `next_rest_seconds` ([nextSeconds]).
@immutable
class RestPlan {
  const RestPlan({required this.defaultSeconds, this.overrides = const [], this.nextSeconds});

  /// Rest after set 1, and after every working set without an override.
  final int defaultSeconds;

  /// `overrides[k - 1]` is the rest after working set k; null inherits
  /// [defaultSeconds]. Index 0 is ignored: set 1 always uses the default.
  final List<int?> overrides;

  /// Rest after the last working set; null means the Settings rule.
  final int? nextSeconds;

  /// The override for working set [k], or null when it inherits.
  int? overrideFor(int k) {
    if (k < 2 || k > overrides.length) return null;
    final v = overrides[k - 1];
    return v == null ? null : RestLimits.clamp(v);
  }

  /// Rest after working set [k] (1-based) of a set with more to come.
  int afterWorkingSet(int k) => overrideFor(k) ?? defaultSeconds;

  /// How many between-set boxes (after sets 2 to n − 1) have their own value
  /// for an item of [targetSets] sets: the "· 2 custom" count.
  int customCount(int targetSets) {
    var n = 0;
    for (var k = 2; k < targetSets; k++) {
      if (overrideFor(k) != null) n++;
    }
    return n;
  }

  /// The plan with the rest after working set [k] set to [seconds]. For
  /// k = 1 that is [defaultSeconds] (the overrides stay); a null [seconds]
  /// then changes nothing. For k ≥ 2, null makes set k inherit again.
  RestPlan withSet(int k, int? seconds) {
    if (k < 1) throw RangeError.value(k, 'k', 'Working sets are numbered from 1');
    if (k == 1) {
      if (seconds == null) return this;
      return RestPlan(
          defaultSeconds: RestLimits.clamp(seconds), overrides: overrides, nextSeconds: nextSeconds);
    }
    final list = [...overrides];
    while (list.length < k) {
      list.add(null);
    }
    list[k - 1] = seconds == null ? null : RestLimits.clamp(seconds);
    return RestPlan(defaultSeconds: defaultSeconds, overrides: list, nextSeconds: nextSeconds);
  }

  /// The plan with "→ Next" set to [seconds], or back to the Settings rule
  /// when null.
  RestPlan withNext(int? seconds) => RestPlan(
        defaultSeconds: defaultSeconds,
        overrides: overrides,
        nextSeconds: seconds == null ? null : RestLimits.clamp(seconds),
      );

  /// [overrides] as stored for an item of [targetSets] sets: index 0 null,
  /// nothing at index n − 1 or later (the rest after the last set is
  /// [nextSeconds]), values passed through [RestLimits.clamp], trailing
  /// nulls trimmed, and null (SQL NULL) when nothing is left.
  String? encodeOverrides(int targetSets) {
    final list = _normalize(overrides, keep: targetSets - 1);
    return list.isEmpty ? null : jsonEncode(list);
  }

  /// Reads `set_rest_seconds`. Never throws: malformed JSON gives an empty
  /// list, and entries that aren't whole numbers from 0 to [RestLimits.max]
  /// become null. Index 0 is always null and trailing nulls are trimmed.
  static List<int?> decodeOverrides(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    if (json is! List) return const [];
    final list = <int?>[
      for (final v in json) v is int && v >= RestLimits.off && v <= RestLimits.max ? v : null,
    ];
    return _normalize(list);
  }

  /// Index 0 nulled, at most [keep] entries, values clamped, trailing nulls
  /// trimmed.
  static List<int?> _normalize(List<int?> values, {int? keep}) {
    final length = keep == null || keep > values.length ? values.length : (keep < 0 ? 0 : keep);
    final list = <int?>[
      for (var i = 0; i < length; i++)
        i == 0 || values[i] == null ? null : RestLimits.clamp(values[i]!),
    ];
    while (list.isNotEmpty && list.last == null) {
      list.removeLast();
    }
    return list;
  }

  /// The plan as an item of [targetSets] sets stores it: the overrides past
  /// the last between-set box dropped ([encodeOverrides]). Two plans that
  /// save the same rows are equal this way.
  RestPlan normalizedFor(int targetSets) => RestPlan(
        defaultSeconds: defaultSeconds,
        overrides: _normalize(overrides, keep: targetSets - 1),
        nextSeconds: nextSeconds,
      );

  /// For a workout's own rest edits, kept in prefs while it is open
  /// (`rest.sessionPlan.<id>`).
  Map<String, Object?> toJson() => {
        'rest': defaultSeconds,
        if (overrides.any((v) => v != null)) 'sets': _normalize(overrides),
        'next': nextSeconds,
      };

  /// Reads [toJson]'s output. Null when [json] isn't a plan; bad entries
  /// in it are dropped as [decodeOverrides] drops them.
  static RestPlan? fromJson(Object? json) {
    if (json is! Map) return null;
    final rest = json['rest'];
    final next = json['next'];
    final sets = json['sets'];
    if (rest is! int || rest < RestLimits.off || rest > RestLimits.max) return null;
    return RestPlan(
      defaultSeconds: rest,
      overrides: sets is List ? decodeOverrides(jsonEncode(sets)) : const [],
      nextSeconds: next is int && next >= RestLimits.off && next <= RestLimits.max ? next : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RestPlan &&
      other.defaultSeconds == defaultSeconds &&
      other.nextSeconds == nextSeconds &&
      listEquals(_normalize(other.overrides), _normalize(overrides));

  @override
  int get hashCode => Object.hash(defaultSeconds, nextSeconds, Object.hashAll(_normalize(overrides)));

  @override
  String toString() => 'RestPlan($defaultSeconds, $overrides, next: $nextSeconds)';
}
