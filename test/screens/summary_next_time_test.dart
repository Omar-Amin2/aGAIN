// The workout summary's P5b parts (roadmap §4.4 "Targets at finish", §4.7
// "UI", §4.10, §4.13): "Next time" from the history with the workout in
// it; a Beginner's targets applied in one transaction with "Targets
// updated: … · Undo" (never silent, hevy §7.5); Intermediate's unticked
// derived rows, a rep range moving only its weight (hevy §2.17); the
// one-time question about suggestions on the lifter's own routines; and
// the one level-up card.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/nudge_queue.dart';
import 'package:workout_tracker/services/routine_change_set.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/widgets/level_up_card.dart';
import 'package:workout_tracker/widgets/next_time_list.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

final _routine = Routine(id: 'r-a', name: 'Full Body A', createdAt: DateTime(2026));

RoutineExercise _item(String exerciseId, int order,
        {int sets = 3, int reps = 8, int? max = 12, double kg = 40, ProgressionRule? rule}) =>
    RoutineExercise(
      id: 'item-$exerciseId',
      routineId: _routine.id,
      exerciseId: exerciseId,
      targetSets: sets,
      targetReps: reps,
      targetRepsMax: max,
      targetWeight: kg,
      orderInRoutine: order,
      progression: rule,
    );

const _press = 'seed-leg-press';
const _pulldown = 'seed-lat-pulldown';
const _crunch = 'seed-cable-crunch';
const _bench = 'seed-bench-press';
const _squat = 'seed-back-squat';
const _curl = 'seed-bicep-curl';

var _workouts = 0;

/// A finished workout of [_routine] (or [routineId]) [daysAgo] days ago
/// (today: an hour ago), [lifts] giving each exercise's sets as
/// (kg, reps). Returns its id. History reloads.
Future<String> _workout(AppHarness app, Map<String, List<(double, int)>> lifts,
    {int daysAgo = 0, String? routineId = 'r-a', double? rpe}) async {
  final id = 'w${_workouts++}';
  final date = DateTime.now().subtract(Duration(days: daysAgo, hours: 1));
  await app.sessions.insertSession(WorkoutSession(id: id, date: date, durationSeconds: 0, routineId: routineId));
  var n = 0;
  for (final MapEntry(key: exercise, value: sets) in lifts.entries) {
    for (final (i, (kg, reps)) in sets.indexed) {
      await app.sessions.insertSet(SetEntry(
        id: '$id-${n++}',
        sessionId: id,
        exerciseId: exercise,
        actualReps: reps,
        actualWeight: kg,
        setNumber: i + 1,
        rpe: rpe,
        loggedAt: date.add(Duration(minutes: n)),
      ));
    }
  }
  await app.sessions.finishSession(id, 2700, date.add(const Duration(minutes: 45)));
  await app.history.load();
  return id;
}

List<(double, int)> _x3(double kg, int reps) => [(kg, reps), (kg, reps), (kg, reps)];

/// Opens workout [id]'s summary over the tabs, as finishing does.
Future<void> _open(WidgetTester tester, String id) async {
  Navigator.of(tester.element(find.byType(MainShell)))
      .pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(id))
      .ignore();
  await tester.pumpAndSettle();
  expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
}

Future<void> _done(WidgetTester tester) async {
  await tester.tap(find.text('Done'));
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) =>
    tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).last);

double _target(RoutineStore routines, String exerciseId) =>
    routines.itemsFor(_routine.id).firstWhere((i) => i.exerciseId == exerciseId).targetWeight;

