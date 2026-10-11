import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/rest_plan.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/rest_resolver.dart';

/// The rest each set starts (roadmap §3.6), rule by rule, then the worked
/// example, extra sets, the drop-set restart and Hevy's drop look-ahead
/// (H8).
void main() {
  const bench = Exercise(id: 'bench', name: 'Bench Press', muscleGroup: 'Chest', equipmentType: 'Barbell');
  const curl = Exercise(id: 'curl', name: 'Bicep Curl', muscleGroup: 'Arms', equipmentType: 'Dumbbell');

  /// Bench 4 × 8: 2:00 after each set, 3:00 after set 3, → Next 2:30.
  const benchPlan = RestPlan(defaultSeconds: 120, overrides: [null, null, 180], nextSeconds: 150);
  const settings = RestSettings(warmupSeconds: 60);

  RestDecision resolve({
    RestPlan plan = benchPlan,
    SetType type = SetType.normal,
    int k = 1,
    int? n = 4,
    bool done = false,
    bool firstSide = false,
    bool nextIsDrop = false,
    bool supersetNext = false,
    RestSettings settings = settings,
    Exercise exercise = bench,
  }) =>
      resolveRest(
        plan: plan,
        type: type,
        workingIndex: k,
        targetSets: n,
        workoutDone: done,
        firstSideOnly: firstSide,
        settings: settings,
        exercise: exercise,
        nextIsDrop: nextIsDrop,
        supersetNext: supersetNext,
      );

  const none = 0;

  group('one case per rule; the first that matches wins', () {
    final cases = <(String, RestDecision Function(), int, RestSource)>[
      ('1: the first side of a single-side set', () => resolve(firstSide: true, done: true), none, RestSource.firstSide),
      ('2: timers off', () => resolve(settings: const RestSettings(timersEnabled: false), done: true), none,
          RestSource.timersOff),
      ('3: the set finished the workout', () => resolve(k: 4, done: true, nextIsDrop: true), none,
          RestSource.workoutComplete),
      ('H8: a drop set is next', () => resolve(k: 3, nextIsDrop: true), none, RestSource.dropNext),
      ('S: another member of the superset is next in the round', () => resolve(k: 2, supersetNext: true), none,
          RestSource.supersetNext),
      ('S: after the last working set too: the next member before the rest', () =>
          resolve(k: 4, supersetNext: true), none, RestSource.supersetNext),
      ('S: a freeform member, no target', () => resolve(n: null, k: 5, supersetNext: true), none,
          RestSource.supersetNext),
      ('4: a drop set rests as its parent set k, again', () => resolve(type: SetType.drop, k: 3), 180,
          RestSource.setOverride),
      ('4: a drop set after the last working set rests as → Next', () => resolve(type: SetType.drop, k: 4), 150,
          RestSource.beforeNext),
      ('4: a drop set before any working set rests as set 1', () => resolve(type: SetType.drop, k: 0), 120,
          RestSource.exerciseDefault),
      ('5: a warm-up: the warm-up rest', () => resolve(type: SetType.warmup, k: 0), 60, RestSource.warmup),
      ('5: a warm-up never rests longer than the exercise', () =>
          resolve(type: SetType.warmup, plan: const RestPlan(defaultSeconds: 45)), 45, RestSource.warmup),
      ('5: the workout\'s own warm-up rest', () =>
          resolve(type: SetType.warmup, settings: const RestSettings(warmupSeconds: 90)), 90, RestSource.warmup),
      ('6: k = n: the workout\'s → Next', () => resolve(k: 4, plan: benchPlan.withNext(100)), 100,
          RestSource.beforeNext),
      ('6: the routine\'s → Next, in the workout\'s plan', () => resolve(k: 4), 150, RestSource.beforeNext),
      ('6: else Settings\' "before next exercise"', () => resolve(
            k: 4,
            plan: benchPlan.withNext(null),
            settings: const RestSettings(beforeNextSeconds: 75),
          ), 75, RestSource.beforeNext),
      ('6: else "Same as sets": the exercise\'s rest', () => resolve(k: 4, plan: benchPlan.withNext(null)), 120,
          RestSource.beforeNext),
      ('6: extra sets past n too', () => resolve(k: 6), 150, RestSource.beforeNext),
      ('7: k < n: the workout\'s value after set k', () => resolve(k: 2, plan: benchPlan.withSet(2, 100)), 100,
          RestSource.setOverride),
      ('7: the routine\'s value after set k, in the workout\'s plan', () => resolve(k: 3), 180,
          RestSource.setOverride),
      ('7: one the workout cleared: the exercise\'s rest, not the routine\'s', () =>
          resolve(k: 3, plan: benchPlan.withSet(3, null)), 120, RestSource.exerciseDefault),
      ('7: else the exercise\'s rest', () => resolve(k: 2), 120, RestSource.exerciseDefault),
      ('7: set 1 always takes the exercise\'s rest', () => resolve(k: 1), 120, RestSource.exerciseDefault),
      ('7: a failure set is a working set like any other', () => resolve(type: SetType.failure, k: 3), 180,
          RestSource.setOverride),
      ('8: no target: the exercise\'s rest in this workout', () =>
          resolve(n: null, plan: const RestPlan(defaultSeconds: 75), k: 9, exercise: curl), 75,
          RestSource.exerciseDefault),
      ('9: Off is no rest', () => resolve(k: 2, plan: benchPlan.withSet(1, 0)), none,
          RestSource.off),
      ('9: → Next set to Off', () => resolve(
            k: 4,
            plan: benchPlan.withNext(null),
            settings: const RestSettings(beforeNextSeconds: 0),
          ), none, RestSource.off),
      ('9: a warm-up of an exercise resting Off', () =>
          resolve(type: SetType.warmup, plan: const RestPlan(defaultSeconds: 0)), none, RestSource.off),
    ];
    for (final (name, decide, seconds, source) in cases) {
      test(name, () {
        final d = decide();
        expect((d.seconds, d.source), (seconds, source));
        expect(d.startsTimer, seconds > 0);
      });
    }
  });

  test('the decision names the working set it rests after', () {
    expect(resolve(k: 3).setIndex, 3);
    expect(resolve(k: 4).setIndex, 4);
    expect(resolve(type: SetType.drop, k: 3).setIndex, 3);
    expect(resolve(type: SetType.warmup).setIndex, isNull);
  });

  test('the worked example (roadmap §3.6): Push, Bench 4 × 8 with 2 warm-ups, then Curls 3 × 12', () {
    const curls = RestPlan(defaultSeconds: 60);
    RestDecision benchSet(SetType type, int k, {bool nextIsDrop = false}) =>
        resolve(type: type, k: k, nextIsDrop: nextIsDrop);
    RestDecision curlSet(int k, {bool done = false}) =>
        resolve(plan: curls, k: k, n: 3, done: done, exercise: curl);

    final table = <(String, RestDecision, int, RestSource)>[
      ('Bench W1', benchSet(SetType.warmup, 0), 60, RestSource.warmup),
      ('Bench W2', benchSet(SetType.warmup, 0), 60, RestSource.warmup),
      ('Bench 1', benchSet(SetType.normal, 1), 120, RestSource.exerciseDefault),
      ('Bench 2', benchSet(SetType.normal, 2), 120, RestSource.exerciseDefault),
      ('Bench 3', benchSet(SetType.normal, 3), 180, RestSource.setOverride),
      ('Drop set after Bench 3', benchSet(SetType.drop, 3), 180, RestSource.setOverride),
      ('Bench 4', benchSet(SetType.normal, 4), 150, RestSource.beforeNext),
      ('Bench 5 (extra)', benchSet(SetType.normal, 5), 150, RestSource.beforeNext),
      ('Curls 1', curlSet(1), 60, RestSource.exerciseDefault),
      ('Curls 2', curlSet(2), 60, RestSource.exerciseDefault),
      ('Curls 3', curlSet(3, done: true), 0, RestSource.workoutComplete),
    ];
    for (final (set, d, seconds, source) in table) {
      expect((d.seconds, d.source), (seconds, source), reason: set);
    }
  });

  test('H8: Bench 3 with a drop row planned next starts no rest; the drop set then rests 3:00', () {
    expect(resolve(k: 3, nextIsDrop: true).startsTimer, isFalse);
    expect(resolve(type: SetType.drop, k: 3), const RestDecision(180, RestSource.setOverride, setIndex: 3));
    // Two drops in a row: no rest between them either.
    expect(resolve(type: SetType.drop, k: 3, nextIsDrop: true).source, RestSource.dropNext);
  });

  test('supersets (logging.md §15.4): the rules before it win; at the round\'s end the set rests its own', () {
    // A single-side member's first side, timers off, the workout's last set
    // and a drop set next all come first.
    expect(resolve(firstSide: true, supersetNext: true).source, RestSource.firstSide);
    expect(resolve(settings: const RestSettings(timersEnabled: false), supersetNext: true).source,
        RestSource.timersOff);
    expect(resolve(k: 4, done: true, supersetNext: true).source, RestSource.workoutComplete);
    expect(resolve(k: 3, nextIsDrop: true, supersetNext: true).source, RestSource.dropNext);
    // The round's end: no other member left to do, the member's own rest,
    // per set, → Next and Off as ever.
    expect(resolve(k: 3), const RestDecision(180, RestSource.setOverride, setIndex: 3));
    expect(resolve(k: 4), const RestDecision(150, RestSource.beforeNext, setIndex: 4));
    expect(resolve(k: 2, plan: benchPlan.withSet(1, 0)).source, RestSource.off);
    expect(resolve(k: 2, supersetNext: true).setIndex, isNull, reason: 'no rest, so no set it is after');
  });

  test('results come out within the limits', () {
    expect(resolve(k: 2, plan: const RestPlan(defaultSeconds: 5000)).seconds, 900);
  });
}
