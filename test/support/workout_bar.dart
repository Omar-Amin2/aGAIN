// The workout-in-progress bar above the tab bar (UX round 2): the one way
// back into a workout open but not on screen, and to discard it.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/widgets/undo_snack.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';

/// The bar, while it shows.
Finder get workoutBar => find.byKey(WorkoutInProgressBar.barKey);

/// The bar's details line: "12:04 · Rest 1:10 · 3 sets saved".
String workoutBarText(WidgetTester tester) => tester
    .widget<RichText>(find.descendant(
        of: find.byKey(WorkoutInProgressBar.detailsKey), matching: find.byType(RichText)))
    .text
    .toPlainText();

/// Taps the bar: the workout opens as it was left.
Future<void> resumeFromBar(WidgetTester tester) async {
  expect(workoutBar, findsOneWidget, reason: 'the workout bar is up');
  await tester.tap(workoutBar);
  await tester.pumpAndSettle();
}

/// The bar's Discard, then the sheet's "Discard workout". With [commit] the
/// Undo snackbar then runs out, so the workout is deleted; without it the
/// Undo is still up.
Future<void> discardFromBar(WidgetTester tester, {bool commit = true}) async {
  await tester.tap(find.byKey(WorkoutInProgressBar.discardKey));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Discard workout'));
  await tester.pumpAndSettle();
  if (!commit) return;
  await waitOutUndo(tester);
}

/// Lets the Undo snackbar showing run out, so what it would undo is made
/// real.
Future<void> waitOutUndo(WidgetTester tester) async {
  await tester.pump(kUndoDuration);
  await tester.pumpAndSettle();
}
