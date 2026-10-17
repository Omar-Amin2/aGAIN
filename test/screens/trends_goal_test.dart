import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/goal_repository.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/state/goal_store.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/utils/validators.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

/// Opens Trends › Goals.
Future<void> _openGoals(WidgetTester tester) async {
  await tester.tap(find.text('Trends'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(Tab, 'Goals'));
  await tester.pumpAndSettle();
}

/// Opens Trends › Goals and the New goal sheet.
Future<void> _openGoalSheet(WidgetTester tester) async {
  await _openGoals(tester);
  await tester.tap(find.widgetWithText(TextButton, 'Add goal'));
  await tester.pumpAndSettle();
  expect(find.text('New goal'), findsOneWidget);
}

Slider _slider(WidgetTester tester) => tester.widget<Slider>(find.byType(Slider));

/// Drags the weekly slider all the way to one end.
Future<void> _slideTo(WidgetTester tester, {required bool max}) async {
  await tester.drag(find.byType(Slider), Offset(max ? 1000 : -1000, 0));
  await tester.pumpAndSettle();
}

Finder get _exerciseMenu => find.byType(DropdownMenu<String>);
Finder _entry(String name) => find.widgetWithText(MenuItemButton, name);

/// Opens the goal's ⋯ menu and picks [action].
Future<void> _menu(WidgetTester tester, String action) async {
  await tester.tap(find.byTooltip('Goal options'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(action).last);
  await tester.pumpAndSettle();
}

void main() {
  test('weekly goals take whole numbers from 1', () {
    expect(Validators.wholeNumber('3', max: 14), isNull);
    expect(Validators.wholeNumber(' 14 ', max: 14), isNull);
    expect(Validators.wholeNumber('0.4', max: 14), 'Enter a whole number');
    expect(Validators.wholeNumber('2,5', max: 14), 'Enter a whole number');
    expect(Validators.wholeNumber('0', max: 14), 'At least 1');
    expect(Validators.wholeNumber('15', max: 14), 'At most 14');
    expect(Validators.wholeNumber('', max: 14), 'Enter a number');
  });

  testWidgets('the weekly target is a 1–7 slider, so 0 or 0.4 a week can\'t be saved',
      (tester) async {
    final app = await pumpApp(tester);
    await _openGoalSheet(tester);

    final slider = _slider(tester);
    expect((slider.min, slider.max, slider.divisions, slider.value), (1, 7, 6, 3));
    expect(find.text('3 workouts a week, Monday to Sunday.'), findsOneWidget);

    await _slideTo(tester, max: false);
    expect(_slider(tester).value, 1, reason: 'the slider stops at one a week');
    await _slideTo(tester, max: true);
    expect(_slider(tester).value, 7);
    expect(find.text('Every day of the week.'), findsOneWidget);

    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(find.text('New goal'), findsNothing);
    final goal = app.goals.goals.single;
    expect((goal.type, goal.targetValue, goal.targetExerciseId),
        (GoalType.weeklySessionCount, 7, null));
    expect(find.text('Workouts this week'), findsOneWidget);
    expect(find.text('0 / 7'), findsOneWidget);
  });

  testWidgets("the weekly caption names the week Settings' \"Week starts on\" counts", (tester) async {
    await pumpApp(tester, prefs: {'settings.weekStart': DateTime.saturday});
    await _openGoalSheet(tester);
    expect(find.text('3 workouts a week, Saturday to Friday.'), findsOneWidget);
    await _slideTo(tester, max: false);
    expect(find.text('1 workout a week, Saturday to Friday.'), findsOneWidget);
  });

  testWidgets('the slider reads as one control: its name and the count', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    await _openGoalSheet(tester);
    expect(
      tester.getSemantics(find.byType(Slider)),
      matchesSemantics(
        label: 'Workouts per week',
        value: '3 workouts',
        increasedValue: '4 workouts',
        decreasedValue: '2 workouts',
        isSlider: true,
        isEnabled: true,
        hasEnabledState: true,
        isFocusable: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        hasFocusAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('on iOS the slider reads workouts too, not CupertinoSlider\'s percentage',
      (tester) async {
    final semantics = tester.ensureSemantics();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await pumpApp(tester);
      await _openGoals(tester);
      await tester.tap(find.text('Add goal')); // a CupertinoButton on iOS
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoSlider), findsOneWidget);
      final node = find.semantics.byLabel('Workouts per week');
      expect(
          node.evaluate().single,
          isSemantics(
            label: 'Workouts per week',
            value: '3 workouts',
            increasedValue: '4 workouts',
            decreasedValue: '2 workouts',
            hasIncreaseAction: true,
            hasDecreaseAction: true,
          ));
      tester.semantics.performAction(node, SemanticsAction.increase);
      await tester.pumpAndSettle();
      expect(node.evaluate().single,
          isSemantics(label: 'Workouts per week', value: '4 workouts', increasedValue: '5 workouts'));
      expect(_slider(tester).value, 4);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    semantics.dispose();
  });

  testWidgets('the 1RM goal\'s exercise picker leaves hidden exercises out', (tester) async {
    final app = await pumpApp(tester, seed: (db) async {
      for (final (id, name, hidden) in [('shown', 'Meadows Row', false), ('hid', 'Zercher Hold', true)]) {
        await db.insert('exercises', {
          'id': id, 'name': name, 'muscle_group': 'Back', 'equipment_type': 'Barbell',
          'is_custom': 1, if (hidden) 'archived_at': DateTime(2026).millisecondsSinceEpoch,
        });
      }
    });
    // Logged, so each has a 1RM to measure; one of them is hidden.
    await logExercises(app, ['shown', 'hid', 'seed-back-squat'], ago: const Duration(days: 2));
    await _openGoalSheet(tester);
    await tester.tap(find.text('Target 1RM'));
    await tester.pumpAndSettle();
    await tester.tap(_exerciseMenu);
    await tester.pumpAndSettle();
    expect(_entry('Meadows Row'), findsOneWidget);
    expect(_entry('Back Squat'), findsOneWidget);
    expect(_entry('Zercher Hold'), findsNothing);
  });

  testWidgets('a goal that fails to save says so and keeps the sheet open', (tester) async {
    late FlakyGoalRepository repo;
    final app = await pumpApp(tester,
        goalRepository: (db) => repo = FlakyGoalRepository(db)..failInsert = true);
    await _openGoalSheet(tester);

    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Couldn\'t save the goal. Try again.'), findsOneWidget);
    expect(find.text('New goal'), findsOneWidget);
    expect(app.goals.goals, isEmpty);

    // Saving again once the database recovers works.
    repo.failInsert = false;
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(find.text('New goal'), findsNothing);
    expect(app.goals.goals.single.targetValue, 3);
  });

  testWidgets('a 1RM goal picks from the exercises with logged sets, filtered by typing',
      (tester) async {
    final app = await pumpApp(tester);
    await logExercises(app, ['seed-back-squat', 'seed-bench-press', 'seed-lat-pulldown'],
        ago: const Duration(days: 2));
    await _openGoalSheet(tester);
    await tester.tap(find.text('Target 1RM'));
    await tester.pumpAndSettle();

    await tester.tap(_exerciseMenu);
    await tester.pumpAndSettle();
    expect(_entry('Back Squat'), findsOneWidget);
    expect(_entry('Barbell Bench Press'), findsOneWidget);
    expect(_entry('Lat Pulldown'), findsOneWidget);
    expect(_entry('Leg Press'), findsNothing, reason: 'never logged: no 1RM to measure');

    await tester.enterText(
        find.descendant(of: _exerciseMenu, matching: find.byType(TextField)), 'bench');
    await tester.pumpAndSettle();
    expect(_entry('Back Squat'), findsNothing);
    await tester.tap(_entry('Barbell Bench Press'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Target 1RM (kg)'), '100');
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    final goal = app.goals.goals.single;
    expect((goal.type, goal.targetExerciseId, goal.targetValue),
        (GoalType.targetOneRepMax, 'seed-bench-press', 100));
    expect(find.text('Barbell Bench Press 1RM'), findsOneWidget);
  });

  testWidgets('a 1RM goal needs an exercise, and can\'t be made before any set is logged',
      (tester) async {
    final app = await pumpApp(tester);
    await _openGoalSheet(tester);
    await tester.tap(find.text('Target 1RM'));
    await tester.pumpAndSettle();
    expect(_exerciseMenu, findsNothing);
    expect(find.textContaining('Log a set of an exercise first'), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Save goal')).enabled,
        isFalse);

    Navigator.of(tester.element(find.text('New goal'))).pop();
    await tester.pumpAndSettle();
    await logExercises(app, ['seed-back-squat'], ago: const Duration(days: 1));
    await tester.tap(find.widgetWithText(TextButton, 'Add goal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Target 1RM'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Target 1RM (kg)'), '140');
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(find.text('Choose an exercise'), findsOneWidget);
    expect(app.goals.goals, isEmpty);
  });

  testWidgets("a reached 1RM goal offers its next target in view, rounded and saved in place (F96)", (tester) async {
    final app = await pumpApp(tester);
    await app.sessions.insertSession(WorkoutSession(id: 'w', date: DateTime.now(), durationSeconds: 60));
    await app.sessions.insertSet(const SetEntry(
        id: 'w-1', sessionId: 'w', exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100, setNumber: 1));
    await app.sessions.finishSession('w', 60, DateTime.now());
    await app.history.load();
    await app.goals.add(type: GoalType.targetOneRepMax, targetValue: 110, exerciseId: 'seed-back-squat');
    await _openGoals(tester);

    // 100 × 5 is 116.7 kg est.: 2.5% above it, on the 2.5 kg step.
    await tester.tap(find.text('Reached · Set next target'));
    await tester.pumpAndSettle();
    expect(find.text('Next target'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '120'), findsOneWidget);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final goal = app.goals.goals.single;
    expect((goal.type, goal.targetValue), (GoalType.targetOneRepMax, 120));
    expect(find.text('Reached · Set next target'), findsNothing, reason: 'not reached yet');
  });

  testWidgets('a goal\'s menu edits it in place, and deletes it with Undo', (tester) async {
    final app = await pumpApp(tester);
    // Done now, not yesterday: yesterday is last week on the first day of a
    // week (this failed on Sundays).
    await logExercises(app, ['seed-back-squat'], ago: Duration.zero);
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 4);
    await _openGoals(tester);
    expect(find.text('Workouts this week'), findsOneWidget);
    expect(find.textContaining('Long-press'), findsNothing, reason: 'the menu replaced the hint');

    await _menu(tester, 'Edit');
    expect(find.text('Edit goal'), findsOneWidget);
    expect(_slider(tester).value, 4);
    await _slideTo(tester, max: false);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final id = app.goals.goals.single.id;
    expect(app.goals.goals.single.targetValue, 1);
    expect(find.text('1 / 1'), findsOneWidget, reason: 'one workout this week, of one');

    // The type can change too: the same goal becomes a 1RM target.
    await _menu(tester, 'Edit');
    await tester.tap(find.text('Target 1RM'));
    await tester.pumpAndSettle();
    await tester.tap(_exerciseMenu);
    await tester.pumpAndSettle();
    await tester.tap(_entry('Back Squat'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Target 1RM (kg)'), '150');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    final edited = app.goals.goals.single;
    expect((edited.id, edited.type, edited.targetExerciseId, edited.targetValue),
        (id, GoalType.targetOneRepMax, 'seed-back-squat', 150));
    expect(find.text('Back Squat 1RM'), findsOneWidget);

    // Delete goes at once, with Undo (owner feedback, UX round 1).
    await _menu(tester, 'Delete');
    expect(find.byType(AlertDialog), findsNothing);
    expect(app.goals.goals, isEmpty);
    expect(find.text('Back Squat 1RM'), findsNothing);
    expect(find.text('Deleted "Back Squat 1RM"'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    final back = app.goals.goals.single;
    expect((back.id, back.type, back.targetExerciseId, back.targetValue),
        (id, GoalType.targetOneRepMax, 'seed-back-squat', 150), reason: 'the same goal');
    expect(find.text('Back Squat 1RM'), findsOneWidget);

    await _menu(tester, 'Delete');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    expect(app.goals.goals, isEmpty);
  });

  testWidgets('closing the sheet keeps what was set: an edit is saved with Undo, a new goal waits for next time',
      (tester) async {
    final app = await pumpApp(tester);
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 4);
    await _openGoals(tester);
    await _menu(tester, 'Edit');
    await _slideTo(tester, max: false);
    // The dimmed area above the sheet.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Edit goal'), findsNothing);
    expect(app.goals.goals.single.targetValue, 1);
    expect(find.text('Goal saved'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.goals.goals.single.targetValue, 4);

    await tester.tap(find.widgetWithText(TextButton, 'Add goal'));
    await tester.pumpAndSettle();
    // With a weekly goal already, a new one starts on Target 1RM.
    await tester.tap(find.text('Weekly workouts'));
    await tester.pumpAndSettle();
    await _slideTo(tester, max: true);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(app.goals.goals, hasLength(1), reason: 'closing adds nothing');
    await tester.tap(find.widgetWithText(TextButton, 'Add goal'));
    await tester.pumpAndSettle();
    expect(_slider(tester).value, 7, reason: 'the new goal as it was left');
  });

  testWidgets('a goal from before the slider keeps its value: opening and saving it changes nothing',
      (tester) async {
    final app = await pumpApp(tester);
    // Before the slider, a weekly goal could be up to 14.
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 10);
    await _openGoals(tester);
    expect(find.text('0 / 10'), findsOneWidget);
    await _menu(tester, 'Edit');
    final slider = _slider(tester);
    expect((slider.value, slider.max, slider.divisions), (10, 10, 9),
        reason: 'the slider reaches the stored value instead of clamping it to 7');
    expect(find.text('10'), findsOneWidget);
    expect(find.text('More than one a day. New goals go up to 7.'), findsOneWidget);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(app.goals.goals.single.targetValue, 10, reason: 'an unchanged edit is not a rewrite');

    // Lowering it still works, and a new goal still stops at 7.
    await _menu(tester, 'Edit');
    await _slideTo(tester, max: false);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(app.goals.goals.single.targetValue, 1);
    await tester.tap(find.widgetWithText(TextButton, 'Add goal'));
    await tester.pumpAndSettle();
    // With a weekly goal already, a new one starts on Target 1RM.
    await tester.tap(find.text('Weekly workouts'));
    await tester.pumpAndSettle();
    expect(_slider(tester).max, 7);
  });

  testWidgets('a failed edit keeps the sheet open and the goal as it was', (tester) async {
    late FlakyGoalRepository repo;
    final app = await pumpApp(tester, goalRepository: (db) => repo = FlakyGoalRepository(db));
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 3);
    repo.failUpdate = true;
    await _openGoals(tester);
    await _menu(tester, 'Edit');
    await _slideTo(tester, max: true);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Couldn\'t save the goal. Try again.'), findsOneWidget);
    expect(find.text('Edit goal'), findsOneWidget);
    expect(app.goals.goals.single.targetValue, 3);
  });

  test('an edit replaces type and target, and a weekly goal drops its exercise', () async {
    final db = await openTestDatabase();
    final goals = GoalStore(GoalRepository(db.db));
    await goals.add(
        type: GoalType.targetOneRepMax, targetValue: 120, exerciseId: 'seed-back-squat');
    final id = goals.goals.single.id;

    await goals.update(Goal(
        id: id, type: GoalType.weeklySessionCount, targetValue: 3, targetExerciseId: 'seed-back-squat'));
    final updated = goals.goals.single;
    expect((updated.id, updated.type, updated.targetValue, updated.targetExerciseId),
        (id, GoalType.weeklySessionCount, 3, null));
  });

  testWidgets('the Target 1RM field shows your best and its day, and warns when the target is already met',
      (tester) async {
    final app = await pumpApp(tester);
    final day = await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 3));
    await _openGoalSheet(tester);
    await tester.tap(find.text('Target 1RM'));
    await tester.pumpAndSettle();
    await tester.tap(_exerciseMenu);
    await tester.pumpAndSettle();
    await tester.tap(_entry('Barbell Bench Press'));
    await tester.pumpAndSettle();
    // 40 kg × 8, the set logExercises logs.
    final best = WeightUnit.kg.format(StatsService.estimatedOneRepMax(40, 8));
    expect(find.text('Your best so far: $best estimated 1RM, ${DateFormat.MMMd().format(day.date)}'),
        findsOneWidget);

    final field = find.widgetWithText(TextFormField, 'Target 1RM (kg)');
    await tester.enterText(field, '45');
    await tester.pumpAndSettle();
    expect(find.text('You have already reached this: the goal will show as done.'), findsOneWidget);
    await tester.enterText(field, '60');
    await tester.pumpAndSettle();
    expect(find.textContaining('already reached'), findsNothing);
    await tester.enterText(field, '45');
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(app.goals.goals.single.targetValue, 45, reason: 'a warning, not a refusal');
  });

  testWidgets('an exercise with no weighted sets says so under the target', (tester) async {
    final app = await pumpApp(tester, seed: (db) => db.insert('exercises', {
          'id': 'pullup', 'name': 'Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Bodyweight',
          'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
        }));
    final start = DateTime.now().subtract(const Duration(days: 1));
    await app.sessions.insertSession(WorkoutSession(id: 'pull', date: start, durationSeconds: 0));
    await app.sessions.insertSet(SetEntry(
        id: 'pull-1', sessionId: 'pull', exerciseId: 'pullup', actualReps: 10, actualWeight: 0, setNumber: 1));
    await app.sessions.finishSession('pull', 3600, start.add(const Duration(hours: 1)));
    await app.history.load();
    await _openGoalSheet(tester);
    await tester.tap(find.text('Target 1RM'));
    await tester.pumpAndSettle();
    await tester.tap(_exerciseMenu);
    await tester.pumpAndSettle();
    await tester.tap(_entry('Pull-up'));
    await tester.pumpAndSettle();
    expect(find.text('No weighted sets of this exercise yet.'), findsOneWidget);
  });

  testWidgets('with a weekly goal already, Add goal starts on Target 1RM', (tester) async {
    final app = await pumpApp(tester);
    await logExercises(app, ['seed-back-squat'], ago: const Duration(days: 1));
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 3);
    await _openGoalSheet(tester);
    expect(find.byType(Slider), findsNothing);
    expect(find.widgetWithText(TextFormField, 'Target 1RM (kg)'), findsOneWidget);
  });

  testWidgets("the 1RM chart's Set a goal fills in its lift; saved, the snackbar leads to Goals", (tester) async {
    final app = await pumpApp(tester);
    await logExercises(app, ['seed-back-squat', 'seed-bench-press'], ago: const Duration(days: 1));
    MainShell.goTo(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        AppTab.trends);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    final charted = tester.widget<DropdownMenu<String>>(_exerciseMenu).initialSelection!;
    final name = app.library.find(charted)!.displayName;

    await tester.tap(find.widgetWithText(TextButton, 'Set a goal'));
    await tester.pumpAndSettle();
    expect(find.text('New goal'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Target 1RM (kg)'), findsOneWidget, reason: 'on Target 1RM');
    expect(tester.widget<DropdownMenu<String>>(_exerciseMenu.last).initialSelection, charted);
    expect(tester.widget<TextField>(find.descendant(
            of: find.widgetWithText(TextFormField, 'Target 1RM (kg)'), matching: find.byType(TextField))).autofocus,
        isTrue, reason: 'the target is what is left to type');
    await tester.enterText(find.widgetWithText(TextFormField, 'Target 1RM (kg)'), '120');
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    final goal = app.goals.goals.single;
    expect((goal.type, goal.targetExerciseId, goal.targetValue), (GoalType.targetOneRepMax, charted, 120));

    // One goal a lift: the button now edits it.
    expect(find.widgetWithText(TextButton, 'Edit goal'), findsOneWidget);
    expect(find.text('Goal saved'), findsOneWidget);
    await tester.tap(find.widgetWithText(SnackBarAction, 'See goals'));
    await tester.pumpAndSettle();
    expect(find.text('$name 1RM'), findsOneWidget);
    expect(find.text('Your goals'), findsOneWidget);
  });
}
