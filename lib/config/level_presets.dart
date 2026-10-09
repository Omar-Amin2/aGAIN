import '../models/experience_level.dart';
import '../models/feature.dart';
import '../utils/units.dart';

/// What each experience level starts the lifter with (roadmap §4.3, §4.4).
///
/// A level is a preset, not a mode: `TrainingProfile.isOn` is the lifter's
/// override when there is one, otherwise [flags] at their level, and a
/// lifter who never chose a level gets Intermediate's. Intermediate is
/// today's app: it shows every control that exists before P5. The two
/// features it leaves off ([Feature.formCues],
/// [Feature.autoApplyProgression]) are P5's, for Beginners.
///
/// `test/config/level_presets_test.dart` checks that every level lists
/// every [Feature], so the lookups here never miss.
abstract final class LevelPresets {
  /// Which [Feature]s each level shows (§4.3).
  static const flags = <ExperienceLevel, Map<Feature, bool>>{
    ExperienceLevel.beginner: {
      Feature.restControls: false,
      Feature.builderAdvanced: false,
      Feature.setTypePicker: false,
      Feature.strengthCharts: false,
      Feature.formCues: true,
      Feature.autoApplyProgression: true,
    },
    ExperienceLevel.intermediate: {
      Feature.restControls: true,
      Feature.builderAdvanced: true,
      Feature.setTypePicker: true,
      Feature.strengthCharts: true,
      Feature.formCues: false,
      Feature.autoApplyProgression: false,
    },
    ExperienceLevel.advanced: {
      Feature.restControls: true,
      Feature.builderAdvanced: true,
      Feature.setTypePicker: true,
      Feature.strengthCharts: true,
      Feature.formCues: false,
      Feature.autoApplyProgression: false,
    },
  };

  /// Each level's defaults (§4.4), for whatever the lifter hasn't set.
  static const defaults = <ExperienceLevel, LevelDefaults>{
    ExperienceLevel.beginner: LevelDefaults(
      restCompoundSeconds: 90,
      restOtherSeconds: 90,
      effortScale: EffortScale.simple,
      compoundReps: RepTarget(10),
      otherReps: RepTarget(10),
      newItemAtStartWeight: true,
      freeformReps: 10,
    ),
    ExperienceLevel.intermediate: LevelDefaults(
      restCompoundSeconds: 120,
      restOtherSeconds: 90,
      effortScale: EffortScale.rpe,
      compoundReps: RepTarget(6, 10),
      otherReps: RepTarget(8, 12),
      newItemAtStartWeight: false,
      freeformReps: 10,
    ),
    ExperienceLevel.advanced: LevelDefaults(
      restCompoundSeconds: 180,
      restOtherSeconds: 120,
      effortScale: EffortScale.rpe,
      compoundReps: RepTarget(5, 8),
      otherReps: RepTarget(8, 12),
      compoundTargetRpe: 8,
      newItemAtStartWeight: false,
      freeformReps: 8,
      summaryScore: false,
    ),
  };

  /// Whether [level] shows [feature] before any override.
  static bool isOn(ExperienceLevel level, Feature feature) => flags[level]![feature]!;

  /// [level]'s defaults.
  static LevelDefaults defaultsFor(ExperienceLevel level) => defaults[level]!;
}

/// One level's defaults (roadmap §4.4), as plain data. The pure functions
/// that apply them to an exercise are in `state/training_defaults.dart`;
/// start weights and steps by equipment are in `config/training_limits.dart`.
///
/// Not here: the progression rule for an item whose `progression` is NULL
/// (Beginner: linear for a barbell or EZ bar, double otherwise;
/// Intermediate and Advanced: double once they opt in with
/// `TrainingProfile.suggestOwnRoutines`, otherwise none). It depends on the
/// exercise and that answer, so P5b's `ProgressionService` resolves it.
class LevelDefaults {
  const LevelDefaults({
    required this.restCompoundSeconds,
    required this.restOtherSeconds,
    required this.effortScale,
    this.newItemSets = 3,
    required this.compoundReps,
    required this.otherReps,
    this.compoundTargetRpe,
    required this.newItemAtStartWeight,
    required this.freeformReps,
    this.summaryScore = true,
  });

