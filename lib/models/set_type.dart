import '../l10n/l10n.dart';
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
        normal => tr('Working'),
        warmup => tr('Warm-up'),
        drop => tr('Drop'),
        failure => tr('Failure'),
      };

  /// The letter shown instead of the set number; null for normal sets,
  /// which show their working-set ordinal.
  String? get badge => switch (this) {
        normal => null,
        warmup => tr('W'),
        drop => tr('D'),
        failure => tr('F'),
      };

  /// Counts as a working set: toward the routine's target sets, the "done"
  /// badge, and the working-set number k that per-set rest is keyed by.
  bool get countsTowardTarget => this == normal || this == failure;

  /// Adds to training volume (reps × weight) and to the set totals.
  bool get countsForVolume => this != warmup;

  /// Can set a personal record or an estimated 1RM. A drop set's reps would
  /// make false rep PRs. The working sets ([countsTowardTarget]), the sets
  /// progression reads (P5b): one rule for the summary's score, the
  /// suggestions, the records and the hard sets.
  bool get countsForPr => countsTowardTarget;

  /// Counts as a hard set for weekly per-muscle totals (logging.md §19.1):
  /// the working sets ([countsTowardTarget]). A drop set continues the set
  /// before it; a warm-up isn't hard.
  bool get countsAsHardSet => countsTowardTarget;

  /// Moves a superset on to its next member (logging.md §7.1, §15.4): a
  /// working set is one step of the round. A warm-up never does, and a
  /// drop set continues the set before it, on the same card: the round
  /// goes on once it is done.
  bool get rotatesSuperset => countsTowardTarget;

  /// Which sets this one lines up with from one workout to the next, for
  /// "last time" and prefill. A failure set is a working set taken to
  /// failure, so it shares the working sets' numbering.
  SetClass get setClass => switch (this) {
        normal || failure => SetClass.work,
        warmup => SetClass.warmup,
        drop => SetClass.drop,
      };
}

/// The kinds of set that are numbered separately when one workout is lined
/// up against another: warm-ups don't shift the working sets' numbers.
enum SetClass { warmup, work, drop }
