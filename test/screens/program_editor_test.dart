// UX round 1 (owner feedback: "i am not able to create my own program ...
// i am not able to delete programs i added"): a new program from the
// Routines tab's "+" (Create › Program since UX round 2, or the empty
// Programs' "Create a program"), named, with days a week and days
// that are routines (picked or made new), dragged into order; it then runs
// as a starter program does (its section, Up next on Home, End program).
// A program's ⋯: Rename, Edit days, End program (with Undo), Start again,
// Delete program (keep its routines or delete them too, with Undo; history
// stays).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/routines_tab.dart';
import '../support/workouts.dart';

Future<void> openTab(WidgetTester tester, String tab) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tab)));
  await tester.pumpAndSettle();
}

/// Taps [f], brought on screen first if it isn't.
Future<void> tap(WidgetTester tester, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  }
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// The program's section ⋯ › [item].
Future<void> programMenu(WidgetTester tester, String program, String item) async {
  await tap(tester, find.byTooltip('$program options'));
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

/// The Up next card's title (the 40 pt routine name).
Finder upNext(String name) => find.descendant(
  of: find.byType(HomeScreen),
  matching: find.byWidgetPredicate(
    (w) => w is Text && w.data == name && (w.style?.fontSize ?? 0) >= 40,
  ),
);

Finder dayTile(String name) => find
    .ancestor(
      of: find.descendant(of: find.byType(ProgramEditorScreen), matching: find.text(name)),
      matching: find.byType(Card),
    )
    .first;

EditableText nameField(WidgetTester tester, String label) => tester.widget<EditableText>(
  find.descendant(of: find.widgetWithText(TextField, label), matching: find.byType(EditableText)),
);

Future<void> dragDay(WidgetTester tester, String name, double dy) async {
  final handle = find.descendant(
    of: dayTile(name),
    matching: find.byIcon(Icons.drag_indicator_rounded),
  );
  final gesture = await tester.startGesture(tester.getCenter(handle));
  for (var i = 0; i < 10; i++) {
    await gesture.moveBy(Offset(0, dy / 10));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

/// Push / Pull / Legs and the program "PPL" made of them, running.
Future<void> ppl(AppHarness app, {int? daysPerWeek}) async {
  await savePushPullLegs(app);
  await app.routines.createProgram('PPL', ['push', 'pull', 'legs'], daysPerWeek: daysPerWeek);
}

void main() {
  // Real text widths: a card's facts line fits on one line as on a phone.
  setUpAll(loadAppFonts);

  testWidgets('New program from the "+": named, days a week, routines picked and one made new, '
      'in order; it runs, and Home rotates through it', (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await savePushPullLegs(app);
    await openTab(tester, 'Programs');

    await createFromRoutines(tester, 'Program');
    expect(find.widgetWithText(AppBar, 'New program'), findsOneWidget);
    // Named "My program", focused with the name selected: typing names it.
    final field = nameField(tester, 'Program name');
    expect(field.controller.text, 'My program');
    expect(field.focusNode.hasFocus, isTrue);
    expect(field.controller.selection, const TextSelection(baseOffset: 0, extentOffset: 10));
    await tester.enterText(find.widgetWithText(TextField, 'Program name'), 'PPL');
    await tester.tap(find.widgetWithText(ChoiceChip, '3'));
    await tester.pumpAndSettle();

    // Routines the lifter has (in My workouts, owner 4 Dec), ticked in any
    // order, join in list order.
    await tap(tester, find.text('Add existing days'));
    expect(find.text('In My workouts'), findsNWidgets(3));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Pull'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Push'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2 days'));
    await tester.pumpAndSettle();
    expect(find.text('Days (2)'), findsOneWidget);

    // A new routine, named "Day 3" until named, is the next day.
    await tap(tester, find.widgetWithText(OutlinedButton, 'New day'));
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    expect(nameField(tester, 'Day name').controller.text, 'Day 3');
    await tester.enterText(find.widgetWithText(TextFormField, 'Day name'), 'Legs B');
    await tap(tester, find.text('Add exercises'));
    await tester.tap(find.text('Back Squat'));
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Save day'));
    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(find.text('Days (3)'), findsOneWidget);

    // Dragged first: day 1.
    await dragDay(tester, 'Legs B', -tester.getSize(dayTile('Legs B')).height * 2.5);
    expect(find.text('Up next follows it.'), findsOneWidget);
    await tap(tester, find.text('Start program'));

    expect(find.byType(ProgramEditorScreen), findsNothing);
    expect(find.text('PPL is your plan. Up next: Legs B.'), findsOneWidget);
    final program = app.routines.activeProgram!;
    expect((program.name, program.isCustom, program.daysPerWeek), ('PPL', true, 3));
    final days = app.routines.routinesIn(program.id);
    expect(days.map((r) => r.name), ['Legs B', 'Push', 'Pull']);
    expect(programHeader('PPL', 3), findsOneWidget);
    expect(find.text('Your plan · Up next follows it · 3 days · 3\u00A0days\u00A0a\u00A0week'), findsOneWidget);

    // Home's Up next goes through it, round and round: workouts done since
    // it started (the merge of main into ux1 counts only those; these were
    // backdated before it, from 2 days to 2 hours ago). A minute apart,
    // after the start (a negative `ago`), so their order never rests on the
    // clock moving between two logs (the merge's review).
    await openTab(tester, 'Home');
    expect(upNext('Legs B'), findsOneWidget);
    expect(find.text('PPL · routine 1 of 3'), findsOneWidget);
    await logFinished(app, days[0], ago: -const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);
    expect(find.text('PPL · routine 2 of 3'), findsOneWidget);
    await logFinished(app, days[1], ago: -const Duration(minutes: 2));
    await logFinished(app, days[2], ago: -const Duration(minutes: 3));
    await tester.pumpAndSettle();
    expect(upNext('Legs B'), findsOneWidget, reason: 'round again');
  });

  testWidgets('a program made of routines with history starts on its first day, as its start says '
      '(UX round 1 verification, option a)', (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await savePushPullLegs(app);
    // Done before the program: Pull most recently, then Legs. Counted, they
    // would have made Up next the day after Pull.
    await logFinished(app, app.routines.find('legs'), ago: const Duration(days: 2));
    await logFinished(app, app.routines.find('pull'), ago: const Duration(days: 1));
    await openTab(tester, 'Programs');
    await createFromRoutines(tester, 'Program');
    await tester.enterText(find.widgetWithText(TextField, 'Program name'), 'PPL');
    await tap(tester, find.text('Add existing days'));
    for (final name in ['Push', 'Pull', 'Legs']) {
      await tester.tap(find.widgetWithText(CheckboxListTile, name));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 3 days'));
    await tester.pumpAndSettle();
    // Pull dragged first: the order the lifter set leads.
    await dragDay(tester, 'Pull', -tester.getSize(dayTile('Pull')).height * 1.5);
    await tap(tester, find.text('Start program'));
    final program = app.routines.activeProgram!;
    expect(app.routines.routinesIn(program.id).map((r) => r.name), ['Pull', 'Push', 'Legs']);
    expect(find.text('PPL is your plan. Up next: Pull.'), findsOneWidget);

    await openTab(tester, 'Home');
    expect(upNext('Pull'), findsOneWidget, reason: 'day 1, though Pull was done yesterday');
    expect(find.text('PPL · routine 1 of 3'), findsOneWidget);

    // A workout of a day after the start moves it on.
    await logFinished(app, app.routines.find('pull'), ago: Duration.zero);
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);

    // Ended and resumed (End program's Undo) it keeps its start, so it
    // carries on where it was.
    await app.routines.endProgram(program.id);
    await app.routines.resumeProgram(program.id);
    await tester.pumpAndSettle();
    expect(upNext('Push'), findsOneWidget);
  });

  testWidgets('with none, Programs says what one is and its "Create a program" makes one; so does '
      'Create › Program (UX round 2: one heading, no button of its own)', (
    tester,
  ) async {
    await pumpApp(tester);
    await openTab(tester, 'Programs');
    expect(find.descendant(of: find.byType(ScreenHeader), matching: find.text('Programs')), findsOneWidget,
        reason: 'the page says Programs; no heading under it (owner, 5 Dec)');
    expect(find.widgetWithText(OutlinedButton, 'Create a program', skipOffstage: false), findsOneWidget);
    expect(find.text('New program', skipOffstage: false), findsNothing, reason: "the heading's button went");
    await tap(tester, find.widgetWithText(OutlinedButton, kCreateProgramLabel));
    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(find.textContaining('Pick the days you do in turn.'), findsOneWidget);
    // Nothing changed: back closes it at once.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ProgramEditorScreen), findsNothing);

    await createFromRoutines(tester, 'Program');
    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    // Start waits for a day.
    expect(find.text('Add at least one day.'), findsNothing);
    final start = tester.widget<ElevatedButton>(
      find.ancestor(of: find.text('Start program'), matching: find.byType(ElevatedButton)),
    );
    expect(start.onPressed, isNull);
  });

  testWidgets('Edit days: take a day out (Undo puts it back), reorder, Save; the day out goes to My '
      'workouts', (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await ppl(app);
    await openTab(tester, 'Programs');
    await programMenu(tester, 'PPL', 'Edit program');
    expect(find.widgetWithText(AppBar, 'Edit program'), findsOneWidget);
    expect(nameField(tester, 'Program name').focusNode.hasFocus, isFalse);
    expect(find.text('Days (3)'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove Pull from the program'));
    await tester.pumpAndSettle();
    expect(find.text('Took "Pull" out. It goes to My workouts.'), findsOneWidget);
    expect(find.text('Days (2)'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Days (3)'), findsOneWidget);
    expect(tester.getTopLeft(dayTile('Push')).dy, lessThan(tester.getTopLeft(dayTile('Pull')).dy));
    expect(tester.getTopLeft(dayTile('Pull')).dy, lessThan(tester.getTopLeft(dayTile('Legs')).dy));

    await tester.tap(find.byTooltip('Remove Pull from the program'));
    await tester.pumpAndSettle();
    await dragDay(tester, 'Legs', -tester.getSize(dayTile('Legs')).height * 1.5);

    // Back asks first.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tap(tester, find.text('Save changes'));
    expect(find.text('Saved PPL.'), findsOneWidget);
    final id = app.routines.activeProgram!.id;
    expect(app.routines.routinesIn(id).map((r) => (r.name, r.programDay)), [
      ('Legs', 0),
      ('Push', 1),
    ]);
    expect(app.routines.find('pull')!.programId, ProgramRepository.holdingId(null));
    expect(app.routines.itemsFor('pull'), hasLength(1));
    expect(programHeader('PPL', 2), findsOneWidget);
    expect(programHeader('My workouts', 1), findsOneWidget);
  });

  testWidgets('Edit days: a day taken out, its Undo gone, comes back through Add routines '
      '(UX round 1 review)', (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await ppl(app);
    await openTab(tester, 'Programs');
    await programMenu(tester, 'PPL', 'Edit program');
    await tester.tap(find.byTooltip('Remove Pull from the program'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    await tap(tester, find.text('Add existing days'));
    final pull = find.widgetWithText(CheckboxListTile, 'Pull');
    expect(pull, findsOneWidget);
    expect(find.descendant(of: pull, matching: find.text('Taken out of PPL')), findsOneWidget);
    await tester.tap(pull);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 1 day'));
    await tester.pumpAndSettle();
    expect(find.text('Days (3)'), findsOneWidget);
    await tap(tester, find.text('Save changes'));
    final id = app.routines.activeProgram!.id;
    expect(app.routines.routinesIn(id).map((r) => (r.name, r.programDay)), [
      ('Push', 0),
      ('Legs', 1),
      ('Pull', 2),
    ]);
  });

  testWidgets("Edit days: a day's Undo goes with the editor, by Discard or by Save "
      '(UX round 1 review)', (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await ppl(app);
    await openTab(tester, 'Programs');
    await programMenu(tester, 'PPL', 'Edit program');
    await tester.tap(find.byTooltip('Remove Pull from the program'));
    await tester.pumpAndSettle();
    expect(find.text('Took "Pull" out. It goes to My workouts.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Discard changes'));
    await tester.pumpAndSettle();
    expect(find.byType(ProgramEditorScreen), findsNothing);
    expect(find.text('Took "Pull" out. It goes to My workouts.'), findsNothing,
        reason: 'it would put a day back into an editor no longer open');
    expect(find.text('Undo'), findsNothing);
    expect(app.routines.routinesIn(app.routines.activeProgram!.id).map((r) => r.name), ['Push', 'Pull', 'Legs']);

    await programMenu(tester, 'PPL', 'Edit program');
    await tester.tap(find.byTooltip('Remove Legs from the program'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Save changes'));
    expect(find.text('Saved PPL.'), findsOneWidget, reason: "the editor's own message stays");
    expect(find.text('Undo'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(app.routines.routinesIn(app.routines.activeProgram!.id).map((r) => r.name), ['Push', 'Pull']);
  });

  testWidgets('with only a starter program: Programs, and no Routines group or Create a routine '
      '(owner, 4 Dec: Routines went)', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, size: const Size(390, 1600));
    await ProgramInstaller(
      routines: app.routines,
      findExercise: app.library.find,
    ).install(StarterPrograms.starterFullBody, WeightUnit.kg);
    await openTab(tester, 'Programs');
    expect(find.descendant(of: find.byType(ScreenHeader), matching: find.text('Programs')), findsOneWidget,
        reason: 'the page says Programs; no heading under it (owner, 5 Dec)');
    expect(find.byKey(RoutinesScreen.routinesHeadingKey, skipOffstage: false), findsNothing);
    expect(find.text(emptyRoutinesLine), findsNothing);
    expect(find.widgetWithText(OutlinedButton, kCreateRoutineLabel), findsNothing);
  });

  testWidgets('Delete program keeps its routines by default, with Undo; or deletes them too, '
      'history staying, with Undo', (tester) async {
    final app = await pumpApp(tester);
    await ppl(app);
    final push = app.routines.find('push')!;
    await logFinished(app, push, ago: const Duration(days: 1));
    final id = app.routines.activeProgram!.id;
    await openTab(tester, 'Programs');

    await programMenu(tester, 'PPL', 'Delete program');
    final sheet = find.byType(DeleteProgramSheet);
    expect(find.descendant(of: sheet, matching: find.text('Delete PPL?')), findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('Your workout history stays either way.')),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(RadioListTile<bool>, 'Keep its days in My workouts'),
      findsOneWidget,
    );
    // Left as it opens: the routines stay.
    await tester.tap(find.widgetWithText(OutlinedButton, 'Delete program'));
    await tester.pumpAndSettle();
    expect(find.text('Deleted PPL. Its days are in My workouts.'), findsOneWidget);
    expect(app.routines.programs.map((p) => p.name), ['My workouts'], reason: 'its days, filed');
    expect(programHeader('My workouts', 3), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.activeProgram?.id, id);
    expect(programHeader('PPL', 3), findsOneWidget);
    expect(app.routines.programs.map((p) => p.name), ['PPL'], reason: 'My workouts, empty, shows nowhere');

    await programMenu(tester, 'PPL', 'Delete program');
    await tester.tap(find.text('Delete its days too'));
    await tester.pumpAndSettle();
    expect(find.text('Push, Pull, Legs'), findsOneWidget, reason: 'what goes');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Delete program'));
    await tester.pumpAndSettle();
    expect(find.text('Deleted PPL and its 3 days.'), findsOneWidget);
    expect(app.routines.routines, isEmpty);
    // The workout stays, as it was logged, no longer of a routine.
    expect(app.history.sessions.single.name, 'Push');
    expect(app.history.sessions.single.routineId, isNull);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.routinesIn(id).map((r) => r.name), ['Push', 'Pull', 'Legs']);
    expect(app.history.sessions.single.routineId, 'push', reason: 'its link is back');
  });

  // Owner, 4 Dec: a day taken out stays out; nothing makes a deleted program again.
  testWidgets("Edit days on a former folder's program: the day taken out goes to My workouts, for good",
      (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await savePushPullLegs(app);
    await app.routines.moveToFolder(['push', 'pull'], 'Upper');
    expect(app.routines.programs.map((p) => p.name).toSet(), {'Upper', 'My workouts'});
    await openTab(tester, 'Programs');
    await programMenu(tester, 'Upper', 'Edit program');
    await tester.tap(find.byTooltip('Remove Pull from the program'));
    await tester.pumpAndSettle();
    expect(find.text('Took "Pull" out. It goes to My workouts.'), findsOneWidget);
    await tap(tester, find.text('Save changes'));

    final upper = app.routines.programs.singleWhere((p) => p.name == 'Upper');
    expect(app.routines.routinesIn(upper.id).map((r) => r.name), ['Push']);
    expect(app.routines.find('pull')!.programId, ProgramRepository.holdingId(null));
    await app.routines.load();
    await tester.pumpAndSettle();
    expect(app.routines.routinesIn(upper.id).map((r) => r.name), ['Push'], reason: 'not back at the next load');
    expect(programHeader('Upper', 1), findsOneWidget);
    expect(programHeader('My workouts', 2), findsOneWidget);
  });

  testWidgets('Edit days on My workouts: a day taken out is deleted on Save, and Recently deleted keeps it',
      (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await savePushPullLegs(app);
    await openTab(tester, 'Programs');
    await programMenu(tester, 'My workouts', 'Edit program');
    await tester.tap(find.byTooltip('Remove Pull from the program'));
    await tester.pumpAndSettle();
    expect(find.text('Took "Pull" out. Saving deletes it; it stays in Recently deleted for 30 days.'),
        findsOneWidget);
    await tap(tester, find.text('Save changes'));

    expect(app.routines.find('pull'), isNull);
    expect(app.routines.recentlyDeleted.map((d) => d.id), ['pull']);
    await app.routines.load();
    await tester.pumpAndSettle();
    expect(app.routines.find('pull'), isNull, reason: 'not back at the next load');
    expect(programHeader('My workouts', 2), findsOneWidget);
    expect(find.byTooltip('Recently deleted'), findsOneWidget);
  });

  testWidgets("My workouts' Delete has no Keep: its routines go with it, to Recently deleted; Undo brings all "
      'back', (tester) async {
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    await openTab(tester, 'Programs');
    await programMenu(tester, 'My workouts', 'Delete program');
    final sheet = find.byType(DeleteProgramSheet);
    expect(find.descendant(of: sheet, matching: find.textContaining('Keep its routines')), findsNothing);
    expect(
        find.descendant(
            of: sheet,
            matching: find.text('It holds your days that are in no other program, so they go with it. '
                'Recently deleted keeps them for 30 days.')),
        findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Delete program'));
    await tester.pumpAndSettle();
    expect(find.text('Deleted My workouts and its 3 days.'), findsOneWidget);
    expect(app.routines.routines, isEmpty);
    expect(app.routines.programs, isEmpty, reason: 'nothing makes it again');
    expect(app.routines.recentlyDeleted, hasLength(3));

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.routinesIn(ProgramRepository.holdingId(null)).map((r) => r.name), ['Push', 'Pull', 'Legs']);
  });

  // Owner, 5 Dec: a program's days are managed in it.
  testWidgets("a program's + Add day: the day editor on its next \"Day N\"; the day saved is its last, the "
      'running rotation goes on; closed without saving, nothing is added', (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1400));
    await savePushPullLegs(app);
    final split = await app.routines.createProgram('Split', ['push', 'pull']);
    await openTab(tester, 'Programs');
    // Split's tile, the first: the running program leads.
    final add = find.text('Add day').first;
    expect(find.text('Add day'), findsNWidgets(2), reason: 'Split, and My workouts (Legs)');

    await tap(tester, add);
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    expect(nameField(tester, 'Day name').controller.text, 'Day 3');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(app.routines.routinesIn(split.id).map((r) => r.name), ['Push', 'Pull'], reason: 'nothing saved');

    await tap(tester, add);
    await tap(tester, find.text('Add exercises'));
    await tester.tap(find.text('Back Squat'));
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Save day'));
    expect(app.routines.routinesIn(split.id).map((r) => r.name), ['Push', 'Pull', 'Day 3']);
    expect(app.routines.activeProgram?.id, split.id);
    expect(app.routines.routinesIn(ProgramRepository.holdingId(null)).map((r) => r.name), ['Legs'],
        reason: 'not left in My workouts');
    expect(programHeader('Split', 3), findsOneWidget);
  });

  testWidgets('a starter program installed is deleted the same way', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    final plan = await ProgramInstaller(
      routines: app.routines,
      findExercise: app.library.find,
    ).install(StarterPrograms.starterFullBody, WeightUnit.kg);
    await openTab(tester, 'Programs');
    await programMenu(tester, 'Starter Full Body', 'Delete program');
    await tester.tap(find.text('Delete its days too'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Delete program'));
    await tester.pumpAndSettle();
    expect(app.routines.programs, isEmpty);
    expect(app.routines.routines, isEmpty);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.routinesIn(plan.program.id).map((r) => r.name), [
      'Full Body A',
      'Full Body B',
    ]);
    expect(app.routines.activeProgram?.templateId, StarterPrograms.starterFullBody.id);
  });

  testWidgets("Rename; End program's Undo; Start again once ended", (tester) async {
    final app = await pumpApp(tester);
    await ppl(app, daysPerWeek: 4);
    final id = app.routines.activeProgram!.id;
    await openTab(tester, 'Programs');

    await programMenu(tester, 'PPL', 'Rename');
    expect(find.text('Rename program'), findsOneWidget);
    expect(
      nameField(tester, 'Program name').controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 3),
    );
    await tester.enterText(find.widgetWithText(TextField, 'Program name'), '');
    await tester.pump();
    expect(find.text('Give the program a name.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Program name'), '  Upper   Lower ');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Renamed "PPL" to "Upper Lower".'), findsOneWidget);
    expect(programHeader('Upper Lower', 3), findsOneWidget);
    expect(app.routines.findProgram(id)!.daysPerWeek, 4, reason: 'only the name changed');

    await programMenu(tester, 'Upper Lower', 'End program');
    await tester.tap(find.widgetWithText(TextButton, 'End program'));
    await tester.pumpAndSettle();
    expect(app.routines.activeProgram, isNull);
    expect(find.text('Upper Lower ended.'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.routines.activeProgram?.id, id);

    await programMenu(tester, 'Upper Lower', 'End program');
    await tester.tap(find.widgetWithText(TextButton, 'End program'));
    await tester.pumpAndSettle();
    await programMenu(tester, 'Upper Lower', 'Start again');
    expect(app.routines.activeProgram?.id, id);
    expect(find.text('Upper Lower is your plan again. Up next follows it.'), findsOneWidget);
  });

  testWidgets('discarding a new program keeps the routine made in it, and says so', (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await openTab(tester, 'Programs');
    await tap(tester, find.widgetWithText(OutlinedButton, kCreateProgramLabel));
    await tap(tester, find.widgetWithText(OutlinedButton, 'New day'));
    expect(nameField(tester, 'Day name').controller.text, 'Day 1');
    await tap(tester, find.text('Add exercises'));
    await tester.tap(find.text('Back Squat'));
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Save day'));

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard this program?'), findsOneWidget);
    expect(find.textContaining('Day 1 stays in My workouts.'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Discard program'));
    await tester.pumpAndSettle();
    expect(find.byType(ProgramEditorScreen), findsNothing);
    expect(app.routines.programs.map((p) => p.name), ['My workouts']);
    expect(app.routines.routines.single.name, 'Day 1');
    expect(app.routines.routines.single.programId, app.routines.programs.single.id);
  });

  testWidgets('the editor and the delete sheet fit 360 × 640 at 200% text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    await ppl(app, daysPerWeek: 3);
    await openTab(tester, 'Programs');
    await programMenu(tester, 'PPL', 'Edit program');
    final list = find
        .descendant(of: find.byType(ProgramEditorScreen), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(find.text('Add existing days'), 300, scrollable: list);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tap(tester, find.text('Add existing days'));
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.text('Add days'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete program'));
    await tester.pumpAndSettle();
    expect(find.byType(DeleteProgramSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(DeleteProgramSheet), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(app.routines.programs, hasLength(1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('iOS at 200% text: the + sheet (Create), the editor and the program ⋯', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640));
    await ppl(app);
    await openTab(tester, 'Programs');
    await tester.tap(find.byTooltip('Create a program or day'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is ChooserSheet), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget, reason: 'the X every bottom sheet has');
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Program'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Program'));
    await tester.pumpAndSettle();
    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await programMenu(tester, 'PPL', 'Rename');
    expect(tester.takeException(), isNull);
    expect(app.routines.programs, hasLength(1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the editor meets the tap-target and label guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    await ppl(app);
    await openTab(tester, 'Programs');
    await programMenu(tester, 'PPL', 'Edit program');
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g), reason: g.description);
    }
    semantics.dispose();
  });

  testWidgets("'/program-editor' with {'program': p} edits p; openProgramEditor goes through it", (
    tester,
  ) async {
    final app = await pumpApp(tester);
    await ppl(app);
    final program = app.routines.activeProgram!;
    final nav = Navigator.of(tester.element(find.byType(HomeScreen)));
    unawaited(openProgramEditor(nav.context, program: program));
    await tester.pumpAndSettle();
    final route = ModalRoute.of(tester.element(find.byType(ProgramEditorScreen)))!;
    expect(route.settings.name, '/program-editor');
    expect(route.settings.arguments, {'program': program});
    expect(find.widgetWithText(AppBar, 'Edit program'), findsOneWidget);
    expect(find.text('Days (3)'), findsOneWidget);
  });
}
