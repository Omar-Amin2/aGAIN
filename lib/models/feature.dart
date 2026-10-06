/// A part of the app that a lifter's experience level shows or hides
/// (roadmap §4.3). Each level is a preset of these
/// (`LevelPresets.flags`); the lifter can override any one in Training
/// settings, and the override outlives level changes
/// (`TrainingProfile.isOn`). Read one with `context.feature` in a build
/// method, `context.featureNow` in a callback, or wrap a control in
/// `FeatureGate`.
///
/// A flag only hides or shows; it never deletes. A hidden control's
/// non-default value still shows read-only (roadmap §4.1 rule 3), and
/// nothing here gates Pro (that is `Entitlements`, §4.1 rule 5).
///
/// Stored by [name] (`training.flag.<name>`), so renaming a value orphans
/// its overrides: add a value instead.
enum Feature {
  /// The rest controls past the routine-level stepper: in a workout, the
  /// card's rest chip and its sheet (the rest bar's ±15 and Skip always
  /// show); in the builder, rest per exercise and the per-set strip
  /// (roadmap §3.14). Off for Beginners.
  restControls,

  /// The builder's advanced targets: the rep-range max field, the
  /// progression rule picker (Auto / Linear / Rep range / RPE / Off) and the
  /// target RPE. Off for Beginners.
  builderAdvanced,

  /// A set's badge opens the set type chips (warm-up, drop, failure).
  /// Without it the badge is only a number; Beginners still get warm-up
  /// rows when a routine has `warmup_sets > 0`. Off for Beginners.
  setTypePicker,

  /// Trends' muscle and estimated 1RM charts. Without them Trends shows
  /// weekly bars ("Total weight lifted per week") and "Best sets". Off for
  /// Beginners.
  strengthCharts,

  /// How-to help on a workout's cards (P5): the one-line form cue, "More
  /// tips", and a "First time? See how it's done" banner that never opens
  /// by itself. On for Beginners only.
  formCues,

  /// Progression applies itself (P5b): the draft is the suggestion, with
  /// Undo; a first workout calibrates the weight; the summary applies the
  /// new targets with an undo line. Otherwise suggestions wait for a tap.
  /// On for Beginners only.
  autoApplyProgression;

  /// The feature stored as [value]; null for anything else, such as a flag
  /// a newer build wrote.
  static Feature? fromName(Object? value) {
    for (final f in values) {
      if (f.name == value) return f;
    }
    return null;
  }
}
