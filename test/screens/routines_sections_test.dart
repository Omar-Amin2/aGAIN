// The Routines tab in Hevy's sections (hevy-reference H15): one per program
// ("Starter Full Body · 2", the running one first), one per folder
// (`routines.folder`), then "My routines". A header collapses its section
// and the choice is kept in the Hive box; a drag reorders within a section;
// a program's ⋯ has Program details and End program; the tab's ⋯ opens the
// starter plans.
import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/repositories/program_repository.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/program_picker_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/services/routine_sections.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/routines_tab.dart';
import '../support/workouts.dart';

Future<void> openRoutinesTab(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Programs')));
  await tester.pumpAndSettle();
}

Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Card)).first;
Finder inCard(String name, Finder f) => find.descendant(of: card(name), matching: f);
// A section's group, not its card list: at 200% text on a small phone only
// the first header may show.
Finder get list => find
    .ancestor(of: find.byType(SliverMainAxisGroup).first, matching: find.byType(Scrollable))
    .first;

double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

Future<InstalledProgram> install(AppHarness app, ProgramTemplate template) =>
    ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(template, WeightUnit.kg);

/// Push / Pull / Legs of the lifter's own (filed in My workouts), "Arms" in
/// the folder "Summer" (filed in a program of its name), and Starter Full
/// Body running.
Future<InstalledProgram> fill(AppHarness app) async {
  await savePushPullLegs(app);
  await app.routines.save(Routine(id: 'arms', name: 'Arms', createdAt: DateTime(2026), folder: 'Summer'), [
    const RoutineExercise(id: 'arms-1', routineId: 'arms', exerciseId: 'seed-bicep-curl',
        targetSets: 3, targetReps: 10, targetWeight: 10, orderInRoutine: 0),
  ]);
  return install(app, StarterPrograms.starterFullBody);
}

