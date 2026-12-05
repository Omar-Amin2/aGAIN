// Home (workout-ui): the week as bubbles, the picked day's card (the
// running program's next day today, or a prompt to start one; owner, 4
// Dec), one Start that asks how.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/state/up_next_pick.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/settings_button.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/widgets/home/home_week.dart';
import 'package:workout_tracker/widgets/home/start_workout_sheet.dart';

import '../support/harness.dart';
import '../support/home.dart';
import '../support/routines_tab.dart';
import '../support/workouts.dart';

/// The day card's routine name (36 pt) for today.
Finder upNext(String name) => find.descendant(
    of: find.byType(HomeScreen), matching: find.byWidgetPredicate((w) => w is Text && w.data == name && (w.style?.fontSize ?? 0) >= 36));

/// Push / Pull / Legs as the days of "PPL", running since a week ago (so
/// workouts logged since count toward its rotation), under a fixed id so a
/// second app can have the same program.
Future<List<Routine>> ppl(AppHarness app, {List<String> days = const ['push', 'pull', 'legs']}) async {
  final routines = await savePushPullLegs(app);
  // A second app on the same database (the app opened again) has it already.
  if (app.routines.findProgram('ppl') != null) return routines;
  await ProgramRepository(app.db.db).create(
      Program(
        id: 'ppl',
        templateId: Program.customTemplateId,
        name: 'PPL',
        startedAt: DateTime.now().subtract(const Duration(days: 7)),
      ),
      days);
  await app.routines.load();
  return routines;
}

