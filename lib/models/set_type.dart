/// What kind of set an entry is (`set_entries.set_type`). The stored names
/// match Hevy's export.
///
/// The policy getters are the one place that decides how each type counts:
///
/// | Type    | Target | Volume | PRs, e1RM | Hard set |
/// |---------|--------|--------|-----------|----------|
/// | normal  | yes    | yes    | yes       | yes      |
/// | warmup  | no     | no     | no        | no       |
/// | drop    | no     | yes    | no        | no       |
/// | failure | yes    | yes    | yes       | yes      |
enum SetType {
  normal,
  warmup,
  drop,
  failure;

  /// The value stored in the database.
  String get dbName => name;

  /// Unknown or missing values (older rows, a newer build's type) read as a
  /// normal set.
  static SetType fromDbName(Object? value) {
    for (final t in values) {
      if (t.name == value) return t;
    }
    return normal;
  }

  String get label => switch (this) {
        normal => 'Working',
        warmup => 'Warm-up',
        drop => 'Drop',
        failure => 'Failure',
      };

  /// The letter shown instead of the set number; null for normal sets,
  /// which show their working-set ordinal.
  String? get badge => switch (this) {
        normal => null,
        warmup => 'W',
        drop => 'D',
        failure => 'F',
      };

  /// Counts as a working set: toward the routine's target sets and the
  /// working-set number k that per-set rest is keyed by.
  bool get countsTowardTarget => this == normal || this == failure;

  /// Adds to training volume (reps × weight).
  bool get countsTowardVolume => this != warmup;

  /// Can set a personal record or an estimated 1RM. A drop set's reps would
  /// make false rep PRs.
  bool get countsForRecords => this == normal || this == failure;

  /// Counts as a hard set for weekly per-muscle totals. A drop set continues
  /// the set before it.
  bool get isHardSet => this == normal || this == failure;
}
