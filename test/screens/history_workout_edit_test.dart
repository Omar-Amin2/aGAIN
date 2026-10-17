// History's workout: what a tile says it trained, and the sheet's rename of
// a freeform or past workout (F54).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/workout_summary.dart';
import 'package:workout_tracker/widgets/session/pr_chip.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/harness.dart';

DateTime get _today => DateUtils.dateOnly(DateTime.now());

/// A finished workout [days] ago, [routineId]'s when given, with a set of
/// each of [exercises] in that order: 5 reps at [kg] (100 kg by default).
Future<void> _log(AppHarness app, List<String> exercises,
    {String id = 'w', int days = 2, String? routineId, String? name, List<double>? kg}) async {
  final start = DateTime(_today.year, _today.month, _today.day - days, 10);
  await app.sessions.insertSession(
      WorkoutSession(id: id, date: start, durationSeconds: 0, routineId: routineId, name: name));
  for (final (i, e) in exercises.indexed) {
    await app.sessions.insertSet(SetEntry(
      id: '$id-$i',
      sessionId: id,
      exerciseId: e,
      actualReps: 5,
      actualWeight: kg?[i] ?? 100,
      // The same exercise again is its next set, or with [kg] its next card.
      setNumber: kg == null ? 1 : exercises.take(i).where((x) => x == e).length + 1,
      occurrence: kg == null ? exercises.take(i).where((x) => x == e).length : 0,
      loggedAt: start.add(Duration(minutes: 5 + i)),
    ));
  }
  await app.sessions.finishSession(id, 50 * 60, start.add(const Duration(minutes: 50)));
  await app.history.load();
}

const _squats = ['seed-back-squat', 'seed-back-squat', 'seed-back-squat'];