void main() {
  testWidgets('Up next is the running program\'s day after the last one done, not the last one', (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, _] = await ppl(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();

    expect(upNext('Legs'), findsOneWidget);
    // 3 sets of 40 s with 90 s between them: 5 minutes. Few words: no list
    // of exercises, no last done.
    expect(find.text('1 exercise · about 5 min'), findsOneWidget);
    expect(find.text('Back Squat'), findsNothing);

    await startUpNext(tester);
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId,
        'legs');
  });

  testWidgets('"Change" picks another routine for Up next without starting it', (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, legs] = await ppl(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    final radios = find.byType(RadioListTile<String>);
    expect(radios, findsNWidgets(3));
    expect(tester.widget<RadioGroup<String>>(find.byType(RadioGroup<String>)).groupValue, legs.id);
    expect(find.text('Last done yesterday · 1 exercise'), findsOneWidget);

    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Push'));
    await tester.pumpAndSettle();
    expect(radios, findsNothing);
    expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'picking never starts');
    expect(upNext('Push'), findsOneWidget);

    // Finishing a workout hands Up next back to the program's rotation.
    await logFinished(app, push, ago: const Duration(minutes: 90));
    await tester.pumpAndSettle();
    // Trained today, the day card says Done: Up next is in the Start sheet.
    expect(await homeUpNext(tester), 'Pull');
  });

  testWidgets('a "Change" pick is saved, so it outlives the app being closed (owner, 13 Oct)',
      (tester) async {
    final app = await pumpApp(tester);
    await ppl(app);
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget, reason: "nothing done yet: the program's first day");

    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Legs'));
    await tester.pumpAndSettle();
    expect(upNext('Legs'), findsOneWidget);
    expect(app.prefs.getString(UpNextPickStore.key), isNotNull);

    // A new Home (the app opened again) reads it back.
    await tester.pumpWidget(const SizedBox());
    final again = await pumpApp(tester, prefs: {UpNextPickStore.key: app.prefs.getString(UpNextPickStore.key)!});
    await ppl(again);
    await tester.pumpAndSettle();
    expect(upNext('Legs'), findsOneWidget);
  });

  testWidgets('a program started after a "Change" starts on its first day, as its start says (merge review); '
      'ended, nothing comes up on its own', (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, legs] = await ppl(app);
    await logFinished(app, push, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    // Push again (done yesterday): not the program's next day.
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Push'));
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);

    // Home stays alive under the Routines tab, where a program is started.
    final program = await app.routines.createProgram('Split', [pull.id, push.id, legs.id]);
    await tester.pumpAndSettle();
    expect(upNext('Pull'), findsOneWidget, reason: 'day 1, not the pick from before it');
    expect(find.text('Split · routine 1 of 3'), findsOneWidget);

    // Ended: no program runs, so neither that pick nor a rotation of the
    // ended program's days (owner, 4 Dec).
    await app.routines.endProgram(program.id);
    await tester.pumpAndSettle();
    for (final name in ['Push', 'Pull', 'Legs']) {
      expect(upNext(name), findsNothing, reason: name);
    }
    expect(find.text('No program running'), findsOneWidget);
  });

  testWidgets("with no program running, Up next asks to start one and rotates through nothing: not My "
      "workouts, a former folder's program or an ended one (owner, 4 Dec)", (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, _] = await savePushPullLegs(app);
    await app.routines.save(Routine(id: 'arms', name: 'Arms', createdAt: DateTime(2026), folder: 'Summer'), [
      const RoutineExercise(id: 'arms-1', routineId: 'arms', exerciseId: 'seed-bicep-curl', targetSets: 3,
          targetReps: 10, targetWeight: 10, orderInRoutine: 0),
    ]);
    final ended = await app.routines.createProgram('Old plan', ['pull']);
    await app.routines.endProgram(ended.id);
    await logFinished(app, push, ago: const Duration(days: 1));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    expect(app.routines.activeProgram, isNull);

    for (final name in ['Push', 'Pull', 'Legs', 'Arms']) {
      expect(upNext(name), findsNothing, reason: name);
    }
    expect(find.text('No program running'), findsOneWidget);
    expect(find.text('Start one of your programs and Up next shows its next day. Any day starts from Programs.'),
        findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Change'), findsNothing, reason: 'nothing to change');
    expect(find.text('No routines yet'), findsNothing, reason: 'there are routines');

    // Its button: the programs, on the Routines tab.
    await tester.tap(find.text('Choose a program'));
    await tester.pumpAndSettle();
    final shell = tester.widget<IndexedStack>(
        find.descendant(of: find.byType(MainShell), matching: find.byType(IndexedStack)).first);
    expect(shell.index, AppTab.routines.index);

    // Any day still starts by hand, an ended program's too (its section
    // starts collapsed).
    await tester.ensureVisible(programHeader('Old plan', 1));
    await tester.pumpAndSettle();
    await tester.tap(programHeader('Old plan', 1));
    await tester.pumpAndSettle();
    final pullCard = find.ancestor(of: find.text('Pull'), matching: find.byType(Card)).first;
    await tester.ensureVisible(pullCard);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: pullCard, matching: find.byTooltip('More')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start workout'));
    await tester.pumpAndSettle();
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId, 'pull');
  });

  testWidgets('no "Change" with a single routine to offer', (tester) async {
    final app = await pumpApp(tester);
    await ppl(app);
    await app.routines.delete('pull');
    await app.routines.delete('legs');
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);
    expect(find.text('Change'), findsNothing);
  });

  testWidgets('Start asks how: Up next first and highlighted, then another routine, freeform and the rest',
      (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, _] = await ppl(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    expect(find.text('Start freeform workout'), findsNothing, reason: 'one Start on Home');

    await openStartSheet(tester);
    final rows = tester.widgetList<StartOption>(find.byType(StartOption)).toList();
    expect([for (final r in rows) r.title], [
      'Legs',
      'Pick another routine',
      'Freeform workout',
      'Repeat a past workout',
      'Log a past workout',
      'Starter plans',
    ]);
    expect(rows.first.highlighted, isTrue);
    expect(rows.skip(1).any((r) => r.highlighted), isFalse);
    expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'the sheet starts nothing by itself');

    await tester.tap(find.widgetWithText(StartOption, 'Freeform workout'));
    await tester.pumpAndSettle();
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.isFreeform, isTrue);
  });

  testWidgets('Start › Pick another routine starts the one picked', (tester) async {
    final app = await pumpApp(tester);
    await ppl(app);
    await tester.pumpAndSettle();
    await startFromSheet(tester, 'Pick another routine');
    await tester.tap(find.text('Pull'));
    await tester.pumpAndSettle();
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId, 'pull');
  });

  testWidgets("a running program's day with no exercises offers to add some instead of Start", (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(Routine(id: 'e', name: 'Empty', createdAt: DateTime(2026)), const []);
    await app.routines.createProgram('Plan', ['e']);
    await tester.pumpAndSettle();
    expect(upNext('Empty'), findsOneWidget);
    expect(find.text('No exercises yet'), findsOneWidget);
    await openStartSheet(tester);
    expect(find.widgetWithText(StartOption, 'Empty'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(upNext('Empty'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Edit day'), findsOneWidget);
  });

  testWidgets("the week: today is picked, a past day shows what was done and opens it, days to come can't be picked",
      (tester) async {
    final app = await pumpApp(tester);
    final [push, _, _] = await savePushPullLegs(app);
    final today = DateUtils.dateOnly(DateTime.now());
    final weekStart = StatsService.startOfWeek(today);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(find.byKey(HomeWeekStrip.keyFor(today))).label, startsWith('Today'));

    // A rest day of this week, before today: "Rest day".
    if (today != weekStart) {
      final rest = weekStart;
      await tester.tap(find.byKey(HomeWeekStrip.keyFor(rest)));
      await tester.pumpAndSettle();
      expect(find.text('Rest day'), findsOneWidget);
      expect(find.text('Log a workout for this day'), findsOneWidget);
    }

    // A workout logged today: the card says it is done, and opens it.
    await logFinished(app, push, ago: const Duration(minutes: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(HomeWeekStrip.keyFor(today)));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(HomeDayCard), matching: find.text('Push')));
    await tester.pumpAndSettle();
    expect(find.text('Tap a set to correct it, or add one.'), findsOneWidget);
    Navigator.of(tester.element(find.text('Tap a set to correct it, or add one.'))).pop();
    await tester.pumpAndSettle();

    // Tomorrow, when in this week: nothing happens.
    final tomorrow = today.add(const Duration(days: 1));
    if (tomorrow.isBefore(weekStart.add(const Duration(days: 7)))) {
      await tester.tap(find.byKey(HomeWeekStrip.keyFor(tomorrow)));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget, reason: 'still today');
    }
  });

  testWidgets('the Change sheet marks what Up next would be; picking it again drops the pick (F20)',
      (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, legs] = await ppl(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    // The program's next day, named by its program.
    expect(find.text('Next in PPL · Not done yet · 1 exercise'), findsOneWidget);
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Push'));
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);
    expect(app.prefs.getString(UpNextPickStore.key), isNotNull);

    // The pick is selected, and Legs still says it is the program's next.
    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    expect(tester.widget<RadioGroup<String>>(find.byType(RadioGroup<String>)).groupValue, push.id);
    expect(find.text('Next in PPL · Not done yet · 1 exercise'), findsOneWidget);
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Legs'));
    await tester.pumpAndSettle();
    expect(upNext(legs.name), findsOneWidget);
    expect(app.prefs.getString(UpNextPickStore.key), isNull, reason: 'back to the rotation, no pick');
  });

  testWidgets('a tap on the Up next card opens its routine; only Start starts (F23)', (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, _] = await ppl(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();

    await tester.tap(upNext('Legs'));
    await tester.pumpAndSettle();
    expect(tester.widget<RoutineBuilderScreen>(find.byType(RoutineBuilderScreen)).routine?.id, 'legs');
    expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'a tap on the card never starts');
    await tester.pageBack();
    await tester.pumpAndSettle();

    await startUpNext(tester);
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId,
        'legs');
  });

  testWidgets("a tablet's Home has one gear, the rail's (F283)",
      (tester) async {
    final app = await pumpApp(tester, size: const Size(1180, 820));
    await savePushPullLegs(app);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsButton), findsOneWidget);
    expect(find.descendant(of: find.byType(GlassNavRail), matching: find.byType(SettingsButton)), findsOneWidget);
    expect(find.byKey(HomeScreen.startKey), findsOneWidget);
  });
}
