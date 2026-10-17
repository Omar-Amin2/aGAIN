// The words for progression (roadmap §4.7: reasons are typed in the
// service and worded in widgets): the chip's long and short forms by
// level and state, calibration's lines (§4.8), the reasons in kg and lb,
// and the "Why?" sheet's rule and cap.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/services/progression_service.dart';
import 'package:workout_tracker/services/session_planner.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/suggestion_chip.dart';

final _now = DateTime(2026, 10, 9, 18);

const _squat =
    Exercise(id: 'seed-back-squat', name: 'Back Squat', muscleGroup: MuscleGroups.legs, equipmentType: 'Barbell');
const _legPress =
    Exercise(id: 'seed-leg-press', name: 'Leg Press', muscleGroup: MuscleGroups.legs, equipmentType: 'Machine');
const _pushUps =
    Exercise(id: 'fedb-Pushups', name: 'Pushups', muscleGroup: MuscleGroups.chest, equipmentType: 'Bodyweight');

RoutineExercise _item(Exercise e,
        {ProgressionRule rule = ProgressionRule.linear, int reps = 5, int? max, double kg = 100}) =>
    RoutineExercise(
      id: 'item-${e.id}',
      routineId: 'r',
      exerciseId: e.id,
      targetSets: 3,
      targetReps: reps,
      targetRepsMax: max,
      targetWeight: kg,
      orderInRoutine: 0,
      progression: rule,
    );

/// One workout [daysAgo] days before [_now]: [kg] × each of [reps].
List<SetEntry> _workout(Exercise e, double kg, List<int> reps, {int daysAgo = 3, Effort? effort}) => [
      for (final (i, r) in reps.indexed)
        SetEntry(
          id: '${e.id}-$daysAgo-$i',
          sessionId: 'w-$daysAgo',
          exerciseId: e.id,
          actualReps: r,
          actualWeight: kg,
          setNumber: i + 1,
          effort: effort,
          loggedAt: _now.subtract(Duration(days: daysAgo)).add(Duration(minutes: i)),
        ),
    ];

/// [item]'s plan at [level] from [history], as the workout opens with it.
ExercisePlan _plan(Exercise e, RoutineExercise item, List<SetEntry> history,
        {ExperienceLevel level = ExperienceLevel.beginner, WeightUnit unit = WeightUnit.kg}) =>
    SessionPlanner.plan(
      items: [item],
      library: {e.id: e},
      history: {e.id: history},
      settings: ProgressionSettings.preset(level, unit: unit),
      now: _now,
    )[item.id]!;

SuggestionCopy _copy(ExercisePlan plan, Exercise e,
        {bool canToggle = true,
        bool workDone = false,
        double? lastWorkKg,
        double? nextSetKg,
        double? nextTimeKg,
        WeightUnit unit = WeightUnit.kg}) =>
    SuggestionCopy.of(
      SuggestionState(
          plan: plan,
          canToggle: canToggle,
          workDone: workDone,
          lastWorkKg: lastWorkKg,
          nextSetKg: nextSetKg,
          nextTimeKg: nextTimeKg),
      exercise: e,
      unit: unit,
    );

