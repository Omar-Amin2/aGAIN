// Home: Up next in rotation, the Change sheet, one Freeform button.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/state/up_next_pick.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/settings_button.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

/// The Up next card's title (the 40 pt routine name).
Finder upNext(String name) => find.descendant(
    of: find.byType(HomeScreen), matching: find.byWidgetPredicate((w) => w is Text && w.data == name && (w.style?.fontSize ?? 0) >= 40));

void main() {
  testWidgets('Up next is the routine after the last one done, not the last one', (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, _] = await savePushPullLegs(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();

    expect(upNext('Legs'), findsOneWidget);
    // 3 sets of 40 s with 90 s between them: 5 minutes.
    expect(find.text('1 exercise · about 5 min · Not done yet'), findsOneWidget);
    // Not Recent activity's tiles, which name what each workout trained.
    expect(find.text('Back Squat').evaluate().where((e) => e.findAncestorWidgetOfExactType<SessionTile>() == null),
        hasLength(1), reason: 'its exercises');

    await tester.tap(find.text('Start workout'));
    await tester.pumpAndSettle();
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId,
        'legs');
  });

  testWidgets('"Change" picks another routine for Up next without starting it', (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, legs] = await savePushPullLegs(app);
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

    // Finishing a workout hands Up next back to the rotation.
    await logFinished(app, push, ago: const Duration(minutes: 90));
    await tester.pumpAndSettle();
    expect(upNext('Pull'), findsOneWidget);
  });

  testWidgets('a "Change" pick is saved, so it outlives the app being closed (owner, 13 Oct)',
      (tester) async {
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget, reason: 'nothing done yet: the first routine');

    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Legs'));
    await tester.pumpAndSettle();
    expect(upNext('Legs'), findsOneWidget);
    expect(app.prefs.getString(UpNextPickStore.key), isNotNull);

    // A new Home (the app opened again) reads it back.
    await tester.pumpWidget(const SizedBox());
    final again = await pumpApp(tester, prefs: {UpNextPickStore.key: app.prefs.getString(UpNextPickStore.key)!});
    await savePushPullLegs(again);
    await tester.pumpAndSettle();
    expect(upNext('Legs'), findsOneWidget);
  });

  testWidgets('a program started after a "Change" starts on its first day, as its start says (merge review)',
      (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, legs] = await savePushPullLegs(app);
    await logFinished(app, push, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    // Push again (done yesterday): neither the program's first day nor the
    // own rotation's next.
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Push'));
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);

    // Home stays alive under the Routines tab, where a program is started.
    final program = await app.routines.createProgram('PPL', [pull.id, push.id, legs.id]);
    await tester.pumpAndSettle();
    expect(upNext('Pull'), findsOneWidget, reason: 'day 1, not the pick from before it');
    expect(find.text('PPL · routine 1 of 3'), findsOneWidget);

    // Ended, Up next is the rotation again (after Push), not that pick.
    await app.routines.endProgram(program.id);
    await tester.pumpAndSettle();
    expect(upNext('Legs'), findsOneWidget);
    expect(upNext('Push'), findsNothing);
  });

  testWidgets('no "Change" with a single routine to offer', (tester) async {
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    await app.routines.delete('pull');
    await app.routines.delete('legs');
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);
    expect(find.text('Change'), findsNothing);
  });

  testWidgets('one Freeform button, and no "All routines"', (tester) async {
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    await tester.pumpAndSettle();
    expect(find.text('All routines'), findsNothing);
    // Named as every way into a freeform workout is (UX round 2).
    final freeform = find.widgetWithText(OutlinedButton, 'Start freeform workout');
    expect(freeform, findsOneWidget);
    await tester.tap(freeform);
    await tester.pumpAndSettle();
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.isFreeform,
        isTrue);
  });

  testWidgets('a routine with no exercises offers to add some instead of Start', (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(Routine(id: 'e', name: 'Empty', createdAt: DateTime(2026)), const []);
    await tester.pumpAndSettle();
    expect(upNext('Empty'), findsOneWidget);
    expect(find.text('Start workout'), findsNothing);
    await tester.tap(find.text('Add exercises to start'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Edit routine'), findsOneWidget);
  });

  testWidgets('"See all" is a text button to History', (tester) async {
    final app = await pumpApp(tester);
    final [push, _, _] = await savePushPullLegs(app);
    await logFinished(app, push, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    final seeAll = find.widgetWithText(TextButton, 'See all');
    await tester.ensureVisible(seeAll);
    await tester.pumpAndSettle();
    expect(tester.getSize(seeAll).height, greaterThanOrEqualTo(48));
    await tester.tap(seeAll);
    await tester.pumpAndSettle();
    final shell = tester.widget<IndexedStack>(
        find.descendant(of: find.byType(MainShell), matching: find.byType(IndexedStack)).first);
    expect(shell.index, AppTab.progress.index);
    expect(find.byType(HistoryScreen), findsOneWidget, reason: "Progress on History's page");
  });

  testWidgets('the Change sheet marks what Up next would be; picking it again drops the pick (F20)',
      (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, legs] = await savePushPullLegs(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    // The lifter's own rotation, not a program: "in order".
    expect(find.text('Next in order · Not done yet · 1 exercise'), findsOneWidget);
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Push'));
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);
    expect(app.prefs.getString(UpNextPickStore.key), isNotNull);

    // The pick is selected, and Legs still says it is the rotation's.
    await tester.tap(find.widgetWithText(TextButton, 'Change'));
    await tester.pumpAndSettle();
    expect(tester.widget<RadioGroup<String>>(find.byType(RadioGroup<String>)).groupValue, push.id);
    expect(find.text('Next in order · Not done yet · 1 exercise'), findsOneWidget);
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Legs'));
    await tester.pumpAndSettle();
    expect(upNext(legs.name), findsOneWidget);
    expect(app.prefs.getString(UpNextPickStore.key), isNull, reason: 'back to the rotation, no pick');
  });

  testWidgets('a tap on the Up next card opens its routine; only Start starts (F23)', (tester) async {
    final app = await pumpApp(tester);
    final [push, pull, _] = await savePushPullLegs(app);
    await logFinished(app, push, ago: const Duration(days: 3));
    await logFinished(app, pull, ago: const Duration(days: 1));
    await tester.pumpAndSettle();

    await tester.tap(upNext('Legs'));
    await tester.pumpAndSettle();
    expect(tester.widget<RoutineBuilderScreen>(find.byType(RoutineBuilderScreen)).routine?.id, 'legs');
    expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'a tap on the card never starts');
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start workout'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId,
        'legs');
  });

  testWidgets("a tablet's Home has one gear, the rail's; Recent activity says nothing of \"above\" (F283, F284)",
      (tester) async {
    final app = await pumpApp(tester, size: const Size(1180, 820));
    await savePushPullLegs(app);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsButton), findsOneWidget);
    expect(find.descendant(of: find.byType(GlassNavRail), matching: find.byType(SettingsButton)), findsOneWidget);
    // Beside Up next, not under it: the wording doesn't say where.
    expect(find.text('No workouts logged yet. Finished workouts show up here.'), findsOneWidget);
  });
}
