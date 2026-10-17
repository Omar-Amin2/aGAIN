// The session planner (roadmap §4.7 "UI", §4.8, §4.13): which routine
// exercises get a plan, the drafts an applied plan gives (Beginners'
// auto-apply with Undo, the chip's Use), calibration, and the history read
// from the database.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/training_limits.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/previous_performance.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/harness.dart';

final _now = DateTime(2026, 10, 9, 18);

const _legPress = Exercise(
    id: 'seed-leg-press', name: 'Leg Press', muscleGroup: MuscleGroups.legs, equipmentType: 'Machine');
const _bench = Exercise(
    id: 'seed-bench-press', name: 'Barbell Bench Press', muscleGroup: MuscleGroups.chest, equipmentType: 'Barbell');
const _curl = Exercise(
    id: 'seed-bicep-curl', name: 'Dumbbell Bicep Curl', muscleGroup: MuscleGroups.arms, equipmentType: 'Dumbbell');
const _pushUps = Exercise(
    id: 'fedb-Pushups', name: 'Pushups', muscleGroup: MuscleGroups.chest, equipmentType: 'Bodyweight');
const _splitSquat = Exercise(
    id: 'fedb-Split_Squat_with_Dumbbells', name: 'Split Squat with Dumbbells', muscleGroup: MuscleGroups.legs,
    equipmentType: 'Dumbbell', isUnilateral: true);

final _library = {for (final e in [_legPress, _bench, _curl, _pushUps, _splitSquat]) e.id: e};

RoutineExercise _item(Exercise e,
        {ProgressionRule? rule = ProgressionRule.doubleProgression,
        int sets = 3,
        int reps = 8,
        int? max = 12,
        double kg = 40,
        int warmups = 0}) =>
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
      warmupSets: warmups,
    );

/// A set of [e]: [kg] × [reps].
SetEntry _set(Exercise e, int n, double kg, int reps,
        {String session = 'last', SetType type = SetType.normal, Side? side, int daysAgo = 3}) =>
    SetEntry(
      id: '$session-$n-${type.name}-${side?.name}',
      sessionId: session,
      exerciseId: e.id,
      actualReps: reps,
      actualWeight: kg,
      setNumber: n,
      setType: type,
      side: side,
      loggedAt: _now.subtract(Duration(days: daysAgo)).add(Duration(minutes: n)),
    );

/// Last time's working sets of [e]: [kg] × each of [reps].
List<SetEntry> _last(Exercise e, double kg, List<int> reps) =>
    [for (final (i, r) in reps.indexed) _set(e, i + 1, kg, r)];

SetSlot _slot(int n, {SetType type = SetType.normal, int? ordinal, Side? side}) =>
    SetSlot(setNumber: n, type: type, ordinal: ordinal ?? n, side: side);

/// The plan of [item] at [level] over [history].
ExercisePlan _planFor(RoutineExercise item, List<SetEntry> history,
    {ExperienceLevel level = ExperienceLevel.beginner, ProgressionSettings? settings}) {
  final plans = SessionPlanner.plan(
    items: [item],
    library: _library,
    history: {if (history.isNotEmpty) item.exerciseId: history},
    settings: settings ?? ProgressionSettings.preset(level, suggestOwnRoutines: true),
    now: _now,
  );
  return plans[item.id]!;
}

/// The drafts of working sets 1..[sets] with nothing logged today.
List<(int, double, PrefillSource)> _drafts(ExercisePlan? plan, RoutineExercise item, List<SetEntry> last,
        {int sets = 3, PrefillFrom prefillFrom = PrefillFrom.lastTime}) =>
    [
      for (var n = 1; n <= sets; n++)
        switch (SessionPlanner.seedFor(
          slot: _slot(n),
          previous: last.isEmpty ? null : PreviousSession(sessionId: 'last', sets: last),
          target: item,
          prefillFrom: prefillFrom,
          plan: plan,
        )) {
          final d => (d.reps, d.weightKg, d.source),
        },
    ];

