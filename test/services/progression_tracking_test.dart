// The merge of main into p5b: P5b's progression on P8's schema v6
// tracking (logging.md §2.6). Assisted work progresses by taking help off
// (manual-steps.md, "Merge: main into p8", for later chunks), holds, cardio
// and bodyweight work at bodyweight by reps and never by a weight step
// (`TrainingLimits.movesByWeight` / `stepFor`), bodyweight work with added
// weight by its own step or the fine step (levels doc §8.2, the merge's
// review fixes), and an item planned by time or by a set plan gets no
// suggestion.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/next_time_list.dart';
import 'package:workout_tracker/widgets/suggestion_chip.dart';

final _now = DateTime(2026, 10, 9, 18);

// A custom assisted pull-up on a machine's stack: 5 kg steps, 10 kg of help
// to start with (TrainingLimits).
const _assisted = Exercise(
  id: 'custom-assisted-pullup',
  name: 'Assisted Pull-Up',
  muscleGroup: 'Back',
  equipmentType: 'Machine',
  tracking: ExerciseTracking.assisted,
  isCustom: true,
);

// The library's one assisted row is filed under Band: no step of its own.
const _band = Exercise(
  id: 'fedb-Band_Assisted_Pull-Up',
  name: 'Band Assisted Pull-Up',
  muscleGroup: 'Back',
  equipmentType: 'Band',
  tracking: ExerciseTracking.assisted,
);

// Weighted dips filed under Other, tracked as bodyweight: the logged weight
// is the belt's.
const _dips = Exercise(
  id: 'fedb-Dips_-_Triceps_Version',
  name: 'Dips - Triceps Version',
  muscleGroup: 'Arms',
  equipmentType: 'Other',
  tracking: ExerciseTracking.bodyweight,
);

// The library's weighted pull-up, filed under Other and tracked as
// bodyweight: the logged weight is the one hung from the belt.
const _weightedPullUp = Exercise(
  id: 'fedb-Weighted_Pull_Ups',
  name: 'Weighted Pull Ups',
  muscleGroup: 'Back',
  equipmentType: 'Other',
  tracking: ExerciseTracking.bodyweight,
);

// A pull-up filed under Bodyweight (P5b's rule: reps mode whatever is
// logged), with no harder version to offer.
const _barPullUp = Exercise(
  id: 'custom-bar-pull-up',
  name: 'Bar Pull-Up',
  muscleGroup: 'Back',
  equipmentType: 'Bodyweight',
  tracking: ExerciseTracking.bodyweight,
  isCustom: true,
);

const _plank = Exercise(
  id: 'fedb-Plank',
  name: 'Plank',
  muscleGroup: 'Core',
  equipmentType: 'Bodyweight',
  tracking: ExerciseTracking.duration,
);

// A hold filed under a loaded equipment (a weighted carry-style hold).
const _wallSit = Exercise(
  id: 'custom-weighted-wall-sit',
  name: 'Weighted Wall Sit',
  muscleGroup: 'Legs',
  equipmentType: 'Dumbbell',
  tracking: ExerciseTracking.duration,
  isCustom: true,
);

// Cardio the library files under Machine (10 kg start before v6).
const _treadmill = Exercise(
  id: 'fedb-Treadmill',
  name: 'Treadmill',
  muscleGroup: 'Cardio',
  equipmentType: 'Machine',
  tracking: ExerciseTracking.cardio,
);

const _legPress = Exercise(id: 'seed-leg-press', name: 'Leg Press', muscleGroup: 'Legs', equipmentType: 'Machine');

var _workouts = 0;

/// One finished workout [daysAgo] days ago: [kg] × each of [reps] (or one
/// weight per set with [kgs]), the last set rated [rpe] or [effort].
List<SetEntry> _workout(Exercise e, List<int> reps,
    {double kg = 0, List<double>? kgs, double? rpe, Effort? effort, int daysAgo = 3}) {
  final id = 'w${_workouts++}';
  final at = _now.subtract(Duration(days: daysAgo));
  return [
    for (final (i, r) in reps.indexed)
      SetEntry(
        id: '$id-$i',
        sessionId: id,
        exerciseId: e.id,
        actualReps: r,
        actualWeight: kgs?[i] ?? kg,
        setNumber: i + 1,
        rpe: i == reps.length - 1 ? rpe : null,
        effort: i == reps.length - 1 ? effort : null,
        loggedAt: at.add(Duration(minutes: i)),
      ),
  ];
}

