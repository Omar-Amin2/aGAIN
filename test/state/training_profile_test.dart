import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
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
}
