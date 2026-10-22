// The Routines tab: Routines | Exercises, the floating button (Create, or
// New exercise), and routine cards (last done, Start, drag to reorder,
// Duplicate). UX round 2 (owner feedback: "the 3 dots and the plus and the
// new program and new routine yellow text buttons all do the same thing
// right?"): Create is the page's one way to make anything, and an empty
// group carries its one button until it has something.
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_view.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/muscle_grid.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/routines_tab.dart';
import '../support/workouts.dart';

Future<void> openRoutinesTab(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
  await tester.pumpAndSettle();
}

/// The card showing [name].
Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Card)).first;

Finder inCard(String name, Finder f) => find.descendant(of: card(name), matching: f);

Finder get fab => find.byType(FloatingActionButton);

/// A program of the lifter's own made of Push and Pull, running.
Future<Program> _ownProgram(AppHarness app) =>
    app.routines.createProgram('Split', ['push', 'pull']);

void main() {
  // Real text widths: a card's facts line fits on one line as on a phone.
  setUpAll(loadAppFonts);

  testWidgets('two labelled pages, Routines first, and a floating "Create": its sheet says what each '
      'row makes, and Routine opens the builder', (tester) async {
    await pumpApp(tester);
    await openRoutinesTab(tester);
    expect(find.widgetWithText(Tab, 'Routines'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Exercises'), findsOneWidget);
    expect(find.byTooltip('Exercise library'), findsNothing, reason: 'no unlabelled book icon');
    expect(find.widgetWithText(FloatingActionButton, 'Create'), findsOneWidget);
    expect(find.byTooltip('Create a routine, program or folder'), findsOneWidget);
    final location = tester
        .widget<Scaffold>(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first)
        .floatingActionButtonLocation;
    expect(location, FloatingActionButtonLocation.endFloat);

    await tester.tap(fab);
    await tester.pumpAndSettle();
    final menu = createSheet;
    expect(find.descendant(of: menu, matching: find.text('Create')), findsOneWidget);
    for (final (label, detail) in [
      ('Routine', 'Exercises and sets to start any time'),
      ('Program', 'Routines that take turns on Home, in order'),
      ('Starter plan', 'A ready-made program to begin with'),
      ('Plan with AI', 'Claude, ChatGPT or another AI plans your routines'),
      ('Folder', 'Only groups routines'),
      ('Shared routine', 'One someone sent you'),
    ]) {
      expect(find.descendant(of: menu, matching: find.text(label)), findsOneWidget);
      expect(find.descendant(of: menu, matching: find.text(detail)), findsOneWidget);
    }
    await tester.tap(find.descendant(of: menu, matching: find.text('Routine')));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'New routine'), findsOneWidget);
  });

  testWidgets("each of Create's rows does its job: a program, the starter plans, a folder, a shared "
      'routine', (tester) async {
    await pumpApp(tester);
    await openRoutinesTab(tester);
    Future<void> create(String row) async {
      await tester.tap(fab);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: createSheet, matching: find.text(row)));
      await tester.pumpAndSettle();
    }

    await create('Program');
    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'New program'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await create('Starter plan');
    expect(find.widgetWithText(AppBar, 'Starter plans'), findsOneWidget, reason: 'the picker, named as its way in');
    await tester.pageBack();
    await tester.pumpAndSettle();

    await create('Folder');
    expect(find.text('New folder'), findsOneWidget, reason: "New folder's sheet");
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await create('Shared routine');
    expect(find.text('Add a shared routine'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Shared routine'), findsOneWidget);
  });

  testWidgets('the page has nothing else that makes things: no ⋯, no folder icon, no "New program" or '
      '"New routine" headings, no "Add a shared routine" link', (tester) async {
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    await app.routines.endProgram((await _ownProgram(app)).id);
    await openRoutinesTab(tester);
    expect(find.byTooltip('Routines menu'), findsNothing);
    expect(find.byTooltip('New folder'), findsNothing);
    for (final text in ['New program', 'New routine', 'Add a shared routine', 'Make a program']) {
      expect(find.text(text, skipOffstage: false), findsNothing, reason: text);
    }
    // The headings stay, as headings: Programs and Routines.
    expect(find.text('Programs'), findsOneWidget);
    expect(find.text('Routines', skipOffstage: false), findsWidgets);
    // The per-item ⋯ stay: they act on that item.
    expect(inCard('Legs', find.byTooltip('More')), findsOneWidget);
    expect(find.byTooltip('Split options'), findsOneWidget);
  });

  testWidgets('an exercise made on the Exercises page opens on its How to; back is the library as it was',
      (tester) async {
    final app = await pumpApp(tester);
    await openRoutinesTab(tester);
    await tester.tap(find.widgetWithText(Tab, 'Exercises'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(MuscleGrid), matching: find.text('Core')));
    await tester.pumpAndSettle();
    await tester.tap(fab);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Copenhagen Plank');
    await tester.ensureVisible(find.text('Create exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create exercise'));
    await tester.pumpAndSettle();

    // Its page says it was made, and holds single side, notes and a photo.
    final detail = find.byType(ExerciseDetailScreen);
    expect(detail, findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Copenhagen Plank')), findsOneWidget);
    expect(DefaultTabController.of(tester.element(find.byType(TabBarView))).index, ExerciseDetailTab.howTo.index);
    expect(app.library.all.singleWhere((e) => e.isCustom).name, 'Copenhagen Plank');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(detail, findsNothing);
    expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Core')).selected, isTrue);
    expect(find.text('Copenhagen Plank'), findsOneWidget);
  });

  testWidgets('the button follows the page: "New exercise" opens the new-exercise sheet',
      (tester) async {
    await pumpApp(tester);
    await openRoutinesTab(tester);
    await tester.tap(find.widgetWithText(Tab, 'Exercises'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseLibraryView), findsOneWidget);
    expect(find.widgetWithText(FloatingActionButton, 'New exercise'), findsOneWidget);

    // Prefilled from the search, as the library's own + is.
    await tester.enterText(find.byType(TextField).first, 'cable fly');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(fab, findsNothing, reason: 'hidden while the keyboard is up');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(fab);
    await tester.pumpAndSettle();
    expect(find.text('New exercise'), findsWidgets);
    expect(tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Name')).controller!.text,
        'Cable Fly');
    Navigator.of(tester.element(find.byType(TextFormField).first)).pop();
    await tester.pumpAndSettle();

    // Back on Routines, the button is "Create" again.
    await tester.tap(find.widgetWithText(Tab, 'Routines'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FloatingActionButton, 'Create'), findsOneWidget);
  });

  testWidgets("a sideways swipe doesn't page the tabs: on this page it belongs to a card's Delete",
      (tester) async {
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    await openRoutinesTab(tester);
    await tester.fling(find.byKey(RoutinesScreen.routinesHeadingKey), const Offset(-400, 0), 1000,
        warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(DefaultTabController.of(tester.element(find.byType(TabBarView))).index, 0);
    expect(find.byType(ExerciseLibraryView), findsNothing);
    expect(app.routines.routines.map((r) => r.id), containsAll(['push', 'pull', 'legs']));
  });

  testWidgets("a routine is shared from its ⋯ menu, and a shared one added from Create's Shared routine",
      (tester) async {
    final app = await pumpApp(tester);
    await openRoutinesTab(tester);
    // With no routine yet, the empty tab has no link of its own for it.
    expect(find.text('Add a shared routine'), findsNothing);
    await app.routines.save(Routine(id: 'r', name: 'Push', createdAt: DateTime(2026)), [
      const RoutineExercise(id: 'i', routineId: 'r', exerciseId: 'seed-bench-press', targetSets: 3,
          targetReps: 5, targetWeight: 60, orderInRoutine: 0),
    ]);
    await app.routines.save(Routine(id: 'empty', name: 'Empty', createdAt: DateTime(2026)), const []);
    await tester.pumpAndSettle();

    await tester.tap(inCard('Push', find.byTooltip('More')));
    await tester.pumpAndSettle();
    expect(find.text('Share'), findsOneWidget);
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(find.text('Share Push'), findsOneWidget);
    Navigator.of(tester.element(find.text('Share Push'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(inCard('Empty', find.byTooltip('More')));
    await tester.pumpAndSettle();
    expect(find.text('Share'), findsNothing, reason: 'nothing to share');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // Under the cards: nothing (UX round 2); Create has it.
    expect(find.text('Add a shared routine', skipOffstage: false), findsNothing);
    await tester.tap(fab);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: createSheet, matching: find.text('Shared routine')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Shared routine'), findsOneWidget);
  });

  group('an empty group: one line and its button, gone once it has something', () {
    final programsHeading = find.byKey(RoutinesScreen.programsHeadingKey, skipOffstage: false);
    final routinesHeading = find.byKey(RoutinesScreen.routinesHeadingKey, skipOffstage: false);

    testWidgets('a new install: Routines leads with Create a routine, then Programs with Create a '
        'program and Browse starter plans; each does its job', (tester) async {
      await pumpApp(tester);
      await openRoutinesTab(tester);
      expect(find.text(emptyRoutinesLine), findsOneWidget);
      expect(find.text('None yet. A program is routines that take turns on Home, in order.'), findsNothing,
          reason: 'Programs has its two buttons and no line (22 Oct)');
      expect(find.text('No routines yet'), findsNothing, reason: 'no third, separate empty state');
      final routinesTop = tester.getTopLeft(routinesHeading).dy;
      final programsTop = tester.getTopLeft(programsHeading).dy;
      expect(routinesTop, lessThan(programsTop), reason: 'with neither, Routines leads');
      expect(find.widgetWithText(OutlinedButton, 'Create a routine'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Create a program'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Browse starter plans'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Create a routine'));
      await tester.pumpAndSettle();
      expect(find.byType(RoutineBuilderScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Create a program'));
      await tester.pumpAndSettle();
      expect(find.byType(ProgramEditorScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(OutlinedButton, 'Browse starter plans'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Browse starter plans'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Starter plans'), findsOneWidget);
    });

    testWidgets("routines of the lifter's own: Routines' button goes and Programs' comes after them; "
        "a program running: Programs leads and its button goes", (tester) async {
      final app = await pumpApp(tester);
      await savePushPullLegs(app);
      await openRoutinesTab(tester);
      expect(find.text(emptyRoutinesLine), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Create a routine'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Create a program', skipOffstage: false), findsOneWidget);
      final firstCard = tester.getTopLeft(card('Push')).dy;
      expect(firstCard, lessThan(tester.getTopLeft(programsHeading).dy),
          reason: 'their routines first, the empty Programs after them');

      await _ownProgram(app);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(OutlinedButton, 'Create a program'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Browse starter plans'), findsNothing);
      expect(tester.getTopLeft(programsHeading).dy, lessThan(tester.getTopLeft(routinesHeading).dy),
          reason: 'a program running leads, as before');
    });

    testWidgets('fits a 360 × 640 phone at 200% text, buttons whole and labelled', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, size: const Size(360, 640));
      await openRoutinesTab(tester);
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      // The headings read as headings (Routines' has none while it leads:
      // the tab says it, 22 Oct).
      final list = find.descendant(of: find.byKey(RoutinesScreen.listKey), matching: find.byType(Scrollable)).first;
      for (final heading in [programsHeading]) {
        await tester.scrollUntilVisible(heading, 100, scrollable: list);
        await tester.pumpAndSettle();
        expect(
            find.descendant(
                of: heading, matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.header == true)),
            findsOneWidget);
      }
      tester.state<ScrollableState>(list).position.jumpTo(0);
      await tester.pumpAndSettle();
      for (final label in ['Create a routine', 'Create a program', 'Browse starter plans']) {
        final button = find.widgetWithText(OutlinedButton, label);
        await tester.scrollUntilVisible(button, 100, scrollable: list);
        await tester.pumpAndSettle();
        // Wrapped if need be, never cut: the label sits inside its button.
        final text = tester.getRect(find.descendant(of: button, matching: find.text(label)));
        final box = tester.getRect(button);
        expect(box.contains(text.topLeft) && box.contains(text.bottomRight - const Offset(0.1, 0.1)), isTrue,
            reason: '$label whole');
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        expect(find.bySemanticsLabel(label), findsWidgets, reason: 'read as it says');
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });
  });

  testWidgets('no floating button on the other tabs', (tester) async {
    await pumpApp(tester);
    expect(fab, findsNothing);
    await openRoutinesTab(tester);
    expect(fab, findsOneWidget);
    await openProgress(tester, ProgressSegment.history);
    expect(fab, findsNothing);
  });

  group('routine cards', () {
    testWidgets('say when each was last done, and Start starts that routine', (tester) async {
      final app = await pumpApp(tester);
      final [push, pull, _] = await savePushPullLegs(app);
      await logFinished(app, pull, ago: const Duration(days: 1));
      final pushed = await logFinished(app, push, ago: const Duration(days: 3));
      await openRoutinesTab(tester);

      expect(inCard('Push', find.text('Last done ${DateFormat.E().format(pushed.date)} · 1 exercise · about 5 min')),
          findsOneWidget);
      expect(inCard('Pull', find.text('Last done yesterday · 1 exercise · about 5 min')), findsOneWidget);
      expect(inCard('Legs', find.text('Not done yet · 1 exercise · about 5 min')), findsOneWidget);
      expect(inCard('Legs', find.text('Back Squat')), findsOneWidget);

      // Clear of the floating "Create".
      await Scrollable.ensureVisible(tester.element(inCard('Legs', find.byTooltip('Start workout'))),
          alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(inCard('Legs', find.byTooltip('Start workout')));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId,
          'legs');
    });

    testWidgets("say how long each takes, as Home's next workout does, with Settings' rests", (tester) async {
      final app = await pumpApp(tester);
      await savePushPullLegs(app);
      await app.routines.save(Routine(id: 'e', name: 'Empty', createdAt: DateTime(2026)), const []);
      await openRoutinesTab(tester);
      expect(inCard('Legs', find.text('Not done yet · 1 exercise · about 5 min')), findsOneWidget);
      // Nothing to do, no time.
      expect(inCard('Empty', find.textContaining('min')), findsNothing);

      // Settings' warm-up rest counts: 5 sets of 40 s, two 90 s rests and
      // two warm-up rests.
      await app.routines.save(Routine(id: 'w', name: 'Warm', createdAt: DateTime(2026)), const [
        RoutineExercise(id: 'w-1', routineId: 'w', exerciseId: 'seed-back-squat', targetSets: 3,
            targetReps: 5, targetWeight: 100, orderInRoutine: 0, restSeconds: 90, warmupSets: 2),
      ]);
      await app.training.setWarmupRestSeconds(60);
      await tester.pumpAndSettle();
      expect(inCard('Warm', find.text('Not done yet · 1 exercise · about 10 min')), findsOneWidget);
      await app.training.setWarmupRestSeconds(15);
      await tester.pumpAndSettle();
      expect(inCard('Warm', find.text('Not done yet · 1 exercise · about 5 min')), findsOneWidget);
    });

    testWidgets('the time wraps at 200% text on a small phone rather than overflowing', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester, size: const Size(360, 640));
      await savePushPullLegs(app);
      await openRoutinesTab(tester);
      final facts = inCard('Push', find.text('Not done yet · 1 exercise · about 5 min'));
      await tester.ensureVisible(facts);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      expect(tester.getRect(card('Push')).contains(tester.getRect(facts).bottomRight - const Offset(0.1, 0.1)),
          isTrue,
          reason: 'the whole line, inside its card');
    });

    testWidgets("the ⋯ starts it too, as Home does: with a workout still open it asks first, and "
        'Start anyway opens the new one', (tester) async {
      final app = await pumpApp(tester);
      await savePushPullLegs(app);
      await app.routines.save(Routine(id: 'e', name: 'Empty', createdAt: DateTime(2026)), const []);
      await openRoutinesTab(tester);
      ActiveSessionScreen onScreen() => tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen));
      final menuStart = find.ancestor(
          of: find.text('Start workout'), matching: find.byWidgetPredicate((w) => w is PopupMenuItem));

      await tester.tap(inCard('Empty', find.byTooltip('More')));
      await tester.pumpAndSettle();
      expect(menuStart, findsNothing, reason: 'nothing to start; the card offers Add exercises');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(inCard('Push', find.byTooltip('More')));
      await tester.pumpAndSettle();
      await tester.tap(menuStart);
      await tester.pumpAndSettle();
      final push = onScreen().controller;
      expect(push.session.routineId, 'push');

      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      expect(find.byType(RoutinesScreen), findsOneWidget);
      // Clear of the workout bar.
      await Scrollable.ensureVisible(tester.element(inCard('Pull', find.byTooltip('More'))), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(inCard('Pull', find.byTooltip('More')));
      await tester.pumpAndSettle();
      await tester.tap(menuStart);
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'it asks first');
      expect(find.text('Push is still open'), findsOneWidget);
      await tester.tap(find.text('Start Pull anyway'));
      await tester.pumpAndSettle();
      expect(onScreen().controller.session.routineId, 'pull');
      expect(await app.sessions.getSession(push.session.id), isNotNull, reason: 'Push stays open');
    });

    testWidgets("the card Home's Up next offers says so: the rotation, a Change pick, a program's next day",
        (tester) async {
      final app = await pumpApp(tester);
      final [push, pull, legs] = await savePushPullLegs(app);
      await logFinished(app, push, ago: const Duration(days: 1));
      await openRoutinesTab(tester);
      Finder marked(String name) => inCard(name, find.text('Up next'));
      expect(marked('Pull'), findsOneWidget, reason: 'after Push, the lifter\'s own rotation');
      expect(find.text('Up next'), findsOneWidget, reason: 'one card');

      // Home's Change moves it on both tabs.
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Home')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(RadioListTile<String>, 'Legs'));
      await tester.pumpAndSettle();
      await openRoutinesTab(tester);
      expect(marked('Legs'), findsOneWidget);
      expect(marked('Pull'), findsNothing);

      // A program: its next day, which a workout of it moves on.
      await app.routines.createProgram('PPL', [pull.id, push.id, legs.id]);
      await tester.pumpAndSettle();
      expect(marked('Pull'), findsOneWidget, reason: 'its first day');
      await logFinished(app, app.routines.find(pull.id), ago: const Duration(minutes: 30)); // finished since it started
      await tester.pumpAndSettle();
      expect(marked('Push'), findsOneWidget);
      expect(find.text('Up next'), findsOneWidget);
    });

    testWidgets('a routine with no exercises offers to add some', (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(Routine(id: 'e', name: 'Empty', createdAt: DateTime(2026)), const []);
      await openRoutinesTab(tester);
      expect(inCard('Empty', find.byTooltip('Start workout')), findsNothing);
      await tester.tap(inCard('Empty', find.byTooltip('Add exercises')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Edit routine'), findsOneWidget);
    });

    testWidgets('holding and dragging a card saves the new order (routines.position)',
        (tester) async {
      final app = await pumpApp(tester);
      await savePushPullLegs(app);
      await openRoutinesTab(tester);

      // No handle since 22 Oct: hold the card, then drag.
      expect(inCard('Push', find.byIcon(Icons.drag_indicator_rounded)), findsNothing);
      final gesture = await tester.startGesture(tester.getCenter(inCard('Push', find.text('Push'))));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      final below = tester.getSize(card('Push')).height * 2;
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, below / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      expect(app.routines.routines.map((r) => r.id), ['pull', 'legs', 'push']);
      final rows = await app.db.db.query('routines', columns: ['id', 'position'], orderBy: 'position');
      expect(rows.map((r) => r['id']), ['pull', 'legs', 'push']);
      expect(tester.getTopLeft(card('Pull')).dy, lessThan(tester.getTopLeft(card('Push')).dy));
    });

    testWidgets('screen readers can move a card with the list\'s actions', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester);
      await savePushPullLegs(app);
      await openRoutinesTab(tester);
      final node = tester.getSemantics(find
          .ancestor(of: find.text('Push'), matching: find.byType(ReorderableDelayedDragStartListener))
          .first);
      final labels = [
        for (final id in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
          CustomSemanticsAction.getAction(id)!.label,
      ];
      expect(labels, contains('Move down'));
      semantics.dispose();
    });

    testWidgets('Duplicate puts a copy right after the original', (tester) async {
      final app = await pumpApp(tester);
      await savePushPullLegs(app);
      await openRoutinesTab(tester);
      await tester.tap(inCard('Push', find.byTooltip('More')));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Duplicate'));
      await tester.pumpAndSettle();

      expect(app.routines.routines.map((r) => r.name), ['Push', 'Push (copy)', 'Pull', 'Legs']);
      final copy = app.routines.routines[1];
      expect(app.routines.itemsFor(copy.id).single.exerciseId, 'seed-bench-press');
      expect(find.text('Saved "Push (copy)".'), findsOneWidget);
      expect(card('Push (copy)'), findsOneWidget);

      // The snackbar's Rename: the first step of a variant.
      await tester.tap(find.widgetWithText(SnackBarAction, 'Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Routine name'), 'Push B');
      await tester.tap(find.text('Save').last);
      await tester.pumpAndSettle();
      expect(app.routines.find(copy.id)!.name, 'Push B');
    });

    testWidgets("a program day's copy goes to My routines: the snackbar says so and it comes into view, "
        'its section opened', (tester) async {
      final app = await pumpApp(tester, size: const Size(390, 700));
      await savePushPullLegs(app);
      await app.routines.save(Routine(id: 'arms', name: 'Arms', createdAt: DateTime(2026)), [
        const RoutineExercise(id: 'arms-1', routineId: 'arms', exerciseId: 'seed-bicep-curl', targetSets: 3,
            targetReps: 10, targetWeight: 10, orderInRoutine: 0),
      ]);
      await app.routines.createProgram('Split', ['push', 'pull', 'legs']);
      await openRoutinesTab(tester);
      // My routines collapsed, below the program.
      final list = find.descendant(of: find.byKey(RoutinesScreen.listKey), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.textContaining('My routines ·'), 200, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('My routines ·'));
      await tester.pumpAndSettle();
      expect(find.text('Arms'), findsNothing);
      await tester.drag(list, const Offset(0, 3000));
      await tester.pumpAndSettle();

      await tester.tap(inCard('Push', find.byTooltip('More')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Duplicate'));
      await tester.pumpAndSettle();
      expect(find.text('Saved "Push (copy)" in My routines.'), findsOneWidget);
      final copy = app.routines.routines.firstWhere((r) => r.name == 'Push (copy)');
      expect(copy.programId, isNull);
      expect(find.text('Push (copy)').hitTestable(), findsOneWidget, reason: 'on screen, its section open');
    });
  });
}
