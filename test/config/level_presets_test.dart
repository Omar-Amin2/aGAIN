import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/level_presets.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';

void main() {
  test('every level has a preset that lists every feature, and defaults', () {
    expect(LevelPresets.flags.keys, unorderedEquals(ExperienceLevel.values));
    expect(LevelPresets.defaults.keys, unorderedEquals(ExperienceLevel.values));
    for (final level in ExperienceLevel.values) {
      expect(LevelPresets.flags[level]!.keys, unorderedEquals(Feature.values), reason: level.name);
      for (final f in Feature.values) {
        expect(LevelPresets.isOn(level, f), LevelPresets.flags[level]![f], reason: '${level.name} ${f.name}');
      }
    }
  });

  test('Intermediate hides nothing that exists today', () {
    // Every control before P5 sits behind one of these; the two left off
    // are P5's Beginner help (form cues, progression applied by itself).
    const today = {
      Feature.restControls,
      Feature.builderAdvanced,
      Feature.setTypePicker,
      Feature.strengthCharts,
    };
    expect(today.union({Feature.formCues, Feature.autoApplyProgression}),
        unorderedEquals(Feature.values),
        reason: 'a new Feature must say whether it gates something that exists today');
    for (final f in Feature.values) {
      expect(LevelPresets.isOn(ExperienceLevel.intermediate, f), today.contains(f), reason: f.name);
    }
  });

  test('the presets are roadmap §4.3', () {
    for (final f in Feature.values) {
      final beginnerOnly = f == Feature.formCues || f == Feature.autoApplyProgression;
      expect(LevelPresets.isOn(ExperienceLevel.beginner, f), beginnerOnly, reason: f.name);
      expect(LevelPresets.isOn(ExperienceLevel.advanced, f), !beginnerOnly, reason: f.name);
    }
  });

  test('the defaults are roadmap §4.4: rest by level and the effort scale', () {
    final rows = {
      for (final level in ExperienceLevel.values)
        level: (
          LevelPresets.defaultsFor(level).restCompoundSeconds,
          LevelPresets.defaultsFor(level).restOtherSeconds,
          LevelPresets.defaultsFor(level).effortScale,
        ),
    };
    expect(rows, {
      ExperienceLevel.beginner: (90, 90, EffortScale.simple),
      ExperienceLevel.intermediate: (120, 90, EffortScale.rpe),
      ExperienceLevel.advanced: (180, 120, EffortScale.rpe),
    });
  });

  test('Feature.fromName reads stored names; anything else is null', () {
    for (final f in Feature.values) {
      expect(Feature.fromName(f.name), f);
    }
    expect(Feature.fromName('supersets'), isNull);
    expect(Feature.fromName(null), isNull);
    expect(Feature.fromName(1), isNull);
  });
}
