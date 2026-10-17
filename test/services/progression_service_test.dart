// Progression (roadmap §4.7, §4.13): rule resolution, the definitions
// (groups, the working weight, hits and misses), linear, double, RPE, reps
// mode, breaks, units, the lifter's steps and the caps.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/training_limits.dart';
import 'package:workout_tracker/data/form_cues.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/data/swap_groups.dart';
import 'package:workout_tracker/db/seed_data.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

final _now = DateTime(2026, 10, 9, 18);

const _bench = Exercise(
    id: 'seed-bench-press', name: 'Barbell Bench Press', muscleGroup: MuscleGroups.chest, equipmentType: 'Barbell');
const _squat = Exercise(
    id: 'seed-back-squat', name: 'Back Squat', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell');
// The library files it under Back; it still loads like a squat.
const _deadlift = Exercise(
    id: 'fedb-Barbell_Deadlift', name: 'Barbell Deadlift', muscleGroup: MuscleGroups.back, equipmentType: 'Barbell');
const _legPress = Exercise(
    id: 'seed-leg-press', name: 'Leg Press', muscleGroup: MuscleGroups.legs, equipmentType: 'Machine');
const _curl = Exercise(
    id: 'seed-bicep-curl', name: 'Dumbbell Bicep Curl', muscleGroup: MuscleGroups.arms, equipmentType: 'Dumbbell');
const _ezCurl = Exercise(
    id: 'fedb-EZ-Bar_Curl', name: 'EZ-Bar Curl', muscleGroup: MuscleGroups.arms, equipmentType: 'EZ bar');
const _inclinePushUp = Exercise(
    id: 'fedb-Incline_Push-Up', name: 'Incline Push-Up', muscleGroup: MuscleGroups.chest, equipmentType: 'Bodyweight');
const _pushUps = Exercise(
    id: 'fedb-Pushups', name: 'Pushups', muscleGroup: MuscleGroups.chest, equipmentType: 'Bodyweight');
const _crunches = Exercise(
    id: 'fedb-Crunches', name: 'Crunches', muscleGroup: MuscleGroups.core, equipmentType: 'Bodyweight');
// Filed under Other: reps mode only while there is no weight.
const _lunge = Exercise(
    id: 'fedb-Bodyweight_Walking_Lunge', name: 'Bodyweight Walking Lunge', muscleGroup: MuscleGroups.legs,
    equipmentType: 'Other');
const _splitSquat = Exercise(
    id: 'fedb-Split_Squat_with_Dumbbells', name: 'Split Squat with Dumbbells', muscleGroup: MuscleGroups.legs,
    equipmentType: 'Dumbbell', isUnilateral: true);

/// One logged set: [kg] × [reps], rated [rpe] or [effort]. [n] is its set
/// number (by default its place); both sides of a single-side set share one.
class _S {
  const _S(this.kg, this.reps,
      {this.rpe, this.effort, this.type = SetType.normal, this.side, this.n, this.occurrence = 0});
  final double kg;
  final int reps;
  final double? rpe;
  final Effort? effort;
  final SetType type;
  final Side? side;
  final int? n;
  final int occurrence;
}

/// [kg] × each of [reps], the last set rated [rpe] or [effort].
List<_S> _sets(double kg, List<int> reps, {double? rpe, Effort? effort}) => [
      for (final (i, r) in reps.indexed)
        _S(kg, r, rpe: i == reps.length - 1 ? rpe : null, effort: i == reps.length - 1 ? effort : null),
    ];

var _workouts = 0;

/// A finished workout of [exercise] [daysAgo] days before [_now].
List<SetEntry> _workout(Exercise exercise, List<_S> sets, {int daysAgo = 3}) {
  final id = 'w${_workouts++}';
  final at = _now.subtract(Duration(days: daysAgo));
  return [
    for (final (i, s) in sets.indexed)
      SetEntry(
        id: '$id-$i',
        sessionId: id,
        exerciseId: exercise.id,
        actualReps: s.reps,
        actualWeight: s.kg,
        setNumber: s.n ?? i + 1,
        rpe: s.rpe,
        effort: s.effort,
        setType: s.type,
        side: s.side,
        occurrence: s.occurrence,
        loggedAt: at.add(Duration(minutes: i)),
      ),
  ];
}

/// [newestFirst] workouts of [exercise], the newest [lastDaysAgo] days ago
/// and each before it [every] days earlier: `recentSetsFor`'s shape.
List<SetEntry> _history(Exercise exercise, List<List<_S>> newestFirst,
        {int lastDaysAgo = 3, int every = 3}) =>
    [
      for (final (i, sets) in newestFirst.indexed)
        ..._workout(exercise, sets, daysAgo: lastDaysAgo + i * every),
    ];

RoutineExercise _item(Exercise e,
        {required ProgressionRule? rule, int sets = 3, int reps = 5, int? max, double kg = 0, double? rpe}) =>
    RoutineExercise(
      id: 'item-${e.id}',
      routineId: 'r',
      exerciseId: e.id,
      targetSets: sets,
      targetReps: reps,
      targetRepsMax: max,
      targetWeight: kg,
      orderInRoutine: 0,
      progression: rule,
      targetRpe: rpe,
    );

ProgressionSuggestion? _suggest(
  RoutineExercise item,
  Exercise exercise,
  List<SetEntry> history, {
  ExperienceLevel level = ExperienceLevel.intermediate,
  WeightUnit unit = WeightUnit.kg,
  StepPrefs steps = const StepPrefs(),
  ProgressionSettings? settings,
}) =>
    ProgressionService.suggest(
      item: item,
      exercise: exercise,
      history: history,
      settings: settings ??
          ProgressionSettings.preset(level, unit: unit, steps: steps, suggestOwnRoutines: true),
      now: _now,
    );

/// [s]'s weight in [unit].
double _in(ProgressionSuggestion s, WeightUnit unit) => unit.fromKg(s.weightKg);

void main() {
  group('rule resolution', () {
    ProgressionRule resolve(Exercise e, ProgressionRule? rule, ExperienceLevel level, {bool? own}) =>
        ProgressionService.resolveRule(
            item: _item(e, rule: rule), exercise: e, level: level, suggestOwnRoutines: own);

    test('an explicit rule wins at every level, top_set too', () {
      for (final level in ExperienceLevel.values) {
        expect(resolve(_curl, ProgressionRule.linear, level), ProgressionRule.linear);
        expect(resolve(_bench, ProgressionRule.doubleProgression, level), ProgressionRule.doubleProgression);
        expect(resolve(_bench, ProgressionRule.none, level), ProgressionRule.none);
        expect(resolve(_bench, ProgressionRule.topSet, level), ProgressionRule.topSet);
      }
    });

    test("NULL takes a Beginner's default: barbell and EZ bar linear, anything else double", () {
      const b = ExperienceLevel.beginner;
      expect(resolve(_bench, null, b), ProgressionRule.linear);
      expect(resolve(_ezCurl, null, b), ProgressionRule.linear);
      for (final e in [_legPress, _curl, _inclinePushUp, _lunge]) {
        expect(resolve(e, null, b), ProgressionRule.doubleProgression, reason: e.id);
      }
    });

    test('NULL for Intermediate and Advanced is none until they opt in, then double', () {
      for (final level in [ExperienceLevel.intermediate, ExperienceLevel.advanced]) {
        expect(resolve(_bench, null, level), ProgressionRule.none, reason: 'not asked');
        expect(resolve(_bench, null, level, own: false), ProgressionRule.none, reason: 'No thanks');
        expect(resolve(_bench, null, level, own: true), ProgressionRule.doubleProgression);
      }
      final history = _history(_bench, [_sets(60, [5, 5, 5])]);
      final mine = _item(_bench, rule: null);
      for (final own in [null, false]) {
        expect(
            ProgressionService.suggest(
              item: mine,
              exercise: _bench,
              history: history,
              settings: ProgressionSettings.preset(ExperienceLevel.intermediate, suggestOwnRoutines: own),
              now: _now,
            ),
            isNull,
            reason: 'no suggestion on their own routine ($own)');
      }
      expect(_suggest(mine, _bench, history), isNotNull, reason: 'opted in');
    });

    test('rule none, and an unknown stored rule, give no suggestion', () {
      final history = _history(_bench, [_sets(60, [5, 5, 5])]);
      expect(_suggest(_item(_bench, rule: ProgressionRule.none), _bench, history), isNull);
      final stored = RoutineExercise.fromMap(
          {..._item(_bench, rule: ProgressionRule.linear).toMap(), 'progression': 'wave_loading'});
      expect(stored.progression, ProgressionRule.none);
      expect(_suggest(stored, _bench, history, level: ExperienceLevel.beginner), isNull);
    });
  });

  group('definitions', () {
    test('w is the S-th heaviest set: [60, 60, 55] gives 55; [60, 60, 60, 40] with S = 3 gives 60', () {
      final item = _item(_bench, rule: ProgressionRule.linear);
      final s1 = _suggest(item, _bench, _history(_bench, [
        [const _S(60, 5), const _S(60, 5), const _S(55, 5)],
      ]))!;
      expect((s1.fromKg, s1.weightKg), (55, 57.5));
      final s2 = _suggest(item, _bench, _history(_bench, [
        [const _S(60, 5), const _S(60, 5), const _S(60, 5), const _S(40, 5)],
      ]))!;
      expect((s2.fromKg, s2.weightKg), (60, 62.5));
    });

    test('a hit needs the reps on each of the S heaviest sets; a lighter extra set is not one of them', () {
      final item = _item(_bench, rule: ProgressionRule.linear);
      final backOff = _suggest(item, _bench, _history(_bench, [
        [const _S(60, 5), const _S(60, 5), const _S(60, 5), const _S(50, 3)],
      ]))!;
      expect(backOff.action, ProgressionAction.increase);
      final short = _suggest(item, _bench, _history(_bench, [_sets(60, [5, 5, 4])]))!;
      expect(short.action, ProgressionAction.hold);
      expect(short.reason, const ProgressionReason.missed(misses: 1, weightKg: 60));
    });

    test('warm-ups and drops are not working sets; a failure set is', () {
      final item = _item(_bench, rule: ProgressionRule.linear);
      final s = _suggest(item, _bench, _history(_bench, [
        [
          const _S(20, 10, type: SetType.warmup),
          const _S(40, 5, type: SetType.warmup),
          const _S(60, 5),
          const _S(60, 5),
          const _S(60, 5, type: SetType.failure),
          const _S(40, 8, type: SetType.drop),
        ],
      ]))!;
      expect((s.action, s.fromKg, s.weightKg), (ProgressionAction.increase, 60, 62.5));
    });

    test('fewer than S working sets is incomplete: it holds, finishing the sets', () {
      final item = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 40);
      final s = _suggest(item, _legPress, _history(_legPress, [_sets(40, [12, 7])]))!;
      expect(s.action, ProgressionAction.incomplete);
      expect(s.reason, const ProgressionReason.incomplete(done: 2, target: 3, weightKg: 40));
      expect([s.weightKg, s.reps], [40, [12, 8, 8]]);
    });

    test('unilateral: the weaker side decides, and one side alone is half a set', () {
      final item = _item(_splitSquat, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 10);
      List<_S> pairs(List<(int, int)> reps) => [
            for (final (i, (l, r)) in reps.indexed) ...[
              _S(10, l, side: Side.left, n: i + 1),
              _S(10, r, side: Side.right, n: i + 1),
            ],
          ];
      final weaker = _suggest(item, _splitSquat, _history(_splitSquat, [pairs([(12, 10), (12, 10), (11, 10)])]))!;
      expect(weaker.action, ProgressionAction.addReps, reason: 'min(L, R) is 10, not the top');
      expect(weaker.reason, const ProgressionReason.addReps(from: [10, 10, 10], to: [11, 11, 11], weightKg: 10));
      final both = _suggest(item, _splitSquat, _history(_splitSquat, [pairs([(12, 12), (12, 12), (12, 12)])]))!;
      expect((both.action, both.weightKg), (ProgressionAction.increase, 12.5));
      final half = _suggest(item, _splitSquat, _history(_splitSquat, [
        [...pairs([(12, 12), (12, 12)]), const _S(10, 12, side: Side.left, n: 3)],
      ]))!;
      expect(half.action, ProgressionAction.incomplete);
    });

    test("an imported workout's second card of the exercise counts as more sets", () {
      final item = _item(_bench, rule: ProgressionRule.linear);
      final s = _suggest(item, _bench, _history(_bench, [
        [const _S(60, 5, n: 1), const _S(60, 5, n: 2), const _S(60, 5, n: 1, occurrence: 1)],
      ]))!;
      expect(s.action, ProgressionAction.increase);
      expect(s.basis.single.groups.map((g) => g.setNumber), [1, 2, 3]);
    });

    test('no working sets anywhere is no history: it starts', () {
      final item = _item(_bench, rule: ProgressionRule.linear, kg: 40);
      final s = _suggest(item, _bench, _history(_bench, [
        [const _S(20, 10, type: SetType.warmup)],
      ]))!;
      expect(s.action, ProgressionAction.start);
    });
  });

  group('no history', () {
    test('a Beginner calibrates at the routine weight; others pick a weight for the reps its rows show (F231)', () {
      final item = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 40);
      final b = _suggest(item, _legPress, const [], level: ExperienceLevel.beginner)!;
      expect([b.action, b.weightKg, b.reps, b.fromKg], [ProgressionAction.start, 40, [8, 8, 8], null]);
      expect(b.reason, const ProgressionReason.calibrating(startKg: 40, reps: 8, repsMax: 12));
      expect(b.stepKg, 5);
      final i = _suggest(item.copyWith(targetWeight: 0), _legPress, const [])!;
      expect((i.action, i.weightKg), (ProgressionAction.start, 0));
      expect(i.reason, const ProgressionReason.firstTime(reps: 8, repsMax: 12, weighted: true));
      expect(i.deltaKg, 0);
    });

    test('calibration needs the simple scale and a weight to find', () {
      final item = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 40);
      final rpe = _suggest(item, _legPress, const [],
          settings: const ProgressionSettings(
              level: ExperienceLevel.beginner, autoApply: true, effortScale: EffortScale.rpe))!;
      expect(rpe.reason, const ProgressionReason.firstTime(reps: 8, repsMax: 12, weighted: true));
      final noAuto = _suggest(item, _legPress, const [],
          settings: const ProgressionSettings(level: ExperienceLevel.beginner, effortScale: EffortScale.simple))!;
      expect(noAuto.reason, isA<FirstTimeReason>());
      final pushUps = _suggest(_item(_inclinePushUp, rule: ProgressionRule.doubleProgression, reps: 6, max: 15),
          _inclinePushUp, const [], level: ExperienceLevel.beginner)!;
      expect(pushUps.reason, const ProgressionReason.firstTime(reps: 6, repsMax: 15, weighted: false));
      expect(pushUps.stepKg, isNull);
    });

    test("a Beginner on an item with no weight yet calibrates from the equipment's start weight", () {
      // I1's bench press installs with no start weight (prefill comes from
      // history), as does an item made at Intermediate.
      final bench = _item(_bench, rule: ProgressionRule.doubleProgression, sets: 4, reps: 6, max: 10);
      final b = _suggest(bench, _bench, const [], level: ExperienceLevel.beginner)!;
      expect([b.action, b.weightKg, b.reps], [ProgressionAction.start, 20, [6, 6, 6, 6]]);
      expect(b.reason, const ProgressionReason.calibrating(startKg: 20, reps: 6, repsMax: 10));
      final press = _suggest(_item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, max: 12),
          _legPress, const [], level: ExperienceLevel.beginner)!;
      expect(press.reason, const ProgressionReason.calibrating(startKg: 10, reps: 8, repsMax: 12));
      final lb = _suggest(bench, _bench, const [], level: ExperienceLevel.beginner, unit: WeightUnit.lb)!;
      expect(_in(lb, WeightUnit.lb), closeTo(45, 1e-6), reason: 'the 45 lb bar');
      // An Intermediate picks their own: the hint, at 0.
      final i = _suggest(bench, _bench, const [])!;
      expect((i.weightKg, i.reason), (0, const ProgressionReason.firstTime(reps: 6, repsMax: 10, weighted: true)));
    });

    test("the first workout after calibrating holds at its last set's weight", () {
      final item = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 40);
      final found = [const _S(40, 12, effort: Effort.easy), const _S(45, 12), const _S(45, 10, effort: Effort.hard)];
      final b = _suggest(item, _legPress, _history(_legPress, [found]), level: ExperienceLevel.beginner)!;
      expect([b.action, b.fromKg, b.weightKg, b.reps], [ProgressionAction.hold, 45, 45, [8, 8, 8]]);
      expect(b.reason, const ProgressionReason.calibrated(weightKg: 45));
      // Not for an Intermediate, nor once there is a second workout.
      final i = _suggest(item, _legPress, _history(_legPress, [found]))!;
      expect((i.fromKg, i.action), (40, ProgressionAction.addReps));
      final later = _suggest(item, _legPress, _history(_legPress, [found, _sets(40, [12, 12, 12])]),
          level: ExperienceLevel.beginner)!;
      expect(later.reason, isNot(isA<CalibratedReason>()));
      // One weight all through is an ordinary workout.
      final even = _suggest(item, _legPress, _history(_legPress, [_sets(40, [12, 12, 12])]),
          level: ExperienceLevel.beginner)!;
      expect((even.action, even.weightKg), (ProgressionAction.increase, 45));
    });

    test('a last calibration set hard and short of the reps starts next time a step lighter (F238)', () {
      final item = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 40);
      final found = [
        const _S(40, 8, effort: Effort.easy),
        const _S(45, 8, effort: Effort.easy),
        const _S(50, 6, effort: Effort.hard),
      ];
      final b = _suggest(item, _legPress, _history(_legPress, [found]), level: ExperienceLevel.beginner)!;
      expect([b.action, b.fromKg, b.weightKg, b.reps], [ProgressionAction.deload, 50, 45, [8, 8, 8]]);
      expect(b.reason, const ProgressionReason.calibrated(weightKg: 45, fromKg: 50, reps: 6, targetReps: 8));
      expect(b.deltaKg, -5, reason: 'the chip says "↓ 5 kg", not "Same weight" beside the 50 last time');
      // Calibration's own floor: a step at the 10 kg start goes to 5, as in
      // the workout (SessionPlanner.calibrate).
      final low = _suggest(item, _legPress,
          _history(_legPress, [[const _S(15, 8, effort: Effort.good), const _S(10, 5, effort: Effort.hard)]]),
          level: ExperienceLevel.beginner)!;
      expect(low.weightKg, 5);
      // In lb: a 10 lb step.
      final lb = _suggest(item, _legPress, _history(_legPress, [found]),
          level: ExperienceLevel.beginner, unit: WeightUnit.lb)!;
      expect(lb.weightKg, lessThan(50));
      expect(ProgressionService.calibratedStart(50,
              effort: Effort.hard,
              reps: 8,
              item: item,
              exercise: _legPress,
              settings: ProgressionSettings.preset(ExperienceLevel.beginner)),
          50, reason: 'Hard at the reps holds');
    });
  });

  group('linear', () {
    test('a hit adds a step: +2.5 upper body, +5 lower body, and a deadlift is lower body', () {
      ProgressionSuggestion hit(Exercise e, double kg) =>
          _suggest(_item(e, rule: ProgressionRule.linear), e, _history(e, [_sets(kg, [5, 5, 5])]))!;
      final bench = hit(_bench, 60);
      expect([bench.action, bench.weightKg, bench.reps], [ProgressionAction.increase, 62.5, [5, 5, 5]]);
      expect(bench.reason, const ProgressionReason.hitTarget(reps: [5, 5, 5], fromKg: 60, toKg: 62.5));
      expect((bench.stepKg, bench.capKg, bench.deltaKg, bench.raisesWeight), (2.5, 2.5, 2.5, true));
      expect(hit(_squat, 60).weightKg, 65);
      expect(hit(_deadlift, 100).weightKg, 105);
      expect(hit(_ezCurl, 20).weightKg, 22.5);
    });

    test('never more than one step, however easy it was', () {
      final s = _suggest(_item(_bench, rule: ProgressionRule.linear), _bench,
          _history(_bench, [_sets(100, [5, 5, 5], rpe: 6)]))!;
      expect(s.weightKg, 102.5);
    });

    test('a Hard hit holds once, then increases; at a new weight it holds once again', () {
      final item = _item(_bench, rule: ProgressionRule.linear);
      final hard = _sets(60, [5, 5, 5], effort: Effort.hard);
      final first = _suggest(item, _bench, _history(_bench, [hard]), level: ExperienceLevel.beginner)!;
      expect((first.action, first.weightKg), (ProgressionAction.hold, 60));
      expect(first.reason, const ProgressionReason.hardHold(weightKg: 60));
      final second = _suggest(item, _bench, _history(_bench, [hard, hard]), level: ExperienceLevel.beginner)!;
      expect((second.action, second.weightKg), (ProgressionAction.increase, 62.5));
      final heavier = _suggest(item, _bench,
          _history(_bench, [_sets(62.5, [5, 5, 5], effort: Effort.hard), hard]),
          level: ExperienceLevel.beginner)!;
      expect((heavier.action, heavier.weightKg), (ProgressionAction.hold, 62.5));
      // In RPE, Hard is 9.5 and up.
      final rpe95 = _suggest(item, _bench, _history(_bench, [_sets(60, [5, 5, 5], rpe: 9.5)]))!;
      expect(rpe95.action, ProgressionAction.hold);
      final rpe9 = _suggest(item, _bench, _history(_bench, [_sets(60, [5, 5, 5], rpe: 9)]))!;
      expect(rpe9.action, ProgressionAction.increase);
    });

    test('1–2 misses hold; 3 in a row deload to 90%, at least a step; a short workout is neutral', () {
      final item = _item(_squat, rule: ProgressionRule.linear);
      final miss = _sets(100, [5, 5, 3]);
      final two = _suggest(item, _squat, _history(_squat, [miss, miss, _sets(100, [5, 5, 5])]))!;
      expect((two.action, two.weightKg), (ProgressionAction.hold, 100));
      expect(two.reason, const ProgressionReason.missed(misses: 2, weightKg: 100));
      final three = _suggest(item, _squat, _history(_squat, [miss, miss, _sets(100, [4, 4, 4])]))!;
      expect([three.action, three.weightKg, three.reps], [ProgressionAction.deload, 90, [5, 5, 5]]);
      expect(three.reason, const ProgressionReason.deload(misses: 3, fromKg: 100, toKg: 90));
      final throughShort = _suggest(item, _squat, _history(_squat, [miss, _sets(100, [5, 5]), miss, miss]))!;
      expect(throughShort.action, ProgressionAction.deload, reason: 'the short workout is skipped');
      // At least a step: 90% of 40 is 36, which rounds down to 35.
      final light = _suggest(_item(_bench, rule: ProgressionRule.linear), _bench,
          _history(_bench, [for (var i = 0; i < 3; i++) _sets(40, [5, 4, 4])]))!;
      expect(light.weightKg, 35);
    });

    test('a deload is floored at the empty bar, and the misses before it never deload again', () {
      final bench = _item(_bench, rule: ProgressionRule.linear);
      final floored = _suggest(bench, _bench, _history(_bench, [for (var i = 0; i < 3; i++) _sets(20, [5, 4, 3])]))!;
      expect((floored.action, floored.weightKg), (ProgressionAction.hold, 20));
      expect((floored.reason as DeloadReason).floored, isTrue);
      final near = _suggest(bench, _bench, _history(_bench, [for (var i = 0; i < 3; i++) _sets(22.5, [5, 4, 3])]))!;
      expect((near.action, near.weightKg), (ProgressionAction.deload, 20));
      final squat = _item(_squat, rule: ProgressionRule.linear);
      final miss = _sets(100, [5, 5, 3]);
      final after = _suggest(squat, _squat, _history(_squat, [_sets(90, [5, 5, 4]), miss, miss, miss]))!;
      expect((after.action, after.weightKg), (ProgressionAction.hold, 90));
      expect(after.reason, const ProgressionReason.missed(misses: 1, weightKg: 90));
    });
  });

  group('double', () {
    final legPress = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 40);

    test('in the range a rep a set, capped at the top; the top adds a step and resets to r', () {
      final up = _suggest(legPress, _legPress, _history(_legPress, [_sets(40, [10, 9, 8])]))!;
      expect([up.action, up.weightKg, up.reps], [ProgressionAction.addReps, 40, [11, 10, 9]]);
      expect(up.reason, const ProgressionReason.addReps(from: [10, 9, 8], to: [11, 10, 9], weightKg: 40));
      expect(_suggest(legPress, _legPress, _history(_legPress, [_sets(40, [12, 12, 11])]))!.reps, [12, 12, 12]);
      final top = _suggest(legPress, _legPress, _history(_legPress, [_sets(40, [12, 12, 12])]))!;
      expect([top.action, top.weightKg, top.reps], [ProgressionAction.increase, 45, [8, 8, 8]]);
      expect(top.reason, const ProgressionReason.topOfRange(reps: 12, fromKg: 40, toKg: 45));
      final halfPins = _suggest(legPress, _legPress, _history(_legPress, [_sets(40, [12, 12, 12])]),
          steps: const StepPrefs(machineKg: 2.5))!;
      expect(halfPins.weightKg, 42.5);
    });

    test('without a range the top is r + 2', () {
      final fixed = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, kg: 40);
      expect(_suggest(fixed, _legPress, _history(_legPress, [_sets(40, [9, 9, 9])]))!.reps, [10, 10, 10]);
      expect(_suggest(fixed, _legPress, _history(_legPress, [_sets(40, [10, 10, 10])]))!.weightKg, 45);
    });

    test('below the bottom: hold for 1–2 misses, then a step off, floored at the start weight', () {
      final miss = _sets(40, [7, 7, 6]);
      final one = _suggest(legPress, _legPress, _history(_legPress, [miss]))!;
      expect([one.action, one.weightKg, one.reps], [ProgressionAction.hold, 40, [8, 8, 8]]);
      expect(one.reason, const ProgressionReason.missed(misses: 1, weightKg: 40));
      final three = _suggest(legPress, _legPress, _history(_legPress, [miss, miss, miss]))!;
      expect((three.action, three.weightKg), (ProgressionAction.deload, 35));
      expect(three.reason, const ProgressionReason.deload(misses: 3, fromKg: 40, toKg: 35));
      final atStart = _suggest(legPress, _legPress,
          _history(_legPress, [for (var i = 0; i < 3; i++) _sets(10, [7, 7, 6])]))!;
      expect((atStart.action, atStart.weightKg), (ProgressionAction.hold, 10));
    });

    test("after a one-step deload, the misses before it don't deload again (60 to 55 on a stack)", () {
      final heavy = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 60);
      final at60 = _sets(60, [7, 7, 6]);
      final deload = _suggest(heavy, _legPress, _history(_legPress, [at60, at60, at60]),
          level: ExperienceLevel.beginner)!;
      expect((deload.action, deload.weightKg), (ProgressionAction.deload, 55));
      final once = _suggest(heavy, _legPress, _history(_legPress, [_sets(55, [7, 7, 6]), at60, at60, at60]),
          level: ExperienceLevel.beginner)!;
      expect((once.action, once.weightKg), (ProgressionAction.hold, 55));
      expect(once.reason, const ProgressionReason.missed(misses: 1, weightKg: 55));
      // Dumbbells from 27.5 kg: 2.5 kg is under a tenth too.
      final curl = _item(_curl, rule: ProgressionRule.doubleProgression, reps: 8, max: 12);
      final at30 = _sets(30, [7, 7, 6]);
      final after = _suggest(curl, _curl, _history(_curl, [_sets(27.5, [7, 7, 6]), _sets(27.5, [7, 6, 6]), at30, at30, at30]))!;
      expect(after.reason, const ProgressionReason.missed(misses: 2, weightKg: 27.5));
      // A heavier miss less than the deload above still counts; on half
      // pins 2.5 kg down is that deload, so it doesn't.
      final between = [_sets(57.5, [7, 7, 6]), _sets(57.5, [7, 7, 6]), at60];
      final whole = _suggest(heavy, _legPress, _history(_legPress, between))!;
      expect(whole.reason, const ProgressionReason.deload(misses: 3, fromKg: 57.5, toKg: 55));
      final halfPins = _suggest(heavy, _legPress, _history(_legPress, between), steps: const StepPrefs(machineKg: 2.5))!;
      expect(halfPins.reason, const ProgressionReason.missed(misses: 2, weightKg: 57.5));
    });

    test('Intermediate and Advanced: RPE ≤ target (or 9) + 0.5 to add weight', () {
      final bench = _item(_bench, rule: ProgressionRule.doubleProgression, reps: 8, max: 12, kg: 60);
      ProgressionSuggestion at(double? rpe, {RoutineExercise? item, ExperienceLevel? level}) => _suggest(
          item ?? bench, _bench, _history(_bench, [_sets(60, [12, 12, 12], rpe: rpe)]),
          level: level ?? ExperienceLevel.intermediate)!;
      expect(at(9.5).weightKg, 62.5);
      expect(at(null).weightKg, 62.5, reason: 'not rated passes');
      final tooHard = at(10);
      expect([tooHard.action, tooHard.weightKg, tooHard.reps], [ProgressionAction.hold, 60, [12, 12, 12]]);
      expect(tooHard.reason, const ProgressionReason.tooHard(rpe: 10, limit: 9.5, weightKg: 60));
      final target8 = at(9, item: bench.copyWith(targetRpe: () => 8), level: ExperienceLevel.advanced);
      expect(target8.reason, const ProgressionReason.tooHard(rpe: 9, limit: 8.5, weightKg: 60));
      expect(at(8.5, item: bench.copyWith(targetRpe: () => 8)).weightKg, 62.5);
      // Rated Easy / Good / Hard instead: the one-workout Hard hold.
      final hard = _sets(60, [12, 12, 12], effort: Effort.hard);
      expect(_suggest(bench, _bench, _history(_bench, [hard]))!.reason,
          const ProgressionReason.hardHold(weightKg: 60));
      expect(_suggest(bench, _bench, _history(_bench, [hard, hard]))!.weightKg, 62.5);
    });

    test('six workouts rated Hard at the top of the range still increase by workout 3 for a Beginner', () {
      var weight = 40.0;
      final done = <List<_S>>[]; // oldest first
      final used = <double>[];
      for (var i = 0; i < 6; i++) {
        used.add(weight);
        done.add(_sets(weight, [12, 12, 12], effort: Effort.hard));
        final s = _suggest(legPress, _legPress, _history(_legPress, done.reversed.toList(), every: 2),
            level: ExperienceLevel.beginner)!;
        weight = s.weightKg;
      }
      expect(used, [40, 40, 45, 45, 50, 50]);
      expect(weight, 55);
    });
  });

  group('rpe', () {
    final bench = _item(_bench, rule: ProgressionRule.rpe, reps: 5, rpe: 8);
    ProgressionSuggestion top(double kg, double rpe, {RoutineExercise? item, Exercise e = _bench, List<int>? reps}) =>
        _suggest(item ?? bench, e, _history(e, [_sets(kg, reps ?? [5, 5, 5], rpe: rpe)]))!;

    test('≤ T − 1 gives +2 steps within the 5% cap', () {
      final s = top(100, 7);
      expect((s.action, s.weightKg, s.capKg), (ProgressionAction.increase, 105, 5));
      expect(s.reason, const ProgressionReason.effort(topRpe: 7, targetRpe: 8, steps: 2, fromKg: 100, toKg: 105));
      // 5% of 60 is 3, a step to the nearest: one step, so +2 steps becomes +2.5.
      final capped = top(60, 6);
      expect((capped.weightKg, capped.capKg), (62.5, 2.5));
      expect((capped.reason as EffortReason).steps, 2);
      final squat = top(200, 6, item: _item(_squat, rule: ProgressionRule.rpe, reps: 5, rpe: 8), e: _squat);
      expect(squat.weightKg, 210, reason: '2 × 5 kg, within 5% (10 kg)');
    });

    test('≤ T + 0.5 gives a step; below 10 holds; 10, or a set short of the reps, takes a step off', () {
      expect(top(100, 8).weightKg, 102.5);
      expect(top(100, 8.5).weightKg, 102.5);
      final hold = top(100, 9.5);
      expect([hold.action, hold.weightKg, hold.reps], [ProgressionAction.hold, 100, [5, 5, 5]]);
      final ten = top(100, 10);
      expect((ten.action, ten.weightKg), (ProgressionAction.deload, 97.5));
      expect((ten.reason as EffortReason).steps, -1);
      final short = top(100, 7, reps: [5, 5, 4]);
      expect(((short.reason as EffortReason).topRpe, short.weightKg), (10, 97.5));
      // The target defaults to 8.
      expect(top(100, 7, item: bench.copyWith(targetRpe: () => null)).weightKg, 105);
      expect(top(100, 8.5, item: bench.copyWith(targetRpe: () => 9)).weightKg, 102.5);
      expect(top(100, 8, item: bench.copyWith(targetRpe: () => 9)).weightKg, 105);
    });

    test('the hardest of the top sets decides; reps stay in the range', () {
      final ranged = _item(_bench, rule: ProgressionRule.rpe, reps: 3, max: 5, rpe: 8);
      final s = _suggest(ranged, _bench, _history(_bench, [
        [const _S(100, 5, rpe: 7), const _S(100, 4, rpe: 9), const _S(100, 3)],
      ]))!;
      expect([s.action, s.weightKg, s.reps], [ProgressionAction.hold, 100, [5, 4, 3]]);
      expect((s.reason as EffortReason).topRpe, 9);
    });

    test('with no RPE logged it falls back to double', () {
      final ranged = _item(_bench, rule: ProgressionRule.rpe, reps: 3, max: 5, rpe: 8);
      final s = _suggest(ranged, _bench, _history(_bench, [_sets(100, [5, 5, 5])]))!;
      expect([s.rule, s.applied, s.action, s.weightKg, s.reps],
          [ProgressionRule.rpe, ProgressionRule.doubleProgression, ProgressionAction.increase, 102.5, [3, 3, 3]]);
      final inRange = _suggest(ranged, _bench, _history(_bench, [_sets(100, [4, 4, 3])]))!;
      expect([inRange.action, inRange.reps], [ProgressionAction.addReps, [5, 5, 4]]);
    });
  });

  // C5: Pro's top_set rule (roadmap §5.1's periodized blocks). Set 1 is the
  // top set and moves by itself; the back-off sets after it follow at their
  // share of it. As RPE (what it did before) the back-offs set the weight.
  group('top_set', () {
    final bench = _item(_bench, rule: ProgressionRule.topSet, sets: 4, reps: 5, max: 8, rpe: 8);
    // A top set of [top] kg × [reps] at [rpe], then back-off sets of [back]
    // kg × 8, hard as back-offs get (RPE 9.5).
    List<_S> day(double top, double back, {double? rpe = 7, int reps = 5, Effort? effort}) => [
          _S(top, reps, rpe: rpe, effort: effort),
          for (var i = 0; i < 3; i++) _S(back, 8, rpe: rpe == null ? null : 9.5),
        ];
    ProgressionSuggestion after(List<List<_S>> days, {RoutineExercise? item}) =>
        _suggest(item ?? bench, _bench, _history(_bench, days))!;

    test('the top set alone decides, by its RPE: hard back-off sets hold nothing back', () {
      final s = after([day(100, 90)]);
      expect([s.rule, s.applied, s.action, s.weightKg, s.backOffKg, s.reps],
          [ProgressionRule.topSet, ProgressionRule.topSet, ProgressionAction.increase, 105, 95, [5, 8, 8, 8]]);
      expect(s.reason, const ProgressionReason.topSet(
          reason: ProgressionReason.effort(topRpe: 7, targetRpe: 8, steps: 2, fromKg: 100, toKg: 105), backOffKg: 95));
      expect([for (var k = 1; k <= 4; k++) s.weightOfSet(k)], [105, 95, 95, 95]);
      final asRpe = after([day(100, 90)], item: bench.copyWith(progression: () => ProgressionRule.rpe));
      expect([asRpe.weightKg, asRpe.backOffKg], [90, null], reason: "RPE's weight is the S-th heaviest set: a back-off's");

      expect(after([day(100, 90, rpe: 8)]).weightKg, 102.5);
      final hold = after([day(100, 90, rpe: 9)]);
      expect([hold.action, hold.weightKg, hold.backOffKg], [ProgressionAction.hold, 100, 90]);
      final short = after([day(100, 90, reps: 4)]);
      expect([short.action, short.weightKg], [ProgressionAction.deload, 97.5], reason: 'short of its reps: as RPE 10');
    });

    test('no RPE on the top set: by its reps, up the range, then a step', () {
      final inRange = after([day(100, 90, rpe: null, reps: 6)]);
      expect([inRange.applied, inRange.action, inRange.weightKg, inRange.reps],
          [ProgressionRule.doubleProgression, ProgressionAction.addReps, 100, [7, 8, 8, 8]]);
      final top = after([day(100, 90, rpe: null, reps: 8)]);
      expect([top.action, top.weightKg, top.backOffKg, top.reps], [ProgressionAction.increase, 102.5, 92.5, [5, 8, 8, 8]]);
      expect((top.reason as TopSetReason).reason, isA<TopOfRangeReason>());
    });

    test('the back-off sets keep the share they had, to 2.5%; 90% when they were no lighter, or the first time', () {
      expect([after([day(100, 80)]).weightKg, after([day(100, 80)]).backOffKg], [105, 85]);
      final straight = after([day(100, 100)]);
      expect([straight.weightKg, straight.backOffKg], [105, 95], reason: 'set 1 is the top set of equals');
      final first = _suggest(bench.copyWith(targetWeight: 100), _bench, const [])!;
      expect([first.action, first.weightKg, first.backOffKg], [ProgressionAction.start, 100, 90]);
      final short = after([[const _S(100, 5, rpe: 7), const _S(90, 8)]]);
      expect([short.action, short.weightKg, short.backOffKg], [ProgressionAction.incomplete, 100, 90],
          reason: 'fewer sets than planned: held, the back-offs still lighter');
    });

    test('one set, reps mode or assisted work: every set at one weight', () {
      final one = _suggest(_item(_bench, rule: ProgressionRule.topSet, sets: 1, reps: 5, rpe: 8), _bench,
          _history(_bench, [[const _S(100, 5, rpe: 7)]]))!;
      expect([one.weightKg, one.backOffKg], [105, null]);
      final pushUps = _suggest(_item(_pushUps, rule: ProgressionRule.topSet, sets: 3, reps: 10), _pushUps,
          _history(_pushUps, [_sets(0, [10, 10, 10])]))!;
      expect(pushUps.backOffKg, isNull);
    });
  });

  group('breaks', () {
    final item = _item(_bench, rule: ProgressionRule.linear);
    ProgressionSuggestion after(int days, ExperienceLevel level) =>
        _suggest(item, _bench, _history(_bench, [_sets(100, [5, 5, 5])], lastDaysAgo: days), level: level)!;

    test('21 days or more eases in at 90%, 42 at 80%, for Beginners and Intermediates', () {
      for (final level in [ExperienceLevel.beginner, ExperienceLevel.intermediate]) {
        final three = after(21, level);
        expect([three.action, three.weightKg, three.reps, three.breakDays],
            [ProgressionAction.returnFromBreak, 90, [5, 5, 5], 21]);
        expect(three.reason, const ProgressionReason.longBreak(days: 21, factor: 0.9, fromKg: 100, toKg: 90));
        expect((three.reason as LongBreakReason).weeks, 3);
        final six = after(42, level);
        expect((six.weightKg, (six.reason as LongBreakReason).factor), (80, 0.8));
        final twenty = after(20, level);
        expect((twenty.action, twenty.weightKg, twenty.breakDays), (ProgressionAction.increase, 102.5, null));
      }
    });

    test('Advanced gets the note only; the rule still applies', () {
      final s = after(30, ExperienceLevel.advanced);
      expect((s.action, s.weightKg, s.breakDays), (ProgressionAction.increase, 102.5, 30));
      expect(s.reason, isA<HitTargetReason>());
    });

    test('never below the start weight; bodyweight work holds its reps', () {
      final light = _suggest(item, _bench, _history(_bench, [_sets(20, [5, 5, 5])], lastDaysAgo: 50))!;
      expect(light.weightKg, 20);
      final pushUps = _item(_inclinePushUp, rule: ProgressionRule.doubleProgression, reps: 6, max: 15);
      final s = _suggest(pushUps, _inclinePushUp,
          _history(_inclinePushUp, [_sets(0, [12, 12, 12])], lastDaysAgo: 25))!;
      expect([s.action, s.weightKg, s.reps, s.breakDays], [ProgressionAction.returnFromBreak, 0, [6, 6, 6], 25]);
    });
  });

  group('reps mode', () {
    final incline = _item(_inclinePushUp, rule: ProgressionRule.doubleProgression, reps: 6, max: 15);

    test('a rep more on the set with the fewest, up to the top', () {
      final s = _suggest(incline, _inclinePushUp, _history(_inclinePushUp, [_sets(0, [10, 9, 9])]))!;
      expect([s.action, s.weightKg, s.reps, s.stepKg], [ProgressionAction.addReps, 0, [10, 10, 9], null]);
      expect(s.reason, const ProgressionReason.moreReps(from: [10, 9, 9], to: [10, 10, 9]));
    });

    test('then a set more, up to 4, then the harder version', () {
      final set = _suggest(incline, _inclinePushUp, _history(_inclinePushUp, [_sets(0, [15, 15, 15])]))!;
      expect([set.action, set.reps], [ProgressionAction.addSet, [15, 15, 15, 6]]);
      expect(set.reason, const ProgressionReason.addSet(sets: 4, reps: 15));
      final four = incline.copyWith(targetSets: 4);
      final harder = _suggest(four, _inclinePushUp, _history(_inclinePushUp, [_sets(0, [15, 15, 15, 15])]))!;
      expect([harder.action, harder.reps], [ProgressionAction.harderVariant, [15, 15, 15, 15]]);
      expect(harder.reason, const ProgressionReason.harderVariant(exerciseId: 'fedb-Pushups', reps: 15));
      final crunches = _item(_crunches, rule: ProgressionRule.doubleProgression, sets: 4, reps: 10, max: 20);
      final maxed = _suggest(crunches, _crunches, _history(_crunches, [_sets(0, [20, 20, 20, 20])]))!;
      expect((maxed.action, maxed.reason), (ProgressionAction.hold, const ProgressionReason.maxedOut(sets: 4, reps: 20)));
    });

    test('the set the ladder adds is done in the workout, so the next workout builds on it', () {
      // The routine still says 3 sets: its count needn't be raised at the finish.
      ProgressionSuggestion after(List<int> reps) =>
          _suggest(incline, _inclinePushUp, _history(_inclinePushUp, [_sets(0, reps)]),
              level: ExperienceLevel.beginner)!;
      final fourth = after([15, 15, 15, 6]);
      expect([fourth.action, fourth.reps], [ProgressionAction.addReps, [15, 15, 15, 7]]);
      expect(fourth.reason, const ProgressionReason.moreReps(from: [15, 15, 15, 6], to: [15, 15, 15, 7]));
      final four = after([15, 15, 15, 15]);
      expect([four.action, four.reps], [ProgressionAction.harderVariant, [15, 15, 15, 15]]);
      expect(four.reason, const ProgressionReason.harderVariant(exerciseId: 'fedb-Pushups', reps: 15));
      // Five sets done: the ladder stops at 4; three done again: a set more again.
      expect(after([15, 15, 15, 15, 9]).action, ProgressionAction.harderVariant);
      expect(after([15, 15, 15]).reason, const ProgressionReason.addSet(sets: 4, reps: 15));
      // A routine of 5 sets keeps its 5.
      final five = _suggest(incline.copyWith(targetSets: 5), _inclinePushUp,
          _history(_inclinePushUp, [_sets(0, [15, 15, 15, 15, 14])]))!;
      expect(five.reps, [15, 15, 15, 15, 15]);
    });

    test('every harder version it offers, and every swap and cue, is in the asset or the seed list', () {
      final library = {
        for (final e in [...bundledLibrary.exercises, ...seedExercises]) e.id: e,
      };
      for (final MapEntry(key: from, value: to) in StarterPrograms.harderVariant.entries) {
        final exercise = library[from]!;
        final item = _item(exercise, rule: ProgressionRule.doubleProgression, sets: 4, reps: 6, max: 15);
        final s = _suggest(item, exercise, _history(exercise, [_sets(0, [15, 15, 15, 15])]))!;
        expect(s.reason, ProgressionReason.harderVariant(exerciseId: to, reps: 15), reason: from);
        expect(library[to]?.isBodyweight, isTrue, reason: '$to is in the library, in reps mode too');
      }
      final ids = {...SwapGroups.ids, ...FormCues.byExercise.keys};
      expect(ids.where((id) => !library.containsKey(id)), isEmpty);
    });

    test('a fixed count climbs to 20, under any rule', () {
      final pushUps = _item(_pushUps, rule: ProgressionRule.linear, reps: 10);
      expect(_suggest(pushUps, _pushUps, _history(_pushUps, [_sets(0, [20, 20, 19])]))!.reps, [20, 20, 20]);
      final set = _suggest(pushUps, _pushUps, _history(_pushUps, [_sets(0, [20, 20, 20])]))!;
      expect(set.reason, const ProgressionReason.addSet(sets: 4, reps: 20));
    });

    test('weighted work without an equipment step moves by the fine step', () {
      final lunge = _item(_lunge, rule: ProgressionRule.doubleProgression, sets: 2, reps: 8, max: 12);
      final bodyweight = _suggest(lunge, _lunge, _history(_lunge, [_sets(0, [12, 12])]))!;
      expect(bodyweight.action, ProgressionAction.addSet, reason: 'no weight: reps mode');
      final loaded = _suggest(lunge, _lunge, _history(_lunge, [_sets(20, [12, 12])]))!;
      expect((loaded.action, loaded.weightKg, loaded.stepKg), (ProgressionAction.increase, 22.5, 2.5));
    });
  });

  group('units and steps', () {
    test('lb: steps and rounding in pounds, stored in kg', () {
      const lb = WeightUnit.lb;
      ProgressionSuggestion hit(Exercise e, double pounds, {ProgressionRule rule = ProgressionRule.linear, int reps = 5}) =>
          _suggest(_item(e, rule: rule, reps: reps), e, _history(e, [_sets(lb.toKg(pounds), [reps, reps, reps])]),
              unit: lb)!;
      expect(_in(hit(_bench, 135), lb), closeTo(140, 1e-6));
      expect(_in(hit(_squat, 225), lb), closeTo(235, 1e-6));
      expect(_in(hit(_curl, 30, rule: ProgressionRule.linear, reps: 12), lb), closeTo(35, 1e-6));
      expect(_in(hit(_legPress, 100, rule: ProgressionRule.linear, reps: 12), lb), closeTo(110, 1e-6));
      expect(hit(_bench, 135).stepKg, closeTo(lb.toKg(5), 1e-9));
      // Logged in kg: 60 kg is 132.3 lb, so the next is a loadable 135.
      final fromKg = _suggest(_item(_bench, rule: ProgressionRule.linear), _bench,
          _history(_bench, [_sets(60, [5, 5, 5])]), unit: lb)!;
      expect(_in(fromKg, lb), closeTo(135, 1e-6));
      // A deload rounds down to 5 lb and stops at the 45 lb bar.
      final miss = _sets(lb.toKg(225), [5, 5, 3]);
      final deload = _suggest(_item(_squat, rule: ProgressionRule.linear), _squat,
          _history(_squat, [miss, miss, miss]), unit: lb)!;
      expect(_in(deload, lb), closeTo(200, 1e-6));
      final bar = _sets(lb.toKg(45), [5, 4, 3]);
      final floored = _suggest(_item(_bench, rule: ProgressionRule.linear), _bench,
          _history(_bench, [bar, bar, bar]), unit: lb)!;
      expect(_in(floored, lb), closeTo(45, 1e-6));
    });

    test('the dumbbell 2.0 preference: 2 kg racks; off-rack weights land on the rack', () {
      final curl = _item(_curl, rule: ProgressionRule.doubleProgression, reps: 8, max: 12);
      ProgressionSuggestion top(double kg, StepPrefs steps, {WeightUnit unit = WeightUnit.kg}) =>
          _suggest(curl, _curl, _history(_curl, [_sets(kg, [12, 12, 12])]), steps: steps, unit: unit)!;
      const two = StepPrefs(dumbbellKg: 2.0);
      expect(top(10, two).weightKg, 12);
      expect(top(10, const StepPrefs()).weightKg, 12.5);
      expect(top(8, two).weightKg, 10);
      expect(top(8, const StepPrefs()).weightKg, 10, reason: '8 + 2.5 is between racks: 10');
      expect(_in(top(WeightUnit.lb.toKg(20), two, unit: WeightUnit.lb), WeightUnit.lb), closeTo(25, 1e-6),
          reason: 'in lb a dumbbell is 5 lb whatever the kg preference');
    });

    test("on a 2 kg rack the floor is the rack's weight under the start: 4 kg, not 5", () {
      final curl = _item(_curl, rule: ProgressionRule.doubleProgression, reps: 8, max: 12);
      const two = StepPrefs(dumbbellKg: 2.0);
      final miss = _sets(6, [7, 7, 6]);
      final deload = _suggest(curl, _curl, _history(_curl, [miss, miss, miss]), steps: two)!;
      expect((deload.action, deload.weightKg), (ProgressionAction.deload, 4));
      final back = _suggest(curl, _curl, _history(_curl, [_sets(6, [12, 12, 12])], lastDaysAgo: 30), steps: two)!;
      expect((back.action, back.weightKg), (ProgressionAction.returnFromBreak, 4));
      final light = _suggest(curl, _curl, _history(_curl, [for (var i = 0; i < 3; i++) _sets(4, [7, 7, 6])]),
          steps: two)!;
      expect((light.action, light.weightKg), (ProgressionAction.hold, 4), reason: 'already under the start');
      final linear = _suggest(_item(_curl, rule: ProgressionRule.linear, reps: 8), _curl,
          _history(_curl, [for (var i = 0; i < 3; i++) _sets(8, [8, 8, 6])]), steps: two)!;
      expect(linear.weightKg, 6, reason: '90% of 8 on the rack, a step at least');
      // The default rack keeps the 5 kg start.
      final rack = _suggest(curl, _curl, _history(_curl, [for (var i = 0; i < 3; i++) _sets(7.5, [7, 7, 6])]))!;
      expect(rack.weightKg, 5);
    });

    test('never more than 10 kg / 20 lb, even with a bigger step of its own', () {
      const sled = Exercise(
          id: 'sled', name: 'Sled', muscleGroup: MuscleGroups.legs, equipmentType: 'Machine', weightStepKg: 15);
      final item = _item(sled, rule: ProgressionRule.linear);
      expect(_suggest(item, sled, _history(sled, [_sets(100, [5, 5, 5])]))!.weightKg, 110);
      final lb = _suggest(item, sled, _history(sled, [_sets(100, [5, 5, 5])]), unit: WeightUnit.lb)!;
      expect(WeightUnit.lb.fromKg(lb.weightKg) - WeightUnit.lb.fromKg(100), closeTo(20, 1e-6));
      // RPE: 2 steps of 7.5 at 300 is 15, inside 5% (15), but over 10 kg.
      const press = Exercise(
          id: 'press', name: 'Press', muscleGroup: MuscleGroups.legs, equipmentType: 'Machine', weightStepKg: 7.5);
      final rpe = _suggest(_item(press, rule: ProgressionRule.rpe, rpe: 8), press,
          _history(press, [_sets(300, [5, 5, 5], rpe: 6)]))!;
      expect((rpe.weightKg, rpe.capKg), (310, 10));
    });

    test('an own step moves exactly a step from where the weight is', () {
      const own = Exercise(
          id: 'own', name: 'Own', muscleGroup: MuscleGroups.chest, equipmentType: 'Machine', weightStepKg: 1);
      final item = _item(own, rule: ProgressionRule.linear);
      expect(_suggest(item, own, _history(own, [_sets(61, [5, 5, 5])]))!.weightKg, 62);
      final miss = _sets(61, [5, 5, 3]);
      expect(_suggest(item, own, _history(own, [miss, miss, miss]))!.weightKg, 54,
          reason: '90% of 61 is 54.9: seven 1 kg steps down');
      expect(TrainingLimits.stepFor(own, WeightUnit.kg), 1);
    });
  });

  group('missStreak', () {
    List<ProgressionSession> sessions(List<List<_S>> newestFirst) =>
        ProgressionService.sessionsFrom(_history(_squat, newestFirst));
    int streak(List<List<_S>> newestFirst) => ProgressionService.missStreak(sessions(newestFirst), sets: 3, reps: 5);
    final miss = _sets(100, [5, 5, 3]);
    final hit = _sets(100, [5, 5, 5]);

    test('counts misses back to a hit, skipping short workouts', () {
      expect(streak([hit]), 0);
      expect(streak([miss, miss, hit, miss]), 2);
      expect(streak([miss, _sets(100, [5]), miss, miss]), 3);
      expect(streak([]), 0);
    });

    test('a heavier miss counts, a lighter one or one a deload came down from ends it', () {
      expect(streak([miss, _sets(105, [5, 4, 4])]), 2, reason: 'heavier, within a deload');
      expect(streak([miss, _sets(95, [5, 4, 4])]), 1, reason: 'lighter');
      expect(streak([_sets(90, [5, 5, 3]), miss, miss, miss]), 1, reason: 'the misses before the deload');
    });
  });

  test('reasons are values: equal by type and numbers, lists included', () {
    const a = ProgressionReason.addReps(from: [10, 9], to: [11, 10], weightKg: 40);
    final b = AddRepsReason(from: [10, 9], to: [11, 10], weightKg: 40);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(const ProgressionReason.addReps(from: [10, 9], to: [11, 11], weightKg: 40)));
    expect(const ProgressionReason.hardHold(weightKg: 40), isNot(const ProgressionReason.calibrated(weightKg: 40)));
    expect(a.toString(), contains('AddRepsReason'));
  });

  test('the suggestion lists what it read, newest first, for the "Why?" sheet', () {
    final s = _suggest(_item(_bench, rule: ProgressionRule.linear), _bench,
        _history(_bench, [_sets(62.5, [5, 5, 5]), _sets(60, [5, 5, 5])]))!;
    expect(s.basis.map((b) => b.workingWeight(3)), [62.5, 60]);
    expect(s.basis.first.date, _now.subtract(const Duration(days: 3)).add(const Duration(minutes: 2)));
    expect(s.basis.first.groups.map((g) => g.reps), [5, 5, 5]);
  });

  test('ProgressionSettings.preset follows the level', () {
    final b = ProgressionSettings.preset(ExperienceLevel.beginner);
    expect((b.autoApply, b.effortScale, b.calibrates), (true, EffortScale.simple, true));
    final i = ProgressionSettings.preset(ExperienceLevel.intermediate);
    expect((i.autoApply, i.effortScale, i.calibrates), (false, EffortScale.rpe, false));
  });
}