void main() {
  // C5: Pro's top_set rule. Applied, set 1 starts at the top set's weight
  // and the back-off sets after it at theirs.
  test("an applied top set: set 1 at the top set's weight, the back-off sets at theirs", () {
    final item = _item(_bench, rule: ProgressionRule.topSet, reps: 5, max: 8, kg: 100);
    final last = [_set(_bench, 1, 100, 8), _set(_bench, 2, 90, 8), _set(_bench, 3, 90, 8)];
    final plan = _planFor(item, last, level: ExperienceLevel.intermediate);
    expect([plan.suggestion.weightKg, plan.suggestion.backOffKg], [102.5, 92.5]);
    expect([for (final (reps, kg, _) in _drafts(plan.use(), item, last)) (reps, kg)], [(5, 102.5), (8, 92.5), (8, 92.5)]);
    expect([for (final (_, kg, _) in _drafts(plan, item, last)) kg], [100, 90, 90], reason: 'not used: last time');
  });

  group('plan', () {
    test('every routine exercise with a rule gets one; a Beginner\'s start applied, others wait for Use', () {
      final items = [_item(_legPress), _item(_bench, rule: null, reps: 5, max: null, kg: 60), _item(_curl, kg: 5)];
      final history = {
        _legPress.id: _last(_legPress, 40, [12, 12, 12]),
        _bench.id: _last(_bench, 60, [5, 5, 5]),
      };
      final beginner = SessionPlanner.plan(
          items: items, library: _library, history: history,
          settings: ProgressionSettings.preset(ExperienceLevel.beginner), now: _now);
      expect(beginner.keys, ['item-seed-leg-press', 'item-seed-bench-press', 'item-seed-bicep-curl']);
      expect(beginner.values.every((p) => p.applied), isTrue);
      expect(beginner['item-seed-bench-press']!.suggestion.rule, ProgressionRule.linear,
          reason: "a Beginner's barbell lift with no rule");
      expect([for (final p in beginner.values) p.calibrating], [false, false, true],
          reason: 'only the curl has no history');
      expect(beginner['item-seed-bicep-curl']!.calibration, const Calibration());

      final intermediate = SessionPlanner.plan(
          items: items, library: _library, history: history,
          settings: ProgressionSettings.preset(ExperienceLevel.intermediate), now: _now);
      expect(intermediate.keys, ['item-seed-leg-press', 'item-seed-bicep-curl'],
          reason: 'their own NULL-rule bench gets none until they opt in');
      expect(intermediate.values.any((p) => p.applied || p.calibrating), isFalse);
    });

    test('no plan for rule none, an exercise missing from the library, or a freeform workout', () {
      final plans = SessionPlanner.plan(
        items: [
          _item(_legPress, rule: ProgressionRule.none),
          RoutineExercise(
              id: 'gone', routineId: 'r', exerciseId: 'deleted', targetSets: 3, targetReps: 8,
              targetWeight: 0, orderInRoutine: 1, progression: ProgressionRule.linear),
        ],
        library: _library,
        history: const {},
        settings: ProgressionSettings.preset(ExperienceLevel.beginner),
        now: _now,
      );
      expect(plans, isEmpty);
      expect(
          SessionPlanner.plan(
              items: const [], library: _library, history: const {},
              settings: ProgressionSettings.preset(ExperienceLevel.beginner), now: _now),
          isEmpty);
    });
  });

  group('seedFor with an applied plan', () {
    test("Beginner auto-apply: the drafts are the suggestion, set by set; Undo is last time's; Use again", () {
      final item = _item(_legPress);
      final last = _last(_legPress, 40, [10, 9, 8]);
      final plan = _planFor(item, last);
      expect(plan.applied, isTrue);
      expect(_drafts(plan, item, last), [
        (11, 40.0, PrefillSource.suggested),
        (10, 40.0, PrefillSource.suggested),
        (9, 40.0, PrefillSource.suggested),
      ]);
      final undone = plan.undo();
      expect(undone.applied, isFalse);
      expect(_drafts(undone, item, last), [
        (10, 40.0, PrefillSource.previous),
        (9, 40.0, PrefillSource.previous),
        (8, 40.0, PrefillSource.previous),
      ]);
      expect(_drafts(undone.use(), item, last), _drafts(plan, item, last));
      expect(_drafts(null, item, last), _drafts(undone, item, last), reason: 'undone is plain prefill');
    });

    test('an increase starts every working set at the new weight and the bottom of the range', () {
      final item = _item(_legPress);
      final last = _last(_legPress, 40, [12, 12, 12]);
      expect(_drafts(_planFor(item, last), item, last), [
        for (var i = 0; i < 3; i++) (8, 45.0, PrefillSource.suggested),
      ]);
    });

    test("an Intermediate's plan waits for Use", () {
      final item = _item(_legPress);
      final last = _last(_legPress, 40, [12, 12, 12]);
      final plan = _planFor(item, last, level: ExperienceLevel.intermediate);
      expect(plan.applied, isFalse);
      expect(_drafts(plan, item, last).first, (12, 40.0, PrefillSource.previous));
      expect(_drafts(plan.use(), item, last).first, (8, 45.0, PrefillSource.suggested));
    });

    test("today's change on the set before carries over, as it would from last time", () {
      final item = _item(_legPress);
      final last = _last(_legPress, 40, [12, 12, 12]);
      final plan = _planFor(item, last);
      final today = [_set(_legPress, 1, 50, 8, session: 'today', daysAgo: 0)];
      final second = SessionPlanner.seedFor(
        slot: _slot(2),
        today: today,
        previous: PreviousSession(sessionId: 'last', sets: last),
        target: item,
        plan: plan,
      );
      expect((second.reps, second.weightKg, second.source), (8, 50.0, PrefillSource.suggested));
    });

    test("warm-ups ramp to the suggested weight; drops are last time's; a set past the plan copies today's", () {
      final item = _item(_bench, rule: ProgressionRule.linear, reps: 5, max: null, kg: 60, warmups: 2);
      final last = [
        ..._last(_bench, 60, [5, 5, 5]),
        _set(_bench, 4, 40, 8, type: SetType.drop),
      ];
      final plan = _planFor(item, last);
      expect(plan.suggestion.weightKg, 62.5);
      final previous = PreviousSession(sessionId: 'last', sets: last);
      DraftSeed seed(SetSlot slot, {List<SetEntry> today = const []}) => SessionPlanner.seedFor(
            slot: slot,
            today: today,
            previous: previous,
            target: item,
            plannedWarmups: 2,
            floorKg: 20,
            plan: plan,
          );
      final ramp = [
        for (var o = 1; o <= 2; o++) seed(_slot(o, type: SetType.warmup, ordinal: o)),
      ];
      expect([for (final d in ramp) (d.reps, d.weightKg, d.source)], [
        (10, 25.0, PrefillSource.warmupRamp),
        (3, 50.0, PrefillSource.warmupRamp),
      ]);
      final drop = seed(_slot(6, type: SetType.drop, ordinal: 1));
      expect((drop.weightKg, drop.source), (40.0, PrefillSource.previous));
      final today = [for (var n = 3; n <= 5; n++) _set(_bench, n, 62.5, 5, session: 'today', daysAgo: 0)];
      final extra = seed(_slot(6, ordinal: 4), today: today);
      expect((extra.reps, extra.weightKg, extra.source), (5, 62.5, PrefillSource.today));
    });

    test('an edited row keeps the lifter\'s numbers; the second side copies the first', () {
      final item = _item(_splitSquat, kg: 10);
      final last = [
        for (var n = 1; n <= 3; n++) ...[
          _set(_splitSquat, n, 10, 12, side: Side.left),
          _set(_splitSquat, n, 10, 12, side: Side.right),
        ],
      ];
      final plan = _planFor(item, last);
      expect(plan.suggestion.weightKg, 12.5);
      final previous = PreviousSession(sessionId: 'last', sets: last);
      final left = SessionPlanner.seedFor(
          slot: _slot(1, side: Side.left), previous: previous, target: item, plan: plan);
      expect((left.reps, left.weightKg, left.source), (8, 12.5, PrefillSource.suggested));
      final edited = SessionPlanner.seedFor(
        slot: _slot(1, side: Side.left),
        previous: previous,
        target: item,
        edited: const DraftSeed(reps: 9, weightKg: 10, source: PrefillSource.userEdit),
        plan: plan,
      );
      expect((edited.reps, edited.weightKg, edited.source), (9, 10.0, PrefillSource.userEdit));
      final right = SessionPlanner.seedFor(
        slot: _slot(1, side: Side.right),
        today: [_set(_splitSquat, 1, 10, 9, session: 'today', side: Side.left, daysAgo: 0)],
        previous: previous,
        target: item,
        plan: plan,
      );
      expect((right.reps, right.weightKg, right.source), (9, 10.0, PrefillSource.otherSide));
    });

    test('with routine targets as the prefill, an applied plan still leads, set by set', () {
      final item = _item(_legPress);
      final last = _last(_legPress, 40, [10, 9, 8]);
      final plan = _planFor(item, last);
      expect(_drafts(plan, item, last, prefillFrom: PrefillFrom.routineTarget), [
        (11, 40.0, PrefillSource.suggested),
        (10, 40.0, PrefillSource.suggested),
        (9, 40.0, PrefillSource.suggested),
      ]);
      expect(_drafts(plan.undo(), item, last, prefillFrom: PrefillFrom.routineTarget).first,
          (8, 40.0, PrefillSource.target));
    });
  });

  group('calibration (§4.8)', () {
    final settings = ProgressionSettings.preset(ExperienceLevel.beginner);

    test('Easy adds a step, Good holds, Hard holds unless the set fell short of r', () {
      final item = _item(_legPress);
      var plan = _planFor(item, const []);
      expect(plan.suggestion.reason, const ProgressionReason.calibrating(startKg: 40, reps: 8, repsMax: 12));
      expect(plan.calibrating, isTrue);
      expect(_drafts(plan, item, const []).first, (8, 40.0, PrefillSource.suggested),
          reason: 'the routine weight until a rating');

      final today = <SetEntry>[];
      (int, double, PrefillSource) next() {
        final d = SessionPlanner.seedFor(
            slot: _slot(today.length + 1), today: today, target: item, plan: plan);
        return (d.reps, d.weightKg, d.source);
      }

      void log(int reps, Effort effort) {
        final (_, kg, _) = next();
        final set = _set(_legPress, today.length + 1, kg, reps, session: 'today', daysAgo: 0);
        today.add(set);
        plan = plan.rated(set, effort, exercise: _legPress, settings: settings);
      }

      log(8, Effort.easy);
      expect(plan.calibration!.weightKg, 45);
      expect(next(), (8, 45.0, PrefillSource.suggested));
      log(8, Effort.good);
      expect(next().$2, 45);
      log(8, Effort.hard);
      expect(next().$2, 45, reason: 'Hard at the reps holds');
      log(6, Effort.hard);
      expect(next().$2, 40, reason: 'Hard and short of 8: a step off');
    });

    test('a step off never goes below the bar, or one step', () {
      double hardShort(Exercise e, double kg) => SessionPlanner.calibrate(
            set: _set(e, 1, kg, 3, session: 'today'),
            effort: Effort.hard,
            item: _item(e, kg: kg),
            exercise: e,
            settings: settings,
          );
      expect(hardShort(_bench, 20), 20);
      expect(hardShort(_bench, 25), 22.5);
      expect(hardShort(_curl, 5), 2.5, reason: 'below the 5 kg start: it is finding the weight');
      expect(hardShort(_curl, 2.5), 2.5);
      expect(hardShort(_legPress, 5), 5);
      expect(
          SessionPlanner.calibrate(
            set: _set(_legPress, 1, 40, 8, session: 'today'),
            effort: Effort.easy,
            item: _item(_legPress),
            exercise: _legPress,
            settings: ProgressionSettings.preset(ExperienceLevel.beginner, unit: WeightUnit.lb),
          ),
          closeTo(WeightUnit.lb.toKg(90), 1e-9),
          reason: '40 kg is 88.2 lb; +10 lb lands on the 90 lb pin');
    });

    test('a weight set by hand leads it: the row keeps it, and the next sets go from it (F227)', () {
      final item = _item(_legPress);
      final plan = _planFor(item, const []);
      final set = _set(_legPress, 1, 40, 8, session: 'today', daysAgo: 0);
      final rated = plan.rated(set, Effort.easy, exercise: _legPress, settings: settings);
      // Set 2 set to 50 by hand: it stays, while calibrating.
      final typed = SessionPlanner.seedFor(
          slot: _slot(2),
          today: [set],
          target: item,
          plan: rated,
          edited: const DraftSeed(reps: 8, weightKg: 50, source: PrefillSource.userEdit));
      expect((typed.weightKg, typed.source), (50.0, PrefillSource.userEdit));
      // Logged unrated, it holds: set 3 starts at the lifter's 50.
      final second = _set(_legPress, 2, 50, 8, session: 'today', daysAgo: 0);
      final held = rated.held(second);
      expect(held.calibrating, isTrue);
      expect(held.calibration, const Calibration(weightKg: 50));
      expect(SessionPlanner.seedFor(slot: _slot(3), today: [set, second], target: item, plan: held).weightKg, 50);
      // Rated, the step is from the 50 it lifted.
      expect(held.rated(second, Effort.easy, exercise: _legPress, settings: settings).calibration!.weightKg, 55);
    });

    test('only working sets of its own exercise move it', () {
      final plan = _planFor(_item(_legPress), const []);
      final warmup = _set(_legPress, 1, 20, 10, session: 'today', type: SetType.warmup);
      expect(plan.rated(warmup, Effort.easy, exercise: _legPress, settings: settings), same(plan));
      final other = _set(_curl, 1, 5, 10, session: 'today');
      expect(plan.rated(other, Effort.easy, exercise: _curl, settings: settings), same(plan));
      expect(plan.held(other), same(plan));
    });

    test('none with RPE ratings, for bodyweight work, once there is history, or without auto-apply', () {
      expect(
          _planFor(_item(_legPress), const [],
                  settings: const ProgressionSettings(
                      level: ExperienceLevel.beginner, autoApply: true, effortScale: EffortScale.rpe))
              .calibration,
          isNull);
      expect(_planFor(_item(_pushUps, reps: 5, max: 15, kg: 0), const []).calibration, isNull);
      expect(_planFor(_item(_legPress), _last(_legPress, 40, [10, 10, 10])).calibration, isNull);
      final off = _planFor(_item(_legPress), const [],
          settings: const ProgressionSettings(level: ExperienceLevel.beginner, effortScale: EffortScale.simple));
      expect((off.calibration, off.applied), (null, false));
    });

    test("the next workout starts at the calibration's last weight", () {
      final item = _item(_legPress);
      final history = [
        _set(_legPress, 1, 40, 12),
        _set(_legPress, 2, 45, 12),
        _set(_legPress, 3, 45, 10),
      ];
      final plan = _planFor(item, history);
      expect(plan.suggestion.reason, const ProgressionReason.calibrated(weightKg: 45));
      expect(_drafts(plan, item, history), [for (var i = 0; i < 3; i++) (8, 45.0, PrefillSource.suggested)]);
    });
  });

  group('load', () {
    test("reads each exercise's last 6 finished workouts from the database; Next time after a new one",
        () async {
      final db = await openTestDatabase();
      final repo = SessionRepository(db.db);
      Future<void> workout(String id, int daysAgo, double kg, List<int> reps, {bool finished = true}) async {
        final date = _now.subtract(Duration(days: daysAgo));
        await repo.insertSession(WorkoutSession(id: id, date: date, durationSeconds: 0));
        for (final (i, r) in reps.indexed) {
          await repo.insertSet(SetEntry(
            id: '$id-$i',
            sessionId: id,
            exerciseId: _legPress.id,
            actualReps: r,
            actualWeight: kg,
            setNumber: i + 1,
            loggedAt: date.add(Duration(minutes: i)),
          ));
        }
        if (finished) await repo.finishSession(id, 3600, date.add(const Duration(hours: 1)));
      }

      for (var i = 0; i < 8; i++) {
        await workout('w$i', 30 - i * 3, 40, [10, 10, 10]);
      }
      await workout('open', 0, 80, [12, 12, 12], finished: false);
      final item = _item(_legPress);
      final settings = ProgressionSettings.preset(ExperienceLevel.beginner);
      final plans = await SessionPlanner.load(repo, items: [item], library: _library, settings: settings, now: _now);
      final s = plans[item.id]!.suggestion;
      expect(s.basis, hasLength(ProgressionService.historySessions));
      expect(s.basis.first.sessionId, 'w7', reason: 'the workout in progress is not history');
      expect([s.action, s.reps], [ProgressionAction.addReps, [11, 11, 11]]);

      // The summary's "Next time": the plan against the workout just saved.
      await workout('w8', 0, 40, [12, 12, 12]);
      final next = await SessionPlanner.load(repo, items: [item], library: _library, settings: settings, now: _now);
      expect([next[item.id]!.suggestion.action, next[item.id]!.suggestion.weightKg],
          [ProgressionAction.increase, 45]);
      expect(await SessionPlanner.load(repo, items: const [], library: _library, settings: settings), isEmpty);
    });
  });

  test("TrainingProfile.progressionSettings: the lifter's level, steps, answer, flag and scale", () async {
    SharedPreferences.setMockInitialValues({'training.level': 'beginner'});
    final profile = TrainingProfile(await SharedPreferences.getInstance());
    final b = profile.progressionSettings(WeightUnit.kg);
    expect([b.level, b.autoApply, b.effortScale, b.calibrates, b.suggestOwnRoutines, b.steps],
        [ExperienceLevel.beginner, true, EffortScale.simple, true, null, const StepPrefs()]);

    SharedPreferences.setMockInitialValues({
      'training.level': 'intermediate',
      'training.flag.autoApplyProgression': true,
      'training.effortScale': 'simple',
      'training.suggestOwnRoutines': true,
      'training.dumbbellStepKg': 2.0,
    });
    final custom = TrainingProfile(await SharedPreferences.getInstance()).progressionSettings(WeightUnit.lb);
    expect([custom.level, custom.unit, custom.autoApply, custom.calibrates, custom.suggestOwnRoutines, custom.steps],
        [ExperienceLevel.intermediate, WeightUnit.lb, true, true, true, const StepPrefs(dumbbellKg: 2.0)]);
  });
}
