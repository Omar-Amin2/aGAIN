/// The routine editor's reps presets (owner, 12 Oct: "a preset for famous
/// rep numbers and ranges"): the counts and ranges most programs use, and a
/// few whole schemes that set the sets too.
library;

/// Rep counts, low to high: singles, triples, fives, the hypertrophy counts
/// and the high-rep ones.
const repCounts = [1, 3, 5, 6, 8, 10, 12, 15, 20];

/// Rep ranges (a range adds reps up to its top, then weight).
const repRanges = [(3, 5), (4, 6), (6, 8), (8, 10), (8, 12), (10, 12), (12, 15), (15, 20)];

/// Sets and reps together: [sets] × [reps] (to [repsMax]), or [perSet], each
/// working set its own reps.
class RepScheme {
  const RepScheme(this.label, this.detail, {this.sets = 3, this.reps = 8, this.repsMax, this.perSet});

  /// "5 × 5", "3 × 8–12", "12 · 10 · 8".
  final String label;

  /// What it is for, in a few words.
  final String detail;
  final int sets;
  final int reps;
  final int? repsMax;
  final List<int>? perSet;

  /// Whether it needs the editor's advanced targets (a range or a plan set
  /// by set).
  bool get advanced => repsMax != null || perSet != null;

  int get workingSets => perSet?.length ?? sets;
}

const repSchemes = [
  RepScheme('5 × 5', 'Strength, the classic', sets: 5, reps: 5),
  RepScheme('5 × 3', 'Heavy strength', sets: 5, reps: 3),
  RepScheme('3 × 8–12', 'Muscle, the usual range', sets: 3, reps: 8, repsMax: 12),
  RepScheme('4 × 6–8', 'Strength and size', sets: 4, reps: 6, repsMax: 8),
  RepScheme('3 × 12–15', 'Lighter, more reps', sets: 3, reps: 12, repsMax: 15),
  RepScheme('12 · 10 · 8', 'Pyramid: fewer reps, more weight each set', perSet: [12, 10, 8]),
];
