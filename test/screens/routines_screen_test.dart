// The Routines tab: Routines | Exercises, the floating "New …" button,
// and routine cards (last done, Start, drag to reorder, Duplicate).
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_library_view.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

Future<void> openRoutinesTab(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
  await tester.pumpAndSettle();
}

/// The card showing [name].
Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Card)).first;

Finder inCard(String name, Finder f) => find.descendant(of: card(name), matching: f);

Finder get fab => find.byType(FloatingActionButton);

void main() {
  testWidgets('two labelled pages, Routines first, and a floating "New": a routine, a program '
      'or a folder', (tester) async {
    await pumpApp(tester);
    await openRoutinesTab(tester);
    expect(find.widgetWithText(Tab, 'Routines'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Exercises'), findsOneWidget);
    expect(find.byTooltip('Exercise library'), findsNothing, reason: 'no unlabelled book icon');
    expect(find.widgetWithText(FloatingActionButton, 'New'), findsOneWidget);
    final location = tester
        .widget<Scaffold>(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first)
        .floatingActionButtonLocation;
    expect(location, FloatingActionButtonLocation.endFloat);

    await tester.tap(fab);
    await tester.pumpAndSettle();
    final menu = find.byType(SimpleDialog);
    expect(find.descendant(of: menu, matching: find.text('Create')), findsOneWidget);
    expect(find.descendant(of: menu, matching: find.text('Programs rotate on Home; folders just group routines.')),
        findsOneWidget);
    for (final item in ['New program', 'New folder']) {
      expect(find.descendant(of: menu, matching: find.text(item)), findsOneWidget);
    }
    await tester.tap(find.descendant(of: menu, matching: find.text('New routine')));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'New routine'), findsOneWidget);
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

    // A swipe back to Routines turns it back into "New".
    await tester.fling(find.byType(TabBarView), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FloatingActionButton, 'New'), findsOneWidget);
  });

  testWidgets('a routine is shared from its ⋯ menu, and a shared one added from the tab',
      (tester) async {
    final app = await pumpApp(tester);
    await openRoutinesTab(tester);
    // With no routine yet, under the empty state.
    expect(find.text('Add a shared routine'), findsOneWidget);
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

    // Under the cards: a routine sent as a message or a file.
    await tester.scrollUntilVisible(find.text('Add a shared routine'), 200,
        scrollable: find.byType(Scrollable).at(1));
    await tester.tap(find.text('Add a shared routine'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Shared routine'), findsOneWidget);
  });

  testWidgets('no floating button on the other tabs', (tester) async {
    await pumpApp(tester);
    expect(fab, findsNothing);
    await openRoutinesTab(tester);
    expect(fab, findsOneWidget);
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(fab, findsNothing);
  });

  group('routine cards', () {
    testWidgets('say when each was last done, and Start starts that routine', (tester) async {
      final app = await pumpApp(tester);
      final [push, pull, _] = await savePushPullLegs(app);
      await logFinished(app, pull, ago: const Duration(days: 1));
      final pushed = await logFinished(app, push, ago: const Duration(days: 3));
      await openRoutinesTab(tester);

      expect(inCard('Push', find.text('Last done ${DateFormat.E().format(pushed.date)} · 1 exercise')),
          findsOneWidget);
      expect(inCard('Pull', find.text('Last done yesterday · 1 exercise')), findsOneWidget);
      expect(inCard('Legs', find.text('Not done yet · 1 exercise')), findsOneWidget);
      expect(inCard('Legs', find.text('Back Squat')), findsOneWidget);

      // Clear of the floating "New routine".
      await Scrollable.ensureVisible(tester.element(inCard('Legs', find.text('Start workout'))),
          alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(inCard('Legs', find.text('Start workout')));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId,
          'legs');
    });

    testWidgets('a routine with no exercises offers to add some', (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(Routine(id: 'e', name: 'Empty', createdAt: DateTime(2026)), const []);
      await openRoutinesTab(tester);
      expect(inCard('Empty', find.text('Start workout')), findsNothing);
      await tester.tap(inCard('Empty', find.text('Add exercises')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Edit routine'), findsOneWidget);
    });

    testWidgets('dragging a card by its handle saves the new order (routines.position)',
        (tester) async {
      final app = await pumpApp(tester);
      await savePushPullLegs(app);
      await openRoutinesTab(tester);

      final handle = inCard('Push', find.byIcon(Icons.drag_indicator_rounded));
      final gesture = await tester.startGesture(tester.getCenter(handle));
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
    });
  });
}