/// Holds [name]'s card, then drags it [dy] (no handle since 22 Oct).
Future<void> drag(WidgetTester tester, String name, double dy) async {
  final gesture = await tester.startGesture(tester.getCenter(inCard(name, find.text(name))));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  for (var i = 0; i < 10; i++) {
    await gesture.moveBy(Offset(0, dy / 10));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  // Real text widths: a card's facts line fits on one line as on a phone.
  setUpAll(loadAppFonts);

  testWidgets("sections: the running program, then those the lifter's routines are filed in: a folder's, "
      'then My workouts', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    await fill(app);
    await openRoutinesTab(tester);

    expect(programHeader('Starter Full Body', 2), findsOneWidget);
    expect(find.text('Your plan · Up next follows it · 2 days'), findsOneWidget);
    expect(tester.getTopLeft(programHeader('Starter Full Body', 2)).dy, lessThan(top(tester, 'Full Body A')));
    expect(top(tester, 'Full Body A'), lessThan(top(tester, 'Full Body B')));
    await tester.scrollUntilVisible(programHeader('My workouts', 3), 300, scrollable: list);
    expect(tester.getTopLeft(programHeader('Summer', 1)).dy, lessThan(top(tester, 'Arms')));
    expect(top(tester, 'Arms'), lessThan(tester.getTopLeft(programHeader('My workouts', 3)).dy));
    expect(tester.getTopLeft(programHeader('My workouts', 3)).dy, lessThan(top(tester, 'Push')));
    expect(find.textContaining('Ended'), findsNothing, reason: 'never started, so never ended');
    // Each section's cards are their own reorderable list.
    expect(find.byType(SliverReorderableList), findsNWidgets(3));
  });

  testWidgets('a header collapses its section; the choice is kept, and going back to the '
      'default forgets it', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    await savePushPullLegs(app);
    await openRoutinesTab(tester);
    final header = programHeader('My workouts', 3);
    expect(tester.getSemantics(header).flagsCollection.isExpanded, Tristate.isTrue);
    final key = RoutineSection.programKey(ProgramRepository.holdingId(null));

    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(find.text('Push'), findsNothing);
    expect(app.routineSections.isCollapsed(key), isTrue);
    expect(app.routineSections.toJson(), {key: true});
    expect(tester.getSemantics(header).flagsCollection.isExpanded, Tristate.isFalse);

    // Still collapsed after the tab rebuilds from the store.
    await app.routines.load();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await openRoutinesTab(tester);
    expect(find.text('Push'), findsNothing);

    // A screen reader's double tap opens it again.
    tester.semantics.tap(find.semantics.byLabel(RegExp('^My workouts, 3 days')));
    await tester.pumpAndSettle();
    expect(find.text('Push'), findsOneWidget);
    expect(app.routineSections.toJson(), isEmpty, reason: 'open is the default: nothing stored');
    semantics.dispose();
  });

  testWidgets('End program asks first; the ended plan keeps its days, collapsed, with details only',
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    final plan = await fill(app);
    await openRoutinesTab(tester);

    await tester.tap(find.byTooltip('Starter Full Body options'));
    await tester.pumpAndSettle();
    expect(find.text('Program details'), findsOneWidget);
    await tester.tap(find.text('End program'));
    await tester.pumpAndSettle();
    expect(find.text('End Starter Full Body?'), findsOneWidget);
    expect(find.textContaining('Its 2 days stay in Programs'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(app.routines.activeProgram, isNotNull, reason: 'cancelled');

    await tester.tap(find.byTooltip('Starter Full Body options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End program'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'End program'));
    await tester.pumpAndSettle();

    expect(app.routines.activeProgram, isNull);
    expect(app.routines.routinesIn(plan.program.id), hasLength(2));
    expect(find.text('Starter Full Body ended.'), findsOneWidget);
    final ended = app.routines.findProgram(plan.program.id)!.archivedAt!;
    // With Other programs now, below the others (each with its Add day),
    // at the list's end: the "ended" snackbar goes first, so the header's
    // ⋯ isn't under it, however long the database took.
    ScaffoldMessenger.of(tester.element(find.text('Starter Full Body ended.'))).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(programHeader('Starter Full Body'), 200, scrollable: list);
    await tester.pumpAndSettle();
    expect(find.text('Ended ${DateFormat.MMMd().format(ended)} · 2 days'), findsOneWidget);
    expect(find.text('Full Body A'), findsNothing, reason: 'an ended plan starts collapsed');
    await tester.tap(find.byTooltip('Starter Full Body options'));
    await tester.pumpAndSettle();
    expect(find.text('End program'), findsNothing);
    expect(find.text('Program details'), findsOneWidget);
  });

  testWidgets('Program details: when it started, its days with their exercises, how it progresses',
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    final plan = await fill(app);
    await openRoutinesTab(tester);
    await tester.tap(find.byTooltip('Starter Full Body options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Program details'));
    await tester.pumpAndSettle();

    final sheet = find.byType(ProgramDetailsSheet);
    expect(sheet, findsOneWidget);
    Finder inSheet(Finder f) => find.descendant(of: sheet, matching: f);
    expect(inSheet(find.text('Running since ${DateFormat.yMMMd().format(plan.program.startedAt)} · 2 routines')),
        findsOneWidget);
    expect(inSheet(find.text('1. Full Body A')), findsOneWidget);
    expect(inSheet(find.text('Leg Press')), findsOneWidget);
    expect(inSheet(find.text('3 × 8–12')), findsWidgets);
    expect(inSheet(find.text('How it progresses')), findsOneWidget);
    await tester.ensureVisible(inSheet(find.text('Close')));
    await tester.tap(inSheet(find.text('Close')));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
  });

  testWidgets("Program details shows a plan's sets and top load, so 5/3/1's weeks differ", (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    final maxes = {for (final id in StarterPrograms.fiveThreeOne.trainingMaxLifts) id: 100.0};
    await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.fiveThreeOne, WeightUnit.kg, trainingMaxes: maxes);
    await openRoutinesTab(tester);
    await tester.tap(find.byTooltip('5/3/1 options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Program details'));
    await tester.pumpAndSettle();
    final sheet = find.byType(ProgramDetailsSheet);
    Finder inSheet(String text) => find.descendant(of: sheet, matching: find.text(text, skipOffstage: false));
    // Squat, bench, deadlift and press each week, all from a 100 kg max.
    expect(inSheet('5 · 5 · 5+ · Up to 85 kg'), findsNWidgets(4), reason: 'W1');
    expect(inSheet('3 · 3 · 3+ · Up to 90 kg'), findsNWidgets(4), reason: 'W2');
    expect(inSheet('5 · 3 · 1+ · Up to 95 kg'), findsNWidgets(4), reason: 'W3, not "3 × 5"');
    expect(inSheet('5 · 5 · 5 · Up to 60 kg'), findsNWidgets(4), reason: 'the deload');
    expect(inSheet('3 × 10'), findsWidgets, reason: 'an accessory without a plan, as before');
  });

  testWidgets("dragging a program's day reorders the rotation; My workouts keeps its order",
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    final plan = await fill(app);
    await openRoutinesTab(tester);

    await drag(tester, 'Full Body A', tester.getSize(card('Full Body A')).height * 1.5);
    expect(app.routines.routinesIn(plan.program.id).map((r) => r.name), ['Full Body B', 'Full Body A']);
    final rows = await app.db.db.query('routines',
        columns: ['name', 'program_day'], where: 'program_id = ?', whereArgs: [plan.program.id],
        orderBy: 'program_day');
    expect(rows.map((r) => r['name']), ['Full Body B', 'Full Body A']);
    // Dragged past its section's end, it stays in its section.
    expect(app.routines.find('arms')!.programId, ProgramRepository.holdingId('Summer'));
    expect(app.routines.routines.map((r) => r.name).take(2), ['Full Body B', 'Full Body A']);

    await tester.scrollUntilVisible(find.text('Push'), 300, scrollable: list);
    await tester.pumpAndSettle();
    await drag(tester, 'Push', tester.getSize(card('Push')).height * 2);
    final mine = [for (final r in app.routines.routinesIn(ProgramRepository.holdingId(null))) r.name];
    expect(mine, ['Pull', 'Legs', 'Push']);
    expect(app.routines.routinesIn(plan.program.id).map((r) => r.programDay), [0, 1]);
  });

  testWidgets("screen readers move a card within its section with the list's actions",
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    await fill(app);
    await openRoutinesTab(tester);
    List<String> actions(String name) {
      final node = tester.getSemantics(find
          .ancestor(of: find.text(name), matching: find.byType(ReorderableDelayedDragStartListener))
          .first);
      return [
        for (final id in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
          CustomSemanticsAction.getAction(id)!.label!,
      ];
    }

    expect(actions('Full Body A'), contains('Move down'));
    expect(actions('Full Body A'), isNot(contains('Move up')), reason: 'first of its section');
    expect(actions('Full Body B'), isNot(contains('Move down')), reason: 'last of its section');
    semantics.dispose();
  });

  testWidgets("Create › Starter plan opens the starter plans, and Start plan joins one to the routines",
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    await savePushPullLegs(app);
    await openRoutinesTab(tester);
    // The tab's ⋯ went into Create (UX round 2).
    expect(find.byTooltip('Routines menu'), findsNothing);
    await createFromRoutines(tester, 'Starter plan');

    expect(find.byType(ProgramPickerScreen), findsOneWidget);
    // Intermediate (no level), 3 days a week, a gym: Push Pull Legs first.
    expect(find.text('For you'), findsOneWidget);
    expect(top(tester, 'Push Pull Legs'), lessThan(top(tester, 'Upper/Lower')));
    await tester.tap(find.text('Push Pull Legs'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Its days are added to Programs'), findsOneWidget);
    await tester.ensureVisible(find.text('Start plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start plan'));
    await tester.pumpAndSettle();

    expect(app.routines.activeProgram?.templateId, StarterPrograms.pushPullLegs.id);
    expect(find.byType(RoutinesScreen), findsOneWidget);
    expect(programHeader('Push Pull Legs', 3), findsOneWidget);
  });

  testWidgets('with a plan running, the preview says it ends; the same plan is already yours',
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'});
    final first = await fill(app);
    await openRoutinesTab(tester);

    await createFromRoutines(tester, 'Starter plan');
    await tester.tap(find.text('Starter Full Body'));
    await tester.pumpAndSettle();
    expect(find.text("It's your plan now."), findsOneWidget);
    expect(find.text('Start plan'), findsNothing);
    await tester.ensureVisible(find.text('Close'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Close is back on the list, to look at another.
    expect(find.byType(ProgramPickerScreen), findsOneWidget);
    await tester.tap(find.text('Show all 10 plans'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Dumbbell Basics'), 200,
        scrollable: find.descendant(of: find.byType(ProgramPickerScreen), matching: find.byType(Scrollable)).first);
    await tester.tap(find.text('Dumbbell Basics'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Starter Full Body ends; you keep its days.'), findsOneWidget);
    await tester.ensureVisible(find.text('Start plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start plan'));
    await tester.pumpAndSettle();

    expect(app.routines.activeProgram?.templateId, StarterPrograms.dumbbellBasics.id);
    expect(app.routines.findProgram(first.program.id)!.isActive, isFalse);
    expect(programHeader('Dumbbell Basics', 2), findsOneWidget);
    final titles = [for (final s in RoutineSection.group(app.routines.routines, app.routines.programs)) s.title];
    expect(titles.first, 'Dumbbell Basics', reason: 'the running plan first');
    expect(titles, contains('Starter Full Body'));
  });

  testWidgets('no routines: the empty state links to the starter plans', (tester) async {
    await pumpApp(tester, librarySeed: bundledLibrary);
    await openRoutinesTab(tester);
    await tester.tap(find.text('Browse starter plans'));
    await tester.pumpAndSettle();
    expect(find.byType(ProgramPickerScreen), findsOneWidget);
  });

  testWidgets("Duplicate keeps a folder's routine in its program, after it", (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    await fill(app);
    await openRoutinesTab(tester);
    await tester.scrollUntilVisible(find.text('Arms'), 300, scrollable: list);
    await tester.pumpAndSettle();
    await tester.tap(inCard('Arms', find.byTooltip('More')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();
    expect(app.routines.routinesIn(ProgramRepository.holdingId('Summer')).map((r) => r.name),
        ['Arms', 'Arms (copy)']);
    await tester.scrollUntilVisible(programHeader('Summer', 2), -200, scrollable: list);
    expect(programHeader('Summer', 2), findsOneWidget);
    expect(top(tester, 'Arms'), lessThan(top(tester, 'Arms (copy)')));
    expect(top(tester, 'Arms (copy)'), lessThan(tester.getTopLeft(programHeader('My workouts', 3)).dy));
  });

  testWidgets('fits a 360 × 640 phone at 200% text, on Android and iOS', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640), librarySeed: bundledLibrary);
    final plan = await fill(app);
    await app.routines.endProgram(plan.program.id);
    await install(app, StarterPrograms.dumbbellBasics);
    await openRoutinesTab(tester);
    for (var i = 0; i < 6; i++) {
      await tester.drag(list, const Offset(0, -500));
      await tester.pumpAndSettle();
    }
    // Create, with its five rows and their lines, at 200%.
    await tester.tap(createButton);
    await tester.pumpAndSettle();
    expect(createSheet, findsOneWidget);
    await tester.drag(createSheet, const Offset(0, -400));
    await tester.pumpAndSettle();
    // A RenderFlex overflow would have failed the test by now.
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('iOS at 200% text: the headers and menus still fit', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: const Size(360, 640), librarySeed: bundledLibrary);
    await fill(app);
    await openRoutinesTab(tester);
    await tester.tap(find.byTooltip('Starter Full Body options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Program details'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ProgramDetailsSheet), const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