void main() {
  group('the chip', () {
    final item = _item(_squat);
    final hit = _workout(_squat, 100, [5, 5, 5]);

    test('a Beginner\'s applied increase: "↑ 5 kg · Why?" with Undo', () {
      final copy = _copy(_plan(_squat, item, hit), _squat);
      expect((copy.text, copy.short, copy.actionLabel), ('↑ 5 kg · Why?', '↑ 5 kg', 'Not today'));
      expect(copy.spoken, 'Today 105 kg × 5, 5 kg more than last time. '
          'Last time 3 × 5 at 100 kg: every rep. Next is 105 kg.');
      expect(copy.actionSpoken, "Not today: Back Squat back to last time's numbers");
    });

    test('an Intermediate\'s, before Use: "Try 105 kg × 5 (+5)" with Use', () {
      final copy = _copy(_plan(_squat, item, hit, level: ExperienceLevel.intermediate), _squat);
      expect((copy.text, copy.short, copy.actionLabel), ('Try 105 kg × 5 (+5)', 'Try 105 kg', 'Use'));
      expect(copy.actionSpoken, 'Use 105 kg × 5 for Back Squat');
      final used = _copy(_plan(_squat, item, hit, level: ExperienceLevel.intermediate).use(), _squat);
      expect((used.text, used.actionLabel), ('↑ 5 kg · Why?', 'Not today'));
    });

    test('a return from a break says it eases in, not that it dropped (F236)', () {
      final away = _workout(_squat, 90, [5, 5, 5], daysAgo: 28);
      // A Beginner's, applied: the cause in every form; the rows have the number.
      final b = _copy(_plan(_squat, item, away), _squat);
      expect((b.text, b.stacked, b.short, b.actionLabel),
          ('Easing in ↓ 10 kg · Why?', 'Easing in ↓ 10 kg\nWhy?', 'Easing in', 'Not today'));
      expect(b.icon, Icons.history_rounded, reason: "not a deload's arrow");
      // An Intermediate's, before Use: about as wide as "Try 80 kg × 5".
      final i = _copy(_plan(_squat, item, away, level: ExperienceLevel.intermediate), _squat);
      expect((i.text, i.compact, i.short, i.stacked, i.actionLabel),
          ('Ease in 80 kg × 5 (4 weeks off)', 'Ease in 80 kg × 5', 'Easing in', null, 'Use'));
      expect(i.spoken, contains("It's been 4 weeks. Easing in at 90%: 80 kg."));
      // Reps mode: the same again, and still easing in, with Use.
      final pushUps = _item(_pushUps, rule: ProgressionRule.doubleProgression, reps: 8, max: 15, kg: 0);
      final reps = _copy(
          _plan(_pushUps, pushUps, _workout(_pushUps, 0, [10, 10, 10], daysAgo: 28),
              level: ExperienceLevel.intermediate),
          _pushUps);
      expect((reps.text, reps.short, reps.actionLabel), ('Ease in 3 × 8 (4 weeks off)', 'Easing in', 'Use'));
      expect(_copy(_plan(_pushUps, pushUps, _workout(_pushUps, 0, [10, 10, 10], daysAgo: 28)), _pushUps).text,
          'Easing in · Why?');
      // Advanced: the rule as usual, the weeks off in the sentence and for a
      // screen reader; the plan alone on a phone.
      final a = _copy(
          _plan(_squat, item, _workout(_squat, 90, [5, 5, 5], daysAgo: 42), level: ExperienceLevel.advanced),
          _squat);
      expect((a.text, a.compact, a.stacked), ('Try 95 kg × 5 (+5) · 6 weeks off', 'Try 95 kg × 5', null));
      expect(a.spoken, endsWith("It's been 6 weeks since you last did it. Ease in if you need to."));
    });

    test('no button when it would change no row still to do', () {
      expect(_copy(_plan(_squat, item, hit), _squat, canToggle: false).actionLabel, isNull);
      expect(_copy(_plan(_squat, item, hit, level: ExperienceLevel.intermediate), _squat, canToggle: false)
          .actionLabel, isNull);
    });

    test('in pounds: "Try 230 lb × 5 (+9.5)", from 100 kg logged before the switch', () {
      // 100 kg is 220.5 lb; one 10 lb step lands on 230 (a multiple of
      // 5 lb at or below w + one step), 9.5 lb up.
      final plan = _plan(_squat, item, hit, level: ExperienceLevel.intermediate, unit: WeightUnit.lb);
      expect(_copy(plan, _squat, unit: WeightUnit.lb).text, 'Try 230 lb × 5 (+9.5)');
    });

    test('more reps: "Try 40 kg × 11 (+1 rep a set)", short "Try +1 rep"', () {
      final press = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 10, max: 12, kg: 40);
      final copy = _copy(
          _plan(_legPress, press, _workout(_legPress, 40, [10, 10, 10]), level: ExperienceLevel.intermediate),
          _legPress);
      expect((copy.text, copy.short), ('Try 40 kg × 11 (+1 rep a set)', 'Try +1 rep'));
    });

    test('a hold is "Same weight"; in reps mode "Same reps"', () {
      final hard = _workout(_squat, 100, [5, 5, 5], effort: Effort.hard);
      expect(_copy(_plan(_squat, item, hard), _squat, canToggle: false).text, 'Same weight · Why?');
      // With "Not today" beside it, it says what the rows are (F233).
      final toggles = _copy(_plan(_squat, item, hard), _squat, canToggle: true);
      expect((toggles.text, toggles.actionLabel), ('100 kg × 5 · Why?', 'Not today'));
      final pushUps = _item(_pushUps, rule: ProgressionRule.doubleProgression, reps: 8, max: 15, kg: 0);
      // Two of three sets: incomplete, the same again.
      final plan = _plan(_pushUps, pushUps, _workout(_pushUps, 0, [10, 10]));
      expect(plan.suggestion.action, ProgressionAction.incomplete);
      expect(_copy(plan, _pushUps, canToggle: false).text, 'Same reps · Why?');
      expect(progressionReasonText(plan.suggestion.reason, WeightUnit.kg),
          'Last time was 2 of 3 sets. The same again, to finish all 3.');
    });

    test('never done, not calibrating: the reps its rows show, "8–12" (F231)', () {
      final press = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 10, max: 12, kg: 40);
      final copy = _copy(_plan(_legPress, press, const [], level: ExperienceLevel.intermediate), _legPress);
      expect((copy.text, copy.short, copy.actionLabel),
          ('Pick a weight you could lift for 10–12 reps with about 2 left.', 'Pick a weight', null));
      expect(copy.spoken, 'Pick a weight you could lift for 10 to 12 reps with about 2 left.');
      final pushUps = _item(_pushUps, rule: ProgressionRule.doubleProgression, reps: 8, max: 15, kg: 0);
      final aim = _copy(_plan(_pushUps, pushUps, const []), _pushUps);
      expect((aim.text, aim.short), ('Aim for 8–15 reps, stopping with about 2 left.', 'Aim for 8–15 reps'));
      // No range: the one number, never a made-up top.
      final single = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 10, kg: 40);
      expect(_copy(_plan(_legPress, single, const [], level: ExperienceLevel.intermediate), _legPress).text,
          'Pick a weight you could lift for 10 reps with about 2 left.');
    });
  });

  group('two short lines for a phone (stacked)', () {
    final item = _item(_squat);
    final hit = _workout(_squat, 100, [5, 5, 5]);
    final press = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 10, max: 12, kg: 40);

    test('everything the sentence says that matters: the change, the reps, "about 2 left"', () {
      expect(_copy(_plan(_squat, item, hit), _squat).stacked, '↑ 5 kg\nWhy?');
      // The merge of main into p5b: a suggestion to try is never split over
      // two lines ("Try 105 kg / × 5 (+5)" wrapped its numbers at 440 dp);
      // its plan alone stays on one line instead.
      final tryIt = _copy(_plan(_squat, item, hit, level: ExperienceLevel.intermediate), _squat);
      expect((tryIt.stacked, tryIt.compact), (null, 'Try 105 kg × 5'));
      final moreReps = _copy(
          _plan(_legPress, press, _workout(_legPress, 40, [10, 10, 10]), level: ExperienceLevel.intermediate),
          _legPress);
      expect((moreReps.stacked, moreReps.compact), (null, 'Try 40 kg × 11'), reason: 'more reps show in the reps');
      expect(_copy(_plan(_squat, item, hit), _squat).compact, isNull, reason: 'only a suggestion to try has one');
      expect(_copy(_plan(_legPress, press, const [], level: ExperienceLevel.intermediate), _legPress).stacked,
          'Pick a weight for\n10–12, about 2 left.');
      final pushUps = _item(_pushUps, rule: ProgressionRule.doubleProgression, reps: 8, max: 15, kg: 0);
      expect(_copy(_plan(_pushUps, pushUps, const []), _pushUps).stacked, 'Aim for 8–15 reps\nwith about 2 left.');
    });

    test("calibration's lines", () {
      final plan = _plan(_legPress, press, const []);
      final set = _workout(_legPress, 40, [10], daysAgo: 0).single;
      final rated = plan.rated(set, Effort.easy, exercise: _legPress, settings: ProgressionSettings.preset(
          ExperienceLevel.beginner));
      expect(_copy(rated, _legPress).stacked, 'Finding your weight\nNext set: 45 kg');
      expect(_copy(rated, _legPress, nextSetKg: 47.5).stacked, 'Finding your weight\nNext set: 47.5 kg',
          reason: 'a weight set on the row by hand leads (F227)');
      expect(_copy(rated, _legPress, workDone: true, lastWorkKg: 50).stacked, 'Next time starts\nat 50 kg');
    });

    testWidgets('widthOf: the longer line; none for two lines taller than the 48 dp line (large text)',
        (tester) async {
      final copy = _copy(_plan(_legPress, press, const [], level: ExperienceLevel.intermediate), _legPress);
      expect(copy.stacked, 'Pick a weight for\n10–12, about 2 left.');
      final tryIt = _copy(_plan(_squat, item, hit, level: ExperienceLevel.intermediate), _squat);
      late double? stacked, plain, big, compact, tryPlain, tryStacked;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          stacked = SuggestionChip.widthOf(context, copy, ChipForm.stacked);
          plain = SuggestionChip.widthOf(context, copy, ChipForm.plain);
          compact = SuggestionChip.widthOf(context, tryIt, ChipForm.compact);
          tryPlain = SuggestionChip.widthOf(context, tryIt, ChipForm.plain);
          tryStacked = SuggestionChip.widthOf(context, tryIt, ChipForm.stacked);
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: Builder(builder: (context) {
              big = SuggestionChip.widthOf(context, copy, ChipForm.stacked);
              return const SizedBox();
            }),
          );
        }),
      ));
      expect(stacked, lessThan(plain!), reason: 'narrower on two lines');
      expect(big, isNull);
      expect(compact, lessThan(tryPlain!), reason: 'the plan alone is narrower, on one line');
      expect(tryStacked, isNull, reason: 'a suggestion to try has no two-line form');
      const none = SuggestionCopy(text: 'a', short: 'a', spoken: 'a', icon: Icons.add);
      late double? missing;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
        missing = SuggestionChip.widthOf(context, none, ChipForm.stacked);
        return const SizedBox();
      })));
      expect(missing, isNull);
    });
  });

  group('calibration (§4.8)', () {
    final press = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 10, max: 12, kg: 40);
    final settings = ProgressionSettings.preset(ExperienceLevel.beginner);

    test('the banner: "Finding your weight. Start with 100 kg.", on a machine the pin', () {
      final bar = _copy(_plan(_squat, _item(_squat), const []), _squat);
      expect((bar.text, bar.stacked, bar.short, bar.actionLabel), (
        'Finding your weight. Start with 100 kg.',
        'Finding your weight\nStart with 100 kg',
        'Start with 100 kg',
        null,
      ));
      final machine = _copy(_plan(_legPress, press, const []), _legPress);
      expect((machine.text, machine.stacked, machine.short), (
        'Pick a weight or pin for 10–12 reps.',
        'Pick a weight or pin\nfor 10–12 reps',
        'Pin for 10–12 reps',
      ), reason: 'no form leaves out the start weight, or the pin; the reps are the rows\' (F231)');
      expect(machine.spoken, 'Pick a weight or pin for 10 to 12 reps.');
    });

    test('after a rating, an edit, and with every set done', () {
      final plan = _plan(_legPress, press, const []);
      final set = _workout(_legPress, 40, [10], daysAgo: 0).single;
      final rated = plan.rated(set, Effort.easy, exercise: _legPress, settings: settings);
      expect(_copy(rated, _legPress).text, 'Finding your weight. Next set: 45 kg.');
      expect(_copy(rated, _legPress, nextSetKg: 50).text, 'Finding your weight. Next set: 50 kg.',
          reason: "the row's weight set by hand, as the dock shows it (F227)");
      expect(_copy(rated, _legPress, workDone: true, lastWorkKg: 50).text, 'Next time starts at 50 kg');
      // The last set hard and short of the reps: a step lighter (F238), in
      // words as long, and why for a screen reader.
      final eased = _copy(rated, _legPress, workDone: true, lastWorkKg: 50, nextTimeKg: 45);
      expect((eased.text, eased.short), ('Next time starts at 45 kg', 'Next time: 45 kg'));
      expect(eased.spoken,
          'Your last set was hard and short of the reps: next time starts a step easier, at 45 kg.');
      expect(progressionRuleText(rated.suggestion, press, WeightUnit.kg, level: ExperienceLevel.beginner,
              calibrating: true),
          endsWith('Your last set is where next time starts, a step lighter if it was hard and short.'));
    });

    test('rated on RPE, RIR or not at all: no promise of a next set, and why (F235)', () {
      final plan = _plan(_legPress, press, const []);
      SuggestionCopy on(EffortScale scale, {bool workDone = false}) => SuggestionCopy.of(
          SuggestionState(plan: plan, canToggle: true, workDone: workDone, lastWorkKg: workDone ? 40 : null),
          exercise: _legPress,
          unit: WeightUnit.kg,
          scale: scale);
      for (final (scale, why) in [
        (EffortScale.rpe, 'With RPE'),
        (EffortScale.rir, 'With RIR'),
        (EffortScale.off, 'With rating off'),
      ]) {
        final copy = on(scale);
        expect((copy.text, copy.short), ('Your numbers from here', 'Your numbers'), reason: '$scale');
        expect(copy.spoken, 'Finding your weight needs Easy / Good / Hard. $why, your numbers lead.');
      }
      expect(on(EffortScale.simple).short, 'Pin for 10–12 reps');
      expect(on(EffortScale.rpe, workDone: true).text, 'Next time starts at 40 kg', reason: 'what was found stands');
    });
  });

  group('reasons and the sheet', () {
    test('every reason in plain words, with its numbers', () {
      String words(ProgressionReason r, {WeightUnit unit = WeightUnit.kg}) => progressionReasonText(r, unit,
          nameOf: (id) => id == 'fedb-Pushups' ? 'Pushups' : id);
      expect(words(const ProgressionReason.topOfRange(reps: 12, fromKg: 8, toKg: 10)),
          'Last time every set reached 12 at 8 kg. Top of the range, so next is 10 kg.');
      expect(words(const ProgressionReason.hardHold(weightKg: 60)), 'Every rep, but it felt hard. 60 kg once more, then up.');
      expect(words(const ProgressionReason.missed(misses: 2, weightKg: 60)),
          'Short of the reps twice in a row. Same weight, 60 kg, to try again.');
      expect(words(const ProgressionReason.deload(misses: 3, fromKg: 60, toKg: 52.5)),
          'Short of the reps 3 times in a row. Down to 52.5 kg to build back up.');
      expect(words(const ProgressionReason.deload(misses: 3, fromKg: 20, toKg: 20)),
          'Short of the reps 3 times in a row, already at the lightest. Same weight.');
      expect(words(const ProgressionReason.longBreak(days: 30, factor: 0.9, fromKg: 100, toKg: 90)),
          "It's been 4 weeks. Easing in at 90%: 90 kg.");
      expect(words(const ProgressionReason.effort(topRpe: 7, targetRpe: 8, steps: 2, fromKg: 100, toKg: 105)),
          'Your hardest set was RPE 7, against a target of 8. Up to 105 kg.');
      expect(words(const ProgressionReason.harderVariant(exerciseId: 'fedb-Pushups', reps: 15)),
          'Every set reached 15 reps. Ready for the harder version: Pushups.');
      expect(words(const ProgressionReason.calibrated(weightKg: 45)),
          'Your first workout found 45 kg: you start from there.');
      expect(words(const ProgressionReason.calibrated(weightKg: 45, fromKg: 50, reps: 6, targetReps: 8)),
          'Your first workout found 45 kg: its last set, 50 kg × 6, was hard and short of 8 reps, so you start a '
          'step easier.');
      expect(words(const ProgressionReason.hitTarget(reps: [5, 5, 5], fromKg: 100, toKg: 105), unit: WeightUnit.lb),
          'Last time 3 × 5 at 220.5 lb: every rep. Next is 231.5 lb.');
    });

    test('read right after the workout (the summary\'s "Next time"), "Last time" is "Today"', () {
      String today(ProgressionReason r) => progressionReasonText(r, WeightUnit.kg, today: true);
      expect(today(const ProgressionReason.topOfRange(reps: 12, fromKg: 40, toKg: 45)),
          'Today every set reached 12 at 40 kg. Top of the range, so next is 45 kg.');
      expect(today(const ProgressionReason.hitTarget(reps: [5, 5, 5], fromKg: 60, toKg: 62.5)),
          'Today 3 × 5 at 60 kg: every rep. Next is 62.5 kg.');
      expect(today(const ProgressionReason.addReps(from: [10, 10, 10], to: [11, 11, 11], weightKg: 25)),
          'Today 3 × 10 at 25 kg. One more rep a set: 3 × 11.');
      expect(today(const ProgressionReason.missed(misses: 1, weightKg: 60)),
          'Today was short of the reps. Same weight, 60 kg, to try again.');
      expect(today(const ProgressionReason.incomplete(done: 2, target: 3, weightKg: 60)),
          'Today was 2 of 3 sets. Same weight, 60 kg, to finish all 3.');
      expect(today(const ProgressionReason.moreReps(from: [10, 9, 9], to: [10, 10, 9])),
          'Today 10, 9, 9. One more rep: 10, 10, 9.');
      expect(today(const ProgressionReason.calibrated(weightKg: 45, fromKg: 50, reps: 6, targetReps: 8)),
          'Today 50 kg × 6 was hard and short of 8 reps, so next time starts a step easier: 45 kg.');
    });

    test("the summary's plan and change words", () {
      final item = _item(_squat);
      final s = _plan(_squat, item, _workout(_squat, 100, [5, 5, 5])).suggestion;
      expect(suggestionPlanText(s, WeightUnit.kg), '105 kg × 5');
      expect(suggestionChangeText(s, WeightUnit.kg), '↑ 5 kg');
      expect(suggestionSpokenChange(s, WeightUnit.kg), '5 kg more than last time');
      expect(suggestionIcon(s), Icons.trending_up_rounded);
    });

    // C5: Pro's top set says what its top set did, and what its back-off
    // sets are, where the RPE rule's words say "your hardest set".
    test("Pro's top set: the top set's words, the back-off sets, and both in the plan", () {
      final item = _item(_squat, rule: ProgressionRule.topSet, reps: 5, max: 8)
          .copyWith(targetSets: 4, targetRpe: () => 8);
      final history = [
        for (final (i, (kg, rpe)) in [(100.0, 7.0), (90.0, 9.5), (90.0, 9.5), (90.0, 9.5)].indexed)
          SetEntry(
            id: 'top-$i',
            sessionId: 'top',
            exerciseId: _squat.id,
            actualReps: i == 0 ? 5 : 8,
            actualWeight: kg,
            setNumber: i + 1,
            rpe: rpe,
            loggedAt: _now.subtract(const Duration(days: 3)).add(Duration(minutes: i)),
          ),
      ];
      final plan = _plan(_squat, item, history, level: ExperienceLevel.intermediate);
      final s = plan.suggestion;
      expect(progressionReasonText(s.reason, WeightUnit.kg),
          'Your top set was RPE 7, against a target of 8. Up to 105 kg. Back-off sets at 95 kg.');
      expect(suggestionPlanText(s, WeightUnit.kg), '105 kg × 5, then 95 kg × 8');
      expect(_copy(plan, _squat).text, 'Try 105 kg × 5, then 95 kg × 8 (+5)');
      expect(progressionRuleText(s, item, WeightUnit.kg, level: ExperienceLevel.intermediate),
          'Your first set is the top set: its weight follows how hard it felt, against a target of RPE 8. '
          'Easier adds weight, harder holds it, RPE 10 takes 5 kg off. '
          'The sets after it are back-off sets, about 90% of it.');
    });

    test("an assisted top set's help goes down as the step up, and up after RPE 10", () {
      String text(int steps, double toKg) => progressionReasonText(
          ProgressionReason.topSet(
              reason: ProgressionReason.effort(
                  topRpe: steps < 0 ? 10 : 7, targetRpe: 8, steps: steps, fromKg: 25, toKg: toKg)),
          WeightUnit.kg,
          assisted: true);
      expect(text(2, 20), 'Your top set was RPE 7, against a target of 8. Down to 20 kg of help.');
      expect(text(-1, 30), 'Your top set was RPE 10. Up to 30 kg of help.');
      expect(text(0, 25), 'Your top set was RPE 7. Same weight, 25 kg of help.');
    });

    test('the rule in words, and the cap', () {
      final item = _item(_squat);
      final s = _plan(_squat, item, _workout(_squat, 100, [5, 5, 5])).suggestion;
      expect(progressionRuleText(s, item, WeightUnit.kg, level: ExperienceLevel.beginner),
          'Each workout you get every rep of 3 × 5, the weight goes up 5 kg. '
          'Short of the reps three workouts in a row, and it comes down about 10%.');
      expect(progressionCapText(s, WeightUnit.kg), 'Never more than one step (5 kg) at a time.');

      final press = _item(_legPress, rule: ProgressionRule.doubleProgression, reps: 10, max: 12, kg: 40);
      final d = _plan(_legPress, press, _workout(_legPress, 40, [12, 12, 12]), level: ExperienceLevel.intermediate)
          .suggestion;
      expect(progressionRuleText(d, press, WeightUnit.kg, level: ExperienceLevel.intermediate),
          'Add reps within 10–12. When every set reaches 12 (if it felt RPE 9.5 or easier), the weight goes up '
          '5 kg and the reps start again at 10.');
      expect(progressionRuleText(d, press, WeightUnit.kg, level: ExperienceLevel.beginner),
          'Add reps within 10–12. When every set reaches 12, the weight goes up 5 kg and the reps start again at 10.');
    });
  });
}
