import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/level_presets.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/config/training_limits.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/services/backup/preferences_section.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';

void main() {
  final now = DateTime(2026, 10, 6, 18);

  /// A profile over [values] as the stored preferences.
  Future<(TrainingProfile, SharedPreferences)> profile([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    return (TrainingProfile(prefs), prefs);
  }

  const squat = Exercise(
      id: 'seed-back-squat', name: 'Back Squat', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell');
  const curl = Exercise(
      id: 'c', name: 'Curl', muscleGroup: MuscleGroups.arms, equipmentType: 'Dumbbell', mechanic: 'isolation');
  const dumbbellPress = Exercise(
      id: 'd', name: 'Dumbbell Press', muscleGroup: MuscleGroups.chest, equipmentType: 'Dumbbell',
      mechanic: 'compound');

  group('migrateLegacy', () {
    test('data and a legacy rest of 120: Intermediate, both rest keys 120, the old key removed',
        () async {
      final (t, prefs) = await profile({TrainingProfile.legacyRestKey: 120});
      await withClock(Clock.fixed(now),
          () => t.migrateLegacy(hasData: true, legacyRestSeconds: 120));

      expect(t.level, ExperienceLevel.intermediate);
      expect(t.isOnboarded, isTrue);
      expect(t.onboardedAt, now);
      expect(prefs.getInt('training.levelSetAt'), now.millisecondsSinceEpoch);
      expect(prefs.getInt('training.restCompoundSeconds'), 120);
      expect(prefs.getInt('training.restOtherSeconds'), 120);
      expect(t.restFor(squat), 120, reason: 'compound or not, the rest the lifter had');
      expect(t.restFor(curl), 120);
      expect(prefs.containsKey(TrainingProfile.legacyRestKey), isFalse);
      expect(prefs.getBool('training.legacyIntro'), isTrue, reason: "P5's pick-your-level card");
      expect(t.legacyChecked, isTrue);
    });

    test('data and no legacy key: both rests are the old 90 s default', () async {
      final (t, prefs) = await profile();
      await t.migrateLegacy(hasData: true);

      expect(t.level, ExperienceLevel.intermediate);
      expect(t.isOnboarded, isTrue);
      expect(prefs.getInt('training.restCompoundSeconds'), RestLimits.fallback);
      expect(prefs.getInt('training.restOtherSeconds'), 90);
      expect(t.restFor(squat), 90, reason: 'not the Intermediate preset: nothing changes');
    });

    test('no data: not onboarded, with no level, so Welcome shows', () async {
      final (t, prefs) = await profile();
      await t.migrateLegacy(hasData: false);

      expect(t.isOnboarded, isFalse);
      expect(t.level, isNull);
      expect(prefs.containsKey('training.restCompoundSeconds'), isFalse);
      expect(t.restCompoundSeconds, 120, reason: 'the Intermediate preset');
      expect(t.restOtherSeconds, 90);
      expect(t.legacyChecked, isTrue);
    });

    test('no data but a legacy rest: that choice still carries over, and the key goes', () async {
      final (t, prefs) = await profile({TrainingProfile.legacyRestKey: 150});
      await t.migrateLegacy(hasData: false, legacyRestSeconds: 150);

      expect(t.isOnboarded, isFalse);
      expect(t.restCompoundSeconds, 150);
      expect(t.restOtherSeconds, 150);
      expect(prefs.containsKey(TrainingProfile.legacyRestKey), isFalse);
    });

    test('runs once: data that arrives later is a current lifter\'s, not a legacy install\'s',
        () async {
      final (t, _) = await profile();
      await t.migrateLegacy(hasData: false);
      await t.migrateLegacy(hasData: true);
      expect(t.isOnboarded, isFalse);
      expect(t.level, isNull);
    });

    test('an install already onboarded keeps its level and time', () async {
      final (t, _) = await profile({'training.onboardedAt': 1000});
      await t.migrateLegacy(hasData: true);
      expect(t.level, isNull);
      expect(t.onboardedAt, DateTime.fromMillisecondsSinceEpoch(1000));
      expect(t.restCompoundSeconds, 120, reason: 'its preset, not the legacy 90');
    });

    test('a legacy rest out of range is brought into range', () async {
      final (t, _) = await profile();
      await t.migrateLegacy(hasData: true, legacyRestSeconds: 5000);
      expect(t.restOtherSeconds, RestLimits.max);
    });

    test('notifies once it has run', () async {
      final (t, _) = await profile();
      var notified = 0;
      t.addListener(() => notified++);
      await t.migrateLegacy(hasData: true);
      expect(notified, greaterThan(0));
    });

    test("the pick-your-level card is pending until answered or a level is picked", () async {
      final (t, prefs) = await profile();
      expect(t.legacyIntroPending, isFalse, reason: 'a fresh install');
      await t.migrateLegacy(hasData: true);
      expect(t.legacyIntroPending, isTrue);

      var notified = 0;
      t.addListener(() => notified++);
      await t.dismissLegacyIntro();
      expect((t.legacyIntroPending, notified), (false, 1));
      expect(prefs.containsKey('training.legacyIntro'), isFalse);
      await t.dismissLegacyIntro();
      expect(notified, 1, reason: 'nothing to answer twice');

      // Picking a level anywhere answers it too; the same level doesn't.
      await prefs.setBool('training.legacyIntro', true);
      await t.setLevel(ExperienceLevel.intermediate);
      expect(t.legacyIntroPending, isTrue, reason: 'already Intermediate: nothing was picked');
      await t.setLevel(ExperienceLevel.beginner);
      expect(t.legacyIntroPending, isFalse);
    });

    test('no data, or onboarding started: no card', () async {
      final (fresh, _) = await profile();
      await fresh.migrateLegacy(hasData: false);
      expect(fresh.legacyIntroPending, isFalse);
      final (started, _) = await profile({'training.onboardingStarted': true});
      await started.migrateLegacy(hasData: true);
      expect(started.legacyIntroPending, isFalse);
      final (odd, _) = await profile({'training.legacyIntro': 'yes'});
      expect(odd.legacyIntroPending, isFalse, reason: 'a value of the wrong type');
    });
  });

  group('rest defaults', () {
    test('restFor: compound lifts get the compound rest; others and no exercise the other',
        () async {
      final (t, _) = await profile({
        'training.restCompoundSeconds': 150,
        'training.restOtherSeconds': 75,
      });
      expect(t.restFor(squat), 150, reason: 'a barbell lift with no mechanic counts as compound');
      expect(t.restFor(dumbbellPress), 150);
      expect(t.restFor(curl), 75);
      expect(t.restFor(null), 75);
      // The dataset tags both compound; neither is a big lift.
      const crunch = Exercise(
          id: 'fedb-Cross-Body_Crunch', name: 'Cross-Body Crunch', muscleGroup: MuscleGroups.core,
          equipmentType: 'Bodyweight', mechanic: 'compound', category: 'strength');
      const stretch = Exercise(
          id: 'fedb-Knee_Circles', name: 'Knee Circles', muscleGroup: MuscleGroups.legs,
          equipmentType: 'Bodyweight', mechanic: 'compound', category: 'stretching');
      expect(t.restFor(crunch), 75);
      expect(t.restFor(stretch), 75);
    });

    test('follow the level until set: B 90/90, I 120/90, A 180/120', () async {
      final (t, _) = await profile();
      expect((t.restCompoundSeconds, t.restOtherSeconds), (120, 90), reason: 'no level: Intermediate');
      for (final (level, compound, other) in [
        (ExperienceLevel.beginner, 90, 90),
        (ExperienceLevel.intermediate, 120, 90),
        (ExperienceLevel.advanced, 180, 120),
      ]) {
        await t.completeOnboarding(level: level);
        expect((t.restCompoundSeconds, t.restOtherSeconds), (compound, other), reason: level.name);
      }
    });

    test('setRest stores each value in range and keeps it over a level change', () async {
      final (t, prefs) = await profile();
      await t.setRest(compound: 1000);
      await t.setRest(other: 5);
      expect(prefs.getInt('training.restCompoundSeconds'), RestLimits.max);
      expect(prefs.getInt('training.restOtherSeconds'), RestLimits.min);
      await t.completeOnboarding(level: ExperienceLevel.advanced);
      expect((t.restCompoundSeconds, t.restOtherSeconds), (RestLimits.max, RestLimits.min));
    });

    test("clearRest: both follow the level again, in one notify; levelRest is the level's", () async {
      final (t, prefs) = await profile({
        'training.level': 'advanced',
        'training.restCompoundSeconds': 120,
        'training.restOtherSeconds': 120,
      });
      expect(t.levelRest, (compound: 180, other: 120));
      var notified = 0;
      t.addListener(() => notified++);
      await t.clearRest();
      expect(notified, 1);
      expect(prefs.containsKey('training.restCompoundSeconds'), isFalse);
      expect(prefs.containsKey('training.restOtherSeconds'), isFalse);
      expect((t.restCompoundSeconds, t.restOtherSeconds), (180, 120));
      expect(t.ownRest, (compound: null, other: null));
    });

    test('stored values out of range read in range; values of the wrong type are ignored',
        () async {
      final (t, _) = await profile({
        'training.restCompoundSeconds': 2000,
        'training.restOtherSeconds': 'ninety',
      });
      expect(t.restCompoundSeconds, RestLimits.max);
      expect(t.restOtherSeconds, 90);
    });

    test('warm-up rest is 60 s and rest before next is "same as sets" until set', () async {
      final (t, prefs) = await profile();
      expect(t.warmupRestSeconds, RestLimits.warmup);
      expect(t.restBeforeNextSeconds, isNull);

      await t.setWarmupRestSeconds(45);
      await t.setRestBeforeNextSeconds(0);
      expect(t.warmupRestSeconds, 45);
      expect(t.restBeforeNextSeconds, 0, reason: '0 is Off, not unset');
      expect(prefs.getInt('training.warmupRestSeconds'), 45);

      await t.setRestBeforeNextSeconds(null);
      expect(t.restBeforeNextSeconds, isNull);
      expect(prefs.containsKey('training.restBeforeNextSeconds'), isFalse);
    });
  });

  group('onboarding', () {
    test('completeOnboarding with no level records the time and leaves the level unchosen',
        () async {
      final (t, prefs) = await profile();
      var notified = 0;
      t.addListener(() => notified++);
      await withClock(Clock.fixed(now), () => t.completeOnboarding());
      expect(t.isOnboarded, isTrue);
      expect(t.onboardedAt, now);
      expect(t.level, isNull);
      expect(t.effectiveLevel, ExperienceLevel.intermediate);
      expect(prefs.containsKey('training.levelSetAt'), isFalse);
      expect(notified, 1);
    });

    test('with a level, it is stored with the time it was set', () async {
      final (t, prefs) = await profile();
      await withClock(Clock.fixed(now), () => t.completeOnboarding(level: ExperienceLevel.beginner));
      expect(t.level, ExperienceLevel.beginner);
      expect(prefs.getString('training.level'), 'beginner');
      expect(prefs.getInt('training.levelSetAt'), now.millisecondsSinceEpoch);
    });

    test('an unknown stored level reads as none chosen', () async {
      final (t, _) = await profile({'training.level': 'elite'});
      expect(t.level, isNull);
      expect(t.effectiveLevel, ExperienceLevel.intermediate);
    });
  });
  group("onboarding's answers and the gym's steps (roadmap §4.2)", () {
    test('until answered: 3 days, a gym, 2.5 kg dumbbells and 5 kg stacks', () async {
      final (t, prefs) = await profile();
      expect(t.daysPerWeek, 3);
      expect(t.equipment, EquipmentAccess.gym);
      expect(t.dumbbellStepKg, 2.5);
      expect(t.machineStepKg, 5);
      expect(t.steps, const StepPrefs());
      expect(t.onboardingStarted, isFalse);
      expect(t.suggestOwnRoutines, isNull, reason: 'not asked yet');
      expect(t.levelSetAt, isNull);
      expect(prefs.getKeys(), isEmpty, reason: 'reading writes nothing');
    });

    test('each is stored under training.<name> and notifies once', () async {
      final (t, prefs) = await profile();
      var notified = 0;
      t.addListener(() => notified++);
      await t.setDaysPerWeek(4);
      await t.setEquipment(EquipmentAccess.dumbbells);
      await t.setDumbbellStepKg(2.0);
      await t.setMachineStepKg(2.5);
      await t.markOnboardingStarted();
      await t.setSuggestOwnRoutines(false);
      expect(notified, 6);
      expect(
          {for (final k in prefs.getKeys()) k: prefs.get(k)},
          {
            'training.daysPerWeek': 4,
            'training.equipment': 'dumbbells',
            'training.dumbbellStepKg': 2.0,
            'training.machineStepKg': 2.5,
            'training.onboardingStarted': true,
            'training.suggestOwnRoutines': false,
          });
      expect((t.daysPerWeek, t.equipment, t.onboardingStarted, t.suggestOwnRoutines),
          (4, EquipmentAccess.dumbbells, true, false));
      expect(t.steps, const StepPrefs(dumbbellKg: 2.0, machineKg: 2.5));

      await t.markOnboardingStarted();
      expect(notified, 6, reason: 'already started');
    });

    test('days are kept between 2 and 6', () async {
      final (t, prefs) = await profile();
      await t.setDaysPerWeek(9);
      expect((t.daysPerWeek, prefs.getInt('training.daysPerWeek')), (6, 6));
      await t.setDaysPerWeek(1);
      expect(t.daysPerWeek, 2);
      final (restored, _) = await profile({'training.daysPerWeek': 12});
      expect(restored.daysPerWeek, 6, reason: 'a stored value out of range reads in range');
    });

    test('a step that is not one of the options is refused, and nothing is written', () async {
      final (t, prefs) = await profile();
      expect(() => t.setDumbbellStepKg(1.0), throwsArgumentError);
      expect(() => t.setMachineStepKg(2.0), throwsArgumentError);
      expect(prefs.getKeys(), isEmpty);
    });

    test('a step stored as a whole number reads the same (a restored backup)', () async {
      final (t, _) = await profile({'training.machineStepKg': 5, 'training.dumbbellStepKg': 2});
      expect((t.machineStepKg, t.dumbbellStepKg), (5.0, 2.0));
    });

    test('unknown keys and values of the wrong type are ignored', () async {
      final (t, _) = await profile({
        'training.daysPerWeek': 'four',
        'training.equipment': 'home gym',
        'training.dumbbellStepKg': 1.25,
        'training.machineStepKg': 'five',
        'training.suggestOwnRoutines': 'yes',
        'training.onboardingStarted': 1,
        'training.levelUp.count.beginner': 'twice',
        'training.levelUp.lastShownAt': 'yesterday',
        // A newer build's keys.
        'training.goal': 'strength',
        'training.levelUp.count.elite': 3,
      });
      expect(t.daysPerWeek, 3);
      expect(t.equipment, EquipmentAccess.gym);
      expect(t.steps, const StepPrefs());
      expect(t.suggestOwnRoutines, isNull);
      expect(t.onboardingStarted, isFalse);
      expect(t.levelUpCount(ExperienceLevel.beginner), 0);
      expect(t.levelUpLastShownAt, isNull);
      expect(t.level, isNull);
      expect(t.overrides, isEmpty);
    });

    test('the level-up prompt state: shown, counted per level, snoozed', () async {
      final (t, prefs) = await profile({'training.level': 'beginner'});
      expect(t.levelUpLastShownAt, isNull);
      expect(t.levelUpSnoozedUntil, isNull);
      await t.recordLevelUpShown(ExperienceLevel.beginner, now);
      await t.recordLevelUpShown(ExperienceLevel.beginner, now.add(const Duration(days: 14)));
      expect(t.levelUpLastShownAt, now.add(const Duration(days: 14)));
      expect(t.levelUpCount(ExperienceLevel.beginner), 2);
      expect(t.levelUpCount(ExperienceLevel.intermediate), 0);
      await t.snoozeLevelUp(now.add(const Duration(days: 28)));
      expect(t.levelUpSnoozedUntil, now.add(const Duration(days: 28)));
      expect(prefs.getKeys().where((k) => k.startsWith('training.levelUp.')), {
        'training.levelUp.lastShownAt',
        'training.levelUp.count.beginner',
        'training.levelUp.snoozedUntil',
      });
    });

    test('the suggestions question is asked once: shown or answered', () async {
      final (t, prefs) = await profile({'training.level': 'intermediate'});
      expect((t.suggestOwnRoutines, t.suggestOwnRoutinesAsked), (null, false));
      var notified = 0;
      t.addListener(() => notified++);
      await t.markSuggestOwnRoutinesAsked();
      await t.markSuggestOwnRoutinesAsked();
      expect((t.suggestOwnRoutines, t.suggestOwnRoutinesAsked, notified), (null, true, 1));
      expect(prefs.getBool('training.suggestOwnRoutinesAsked'), isTrue);

      final (answered, _) = await profile({'training.suggestOwnRoutines': false});
      expect(answered.suggestOwnRoutinesAsked, isTrue, reason: 'an answer was asked for');
      final (odd, _) = await profile({'training.suggestOwnRoutinesAsked': 'yes'});
      expect(odd.suggestOwnRoutinesAsked, isFalse, reason: 'a value of the wrong type is ignored');
    });

    test('a switch down is stamped (no level-up card for 8 weeks); up clears it', () async {
      final (t, prefs) = await profile({'training.level': 'intermediate'});
      await withClock(Clock.fixed(now), () => t.setLevel(ExperienceLevel.beginner));
      expect(t.levelSwitchedDownAt, now);
      expect(prefs.getInt('training.levelUp.switchedDownAt'), now.millisecondsSinceEpoch);
      await t.setLevel(ExperienceLevel.intermediate);
      expect(t.levelSwitchedDownAt, isNull);
      expect(prefs.containsKey('training.levelUp.switchedDownAt'), isFalse);
    });

    test('levelSetAt is when the level was chosen', () async {
      final (t, _) = await profile();
      await withClock(Clock.fixed(now), () => t.setLevel(ExperienceLevel.advanced));
      expect(t.levelSetAt, now);
    });

    test("a lifter who started onboarding isn't taken for a legacy install", () async {
      final (t, _) = await profile();
      await t.markOnboardingStarted();
      await t.migrateLegacy(hasData: true);
      expect(t.isOnboarded, isFalse, reason: 'onboarding restarts at Q1 (roadmap §4.11)');
      expect(t.level, isNull);
    });

    test('resetOverrides leaves the answers and steps alone', () async {
      final (t, _) = await profile();
      await t.setDaysPerWeek(5);
      await t.setDumbbellStepKg(2.0);
      await t.setFlag(Feature.formCues, true);
      await t.resetOverrides();
      expect((t.daysPerWeek, t.dumbbellStepKg), (5, 2.0));
      expect(t.overrides, isEmpty);
    });
  });

  group('feature flags', () {
    /// Every flag's value, by feature.
    Map<Feature, bool> flags(TrainingProfile t) => {for (final f in Feature.values) f: t.isOn(f)};

    test('with no level and no override, every flag is the Intermediate preset', () async {
      final (t, _) = await profile();
      expect(flags(t), LevelPresets.flags[ExperienceLevel.intermediate]);
      expect(t.overrides, isEmpty);
    });

    test('with no override, the flags follow the level', () async {
      final (t, _) = await profile({'training.level': 'beginner'});
      expect(flags(t), LevelPresets.flags[ExperienceLevel.beginner]);
      await t.setLevel(ExperienceLevel.advanced);
      expect(flags(t), LevelPresets.flags[ExperienceLevel.advanced]);
    });

    test('setFlag stores an override under training.flag.<name>, and it wins over the level',
        () async {
      final (t, prefs) = await profile({'training.level': 'beginner'});
      await t.setFlag(Feature.restControls, true);
      expect(prefs.getBool('training.flag.restControls'), isTrue);
      expect(t.isOn(Feature.restControls), isTrue, reason: 'a Beginner who turned the rest chip on');
      expect(t.isOn(Feature.setTypePicker), isFalse, reason: 'the others still follow the level');
      expect(t.overrides, {Feature.restControls: true});
    });

    test('setting a flag back to the preset value removes the key', () async {
      final (t, prefs) = await profile();
      await t.setFlag(Feature.strengthCharts, false);
      expect(prefs.getBool('training.flag.strengthCharts'), isFalse);
      await t.setFlag(Feature.strengthCharts, true);
      expect(prefs.containsKey('training.flag.strengthCharts'), isFalse);
      expect(t.overrides, isEmpty);

      await t.setFlag(Feature.formCues, false);
      expect(prefs.containsKey('training.flag.formCues'), isFalse,
          reason: 'already the Intermediate preset: nothing to store');
    });

    test('setLevel keeps the overrides and stamps levelSetAt', () async {
      final (t, prefs) = await profile({'training.level': 'intermediate', 'training.levelSetAt': 1});
      await t.setFlag(Feature.restControls, false);
      await t.setFlag(Feature.formCues, true);

      await withClock(Clock.fixed(now), () => t.setLevel(ExperienceLevel.beginner));
      expect(t.level, ExperienceLevel.beginner);
      expect(prefs.getString('training.level'), 'beginner');
      expect(prefs.getInt('training.levelSetAt'), now.millisecondsSinceEpoch);
      expect(t.overrides, {Feature.restControls: false, Feature.formCues: true},
          reason: 'the same as the Beginner preset now, and still the lifter\'s');
      expect(t.isOn(Feature.restControls), isFalse);
      expect(t.isOn(Feature.builderAdvanced), isFalse, reason: 'the Beginner preset');

      await t.setLevel(ExperienceLevel.advanced);
      expect(t.isOn(Feature.restControls), isFalse, reason: 'the override outlived two changes');
      expect(t.isOn(Feature.formCues), isTrue);
      expect(t.isOn(Feature.builderAdvanced), isTrue, reason: 'the Advanced preset');
      expect(prefs.getKeys().where((k) => k.startsWith('training.flag.')),
          unorderedEquals(['training.flag.restControls', 'training.flag.formCues']));
    });

    test('setLevel to the level already chosen keeps levelSetAt; from none it stores the level',
        () async {
      final (t, prefs) = await profile({'training.level': 'beginner', 'training.levelSetAt': 1});
      var notified = 0;
      t.addListener(() => notified++);
      await withClock(Clock.fixed(now), () => t.setLevel(ExperienceLevel.beginner));
      expect(prefs.getInt('training.levelSetAt'), 1, reason: 'the weeks at the level keep counting');
      expect(notified, 0);

      final (fresh, freshPrefs) = await profile();
      await withClock(Clock.fixed(now), () => fresh.setLevel(ExperienceLevel.intermediate));
      expect(fresh.level, ExperienceLevel.intermediate, reason: 'chosen now, not only effective');
      expect(freshPrefs.getInt('training.levelSetAt'), now.millisecondsSinceEpoch);
    });

    test('resetOverrides removes every flag key and nothing else', () async {
      final (t, prefs) = await profile({
        'training.level': 'beginner',
        'training.restCompoundSeconds': 150,
        // A newer build's flag: "Reset to level defaults" means all of them.
        'training.flag.supersets': true,
      });
      await t.setFlag(Feature.restControls, true);
      await t.setFlag(Feature.formCues, false);
      await t.resetOverrides();
      expect(t.overrides, isEmpty);
      expect(prefs.getKeys().where((k) => k.startsWith('training.flag.')), isEmpty);
      expect(flags(t), LevelPresets.flags[ExperienceLevel.beginner]);
      expect(t.restCompoundSeconds, 150);
      expect(t.level, ExperienceLevel.beginner);
    });

    test('unknown keys and values of the wrong type are ignored', () async {
      final (t, _) = await profile({
        'training.flag.supersets': true,
        'training.flag.restControls': 'off',
        'training.flag.strengthCharts': 0,
        'training.flag.': false,
      });
      expect(t.overrides, isEmpty);
      expect(flags(t), LevelPresets.flags[ExperienceLevel.intermediate]);
    });

    test('setFlag, setLevel and resetOverrides each notify once', () async {
      final (t, _) = await profile();
      var notified = 0;
      t.addListener(() => notified++);
      await t.setFlag(Feature.setTypePicker, false);
      expect(notified, 1);
      await t.setLevel(ExperienceLevel.advanced);
      expect(notified, 2);
      await t.resetOverrides();
      expect(notified, 3);
    });

    test('rest defaults come from the level presets', () async {
      for (final level in ExperienceLevel.values) {
        final (t, _) = await profile({'training.level': level.name});
        final d = LevelPresets.defaultsFor(level);
        expect((t.restCompoundSeconds, t.restOtherSeconds), (d.restCompoundSeconds, d.restOtherSeconds),
            reason: level.name);
        expect(t.defaultEffortScale, d.effortScale, reason: level.name);
      }
    });
  });

  group('the effort scale follows the level until chosen', () {
    Future<(SettingsController, TrainingProfile, SharedPreferences)> both(
        [Map<String, Object> values = const {}]) async {
      final (t, prefs) = await profile(values);
      return (SettingsController(prefs, training: t), t, prefs);
    }

    test('Beginner rates Easy/Good/Hard; Intermediate, Advanced and no level rate RPE', () async {
      for (final (level, scale) in [
        (null, EffortScale.rpe),
        (ExperienceLevel.beginner, EffortScale.simple),
        (ExperienceLevel.intermediate, EffortScale.rpe),
        (ExperienceLevel.advanced, EffortScale.rpe),
      ]) {
        final (settings, _, _) = await both({'training.level': ?level?.name});
        expect(settings.effortScale, scale, reason: '$level');
      }
    });

    test('a level change moves it and notifies, until the lifter picks one', () async {
      final (settings, t, prefs) = await both();
      var notified = 0;
      settings.addListener(() => notified++);
      await t.setRest(compound: 150);
      expect(notified, 0, reason: 'nothing the scale reads changed');

      await t.setLevel(ExperienceLevel.beginner);
      expect(settings.effortScale, EffortScale.simple);
      expect(notified, 1);
      expect(prefs.containsKey('training.effortScale'), isFalse, reason: 'a default, not a choice');

      await settings.setEffortScale(EffortScale.rir);
      notified = 0;
      await t.setLevel(ExperienceLevel.intermediate);
      await t.setLevel(ExperienceLevel.beginner);
      expect(settings.effortScale, EffortScale.rir, reason: 'the choice wins over the level');
      expect(notified, 0);
    });

    test('a pick that matches the level is still kept over a level change', () async {
      final (settings, t, _) = await both({'training.level': 'beginner'});
      await settings.setEffortScale(EffortScale.simple);
      await t.setLevel(ExperienceLevel.advanced);
      expect(settings.effortScale, EffortScale.simple);
    });

    test('an install with a stored scale keeps it at any level', () async {
      final (settings, _, _) = await both({'training.level': 'beginner', 'settings.effortScale': 'rpe'});
      expect(settings.effortScale, EffortScale.rpe);
    });

    test('without the app profile it still reads the stored level', () async {
      SharedPreferences.setMockInitialValues({'training.level': 'beginner'});
      final settings = SettingsController(await SharedPreferences.getInstance());
      expect(settings.effortScale, EffortScale.simple);
    });

    test('after an erase (preferences cleared) it is the Intermediate default again', () async {
      final (settings, t, prefs) = await both({'training.level': 'beginner', 'settings.effortScale': 'rir'});
      await prefs.clear();
      settings.reload();
      t.reload();
      expect(settings.effortScale, EffortScale.rpe);
    });

    test('a pick counts as picked until "Reset to level defaults" clears it', () async {
      final (settings, t, prefs) = await both({'training.level': 'beginner'});
      expect(settings.effortScalePicked, isFalse);
      await settings.setEffortScale(EffortScale.rir);
      expect(settings.effortScalePicked, isTrue);
      var notified = 0;
      settings.addListener(() => notified++);
      await settings.clearEffortScale();
      expect(settings.effortScalePicked, isFalse);
      expect(settings.effortScale, EffortScale.simple, reason: "the Beginner's again");
      expect(prefs.containsKey('training.effortScale'), isFalse);
      expect(notified, 1);
      await settings.clearEffortScale();
      expect(notified, 1, reason: 'nothing to clear');
      expect(t.level, ExperienceLevel.beginner);
    });

    test('stored as training.effortScale (roadmap §4.2), read through both', () async {
      final (settings, t, prefs) = await both({'training.level': 'beginner'});
      var notified = 0;
      settings.addListener(() => notified++);
      await settings.setEffortScale(EffortScale.rir);
      expect(prefs.getString('training.effortScale'), 'rir');
      expect(prefs.containsKey('settings.effortScale'), isFalse);
      expect((t.effortScale, t.chosenEffortScale, t.effortScalePicked), (EffortScale.rir, EffortScale.rir, true));
      expect(notified, 1);
      // A pick that matches the level still counts, and still notifies.
      final (s2, t2, _) = await both();
      var n2 = 0;
      s2.addListener(() => n2++);
      await t2.setEffortScale(EffortScale.rpe);
      expect((s2.effortScale, s2.effortScalePicked, n2), (EffortScale.rpe, true, 1));
    });

    test("an older build's settings.effortScale: read as the pick, moved by the legacy run",
        () async {
      final (settings, t, prefs) = await both({'training.level': 'beginner', 'settings.effortScale': 'rir'});
      expect((settings.effortScale, settings.effortScalePicked), (EffortScale.rir, true),
          reason: 'before it moves (a restored older backup)');
      await t.migrateLegacy(hasData: true);
      expect(prefs.getString('training.effortScale'), 'rir');
      expect(prefs.containsKey('settings.effortScale'), isFalse);
      expect(settings.effortScale, EffortScale.rir);

      // A pick under the new key wins over a stale legacy one, which goes.
      final (s2, t2, p2) = await both({'training.effortScale': 'off', 'settings.effortScale': 'rir'});
      expect(s2.effortScale, EffortScale.off);
      await t2.migrateLegacy(hasData: false);
      expect((p2.getString('training.effortScale'), p2.containsKey('settings.effortScale')), ('off', false));

      // An unknown legacy value is dropped, not moved.
      final (s3, t3, p3) = await both({'settings.effortScale': 'borg'});
      expect(s3.effortScalePicked, isFalse);
      await t3.migrateLegacy(hasData: false);
      expect(p3.getKeys().where((k) => k.endsWith('effortScale')), isEmpty);

      // Reset clears a legacy pick too.
      final (s4, _, p4) = await both({'settings.effortScale': 'rir'});
      await s4.clearEffortScale();
      expect((s4.effortScalePicked, p4.containsKey('settings.effortScale')), (false, false));
    });

    test('it travels in a backup and an erase clears it, as every training.* key', () {
      expect(const PreferencePolicy().isPortable('training.effortScale'), isTrue);
      expect(const PreferencePolicy().isPortable(TrainingProfile.legacyEffortScaleKey), isTrue);
    });

    test('dispose stops listening to the profile', () async {
      final (settings, t, _) = await both();
      // A disposed notifier that is told to notify reports an error.
      final errors = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = errors.add;
      addTearDown(() => FlutterError.onError = previous);
      settings.dispose();
      await t.setLevel(ExperienceLevel.beginner);
      expect(errors, isEmpty);
    });
  });
}
