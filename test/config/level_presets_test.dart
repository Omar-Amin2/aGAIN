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

  test('the defaults are roadmap §4.4: new routine items and freeform reps', () {
    final rows = {
      for (final level in ExperienceLevel.values)
        level: (
          LevelPresets.defaultsFor(level).newItemSets,
          LevelPresets.defaultsFor(level).compoundReps.label,
          LevelPresets.defaultsFor(level).otherReps.label,
          LevelPresets.defaultsFor(level).compoundTargetRpe,
          LevelPresets.defaultsFor(level).newItemAtStartWeight,
          LevelPresets.defaultsFor(level).freeformReps,
        ),
    };
    expect(rows, {
      ExperienceLevel.beginner: (3, '10', '10', null, true, 10),
      ExperienceLevel.intermediate: (3, '6–10', '8–12', null, false, 10),
      ExperienceLevel.advanced: (3, '5–8', '8–12', 8.0, false, 8),
    });
  });

  test('derived from the level: the summary score, and the new-item labels', () {
    expect({for (final l in ExperienceLevel.values) l: LevelPresets.defaultsFor(l).summaryScore}, {
      ExperienceLevel.beginner: true,
      ExperienceLevel.intermediate: true,
      ExperienceLevel.advanced: false,
    });
    String label(ExperienceLevel l, {required bool big}) =>
        LevelPresets.defaultsFor(l).newItemLabel(bigLift: big);
    expect(label(ExperienceLevel.beginner, big: true), '3 × 10');
    expect(label(ExperienceLevel.beginner, big: false), '3 × 10');
    expect(label(ExperienceLevel.intermediate, big: true), '3 × 6–10');
    expect(label(ExperienceLevel.intermediate, big: false), '3 × 8–12');
    expect(label(ExperienceLevel.advanced, big: true), '3 × 5–8 @ RPE 8');
    expect(label(ExperienceLevel.advanced, big: false), '3 × 8–12');
  });

  test('RepTarget: a count or a range', () {
    const fixed = RepTarget(10);
    const range = RepTarget(8, 12);
    expect((fixed.reps, fixed.max, fixed.isRange, fixed.label), (10, null, false, '10'));
    expect((range.reps, range.max, range.isRange, range.label), (8, 12, true, '8–12'));
    expect(range, const RepTarget(8, 12));
    expect(range, isNot(const RepTarget(8, 10)));
  });

  test('every Feature has its Training settings copy', () {
    for (final f in Feature.values) {
      expect(f.title, isNotEmpty, reason: f.name);
      if (f != Feature.formCues) {
        expect(f.description, isNotEmpty, reason: f.name);
      }
      expect(f.shortName, matches(RegExp('^[a-z]')), reason: '${f.name}: read mid-sentence');
    }
    expect({for (final f in Feature.values) f.title}, hasLength(Feature.values.length));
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
