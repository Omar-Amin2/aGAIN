// History's workout sheet: correcting its sets (H13), as the workout logs
// them.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/widgets/session_tile.dart';
import 'package:workout_tracker/widgets/undo_snack.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

final _date = DateTime(2026, 9, 28, 18);

/// A finished workout of [sets] (exercise, set number, kg, reps, side),
/// logged a minute apart in that order.
Future<WorkoutSession> _workout(AppHarness app, List<(String, int, double, int, Side?)> sets) async {
  final session = WorkoutSession(
      id: 'w', date: _date, durationSeconds: 3000, finishedAt: _date.add(const Duration(minutes: 50)));
  await app.sessions.insertSession(session);
  for (final (i, (exercise, n, kg, reps, side)) in sets.indexed) {
    await app.sessions.insertSet(SetEntry(
      id: 'w-$i',
      sessionId: 'w',
      exerciseId: exercise,
      actualReps: reps,
      actualWeight: kg,
      setNumber: n,
      side: side,
      loggedAt: _date.add(Duration(minutes: i)),
    ));
  }
  await app.history.load();
  return app.history.sessions.single;
}

Future<void> _open(WidgetTester tester, WorkoutSession session) async {
  showSessionDetail(tester.element(find.byType(MainShell)), session).ignore();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a set opens with Weight before Reps, as the workout has them; a tap selects a value', (tester) async {
    final app = await pumpApp(tester);
    await _open(tester, await _workout(app, [('seed-bench-press', 1, 100, 5, null)]));
    await tester.tap(find.text('100 kg × 5'));
    await tester.pumpAndSettle();

    final weight = find.widgetWithText(TextFormField, 'Weight (kg)');
    final reps = find.widgetWithText(TextFormField, 'Reps');
    expect(tester.getTopLeft(weight).dx, lessThan(tester.getTopLeft(reps).dx), reason: 'KG | REPS');
    await tester.tap(weight);
    await tester.pump();
    final field = tester.widget<EditableText>(find.descendant(of: weight, matching: find.byType(EditableText)));
    expect(field.controller.selection, const TextSelection(baseOffset: 0, extentOffset: 3),
        reason: 'the first key replaces the old value');
    expect(tester.widget<TextField>(find.descendant(of: weight, matching: find.byType(TextField))).textInputAction,
        TextInputAction.next);

    // Done on the last field saves.
    await tester.enterText(reps, '6');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(app.history.setsFor('w').single.actualReps, 6);
    expect(find.text('100 kg × 6'), findsOneWidget);
  });

  testWidgets('a single-side set says it goes with both sides, before and after', (tester) async {
    final app = await pumpApp(tester);
    await app.library.setDetails('seed-back-squat', isUnilateral: true);
    await _open(tester, await _workout(app, [
      ('seed-back-squat', 1, 20, 10, Side.left),
      ('seed-back-squat', 1, 20, 10, Side.right),
      ('seed-back-squat', 2, 20, 10, Side.left),
      ('seed-back-squat', 2, 20, 10, Side.right),
    ]));
    await tester.tap(find.text('20 kg × 10').at(2));
    await tester.pumpAndSettle();
    expect(find.text('Set 2, left side'), findsOneWidget);
    final delete = find.text('Delete set 2 (both sides)');
    await tester.ensureVisible(delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(app.history.setsFor('w').map((s) => (s.setNumber, s.side)), [(1, Side.left), (1, Side.right)]);
    expect(find.descendant(of: find.byType(UndoBanner), matching: find.text('Set 2 of Back Squat deleted (both sides)')),
        findsOneWidget);
  });
}
