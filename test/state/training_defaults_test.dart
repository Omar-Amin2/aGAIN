import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/level_presets.dart';
import 'package:workout_tracker/config/timed_sets.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/state/training_defaults.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/utils/units.dart';

/// The level's defaults for a new routine item and a freeform exercise
/// (roadmap §4.4).
void main() {
  const beginner = ExperienceLevel.beginner;
  const intermediate = ExperienceLevel.intermediate;
  const advanced = ExperienceLevel.advanced;

  const squat = Exercise(
    id: 'seed-back-squat',
    name: 'Back Squat',
    muscleGroup: MuscleGroups.legs,
    equipmentType: 'Barbell',
    mechanic: 'compound',
    category: 'strength',
  );
  const curl = Exercise(
    id: 'c',
    name: 'Dumbbell Curl',
    muscleGroup: MuscleGroups.arms,
    equipmentType: 'Dumbbell',
    mechanic: 'isolation',
    category: 'strength',
  );
  const legPress = Exercise(
    id: 'seed-leg-press',
    name: 'Leg Press',
    muscleGroup: MuscleGroups.legs,
    equipmentType: 'Machine',
    mechanic: 'compound',
    category: 'strength',
  );
  const crunch = Exercise(
    id: 'k',
    name: 'Cable Crunch',
    muscleGroup: MuscleGroups.core,
    equipmentType: 'Cable',
    mechanic: 'compound',
    category: 'strength',
  );
  const pushUp = Exercise(
      id: 'p', name: 'Push-ups', muscleGroup: MuscleGroups.chest, equipmentType: 'Bodyweight');

  SetEntry set(double kg, int reps, {SetType type = SetType.normal, int n = 1}) => SetEntry(
      id: 's$n', sessionId: 'w', exerciseId: squat.id, actualReps: reps, actualWeight: kg, setNumber: n,
      setType: type);

  group('a new routine item', () {
    test('Beginner: 3 × 10 at the equipment start weight', () {
      expect(TrainingDefaults.newItem(level: beginner, exercise: squat),
          const NewItemDefaults(sets: 3, reps: 10, weightKg: 20));
      expect(TrainingDefaults.newItem(level: beginner, exercise: curl).weightKg, 5);
      expect(TrainingDefaults.newItem(level: beginner, exercise: legPress).weightKg, 10);
      expect(TrainingDefaults.newItem(level: beginner, exercise: pushUp).weightKg, 0);
      expect(TrainingDefaults.newItem(level: beginner, exercise: squat).label, '3 × 10');
    });

    test('Intermediate: big lifts 3 × 6–10, others 3 × 8–12, no weight to start from', () {
      final big = TrainingDefaults.newItem(level: intermediate, exercise: squat);
      expect(big, const NewItemDefaults(sets: 3, reps: 6, repsMax: 10, weightKg: null));
      expect(big.label, '3 × 6–10');
      final other = TrainingDefaults.newItem(level: intermediate, exercise: curl);
      expect(other, const NewItemDefaults(sets: 3, reps: 8, repsMax: 12, weightKg: null));
    });

    test('Advanced: big lifts 3 × 5–8 @ RPE 8, others 3 × 8–12', () {
      final big = TrainingDefaults.newItem(level: advanced, exercise: squat);
      expect(big, const NewItemDefaults(sets: 3, reps: 5, repsMax: 8, targetRpe: 8, weightKg: null));
      expect(big.label, '3 × 5–8 @ RPE 8');
      expect(TrainingDefaults.newItem(level: advanced, exercise: curl).label, '3 × 8–12');
    });

    test('without Advanced targets a range is its bottom and there is no target RPE; the flag '
        "defaults to the level's preset", () {
      expect(TrainingDefaults.newItem(level: intermediate, exercise: squat, advancedTargets: false),
          const NewItemDefaults(sets: 3, reps: 6, weightKg: null));
      expect(TrainingDefaults.newItem(level: intermediate, exercise: curl, advancedTargets: false).label,
          '3 × 8');
      expect(TrainingDefaults.newItem(level: advanced, exercise: squat, advancedTargets: false),
          const NewItemDefaults(sets: 3, reps: 5, weightKg: null));
      expect(TrainingDefaults.newItem(level: beginner, exercise: squat, advancedTargets: true).label,
          '3 × 10', reason: "the level's numbers: a Beginner's are a fixed count");
      expect(TrainingDefaults.newItem(level: advanced, exercise: squat).label, '3 × 5–8 @ RPE 8',
          reason: "no flag given: Advanced's preset (on)");
      expect(TrainingDefaults.newItem(level: beginner, exercise: squat).label, '3 × 10');
      for (final level in ExperienceLevel.values) {
        final d = LevelPresets.defaultsFor(level);
        for (final big in [true, false]) {
          expect(d.newItemLabel(bigLift: big, advancedTargets: false),
              TrainingDefaults.newItem(
                      level: level, exercise: big ? squat : curl, advancedTargets: false)
                  .label);
        }
      }
    });

    test('"big lift" is the rest rule\'s: a compound crunch is another exercise', () {
      expect(crunch.isCompound, isTrue);
      expect(TrainingDefaults.newItem(level: advanced, exercise: crunch).label, '3 × 8–12');
      expect(TrainingDefaults.newItem(level: intermediate, exercise: legPress).label, '3 × 6–10');
    });

    test('with history, every level starts at the last top set', () {
      final top = set(102.5, 5);
      for (final level in ExperienceLevel.values) {
        expect(TrainingDefaults.newItem(level: level, exercise: squat, lastTopSet: top).weightKg, 102.5,
            reason: level.name);
      }
      expect(TrainingDefaults.newItem(level: beginner, exercise: squat, lastTopSet: top).reps, 10,
          reason: 'the reps are still the level\'s');
    });

    test('in lb a Beginner starts at the 45 lb bar, stored in kg', () {
      final item = TrainingDefaults.newItem(level: beginner, exercise: squat, unit: WeightUnit.lb);
      expect(WeightUnit.lb.format(item.weightKg!, withUnit: false), '45');
      final dumbbell = TrainingDefaults.newItem(level: beginner, exercise: curl, unit: WeightUnit.lb);
      expect(WeightUnit.lb.format(dumbbell.weightKg!, withUnit: false), '10');
    });
  });

  // The merge of main into p8: schema v6's tracking decides whether there
  // is a load to start at; equipment alone said a treadmill was 10 kg.
  group("v6 tracking: a Beginner's start weight only where the weight is the load", () {
    const treadmill = Exercise(
      id: 'fedb-Running_Treadmill',
      name: 'Running, Treadmill',
      muscleGroup: MuscleGroups.legs,
      equipmentType: 'Machine',
      category: 'cardio',
      tracking: ExerciseTracking.cardio,
    );
    const plyoPushUp = Exercise(
      id: 'fedb-Plyo_Kettlebell_Pushups',
      name: 'Plyo Kettlebell Pushups',
      muscleGroup: MuscleGroups.chest,
      equipmentType: 'Kettlebell',
      category: 'strength',
      tracking: ExerciseTracking.bodyweight,
      bodyweightFactor: 0.65,
    );
    final hold = legPress.copyWith(id: 'hold', name: 'Wall Sit', tracking: ExerciseTracking.duration);

    test('a new routine item: none for cardio, bodyweight reps and holds; a hold and a run aim at a time', () {
      for (final e in [treadmill, plyoPushUp, hold]) {
        final d = TrainingDefaults.newItem(level: beginner, exercise: e);
        expect(d.weightKg, 0, reason: e.name);
        expect(TrainingDefaults.newItem(level: beginner, exercise: e, unit: WeightUnit.lb).weightKg, 0,
            reason: e.name);
      }
      expect(TrainingDefaults.newItem(level: beginner, exercise: plyoPushUp).reps, greaterThan(0));
      // The metric CHECK holds by the time (p8b, TimedSets on).
      final run = TrainingDefaults.newItem(level: beginner, exercise: treadmill);
      expect((run.sets, run.reps, run.durationSeconds, run.distanceM), (1, 0, TimedSets.defaultCardioSeconds, null));
      expect(run.label, '1 × 10:00');
      final wallSit = TrainingDefaults.newItem(level: beginner, exercise: hold);
      expect((wallSit.reps, wallSit.durationSeconds), (0, TimedSets.defaultHoldSeconds));
      expect(wallSit.targetRpe, isNull);
      // Last time's time and distance win.
      const lastRun = SetEntry(
          id: 'r', sessionId: 'w', exerciseId: 'fedb-Running_Treadmill', actualReps: 0, actualWeight: 0,
          setNumber: 1, durationSeconds: 1500, distanceM: 5000);
      final again = TrainingDefaults.newItem(level: intermediate, exercise: treadmill, lastTopSet: lastRun);
      expect((again.durationSeconds, again.distanceM), (1500, 5000.0));
      // Weight × reps on the same equipment is unchanged.
      expect(TrainingDefaults.newItem(level: beginner, exercise: legPress).weightKg, 10);
      expect(TrainingDefaults.newItem(level: beginner, exercise: curl).weightKg, 5);
      // History still wins, whatever the tracking.
      const top = SetEntry(
          id: 't', sessionId: 'w', exerciseId: 'fedb-Plyo_Kettlebell_Pushups', actualReps: 12,
          actualWeight: 4, setNumber: 1);
      expect(TrainingDefaults.newItem(level: beginner, exercise: plyoPushUp, lastTopSet: top).weightKg, 4);
    });

    test('a freeform first set: the same rule', () {
      expect(TrainingDefaults.freeformDraft(level: beginner, exercise: plyoPushUp),
          const DraftSeed(reps: 10, weightKg: 0, source: PrefillSource.defaults));
      expect(TrainingDefaults.freeformDraft(level: beginner, exercise: treadmill),
          const DraftSeed(reps: 0, weightKg: 0, seconds: 600, source: PrefillSource.defaults));
      expect(TrainingDefaults.freeformDraft(level: beginner, exercise: hold),
          const DraftSeed(reps: 0, weightKg: 0, seconds: 30, source: PrefillSource.defaults));
      expect(TrainingDefaults.freeformDraft(level: beginner, exercise: legPress).weightKg, 10);
      expect(TrainingDefaults.freeformDraft(level: intermediate, exercise: treadmill).weightKg, 0);
    });
  });

  group('a freeform exercise with nothing to go by', () {
    test('Beginner: 10 reps at the start weight; Intermediate 10 at 0; Advanced 8 at 0', () {
      expect(TrainingDefaults.freeformDraft(level: beginner, exercise: squat),
          const DraftSeed(reps: 10, weightKg: 20, source: PrefillSource.defaults));
      expect(TrainingDefaults.freeformDraft(level: intermediate, exercise: squat),
          const DraftSeed(reps: PrefillPolicy.defaultReps, weightKg: 0, source: PrefillSource.defaults),
          reason: 'as before levels');
      expect(TrainingDefaults.freeformDraft(level: advanced, exercise: squat),
          const DraftSeed(reps: 8, weightKg: 0, source: PrefillSource.defaults));
      expect(TrainingDefaults.freeformDraft(level: beginner, exercise: pushUp).weightKg, 0);
    });

    test("it is PrefillPolicy's last rule: history and targets come first", () {
      final fallback = TrainingDefaults.freeformDraft(level: advanced, exercise: squat);
      const slot = SetSlot(setNumber: 1, type: SetType.normal, ordinal: 1);
      expect(PrefillPolicy.seedFor(slot: slot, fallback: fallback), fallback);
      expect(PrefillPolicy.seedFor(slot: slot, fallback: fallback, lastAnywhere: set(60, 6)),
          const DraftSeed(reps: 6, weightKg: 60, source: PrefillSource.lastAnywhere));
      expect(PrefillPolicy.seedFor(slot: slot).reps, PrefillPolicy.defaultReps, reason: 'no fallback');
    });
  });

  group('the top set', () {
    test('the heaviest working set, more reps on a tie; warm-ups and drops left out', () {
      expect(TrainingDefaults.topSet(const []), isNull);
      expect(
          TrainingDefaults.topSet([
            set(60, 10, type: SetType.warmup, n: 1),
            set(100, 5, n: 2),
            set(100, 6, n: 3),
            set(120, 3, type: SetType.drop, n: 4),
          ])!.id,
          's3');
      expect(TrainingDefaults.topSet([set(100, 5, n: 1), set(100, 5, n: 2)])!.id, 's1',
          reason: 'the first on a full tie');
      expect(TrainingDefaults.topSet([set(90, 5, type: SetType.failure, n: 1)])!.id, 's1');
      expect(TrainingDefaults.topSet([set(40, 10, type: SetType.warmup)]), isNull);
    });
  });

  test("lastTopSet: the newest workout's top set of the exercise; deleted ones don't count", () {
    final day = DateTime(2026, 9, 1);
    WorkoutSession w(String id, int days, {bool deleted = false}) => WorkoutSession(
        id: id, date: day.add(Duration(days: days)), durationSeconds: 0,
        deletedAt: deleted ? day : null);
    SetEntry e(String session, String exercise, double kg, int reps, [int n = 1]) => SetEntry(
        id: '$session-$n', sessionId: session, exerciseId: exercise, actualReps: reps,
        actualWeight: kg, setNumber: n);
    final sessions = [w('gone', 9, deleted: true), w('curls', 7), w('new', 5), w('old', 1)];
    final sets = {
      'gone': [e('gone', squat.id, 200, 1)],
      'curls': [e('curls', curl.id, 12, 10)],
      'new': [e('new', squat.id, 100, 5, 1), e('new', squat.id, 105, 3, 2), e('new', curl.id, 14, 8, 3)],
      'old': [e('old', squat.id, 140, 5)],
    };
    SetEntry? last(String id, [Iterable<WorkoutSession>? order]) => TrainingDefaults.lastTopSet(
        sessions: order ?? sessions, setsBySession: sets, exerciseId: id);
    expect(last(squat.id)!.id, 'new-2', reason: 'the newest workout, not the heaviest ever');
    expect(last(squat.id, sessions.reversed)!.id, 'new-2', reason: 'whatever the order');
    expect(last(curl.id)!.id, 'curls-1');
    expect(last('never'), isNull);
    expect(
        TrainingDefaults.newItem(level: intermediate, exercise: squat, lastTopSet: last(squat.id)).weightKg,
        105);
  });

  test("the profile's helpers use its level", () async {
    SharedPreferences.setMockInitialValues({'training.level': 'advanced'});
    final t = TrainingProfile(await SharedPreferences.getInstance());
    expect(t.newItemFor(squat).label, '3 × 5–8 @ RPE 8');
    expect(t.freeformDraftFor(squat).reps, 8);
    await t.setLevel(ExperienceLevel.beginner);
    expect(t.newItemFor(squat, unit: WeightUnit.kg).weightKg, 20);
    expect(t.freeformDraftFor(curl).weightKg, 5);
  });

  test("the profile's newItemFor follows its own Advanced targets, an override included", () async {
    SharedPreferences.setMockInitialValues({'training.level': 'advanced'});
    final t = TrainingProfile(await SharedPreferences.getInstance());
    await t.setFlag(Feature.builderAdvanced, false);
    expect(t.newItemFor(squat).label, '3 × 5');
    await t.setLevel(ExperienceLevel.beginner);
    await t.setFlag(Feature.builderAdvanced, true);
    expect(t.newItemFor(squat).label, '3 × 10');
  });
}
