import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';

/// 5/3/1, week one: 65% × 5, 75% × 5, 85% × 5+.
final _week1 = SetPlan(const [
  PlannedSet(reps: 5, percent: 65),
  PlannedSet(reps: 5, percent: 75),
  PlannedSet(reps: 5, percent: 85, amrap: true),
]);

void main() {
  group('PlannedSet', () {
    test('reps label, AMRAP and the load from a training max', () {
      const top = PlannedSet(reps: 5, percent: 85, amrap: true);
      expect((top.repsLabel, top.amrap), ('5+', true));
      expect(top.weightKg(100), closeTo(85, 1e-9));
      expect(top.weightKg(null), isNull, reason: 'no training max yet');
      expect(top.weightKg(0), isNull);
      const plain = PlannedSet(reps: 3);
      expect((plain.repsLabel, plain.weightKg(100)), ('3', null),
          reason: "no percent: the item's own weight");
    });

    test('JSON: only what is set, whole percentages without a decimal', () {
      expect(const PlannedSet(reps: 5, percent: 65).toJson(), {'reps': 5, 'pct': 65});
      expect(const PlannedSet(reps: 1, percent: 92.5, amrap: true).toJson(),
          {'reps': 1, 'pct': 92.5, 'amrap': true});
      expect(const PlannedSet(reps: 8).toJson(), {'reps': 8});
    });

    test('reads its own JSON and refuses anything else', () {
      for (final s in _week1.sets) {
        expect(PlannedSet.fromJson(s.toJson()), s);
      }
      expect(PlannedSet.fromJson({'reps': 5.0, 'pct': 70}), const PlannedSet(reps: 5, percent: 70),
          reason: 'a whole number written as a double (a synced document)');
      expect(PlannedSet.fromJson({'reps': 5, 'future': 'key'}), const PlannedSet(reps: 5),
          reason: "a newer build's keys are ignored");
      for (final bad in <Object?>[
        null, 5, 'x', [5], {}, {'reps': 0}, {'reps': 1000}, {'reps': 5.5}, {'reps': '5'},
        {'reps': 5, 'pct': 0}, {'reps': 5, 'pct': -10}, {'reps': 5, 'pct': 250},
        {'reps': 5, 'pct': '65'}, {'reps': 5, 'amrap': 'yes'},
      ]) {
        expect(PlannedSet.fromJson(bad), isNull, reason: '$bad');
      }
    });
  });

  group('SetPlan', () {
    test('working set k is entry k; past the plan the item decides', () {
      expect(_week1.length, 3);
      expect(_week1.forSet(1)!.percent, 65);
      expect(_week1.forSet(3)!.amrap, isTrue);
      expect((_week1.forSet(0), _week1.forSet(4)), (null, null));
      expect((_week1.hasAmrap, _week1.usesTrainingMax, _week1.repsSummary), (true, true, '5 · 5 · 5+'));
      final gzclp = SetPlan(const [PlannedSet(reps: 3), PlannedSet(reps: 3, amrap: true)]);
      expect((gzclp.usesTrainingMax, gzclp.repsSummary), (false, '3 · 3+'));
    });

    test('encode and decode round trip; equal plans are equal', () {
      final text = _week1.encode();
      expect(text, '[{"reps":5,"pct":65},{"reps":5,"pct":75},{"reps":5,"pct":85,"amrap":true}]');
      expect(SetPlan.decode(text), _week1);
      expect(SetPlan.decode(text).hashCode, _week1.hashCode);
      expect(SetPlan.fromJson(jsonDecode(text)), _week1);
      expect(SetPlan.decode(text), isNot(SetPlan(_week1.sets.take(2).toList())));
    });

    test('decoding never throws: anything but a whole plan is no plan', () {
      for (final bad in <Object?>[
        null, '', '[', 'abc', '{}', '[]', '5', '[{"reps":5},{"reps":0}]', '[null]',
        jsonEncode([for (var i = 0; i <= SetPlan.maxSets; i++) {'reps': 5}]),
      ]) {
        expect(SetPlan.decode(bad), isNull, reason: '$bad');
      }
      expect(SetPlan.decode(jsonEncode([for (var i = 0; i < SetPlan.maxSets; i++) {'reps': 5}])),
          isNotNull, reason: 'exactly the most sets');
    });

    test('the sets list is fixed once made', () {
      final sets = [const PlannedSet(reps: 5)];
      final plan = SetPlan(sets);
      sets.add(const PlannedSet(reps: 3));
      expect(plan.length, 1);
      expect(() => plan.sets.add(const PlannedSet(reps: 1)), throwsUnsupportedError);
    });
  });

  group('on a routine item', () {
    const item = RoutineExercise(
        id: 'i', routineId: 'r', exerciseId: 'x', targetSets: 3, targetReps: 5, targetWeight: 0,
        orderInRoutine: 0);

    test('set_plan and training_max_kg round trip through the row', () {
      final planned = item.copyWith(setPlan: () => _week1, trainingMaxKg: () => 140);
      final row = planned.toMap();
      expect((row['set_plan'], row['training_max_kg']), (_week1.encode(), 140.0));
      final back = RoutineExercise.fromMap(row);
      expect((back.setPlan, back.trainingMaxKg), (_week1, 140.0));
      expect(back.toMap(), row);
    });

    test('no plan, an empty plan and a broken one are all NULL or none', () {
      expect(item.toMap()['set_plan'], isNull);
      expect(item.copyWith(setPlan: () => SetPlan(const [])).toMap()['set_plan'], isNull);
      final broken = RoutineExercise.fromMap({...item.toMap(), 'set_plan': '[{"reps":"five"}]'});
      expect(broken.setPlan, isNull, reason: 'the item falls back to its own targets');
      final cleared = item.copyWith(setPlan: () => _week1).copyWith(setPlan: () => null);
      expect(cleared.setPlan, isNull);
    });
  });
}
