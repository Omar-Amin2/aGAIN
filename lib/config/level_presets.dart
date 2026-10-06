import '../models/experience_level.dart';
import '../models/feature.dart';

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
    ),
    ExperienceLevel.intermediate: LevelDefaults(
      restCompoundSeconds: 120,
      restOtherSeconds: 90,
      effortScale: EffortScale.rpe,
    ),
    ExperienceLevel.advanced: LevelDefaults(
      restCompoundSeconds: 180,
      restOtherSeconds: 120,
      effortScale: EffortScale.rpe,
    ),
  };

  /// Whether [level] shows [feature] before any override.
  static bool isOn(ExperienceLevel level, Feature feature) => flags[level]![feature]!;

  /// [level]'s defaults.
  static LevelDefaults defaultsFor(ExperienceLevel level) => defaults[level]!;
}

/// One level's defaults (roadmap §4.4): the parts that are plain data and
/// already read. P5 adds the rest of the table (new builder items, start
/// weights, freeform reps, the progression rule) here.
class LevelDefaults {
  const LevelDefaults({
    required this.restCompoundSeconds,
    required this.restOtherSeconds,
    required this.effortScale,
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
}
