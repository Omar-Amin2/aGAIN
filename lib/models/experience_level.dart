/// The vocabulary of training experience: the lifter's level and the
/// choices that follow from it. Each enum reads unknown stored values as
/// null (or its documented default), so a value written by a newer build
/// never crashes an older one.
library;

import '../l10n/l10n.dart';

/// How much the lifter has trained, chosen at onboarding. A level is a preset
/// for the app's defaults, not a mode.
enum ExperienceLevel {
  beginner,
  intermediate,
  advanced;

  String get label => switch (this) {
        beginner => tr('Beginner'),
        intermediate => tr('Intermediate'),
        advanced => tr('Advanced'),
      };

  String get blurb => switch (this) {
        beginner => tr('Under 6 months, or no fixed plan. Show me what to do.'),
        intermediate => tr('I follow a routine and know the main lifts.'),
        advanced => tr('2+ years. I run programs and track effort.'),
      };

  static ExperienceLevel? fromName(Object? value) => _byName(values, value);
}

/// How effort is rated after a set: not at all, Easy/Good/Hard, RPE or RIR
/// (stored as RPE = 10 − RIR).
enum EffortScale {
  off,
  simple,
  rpe,
  rir;

  static EffortScale? fromName(Object? value) => _byName(values, value);
}

/// A simple effort rating (`set_entries.effort`). Stored apart from RPE so
/// simple ratings never count as RPE in hard-set totals or exports.
enum Effort {
  easy,
  good,
  hard;

  String get label => switch (this) {
        easy => tr('Easy'),
        good => tr('Good'),
        hard => tr('Hard'),
      };

  static Effort? fromName(Object? value) => _byName(values, value);
}

/// How a routine item's targets move between workouts
/// (`routine_exercises.progression`). NULL in the database means "follow
/// the lifter's level", so changing level never rewrites routines.
enum ProgressionRule {
  none('none'),
  linear('linear'),
  doubleProgression('double'),
  rpe('rpe'),
  topSet('top_set');

  const ProgressionRule(this.dbName);

  /// The value stored in the database.
  final String dbName;

  static ProgressionRule? fromDbName(Object? value) {
    for (final r in values) {
      if (r.dbName == value) return r;
    }
    return null;
  }

  /// A stored rule as it reads (roadmap §4.7, §4.11): no value is null
  /// (follow the lifter's level), a known one is its rule, and anything
  /// else (a newer build's rule, a hand-edited file) is [none], so a rule
  /// this build doesn't know never moves weights.
  static ProgressionRule? fromStored(Object? value) =>
      value == null ? null : fromDbName(value) ?? none;
}

/// What the lifter can train with, asked at onboarding.
enum EquipmentAccess {
  gym,
  dumbbells,
  none;

  /// Whether a lifter with this can train what [needs] asks for: a gym has
  /// everything, dumbbells cover dumbbell and bodyweight work, and no
  /// equipment covers bodyweight work only.
  bool covers(EquipmentAccess needs) => switch (this) {
        gym => true,
        dumbbells => needs != gym,
        none => needs == none,
      };

  /// One name on every page: Training's control and the starter plans
  /// ("None" alone read like "not set").
  String get label => switch (this) {
        gym => tr('Full gym'),
        dumbbells => tr('Dumbbells'),
        none => tr('No equipment'),
      };

  static EquipmentAccess? fromName(Object? value) => _byName(values, value);
}

T? _byName<T extends Enum>(List<T> values, Object? name) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return null;
}