Future<void> _openHistory(WidgetTester tester) async {
  MainShell.openProgress(
      tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
      ProgressSegment.history);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a tile names what was trained, each exercise once, in the order done', (tester) async {
    final app = await pumpApp(tester);
    await _log(app, ['seed-bench-press', 'seed-back-squat', 'seed-bench-press']);
    await _openHistory(tester);
    final names = ['seed-bench-press', 'seed-back-squat'].map((id) => app.library.find(id)!.displayName);
    expect(find.descendant(of: find.byType(SessionTile), matching: find.text(names.join(', '))), findsOneWidget);
  });

  testWidgets("a freeform workout is renamed from its sheet; blank gives 'Freeform workout' back", (tester) async {
    final app = await pumpApp(tester);
    await _log(app, ['seed-back-squat']);
    await _openHistory(tester);
    await tester.tap(find.byType(SessionTile));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Rename workout'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Freeform workout'), findsOneWidget, reason: 'the current title to edit');
    await tester.enterText(find.byType(TextField), '  Deadlift day ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(app.history.sessions.single.name, 'Deadlift day');
    expect((await app.sessions.getSession('w'))!.name, 'Deadlift day');
    expect(find.text('Deadlift day'), findsNWidgets(2), reason: 'the sheet and the tile under it');

    await tester.tap(find.byTooltip('Rename workout'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(app.history.sessions.single.name, isNull);
    expect(find.text('Freeform workout'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets("a routine's workout has no rename: it is titled by its routine", (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    await _log(app, ['seed-back-squat'], routineId: testRoutine.id, name: 'Legs');
    await _openHistory(tester);
    await tester.tap(find.byType(SessionTile));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Rename workout'), findsNothing);
  });

  group("History's workout keeps the summary's totals and records (F53)", () {
    testWidgets('the totals line, the medal on the set that broke a record, and the tile counts it', (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(testRoutine, testRoutineItems);
      await _log(app, _squats, id: 'a', days: 7, routineId: testRoutine.id, kg: [100, 100, 100]);
      await _log(app, _squats, id: 'b', days: 2, routineId: testRoutine.id, kg: [100, 110, 100]);
      await _openHistory(tester);

      // Only the workout that set one has the medal, as its summary counts it.
      final tiles = find.byType(SessionTile);
      expect(find.descendant(of: tiles, matching: find.byType(PrMedal)), findsOneWidget);
      final b = app.history.sessions.firstWhere((s) => s.id == 'b');
      final before = app.history.sessions.where((s) => s.id == 'a').toList();
      expect(WorkoutSummary.recordsOf(b, app.history.setsFor('b'), before, app.history.setsBySession), hasLength(1));
      expect(find.bySemanticsLabel(RegExp('Personal record')), findsOneWidget);

      await tester.tap(find.byType(SessionTile).first);
      await tester.pumpAndSettle();
      expect(find.text('3 sets · 1.6k kg · +3% vs last time'), findsOneWidget, reason: '1,550 kg against 1,500');
      expect(find.bySemanticsLabel(RegExp(r'^Set 2, personal record')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Set 1, personal record')), findsNothing);
      expect(find.text('Set 2'), findsNothing, reason: 'the medal in its place');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a freeform workout has its totals, with nothing to compare with', (tester) async {
      final app = await pumpApp(tester);
      await _log(app, _squats, id: 'a', days: 7, kg: [100, 100, 100]);
      await _log(app, _squats, id: 'b', days: 2, kg: [100, 100, 100]);
      await _openHistory(tester);
      await tester.tap(find.byType(SessionTile).first);
      await tester.pumpAndSettle();
      expect(find.text('3 sets · 1.5k kg'), findsOneWidget);
      expect(app.history.sessions, hasLength(2));
    });
  });

  group("History's workout takes a forgotten set or exercise (F51)", () {
    testWidgets("Add set: the card's next set, filled in from its last, with Undo", (tester) async {
      final app = await pumpApp(tester);
      await _log(app, ['seed-back-squat', 'seed-back-squat'], kg: [100, 100]);
      await _openHistory(tester);
      await tester.tap(find.byType(SessionTile));
      await tester.pumpAndSettle();
      expect(find.text('Tap a set to correct it, or add one.'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Add set to Back Squat'));
      await tester.pumpAndSettle();
      expect(find.text('Set 3'), findsOneWidget, reason: "the form's title");
      expect(find.widgetWithText(TextFormField, '100'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, '5'), '3');
      await tester.tap(find.text('Add set').last);
      await tester.pumpAndSettle();

      final sets = app.history.setsFor('w');
      expect([for (final s in sets) (s.setNumber, s.actualReps, s.actualWeight)],
          [(1, 5, 100), (2, 5, 100), (3, 3, 100)]);
      expect(sets.last.loggedAt, sets[1].loggedAt!.add(const Duration(seconds: 1)), reason: 'last in its card');
      expect((await app.sessions.getSetsForSession('w')), hasLength(3));
      expect(find.text('Set 3 of Back Squat added'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.history.setsFor('w'), hasLength(2));
    });

    testWidgets('closing the form adds nothing', (tester) async {
      final app = await pumpApp(tester);
      await _log(app, ['seed-back-squat'], kg: [100]);
      await _openHistory(tester);
      await tester.tap(find.byType(SessionTile));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Add set to Back Squat'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, '5'), '8');
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      expect(app.history.setsFor('w'), hasLength(1));
    });

    testWidgets('Add exercise: one forgotten altogether, its first set after the last', (tester) async {
      final app = await pumpApp(tester);
      await _log(app, ['seed-back-squat'], kg: [100]);
      await _openHistory(tester);
      await tester.tap(find.byType(SessionTile));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Add exercise'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Add exercise'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Bench');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Barbell Bench Press').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Barbell Bench Press'));
      await tester.pumpAndSettle();

      expect(find.text('Set 1'), findsWidgets);
      await tester.enterText(find.widgetWithText(TextFormField, 'Weight (kg)'), '60');
      await tester.enterText(find.widgetWithText(TextFormField, 'Reps'), '8');
      await tester.tap(find.text('Add set').last);
      await tester.pumpAndSettle();
      final sets = app.history.setsFor('w');
      expect([for (final s in sets) (s.exerciseId, s.setNumber, s.actualReps, s.actualWeight)],
          [('seed-back-squat', 1, 5, 100.0), ('seed-bench-press', 1, 8, 60.0)]);
      expect(sets.last.loggedAt!.isAfter(sets.first.loggedAt!), isTrue);
      expect(find.text('Barbell Bench Press'), findsWidgets, reason: 'its card in the sheet');
    });
  });
}