void main() {
  setUpAll(loadAppFonts);

  group('Beginner: targets follow "Next time" by themselves, with Undo', () {
    testWidgets('the list, the line and the routine; Undo puts the targets back', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await app.routines.save(_routine, [
        _item(_press, 0),
        _item(_pulldown, 1, kg: 25),
        _item(_crunch, 2, sets: 2, reps: 10, max: 15, kg: 10),
      ]);
      final id = await _workout(app, {_press: _x3(40, 12), _pulldown: _x3(25, 10)});
      await _open(tester, id);

      expect(find.text('Next time'), findsOneWidget);
      expect(find.text('45 kg × 8 · +5 kg'), findsOneWidget);
      expect(find.text('Today every set reached 12 at 40 kg. Top of the range, so next is 45 kg.'), findsOneWidget);
      expect(find.text('25 kg × 11 · +1 rep a set'), findsOneWidget);
      expect(find.text('Today 3 × 10 at 25 kg. One more rep a set: 3 × 11.'), findsOneWidget);
      expect(find.text('Cable Crunch'), findsNothing, reason: 'skipped today: nothing new to say');
      expect(find.bySemanticsLabel(RegExp(r'^Leg Press next time: 45 kg × 8\. Today every set reached 12')),
          findsOneWidget);

      // Applied as the summary opened, and said so (never silent).
      await _scrollTo(tester, find.text('Targets updated: Leg Press 45 kg'));
      expect(find.text('Undo'), findsOneWidget);
      expect(_target(app.routines, _press), 45);
      expect(_target(app.routines, _pulldown), 25, reason: 'more reps, the same weight: no change');
      final ids = app.routines.itemsFor(_routine.id).map((i) => i.id).toList();
      final stored = RoutineStore(RoutineRepository(app.db.db));
      await stored.load();
      expect(stored.itemsFor(_routine.id).firstWhere((i) => i.exerciseId == _press).targetWeight, 45);
      expect(stored.itemsFor(_routine.id).firstWhere((i) => i.exerciseId == _press).targetRepsMax, 12,
          reason: 'weights only: the range stays');

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Targets kept as they were'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      expect(_target(app.routines, _press), 40);
      expect(app.routines.itemsFor(_routine.id).map((i) => i.id), ids, reason: 'items keep their ids');
    });

    testWidgets('end to end: a workout finished at the suggestion moves the target as the summary opens',
        (tester) async {
      final s = await pumpSession(tester,
          routine: _routine,
          items: [_item(_press, 0)],
          prefs: {'training.level': 'beginner'},
          beforeStart: (app) => _workout(app, {_press: _x3(40, 12)}, daysAgo: 3));
      expect(find.textContaining('↑ 5 kg'), findsOneWidget, reason: "the workout's plan: 45 kg × 8");
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byType(LogSetButton));
        await tester.pumpAndSettle();
      }
      expect(s.controller.exercises.single.sets.map((e) => e.actualWeight), [45, 45, 45]);
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();

      expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
      expect(find.text('45 kg × 9 · +1 rep a set'), findsOneWidget);
      expect(find.text('Today 3 × 8 at 45 kg. One more rep a set: 3 × 9.'), findsOneWidget);
      await _scrollTo(tester, find.text('Targets updated: Leg Press 45 kg'));
      expect(_target(s.app.routines, _press), 45);
    });

    testWidgets("a failed write says nothing changed, with Try again; an Undo that fails keeps the targets",
        (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await app.routines.save(_routine, [_item(_press, 0)]);
      final id = await _workout(app, {_press: _x3(40, 12)});
      const fail = "CREATE TRIGGER fail_targets BEFORE UPDATE ON routine_exercises "
          "BEGIN SELECT RAISE(ABORT, 'test'); END";
      await app.db.db.execute(fail);
      await _open(tester, id);
      await _scrollTo(tester, find.text("Couldn't update the targets"));
      expect(_target(app.routines, _press), 40);
      expect(find.text('45 kg × 8 · +5 kg'), findsOneWidget, reason: '"Next time" still says it');

      await app.db.db.execute('DROP TRIGGER fail_targets');
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Targets updated: Leg Press 45 kg'), findsOneWidget);
      expect(_target(app.routines, _press), 45);

      await app.db.db.execute(fail);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Targets updated: Leg Press 45 kg'), findsOneWidget);
      expect(find.text("Couldn't undo the targets. Please try again."), findsOneWidget);
      expect(_target(app.routines, _press), 45);
    });

    testWidgets("today's derived target rows give way to it; a lift with no rule keeps its row", (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await app.routines.save(_routine, [
        _item(_bench, 0, reps: 5, max: null, kg: 60),
        _item(_curl, 1, reps: 10, max: null, kg: 10, rule: ProgressionRule.none),
      ]);
      final id = await _workout(app, {_bench: _x3(62.5, 5), _curl: _x3(12.5, 10)});
      await _open(tester, id);

      await _scrollTo(tester, find.text('Targets updated: Barbell Bench Press 65 kg'));
      expect(find.text('Dumbbell Bicep Curl'), findsNothing, reason: 'rule none: nothing next time');
      await _scrollTo(tester, find.text('Update Full Body A?'));
      expect(find.text('1 change · 0 selected · Details'), findsOneWidget);
      await tester.tap(find.text('Update Full Body A?'));
      await tester.pumpAndSettle();
      expect(find.text('Dumbbell Bicep Curl: 10 × 12.5 kg (was 10 × 10 kg)'), findsOneWidget);
      expect(find.textContaining('Barbell Bench Press: 5 ×'), findsNothing,
          reason: '62.5 from today would undercut the 65 just applied');
      expect(_target(app.routines, _bench), 65);
    });

    testWidgets('an exercise switched after sets: "Next time" is the one the routine will have', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await app.routines.save(_routine, [_item(_press, 0), _item(_pulldown, 1, kg: 25)]);
      // One leg press set at 45, then Back Squat for the two left.
      final id = await _workout(app, {
        _press: [(45, 12)],
        _squat: [(60, 10), (60, 10)],
        _pulldown: _x3(25, 12),
      });
      final plan = SessionPlan(const [
        PlannedExercise(exerciseId: _press, itemId: 'item-$_press', rows: [SetType.normal], restSeconds: 90),
        PlannedExercise(
            exerciseId: _squat, replaces: 'item-$_press', rows: [SetType.normal, SetType.normal], restSeconds: 90),
        PlannedExercise(
            exerciseId: _pulldown,
            itemId: 'item-$_pulldown',
            rows: [SetType.normal, SetType.normal, SetType.normal],
            restSeconds: 90),
      ]);
      Navigator.of(tester.element(find.byType(MainShell)))
          .pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(id, plan: plan))
          .ignore();
      await tester.pumpAndSettle();

      Finder listed(String name) => find.descendant(of: find.byType(NextTimeList), matching: find.text(name));
      expect(listed('Back Squat'), findsOneWidget, reason: 'the replace is ticked: the routine will train it');
      expect(listed('Leg Press'), findsNothing, reason: 'about to be dropped');
      expect(listed('Lat Pulldown'), findsOneWidget);
      await _scrollTo(tester, find.text('Targets updated: Lat Pulldown 30 kg'));
      expect(_target(app.routines, _press), 40, reason: "the old exercise's target isn't moved");

      await _scrollTo(tester, find.text('Update routine'));
      await tester.tap(find.text('Update routine'));
      await tester.pumpAndSettle();
      final items = app.routines.itemsFor(_routine.id);
      expect([for (final i in items) i.exerciseId], [_squat, _pulldown]);
      expect(items.first.targetWeight, 60, reason: "the replace's: today's numbers on it");
      expect(_target(app.routines, _pulldown), 30, reason: 'the targets line and the change set both kept');
      expect(listed('Back Squat'), findsOneWidget, reason: 'worked out again from the routine as saved');
      expect(listed('Leg Press'), findsNothing);
    });

    /// A Beginner's workout of Leg Press then Lat Pulldown ([pulldowns]
    /// sets of it), the press switched to Back Squat after one set, and its
    /// summary.
    Future<AppHarness> switchedAfterASet(WidgetTester tester, {int pulldowns = 3}) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await app.routines.save(_routine, [_item(_press, 0), _item(_pulldown, 1, kg: 25)]);
      final id = await _workout(app, {
        _press: [(45, 12)],
        _squat: [(60, 10), (60, 10)],
        _pulldown: [for (var i = 0; i < pulldowns; i++) (25.0, 12)],
      });
      final plan = SessionPlan([
        const PlannedExercise(exerciseId: _press, itemId: 'item-$_press', rows: [SetType.normal], restSeconds: 90),
        const PlannedExercise(
            exerciseId: _squat, replaces: 'item-$_press', rows: [SetType.normal, SetType.normal], restSeconds: 90),
        PlannedExercise(
            exerciseId: _pulldown,
            itemId: 'item-$_pulldown',
            rows: List.filled(pulldowns, SetType.normal),
            restSeconds: 90),
      ]);
      Navigator.of(tester.element(find.byType(MainShell)))
          .pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(id, plan: plan))
          .ignore();
      await tester.pumpAndSettle();
      return app;
    }

    Finder listed(String name) => find.descendant(of: find.byType(NextTimeList), matching: find.text(name));

    testWidgets("the replace not taken (Keep routine as is, or unticked): the press stays, and its target follows",
        (tester) async {
      final app = await switchedAfterASet(tester);
      expect(listed('Back Squat'), findsOneWidget);
      await _scrollTo(tester, find.text('Keep routine as is'));
      await tester.tap(find.text('Keep routine as is'));
      await tester.pumpAndSettle();
      expect(listed('Leg Press'), findsOneWidget, reason: 'the routine kept it');
      expect(listed('Back Squat'), findsNothing);
      expect(_target(app.routines, _press), 45, reason: "Next time's weight: today's 45, sets to finish");
      await _scrollTo(tester, find.text('Targets updated: Lat Pulldown 30 kg, Leg Press 45 kg'));

      // Undo puts both back.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((_target(app.routines, _press), _target(app.routines, _pulldown)), (40, 25));
    });

    testWidgets('the replace unticked, the rest updated: the same', (tester) async {
      // A 4th pulldown set: a change of its own to save.
      final app = await switchedAfterASet(tester, pulldowns: 4);
      await _scrollTo(tester, find.text('Update Full Body A?'));
      await tester.tap(find.text('Update Full Body A?'));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.textContaining('Replace Leg Press with Back Squat'));
      await tester.tap(find.textContaining('Replace Leg Press with Back Squat'));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('Update routine'));
      await tester.tap(find.text('Update routine'));
      await tester.pumpAndSettle();
      final items = app.routines.itemsFor(_routine.id);
      expect([for (final i in items) i.exerciseId], [_press, _pulldown]);
      expect(items.last.targetSets, 4, reason: 'the change that was ticked');
      expect(listed('Leg Press'), findsOneWidget);
      expect(_target(app.routines, _press), 45);
    });

    testWidgets("the update's Undo (F60): the press comes back, the pulldown keeps the targets line's 30 kg",
        (tester) async {
      final app = await switchedAfterASet(tester);
      await _scrollTo(tester, find.text('Targets updated: Lat Pulldown 30 kg'));
      await _scrollTo(tester, find.text('Update routine'));
      await tester.tap(find.text('Update routine'));
      await tester.pumpAndSettle();
      expect([for (final i in app.routines.itemsFor(_routine.id)) i.exerciseId], [_squat, _pulldown]);

      final undo = find.bySemanticsLabel('Undo the routine update');
      await _scrollTo(tester, undo);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(find.text('Full Body A back as it was'), findsOneWidget);
      expect(undo, findsNothing);
      expect([for (final i in app.routines.itemsFor(_routine.id)) i.exerciseId], [_press, _pulldown]);
      expect(_target(app.routines, _pulldown), 30, reason: "the targets line's, written before the update");
      expect(listed('Leg Press'), findsOneWidget, reason: 'Next time follows the routine as it is again');
      expect(_target(app.routines, _press), 45, reason: "its target follows Next time, as Keep routine as is's does");

      // The targets line's own Undo still puts its targets back.
      await _scrollTo(tester, find.text('Targets updated: Lat Pulldown 30 kg, Leg Press 45 kg'));
      await tester.tap(find.bySemanticsLabel('Undo the target updates'));
      await tester.pumpAndSettle();
      expect((_target(app.routines, _press), _target(app.routines, _pulldown)), (40, 25));
    });

    testWidgets("the update's Undo takes out an exercise it added, and keeps everything else", (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(_routine, [_item(_press, 0)]);
      final id = await _workout(app, {_press: _x3(40, 10), _curl: _x3(10, 12)});
      await _open(tester, id);
      await _scrollTo(tester, find.text('Update routine'));
      await tester.tap(find.text('Update routine'));
      await tester.pumpAndSettle();
      expect([for (final i in app.routines.itemsFor(_routine.id)) i.exerciseId], [_press, _curl]);
      final press = app.routines.itemsFor(_routine.id).first.toMap();

      final undo = find.bySemanticsLabel('Undo the routine update');
      await _scrollTo(tester, undo);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(app.routines.itemsFor(_routine.id).map((i) => i.toMap()), [press]);
    });

    testWidgets('an older workout\'s summary has no "Next time" and moves nothing', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await app.routines.save(_routine, [_item(_press, 0)]);
      final old = await _workout(app, {_press: _x3(40, 12)}, daysAgo: 3);
      await _workout(app, {_press: _x3(40, 10)});
      await _open(tester, old);
      expect(find.text('Next time'), findsNothing);
      expect(find.textContaining('Targets updated'), findsNothing);
      expect(_target(app.routines, _press), 40);
    });
  });

  group('Intermediate', () {
    testWidgets('opted in: "Next time" to use in the workout; derived rows unticked, a range moves its weight only',
        (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate', 'training.suggestOwnRoutines': true});
      await app.routines.save(_routine, [
        _item(_bench, 0, reps: 5, max: null, kg: 60),
        _item(_press, 1),
      ]);
      final id = await _workout(app, {_bench: _x3(62.5, 5), _press: _x3(45, 10)});
      await _open(tester, id);

      expect(find.text('62.5 kg × 6 · +1 rep a set'), findsOneWidget, reason: 'double for their own routine');
      expect(find.text('45 kg × 11 · +1 rep a set'), findsOneWidget);
      expect(find.byType(TargetsLine), findsNothing, reason: 'nothing applies itself');
      expect(find.byType(OwnRoutineSuggestionsCard), findsNothing, reason: 'already answered');

      await _scrollTo(tester, find.text('Update Full Body A?'));
      expect(find.text('2 changes · 0 selected · Details'), findsOneWidget);
      await tester.tap(find.text('Update Full Body A?'));
      await tester.pumpAndSettle();
      for (final row in [
        'Barbell Bench Press: 5 × 62.5 kg (was 5 × 60 kg)',
        'Leg Press: 8 × 45 kg (was 8 × 40 kg)',
      ]) {
        final tile = find.widgetWithText(CheckboxListTile, row);
        expect(tile, findsOneWidget, reason: row);
        expect(tester.widget<CheckboxListTile>(tile).value, isFalse, reason: 'derived: unticked');
      }
      expect(find.text("Most of today's sets"), findsNWidgets(2));
      expect(_target(app.routines, _bench), 60);
      expect(_target(app.routines, _press), 40);
    });

    testWidgets('asked once: Turn on stores it and fills in "Next time"; the next summary doesn\'t ask',
        (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate'});
      await app.routines.save(_routine, [_item(_bench, 0, reps: 5, max: null, kg: 60)]);
      final id = await _workout(app, {_bench: _x3(62.5, 5)});
      await _open(tester, id);

      expect(find.text('Want weight suggestions on your own routines?'), findsOneWidget);
      expect(find.text('Next time'), findsNothing, reason: 'no suggestions on their own routine yet');
      expect(app.training.suggestOwnRoutinesAsked, isTrue, reason: 'asked by showing it');
      expect(app.training.suggestOwnRoutines, isNull);

      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(app.training.suggestOwnRoutines, isTrue);
      expect(find.text('Suggestions are on for your own routines.'), findsOneWidget);
      expect(find.text('Change in Training settings'), findsOneWidget);
      // The link is under the words, not beside them (owner, 25 Oct: beside,
      // it left the words a few letters a line).
      final words = tester.getRect(find.text('Suggestions are on for your own routines.'));
      final link = tester.getRect(find.text('Change in Training settings'));
      expect(link.top, greaterThanOrEqualTo(words.bottom), reason: 'under');
      expect(words.height, lessThan(3 * 24), reason: 'at most two lines on a phone');
      expect(find.text('Next time'), findsOneWidget);
      expect(find.text('62.5 kg × 6 · +1 rep a set'), findsOneWidget);

      await _done(tester);
      final next = await _workout(app, {_bench: _x3(62.5, 6)});
      await _open(tester, next);
      expect(find.byType(OwnRoutineSuggestionsCard), findsNothing);
      expect(find.text('62.5 kg × 7 · +1 rep a set'), findsOneWidget);
    });

    testWidgets('No thanks stores no, and says where to change it', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'advanced'});
      await app.routines.save(_routine, [_item(_bench, 0, reps: 5, max: null, kg: 60)]);
      await _open(tester, await _workout(app, {_bench: _x3(62.5, 5)}));
      await tester.tap(find.text('No thanks'));
      await tester.pumpAndSettle();
      expect(app.training.suggestOwnRoutines, isFalse);
      expect(find.text('No suggestions on your own routines.'), findsOneWidget);
      expect(find.text('Next time'), findsNothing);
      // Where to change it is one tap away.
      await tester.tap(find.text('Change in Training settings'));
      await tester.pumpAndSettle();
      expect(find.byType(TrainingSettingsScreen), findsOneWidget);
    });

    testWidgets("left unanswered, it isn't asked again (and stays unanswered)", (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate'});
      await app.routines.save(_routine, [_item(_bench, 0, reps: 5, max: null, kg: 60)]);
      await _open(tester, await _workout(app, {_bench: _x3(62.5, 5)}));
      expect(find.byType(OwnRoutineSuggestionsCard), findsOneWidget);
      await _done(tester);
      await _open(tester, await _workout(app, {_bench: _x3(62.5, 5)}));
      expect(find.byType(OwnRoutineSuggestionsCard), findsNothing);
      expect(app.training.suggestOwnRoutines, isNull);
      expect(app.training.suggestOwnRoutinesAsked, isTrue);
    });

    testWidgets("not asked when it changes nothing: a program's own rules, a freeform workout, a Beginner",
        (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate'});
      await app.routines.save(_routine, [_item(_press, 0, rule: ProgressionRule.doubleProgression)]);
      await _open(tester, await _workout(app, {_press: _x3(40, 12)}));
      expect(find.byType(OwnRoutineSuggestionsCard), findsNothing);
      expect(find.text('45 kg × 8 · +5 kg'), findsOneWidget, reason: "the program's rule suggests anyway");
      await _done(tester);
      await _open(tester, await _workout(app, {_press: _x3(40, 12)}, routineId: null));
      expect(find.byType(OwnRoutineSuggestionsCard), findsNothing);
      expect(app.training.suggestOwnRoutinesAsked, isFalse);
      await _done(tester);

      await app.training.setLevel(ExperienceLevel.beginner);
      await app.routines.save(_routine, [_item(_press, 0)]);
      await _open(tester, await _workout(app, {_press: _x3(45, 8)}));
      expect(find.byType(OwnRoutineSuggestionsCard), findsNothing);
      expect(app.training.suggestOwnRoutinesAsked, isFalse);
    });
  });

  group('the offer to use suggestions automatically (F234)', () {
    /// Workout [id]'s summary, as finishing opens it, its bench card's
    /// suggestion taken with Use or not ([used]; null: none offered), and
    /// a leg press card's ([press]) when given.
    Future<void> openTaken(WidgetTester tester, String id, {bool? used = true, bool? press}) async {
      PlannedExercise card(String exerciseId, bool? used) => PlannedExercise(
          exerciseId: exerciseId,
          itemId: 'item-$exerciseId',
          rows: const [SetType.normal, SetType.normal, SetType.normal],
          restSeconds: 90,
          suggestionUsed: used);
      Navigator.of(tester.element(find.byType(MainShell)))
          .pushNamed(AppRoutes.workoutSummary,
              arguments: WorkoutSummaryScreen.arguments(id,
                  plan: SessionPlan([card(_bench, used), if (press != null) card(_press, press)])))
          .ignore();
      await tester.pumpAndSettle();
    }

    /// An Intermediate who answered the own-routines question, [run]
    /// workouts in a row into taking every suggestion.
    Future<AppHarness> lifter(WidgetTester tester, {int run = 2, String level = 'intermediate'}) async {
      final app = await pumpApp(tester, prefs: {
        'training.level': level,
        'training.suggestOwnRoutines': true,
        'training.suggestionsUsedRun': run,
      });
      await app.routines.save(_routine, [_item(_bench, 0, reps: 5, max: null, kg: 60), _item(_press, 1)]);
      return app;
    }

    testWidgets('the third workout in a row with every suggestion used offers it; Turn on turns it on',
        (tester) async {
      final app = await lifter(tester);
      await openTaken(tester, await _workout(app, {_bench: _x3(62.5, 5)}));
      await _scrollTo(tester, find.text('Start workouts at the suggestions from now on?'));
      expect(find.textContaining('You used every suggestion in your last 3 workouts.'), findsOneWidget);
      expect(app.training.suggestionsUsedRun, 3);
      expect(app.training.autoSuggestionsOffered, isTrue, reason: 'offered by showing it');
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(app.training.isOn(Feature.autoApplyProgression), isTrue);
      expect(find.text('From your next workout, suggestions are used automatically.'), findsOneWidget);
      await tester.tap(find.text('Change in Training settings'));
      await tester.pumpAndSettle();
      expect(find.byType(TrainingSettingsScreen), findsOneWidget);
    });

    testWidgets("a suggestion left unused starts the count again; one that offered none doesn't count",
        (tester) async {
      final app = await lifter(tester);
      await openTaken(tester, await _workout(app, {_bench: _x3(62.5, 5), _press: _x3(40, 12)}), press: false);
      expect(find.byType(AutoSuggestionsCard), findsNothing);
      expect(app.training.suggestionsUsedRun, 0);
      await _done(tester);
      await app.training.noteSuggestionsUsed(all: true);
      await app.training.noteSuggestionsUsed(all: true);
      await openTaken(tester, await _workout(app, {_bench: _x3(62.5, 5)}), used: null);
      expect(find.byType(AutoSuggestionsCard), findsNothing, reason: 'nothing to use: still 2');
      expect(app.training.suggestionsUsedRun, 2);
    });

    testWidgets('No thanks keeps it off; it is offered once', (tester) async {
      final app = await lifter(tester, level: 'advanced');
      await openTaken(tester, await _workout(app, {_bench: _x3(62.5, 5)}));
      await _scrollTo(tester, find.text('No thanks'));
      await tester.tap(find.text('No thanks'));
      await tester.pumpAndSettle();
      expect(app.training.isOn(Feature.autoApplyProgression), isFalse);
      expect(find.text("You'll keep choosing them with Use."), findsOneWidget);
      await _done(tester);
      await openTaken(tester, await _workout(app, {_bench: _x3(62.5, 5)}));
      expect(find.byType(AutoSuggestionsCard), findsNothing);
    });

    testWidgets('not for a Beginner, whose suggestions apply by themselves (Undo pressed or not)', (tester) async {
      final app = await lifter(tester, run: 5, level: 'beginner');
      await openTaken(tester, await _workout(app, {_bench: _x3(62.5, 5)}));
      expect(find.byType(AutoSuggestionsCard), findsNothing);
      expect(app.training.autoSuggestionsOffered, isFalse);
    });
  });

  group('the level-up card', () {
    /// A Beginner 7 weeks in, with 10 workouts hitting 3 × 5 at 60 kg and
    /// three (today's the last) where squat and bench both missed: ready.
    Future<(AppHarness, String)> ready(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
      final app = await pumpApp(tester, prefs: {
        'training.level': 'beginner',
        'training.levelSetAt': DateTime.now().subtract(const Duration(days: 49)).millisecondsSinceEpoch,
        ...prefs,
      });
      await app.routines.save(_routine, [
        _item(_squat, 0, reps: 5, max: null, kg: 60),
        _item(_bench, 1, reps: 5, max: null, kg: 60),
      ]);
      for (var i = 0; i < 10; i++) {
        await _workout(app, {_squat: _x3(60, 5), _bench: _x3(60, 5)}, daysAgo: 5 + i * 4);
      }
      await _workout(app, {_squat: _x3(60, 4), _bench: _x3(60, 4)}, daysAgo: 2);
      await _workout(app, {_squat: _x3(60, 4), _bench: _x3(60, 4)}, daysAgo: 1);
      final today = await _workout(app, {_squat: _x3(60, 4), _bench: _x3(60, 4)});
      return (app, today);
    }

    testWidgets('why, what Intermediate adds, and Not now for 28 days; shown once is counted', (tester) async {
      final (app, today) = await ready(tester);
      await _open(tester, today);
      await _scrollTo(tester, find.text('Ready for Intermediate?'));
      expect(
          find.text('13 workouts in 7 weeks, and Back Squat and Barbell Bench Press missed their reps 3 workouts '
              'in a row.'),
          findsOneWidget);
      expect(
          find.text('Intermediate adds rep ranges, RPE, rest per exercise, set types and strength charts. '
              "Your routines and history don't change."),
          findsOneWidget);
      expect(app.training.levelUpCount(ExperienceLevel.beginner), 1);
      expect(app.training.levelUpLastShownAt, isNotNull);
      expect(app.prefs.getString(NudgeQueue.kLastShown), 'levelUp@workoutSummary');

      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Not now, then. Turn Intermediate features on or off any time in Settings › Workout.'),
          findsOneWidget);
      expect(find.text('Open Workout settings'), findsOneWidget, reason: 'one tap there, not a path');
      final snoozed = app.training.levelUpSnoozedUntil!;
      expect(snoozed.difference(DateTime.now()).inDays, inInclusiveRange(27, 28));
      expect(app.training.level, ExperienceLevel.beginner, reason: 'never automatic');

      // The next summary: snoozed (and too soon after the last card anyway).
      await _done(tester);
      await _open(tester, await _workout(app, {_squat: _x3(60, 4)}));
      expect(find.byType(LevelUpCard), findsNothing);
    });

    testWidgets('Preview & switch opens the switch sheet; Cancel keeps the level, Switch changes it',
        (tester) async {
      final (app, today) = await ready(tester);
      await _open(tester, today);
      await _scrollTo(tester, find.text('Preview & switch'));
      await tester.tap(find.text('Preview & switch'));
      await tester.pumpAndSettle();
      expect(find.byType(LevelSwitchSheet), findsOneWidget);
      expect(find.text('Switch to Intermediate?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(app.training.level, ExperienceLevel.beginner);
      expect(find.text('Ready for Intermediate?'), findsOneWidget);

      await tester.tap(find.text('Preview & switch'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Switch to Intermediate'));
      await tester.pumpAndSettle();
      expect(app.training.level, ExperienceLevel.intermediate);
      expect(find.text('Ready for Intermediate?'), findsNothing, reason: 'done its job');
      expect(find.text('Preview & switch'), findsNothing);
      expect(find.text("You're on Intermediate now."), findsOneWidget);
    });

    testWidgets("one nudge a summary: the late rest-alert card goes first; none once today's is used",
        (tester) async {
      final (app, today) = await ready(tester);
      await app.settings.nudges.request(Nudge.lateRestAlerts);
      await _open(tester, today);
      await _scrollTo(tester, find.text('Rest alerts were late on this phone.'));
      expect(find.byType(LevelUpCard), findsNothing);
      expect(app.training.levelUpCount(ExperienceLevel.beginner), 0, reason: 'not shown, not counted');
      await _done(tester);
      // Today's one nudge has been shown: the level-up waits for another day.
      await _open(tester, await _workout(app, {_squat: _x3(60, 4)}));
      expect(find.byType(LevelUpCard), findsNothing);
    });

    testWidgets('never in the first 8 weeks after switching down, never at its 2nd showing\'s limit',
        (tester) async {
      final (app, today) = await ready(tester, prefs: {
        'training.levelUp.switchedDownAt': DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch,
      });
      await _open(tester, today);
      expect(find.byType(LevelUpCard), findsNothing);
      await _done(tester);
      await app.prefs.remove('training.levelUp.switchedDownAt');
      await app.prefs.setInt('training.levelUp.count.beginner', 2);
      await _open(tester, today);
      expect(find.byType(LevelUpCard), findsNothing);
    });
  });

  testWidgets('fits a 360 dp phone at 200% text, with 48 dp labelled targets', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640), prefs: {
      'training.level': 'beginner',
      'training.levelSetAt': DateTime.now().subtract(const Duration(days: 49)).millisecondsSinceEpoch,
      'training.flag.restControls': true,
      'training.flag.strengthCharts': true,
    });
    await app.routines.save(_routine, [
      _item(_press, 0),
      _item(_bench, 1, reps: 5, max: null, kg: 60),
    ]);
    for (var i = 0; i < 12; i++) {
      await _workout(app, {_press: _x3(40, 10), _bench: _x3(60, 5)}, daysAgo: 4 + i * 3);
    }
    await _open(tester, await _workout(app, {_press: _x3(40, 12), _bench: _x3(60, 5)}));
    final list = tester.state<ScrollableState>(find.byType(Scrollable).last);
    for (final f in [find.byType(NextTimeList), find.byType(TargetsLine), find.byType(LevelUpCard)]) {
      await _scrollTo(tester, f);
      expect(tester.takeException(), isNull);
    }
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g), reason: g.description);
    }
  });
}