/// Newest first, three days apart.
List<SetEntry> _history(List<List<SetEntry> Function(int daysAgo)> newestFirst) => [
      for (final (i, w) in newestFirst.indexed) ...w(3 + 3 * i),
    ];

RoutineExercise _item(Exercise e,
        {ProgressionRule? rule = ProgressionRule.doubleProgression,
        int sets = 3,
        int reps = 8,
        int? max = 12,
        double kg = 0,
        int? seconds,
        SetPlan? plan}) =>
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
      targetDurationSeconds: seconds,
      setPlan: plan,
    );

ProgressionSuggestion? _suggest(RoutineExercise item, Exercise e, List<SetEntry> history,
        {ExperienceLevel level = ExperienceLevel.intermediate, WeightUnit unit = WeightUnit.kg}) =>
    ProgressionService.suggest(
      item: item,
      exercise: e,
      history: history,
      settings: ProgressionSettings.preset(level, unit: unit, suggestOwnRoutines: true),
      now: _now,
    );

void main() {
  group('assisted work progresses by taking help off', () {
    test('double: the top of the range takes a step of help off, and says so', () {
      final s = _suggest(_item(_assisted), _assisted,
          _history([(d) => _workout(_assisted, [12, 12, 12], kg: 40, daysAgo: d)]))!;
      expect((s.action, s.weightKg, s.stepKg, s.assisted), (ProgressionAction.increase, 35, 5, true));
      expect(s.reps, [8, 8, 8]);
      expect((s.progresses, s.raisesWeight), (true, false));
      expect(suggestionChangeText(s, WeightUnit.kg), '↓ 5 kg help');
      expect(suggestionSpokenChange(s, WeightUnit.kg), '5 kg less help than last time');
      expect(suggestionIcon(s), isNot(suggestionIcon(_suggest(_item(_assisted), _assisted,
          _history([(d) => _workout(_assisted, [7, 7, 7], kg: 40, daysAgo: d)]))!)));
      expect(nextTimeChangeText(s, WeightUnit.kg), '−5 kg help');
      expect(progressionReasonText(s.reason, WeightUnit.kg, assisted: true),
          contains('next is 35 kg of help'));
      expect(progressionRuleText(s, _item(_assisted), WeightUnit.kg, level: ExperienceLevel.intermediate),
          contains('5 kg of help comes off'));
    });

    test('linear: a hit takes a step off, down to none, and then it is reps mode', () {
      final linear = _item(_assisted, rule: ProgressionRule.linear, reps: 5, max: null);
      final s = _suggest(linear, _assisted, _history([(d) => _workout(_assisted, [5, 5, 5], kg: 5, daysAgo: d)]))!;
      expect((s.action, s.weightKg), (ProgressionAction.increase, 0));
      final none = _suggest(linear, _assisted,
          _history([(d) => _workout(_assisted, [5, 5, 5], daysAgo: d)]))!;
      expect((none.action, none.stepKg), (ProgressionAction.addReps, null),
          reason: 'no help left to take off: a rep more');
    });

    test('the heaviest sets are those with the least help; the weaker side has the most', () {
      final sessions = ProgressionService.sessionsFrom(
          _workout(_assisted, [8, 8, 8], kgs: [40, 35, 45]),
          assisted: true);
      expect(sessions.single.top(2).map((g) => g.weightKg), [35, 40]);
      expect(sessions.single.workingWeight(2), 40, reason: 'the least help it managed on both');
      expect(ProgressionService.sessionsFrom(_workout(_assisted, [8, 8, 8], kgs: [40, 35, 45])).single.workingWeight(2),
          40, reason: 'a weight × reps lift reads the same sets the other way');
    });

    test('3 misses add a step of help, with no start-weight floor; the misses before it end there', () {
      final s = _suggest(_item(_assisted), _assisted, _history([
        for (var i = 0; i < 3; i++) (d) => _workout(_assisted, [8, 7, 6], kg: 5, daysAgo: d),
      ]))!;
      expect((s.action, s.weightKg), (ProgressionAction.deload, 10));
      expect((s.reason as DeloadReason).floored, isFalse, reason: 'a deload of help always moves');
      expect(progressionReasonText(s.reason, WeightUnit.kg, assisted: true), contains('Up to 10 kg of help'));

      // Missed at 40 three times, deloaded to 45 of help, missed once there.
      final after = _suggest(_item(_assisted), _assisted, _history([
        (d) => _workout(_assisted, [8, 7, 6], kg: 45, daysAgo: d),
        for (var i = 0; i < 3; i++) (d) => _workout(_assisted, [8, 7, 6], kg: 40, daysAgo: d),
      ]))!;
      expect((after.action, after.weightKg), (ProgressionAction.hold, 45),
          reason: 'one miss since the deload, not four');
      final streak = ProgressionService.missStreak(
          ProgressionService.sessionsFrom(_history([
            (d) => _workout(_assisted, [8, 7, 6], kg: 40, daysAgo: d),
            (d) => _workout(_assisted, [8, 7, 6], kg: 38, daysAgo: d),
            (d) => _workout(_assisted, [8, 7, 6], kg: 50, daysAgo: d),
          ]), assisted: true),
          sets: 3,
          reps: 8);
      expect(streak, 2, reason: 'a miss with less help counts, one with more ends the run');
    });

    test('RPE: easy takes up to the cap off; RPE 10 adds a step of help', () {
      final rpe = _item(_assisted, rule: ProgressionRule.rpe, reps: 8, max: null);
      final easy = _suggest(rpe, _assisted, _history([(d) => _workout(_assisted, [8, 8, 8], kg: 40, rpe: 6, daysAgo: d)]))!;
      expect((easy.action, easy.weightKg), (ProgressionAction.increase, 35), reason: 'two steps, capped at one');
      final hard = _suggest(rpe, _assisted, _history([(d) => _workout(_assisted, [8, 8, 8], kg: 40, rpe: 10, daysAgo: d)]))!;
      expect((hard.action, hard.weightKg), (ProgressionAction.deload, 45));
      expect(progressionRuleText(hard, rpe, WeightUnit.kg, level: ExperienceLevel.intermediate),
          contains('RPE 10 adds 5 kg of help'));
    });

    test('a break eases in with more help: a step after 3 weeks, two after 6', () {
      final item = _item(_assisted, rule: ProgressionRule.linear, reps: 5, max: null);
      final three = _suggest(item, _assisted, _workout(_assisted, [5, 5, 5], kg: 20, daysAgo: 21),
          level: ExperienceLevel.beginner)!;
      expect((three.action, three.weightKg), (ProgressionAction.returnFromBreak, 25));
      final six = _suggest(item, _assisted, _workout(_assisted, [5, 5, 5], kg: 20, daysAgo: 45),
          level: ExperienceLevel.beginner)!;
      expect(six.weightKg, 30);
    });

    test("a Beginner's first time calibrates from the machine's start help; Easy takes help off", () {
      final item = _item(_assisted, rule: null, reps: 8, max: 12);
      final settings = ProgressionSettings.preset(ExperienceLevel.beginner);
      final s = ProgressionService.suggest(item: item, exercise: _assisted, history: const [], settings: settings, now: _now)!;
      expect(s.reason, const ProgressionReason.calibrating(startKg: 10, reps: 8, repsMax: 12));
      SetEntry set(double kg, int reps) => SetEntry(
          id: 's', sessionId: 'now', exerciseId: _assisted.id, actualReps: reps, actualWeight: kg, setNumber: 1);
      double next(SetEntry s, Effort e) =>
          SessionPlanner.calibrate(set: s, effort: e, item: item, exercise: _assisted, settings: settings);
      expect(next(set(10, 8), Effort.easy), 5, reason: 'less help');
      expect(next(set(5, 8), Effort.easy), 0, reason: 'down to none, never below');
      expect(next(set(10, 8), Effort.good), 10);
      expect(next(set(10, 6), Effort.hard), 15, reason: 'short of the reps: more help, no floor');
      expect(progressionRuleText(s, item, WeightUnit.kg, level: ExperienceLevel.beginner, calibrating: true),
          contains('Easy: the next set has 5 kg less help'));
      // A last set hard and short of the reps: next time starts with a step
      // more help (F238).
      final after = _suggest(item, _assisted, _workout(_assisted, [8, 6], kgs: [10, 5], effort: Effort.hard),
          level: ExperienceLevel.beginner)!;
      expect((after.action, after.fromKg, after.weightKg), (ProgressionAction.deload, 5, 10));
    });

    test('a Hard hit holds once: the same help again after less help, then less help', () {
      final linear = _item(_assisted, rule: ProgressionRule.linear, reps: 5, max: null);
      // Help just came off (40 to 35), and 35 was hit but rated Hard.
      final s = _suggest(linear, _assisted, _history([
        (d) => _workout(_assisted, [5, 5, 5], kg: 35, rpe: 10, daysAgo: d),
        (d) => _workout(_assisted, [5, 5, 5], kg: 40, daysAgo: d),
      ]))!;
      expect((s.action, s.weightKg, s.reason), (ProgressionAction.hold, 35, const ProgressionReason.hardHold(weightKg: 35)));
      expect(progressionReasonText(s.reason, WeightUnit.kg, assisted: true),
          'Every rep, but it felt hard. 35 kg of help once more, then less help.');
      // Hard twice at 35: the second one takes help off.
      final again = _suggest(linear, _assisted, _history([
        (d) => _workout(_assisted, [5, 5, 5], kg: 35, rpe: 10, daysAgo: d),
        (d) => _workout(_assisted, [5, 5, 5], kg: 35, rpe: 10, daysAgo: d),
      ]))!;
      expect((again.action, again.weightKg), (ProgressionAction.increase, 30));
      // More help than last time and Hard: it was already done with less, so on.
      final more = _suggest(linear, _assisted, _history([
        (d) => _workout(_assisted, [5, 5, 5], kg: 40, rpe: 10, daysAgo: d),
        (d) => _workout(_assisted, [5, 5, 5], kg: 35, daysAgo: d),
      ]))!;
      expect((more.action, more.weightKg), (ProgressionAction.increase, 35));

      // A Beginner's double: the top of the range, rated Hard, the same way.
      final range = _item(_assisted);
      final beginner = _suggest(range, _assisted, _history([
        (d) => _workout(_assisted, [12, 12, 12], kg: 35, effort: Effort.hard, daysAgo: d),
        (d) => _workout(_assisted, [12, 12, 12], kg: 40, daysAgo: d),
      ]), level: ExperienceLevel.beginner)!;
      expect((beginner.action, beginner.weightKg, beginner.reason),
          (ProgressionAction.hold, 35, const ProgressionReason.hardHold(weightKg: 35)));
      // A weight × reps machine reads the same history the other way.
      final press = _suggest(_item(_legPress, rule: ProgressionRule.linear, reps: 5, max: null), _legPress, _history([
        (d) => _workout(_legPress, [5, 5, 5], kg: 65, rpe: 10, daysAgo: d),
        (d) => _workout(_legPress, [5, 5, 5], kg: 60, daysAgo: d),
      ]))!;
      expect((press.action, press.weightKg), (ProgressionAction.hold, 65));
    });

    test('the Band one has no step: by the fine step while it has help, by reps once it has none', () {
      final s = _suggest(_item(_band), _band, _history([(d) => _workout(_band, [12, 12, 12], kg: 20, daysAgo: d)]))!;
      expect((s.action, s.weightKg, s.stepKg), (ProgressionAction.increase, 17.5, 2.5));
      final none = _suggest(_item(_band), _band, _history([(d) => _workout(_band, [12, 12, 12], daysAgo: d)]))!;
      expect(none.stepKg, null);
    });
  });

  group('bodyweight work with added weight moves by its own step or the fine step', () {
    test('weighted dips (bodyweight, filed under Other) at 20 kg: the top of the range adds 2.5 kg', () {
      final s = _suggest(_item(_dips), _dips, _history([(d) => _workout(_dips, [12, 12, 12], kg: 20, daysAgo: d)]))!;
      expect((s.action, s.weightKg, s.stepKg), (ProgressionAction.increase, 22.5, 2.5));
      expect(s.reps, [8, 8, 8]);
      expect(suggestionChangeText(s, WeightUnit.kg), '↑ 2.5 kg');
      final reps = _suggest(_item(_dips), _dips, _history([(d) => _workout(_dips, [10, 9, 9], kg: 20, daysAgo: d)]))!;
      expect((reps.action, reps.weightKg), (ProgressionAction.addReps, 20.0));
      expect(reps.reps, [11, 10, 10], reason: "double's rep a set in the range");
      final lb = _suggest(_item(_dips), _dips, _history([(d) => _workout(_dips, [12, 12, 12], kg: 20, daysAgo: d)]),
          unit: WeightUnit.lb)!;
      expect(lb.stepKg, closeTo(WeightUnit.lb.toKg(5), 1e-9), reason: 'the fine step in lb');
    });

    test('an own step on it is what the belt moves by (the p8 merge: the step is the lifter\'s choice)', () {
      final own = _dips.copyWith(weightStepKg: () => 5);
      final s = _suggest(_item(own), own, _history([(d) => _workout(own, [12, 12, 12], kg: 20, daysAgo: d)]))!;
      expect((s.action, s.weightKg, s.stepKg), (ProgressionAction.increase, 25, 5));
    });

    test('at bodyweight it is reps mode: never a kg step, own step or not', () {
      for (final e in [_dips, _dips.copyWith(weightStepKg: () => 5)]) {
        final s = _suggest(_item(e), e, _history([(d) => _workout(e, [12, 12, 12], daysAgo: d)]))!;
        expect((s.action, s.weightKg, s.stepKg), (ProgressionAction.addSet, 0, null), reason: '${e.weightStepKg}');
        final first = ProgressionService.suggest(
            item: _item(e, rule: null),
            exercise: e,
            history: const [],
            settings: ProgressionSettings.preset(ExperienceLevel.beginner),
            now: _now)!;
        expect(first.reason, const ProgressionReason.firstTime(reps: 8, repsMax: 12, weighted: false),
            reason: 'no calibration, no "pick a weight"');
      }
    });

    test('a weighted pull-up hit at 20 kg × 5 goes to 22.5 kg, and at 4 × 20 it still moves the belt', () {
      final linear = _item(_weightedPullUp, rule: ProgressionRule.linear, reps: 5, max: null, kg: 20);
      final s = _suggest(linear, _weightedPullUp,
          _history([(d) => _workout(_weightedPullUp, [5, 5, 5], kg: 20, daysAgo: d)]))!;
      expect((s.action, s.weightKg, s.stepKg), (ProgressionAction.increase, 22.5, 2.5));
      // As many reps and sets as reps mode goes, with 20 kg on: not "Hold a
      // weight" while one is held, but the next weight.
      final maxed = _suggest(_item(_weightedPullUp, reps: 8, max: null), _weightedPullUp,
          _history([(d) => _workout(_weightedPullUp, [20, 20, 20, 20], kg: 20, daysAgo: d)]))!;
      expect((maxed.action, maxed.weightKg), (ProgressionAction.increase, 22.5));
      expect(progressionReasonText(maxed.reason, WeightUnit.kg), isNot(contains('Hold a weight')));
    });

    test('a pull-up on Bodyweight equipment holding 10 kg maxes out without "Hold a weight"', () {
      final item = _item(_barPullUp, reps: 8, max: null, rule: ProgressionRule.linear);
      final s = _suggest(item, _barPullUp,
          _history([(d) => _workout(_barPullUp, [20, 20, 20, 20], kg: 10, daysAgo: d)]))!;
      expect((s.action, s.reason), (ProgressionAction.hold, const ProgressionReason.maxedOut(sets: 4, reps: 20, weightKg: 10)));
      final words = progressionReasonText(s.reason, WeightUnit.kg);
      expect(words, '4 × 20 at 10 kg: as far as reps go here. More weight keeps it progressing.');
      expect(words, isNot(contains('Hold a weight')));
      final bare = _suggest(item, _barPullUp, _history([(d) => _workout(_barPullUp, [20, 20, 20, 20], daysAgo: d)]))!;
      expect(progressionReasonText(bare.reason, WeightUnit.kg),
          '4 × 20: as far as reps go here. Hold a weight to keep progressing.');
    });
  });

  group('holds and cardio move by reps, never by a weight step', () {
    test('a hold planned by reps adds reps, also with a plate on a dumbbell-filed one', () {
      for (final e in [_plank, _wallSit]) {
        final s = _suggest(_item(e, reps: 10, max: null), e,
            _history([(d) => _workout(e, [10, 10, 10], kg: 10, daysAgo: d)]))!;
        expect((s.action, s.stepKg, s.capKg, s.weightKg), (ProgressionAction.addReps, null, null, 10),
            reason: e.name);
      }
    });

    test('cardio (a treadmill on Machine) is reps mode, and a Beginner never calibrates it', () {
      final s = _suggest(_item(_treadmill, reps: 10, max: null), _treadmill,
          _history([(d) => _workout(_treadmill, [10, 10, 10], kg: 10, daysAgo: d)]))!;
      expect((s.action, s.stepKg), (ProgressionAction.addReps, null));
      final first = ProgressionService.suggest(
          item: _item(_treadmill, rule: null, reps: 10, max: null),
          exercise: _treadmill,
          history: const [],
          settings: ProgressionSettings.preset(ExperienceLevel.beginner),
          now: _now)!;
      expect(first.reason, const ProgressionReason.firstTime(reps: 10, weighted: false),
          reason: 'its rows say 10, with no range: no made-up 12 (F231)');
      expect((first.weightKg, first.stepKg), (0, null), reason: 'no 10 kg machine start');
    });

    test('weight × reps on the same machine still moves by its step', () {
      final s = _suggest(_item(_legPress), _legPress,
          _history([(d) => _workout(_legPress, [12, 12, 12], kg: 40, daysAgo: d)]))!;
      expect((s.action, s.weightKg, s.stepKg, s.assisted), (ProgressionAction.increase, 45, 5, false));
      expect(suggestionChangeText(s, WeightUnit.kg), '↑ 5 kg');
    });
  });

  group('no suggestion for what progression does not move yet', () {
    test('a hold planned by its time (0 reps, a v6 target) gets none, weight or reps', () {
      final timed = _item(_plank, reps: 0, max: null, seconds: 45);
      expect(_suggest(timed, _plank, _history([(d) => _workout(_plank, [1, 1, 1], kg: 10, daysAgo: d)])), null);
      expect(
          ProgressionService.suggest(
              item: timed,
              exercise: _plank,
              history: const [],
              settings: ProgressionSettings.preset(ExperienceLevel.beginner),
              now: _now),
          isNull,
          reason: 'nor a first-time hint in reps');
    });

    test('an item with a set plan (5/3/1 on a training max) follows its plan', () {
      final plan = SetPlan(const [
        PlannedSet(reps: 5, percent: 65),
        PlannedSet(reps: 5, percent: 75),
        PlannedSet(reps: 5, percent: 85, amrap: true),
      ]);
      final item = _item(_legPress, reps: 5, max: null, kg: 100, plan: plan);
      expect(_suggest(item, _legPress, _history([(d) => _workout(_legPress, [5, 5, 8], kg: 85, daysAgo: d)])),
          isNull);
    });
  });
}