  /// Rest after each set of a big lift (`Exercise.isBigLift`), until the
  /// lifter sets one (`TrainingProfile.restCompoundSeconds`).
  final int restCompoundSeconds;

  /// Rest after each set of every other exercise
  /// (`TrainingProfile.restOtherSeconds`).
  final int restOtherSeconds;

  /// How sets are rated until the lifter picks a scale
  /// (`SettingsController.effortScale`).
  final EffortScale effortScale;

  /// Working sets of an exercise added to a routine: 3 at every level.
  final int newItemSets;

  /// The reps of a big lift (`Exercise.isBigLift`) added to a routine:
  /// 10 for Beginners, 6–10 for Intermediates, 5–8 for Advanced.
  final RepTarget compoundReps;

  /// The reps of any other exercise added to a routine: 10, then 8–12.
  final RepTarget otherReps;

  /// The target RPE of a big lift added to a routine: 8 for Advanced, none
  /// otherwise.
  final double? compoundTargetRpe;

  /// Whether an exercise added to a routine with no history starts at its
  /// equipment's start weight (`TrainingLimits.startWeight`, Beginners) or
  /// at 0, which the builder's KG cell shows and its dialog opens on,
  /// selected, for the lifter to type over.
  final bool newItemAtStartWeight;

  /// The reps a freeform or added exercise with no history starts at: 10,
  /// or 8 for Advanced.
  final int freeformReps;

  /// Whether a routine workout's summary shows its score and band (roadmap
  /// §4.3, derived from the level): not for Advanced, whose planned light
  /// days and deloads a completion score would misjudge.
  final bool summaryScore;

  /// The reps of an exercise added to a routine: [compoundReps] for a big
  /// lift, [otherReps] otherwise. Without [advancedTargets]
  /// (`Feature.builderAdvanced` off: the builder then has no way to set or
  /// clear a range) a range starts as its bottom, a fixed count, as the
  /// REPS sheet's "Reps" makes of a range. The flag decides the shape, the
  /// level the numbers.
  RepTarget newItemReps({required bool bigLift, required bool advancedTargets}) {
    final reps = bigLift ? compoundReps : otherReps;
    return advancedTargets ? reps : RepTarget(reps.reps);
  }

  /// The target RPE of an exercise added to a routine: [compoundTargetRpe]
  /// for a big lift with [advancedTargets] (target RPE is one of them),
  /// none otherwise.
  double? newItemTargetRpe({required bool bigLift, required bool advancedTargets}) =>
      bigLift && advancedTargets ? compoundTargetRpe : null;

  /// The targets of a new routine item: "3 × 10", "3 × 8–12", or
  /// "3 × 5–8 @ RPE 8" for an Advanced lifter's big lift; without
  /// [advancedTargets], "3 × 8" and "3 × 5" ([newItemReps]).
  String newItemLabel({required bool bigLift, bool advancedTargets = true}) {
    final reps = newItemReps(bigLift: bigLift, advancedTargets: advancedTargets);
    final rpe = newItemTargetRpe(bigLift: bigLift, advancedTargets: advancedTargets);
    return '$newItemSets × ${reps.label}${rpe == null ? '' : ' @ RPE ${formatNumber(rpe)}'}';
  }
}

/// A rep target: [reps], or the range [reps]–[max] (`target_reps` and
/// `target_reps_max`).
class RepTarget {
  const RepTarget(this.reps, [this.max]) : assert(max == null || max > reps);

  final int reps;

  /// The top of the range; null for a fixed count.
  final int? max;

  bool get isRange => max != null;

  /// "10", or "8–12".
  String get label => max == null ? '$reps' : '$reps–$max';

  @override
  bool operator ==(Object other) => other is RepTarget && other.reps == reps && other.max == max;

  @override
  int get hashCode => Object.hash(reps, max);

  @override
  String toString() => 'RepTarget($label)';
}
