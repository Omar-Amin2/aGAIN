import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/models/rest_plan.dart';
import 'package:workout_tracker/models/routine_exercise.dart';

void main() {
  group('encodeOverrides', () {
    const plan = RestPlan(defaultSeconds: 120, overrides: [60, 180, null, 210, 240]);

    test('normalizes: index 0 null, nothing from n − 1 on, trailing nulls trimmed', () {
      expect(plan.encodeOverrides(6), '[null,180,null,210,240]');
      expect(plan.encodeOverrides(5), '[null,180,null,210]',
          reason: 'after set 5 of 5 is the "→ Next" box');
      expect(plan.encodeOverrides(4), '[null,180]', reason: 'the trailing null goes');
      expect(plan.encodeOverrides(3), '[null,180]');
    });

    test('nothing left to store is SQL NULL', () {
      expect(plan.encodeOverrides(2), isNull, reason: 'one between-set box: the default');
      expect(plan.encodeOverrides(1), isNull);
      expect(const RestPlan(defaultSeconds: 90).encodeOverrides(5), isNull);
      expect(const RestPlan(defaultSeconds: 90, overrides: [null, null, null]).encodeOverrides(5),
          isNull);
    });

    test('values go through RestLimits.clamp', () {
      const wild = RestPlan(defaultSeconds: 90, overrides: [null, -5, 7, 901]);
      expect(wild.encodeOverrides(5), '[null,0,15,900]');
    });
  });

  group('decodeOverrides', () {
    test('round-trips what encodeOverrides wrote', () {
      const plan = RestPlan(defaultSeconds: 120, overrides: [null, 180, null, 210]);
      final decoded = RestPlan.decodeOverrides(plan.encodeOverrides(5));
      expect(decoded, [null, 180, null, 210]);
      expect(RestPlan(defaultSeconds: 120, overrides: decoded), plan);
    });

    test('is tolerant: bad input gives nulls or nothing, never an exception', () {
      expect(RestPlan.decodeOverrides(null), isEmpty);
      expect(RestPlan.decodeOverrides(''), isEmpty);
      expect(RestPlan.decodeOverrides('[1,'), isEmpty);
      expect(RestPlan.decodeOverrides('abc'), isEmpty);
      expect(RestPlan.decodeOverrides('{"a":1}'), isEmpty);
      expect(RestPlan.decodeOverrides('42'), isEmpty);
      expect(RestPlan.decodeOverrides(180), isEmpty, reason: 'not text');
      expect(RestPlan.decodeOverrides('["x",2000]'), isEmpty);
      expect(RestPlan.decodeOverrides('[null,"90",180.5,-5,901,120]'), [null, null, null, null, null, 120]);
      expect(RestPlan.decodeOverrides('[90,180]'), [null, 180], reason: 'index 0 is always null');
      expect(RestPlan.decodeOverrides('[null,0]'), [null, 0], reason: '0 is Off, a valid rest');
    });
  });

  group('lookups', () {
    const plan = RestPlan(defaultSeconds: 120, overrides: [null, null, 180], nextSeconds: 150);

    test('afterWorkingSet uses the override for k, else the default', () {
      expect([for (var k = 1; k <= 5; k++) plan.afterWorkingSet(k)], [120, 120, 180, 120, 120]);
      expect(plan.overrideFor(1), isNull);
      expect(plan.overrideFor(3), 180);
      expect(plan.overrideFor(4), isNull);
      expect(plan.nextSeconds, 150);
    });

    test('customCount counts the between-set boxes with their own value', () {
      expect(plan.customCount(4), 1, reason: 'boxes after sets 2 and 3');
      expect(plan.customCount(3), 0, reason: 'set 3 is the last: its rest is → Next');
      expect(plan.customCount(1), 0);
      expect(const RestPlan(defaultSeconds: 90, overrides: [null, 60, 60]).customCount(10), 2);
    });
  });

  group('edits', () {
    const plan = RestPlan(defaultSeconds: 120, overrides: [null, 90, 180], nextSeconds: 150);

    test('withSet(1, …) changes the default and keeps the overrides', () {
      final p = plan.withSet(1, 100);
      expect(p.defaultSeconds, 100);
      expect(p.overrides, plan.overrides);
      expect(p.nextSeconds, 150);
      expect(plan.withSet(1, null), plan, reason: 'set 1 always has a rest');
      expect(plan.withSet(1, 1000).defaultSeconds, RestLimits.max);
    });

    test('withSet(k, …) sets or clears one override, growing the list', () {
      expect(plan.withSet(2, null).overrides, [null, null, 180]);
      expect(plan.withSet(5, 60).overrides, [null, 90, 180, null, 60]);
      expect(plan.withSet(3, 7).overrideFor(3), 15, reason: 'clamped');
      expect(plan.overrides, [null, 90, 180], reason: 'immutable');
      expect(() => plan.withSet(0, 60), throwsRangeError);
    });

    test('withNext sets or clears → Next', () {
      expect(plan.withNext(null).nextSeconds, isNull);
      expect(plan.withNext(0).nextSeconds, 0, reason: 'Off');
      expect(plan.withNext(2000).nextSeconds, RestLimits.max);
    });
  });

  test('equality uses the normalized overrides', () {
    const a = RestPlan(defaultSeconds: 120, overrides: [null, 90]);
    expect(a, const RestPlan(defaultSeconds: 120, overrides: [60, 90, null, null]));
    expect(a.hashCode, const RestPlan(defaultSeconds: 120, overrides: [null, 90, null]).hashCode);
    expect(a, isNot(const RestPlan(defaultSeconds: 120, overrides: [null, 91])));
    expect(a, isNot(const RestPlan(defaultSeconds: 90, overrides: [null, 90])));
    expect(a, isNot(const RestPlan(defaultSeconds: 120, overrides: [null, 90], nextSeconds: 0)));
  });

  test("a routine item's rest is its RestPlan, normalized on the way to the database", () {
    const item = RoutineExercise(
      id: 'i',
      routineId: 'r',
      exerciseId: 'x',
      targetSets: 3,
      targetReps: 5,
      targetWeight: 100,
      orderInRoutine: 0,
      restSeconds: 180,
      setRestOverrides: [120, 240, 300],
      nextRestSeconds: 150,
    );
    expect(item.rest, const RestPlan(defaultSeconds: 180, overrides: [null, 240, 300], nextSeconds: 150));
    expect(item.toMap()['set_rest_seconds'], '[null,240]');
    final back = RoutineExercise.fromMap(item.toMap());
    expect(back.setRestOverrides, [null, 240]);
    expect(back.rest.afterWorkingSet(2), 240);
    expect(item.copyWith(targetSets: 2).toMap()['set_rest_seconds'], isNull,
        reason: 'fewer sets drop the boxes past the last one');
  });

  test('clamp: −5 is Off, 7 is 0:15, 901 is 15:00', () {
    expect([RestLimits.clamp(-5), RestLimits.clamp(7), RestLimits.clamp(901)], [0, 15, 900]);
  });

  group('the workout\'s rest edits as JSON (rest.sessionPlan)', () {
    test('round trip', () {
      const plan = RestPlan(defaultSeconds: 120, overrides: [null, 90, null, 180], nextSeconds: 150);
      expect(RestPlan.fromJson(plan.toJson()), plan);
      expect(RestPlan.fromJson(const RestPlan(defaultSeconds: 0).toJson()), const RestPlan(defaultSeconds: 0));
      expect(const RestPlan(defaultSeconds: 90).toJson().containsKey('sets'), isFalse, reason: 'compact');
    });

    test('tolerant: anything else is null, bad entries go', () {
      expect(RestPlan.fromJson(null), isNull);
      expect(RestPlan.fromJson('x'), isNull);
      expect(RestPlan.fromJson({'rest': 'x'}), isNull);
      expect(RestPlan.fromJson({'rest': 2000}), isNull);
      expect(RestPlan.fromJson({'rest': 90, 'sets': ['x', 2000, 60], 'next': -1}),
          const RestPlan(defaultSeconds: 90, overrides: [null, null, 60]));
    });
  });

  test('normalizedFor: as an item of n sets would store it', () {
    const plan = RestPlan(defaultSeconds: 120, overrides: [null, 90, 180], nextSeconds: 150);
    expect(plan.normalizedFor(3).overrides, [null, 90], reason: 'after set 3 of 3 is → Next');
    expect(plan.normalizedFor(2), const RestPlan(defaultSeconds: 120, nextSeconds: 150));
    expect(plan.normalizedFor(10), plan);
  });
}
