import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/rest_plan_strip.dart';
import 'package:workout_tracker/widgets/routine_builder/routine_exercise_card.dart';
import 'package:workout_tracker/widgets/routine_builder/reps_presets_sheet.dart';

/// Driving the routine builder's cards (hevy-reference H16) in tests: the
/// SET · KG · REPS rows, the set-type sheet, "+ Add set" and the rest row.

/// [exercise]'s card.
Finder builderCard(String exercise) =>
    find.ancestor(of: find.text(exercise), matching: find.byType(RoutineExerciseCard));

/// The control on [exercise]'s card that reads [label].
Finder inCard(String exercise, Pattern label) =>
    find.descendant(of: builderCard(exercise), matching: find.bySemanticsLabel(label));

/// Scrolls the control on [exercise]'s card that reads [label] into view
/// and taps it.
Future<void> tapInCard(WidgetTester tester, String exercise, Pattern label) async {
  final target = inCard(exercise, label).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// Removes [exercise] from the routine as Hevy's builder does: its card's
/// ⋮, then "Remove exercise" (P7 put Add to superset in that menu, in the
/// place of the card's X).
Future<void> removeFromBuilder(WidgetTester tester, String exercise) async {
  final options = find.descendant(of: builderCard(exercise), matching: find.byTooltip('Options for $exercise'));
  await tester.ensureVisible(options);
  await tester.pumpAndSettle();
  await tester.tap(options);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Remove exercise'));
  await tester.pumpAndSettle();
}

/// The builder's one way to add exercises (owner feedback, UX round 2):
/// the bar's "+", in reach however far the list is scrolled. Opens the
/// picker.
Future<void> tapBuilderAdd(WidgetTester tester) async {
  await tester.tap(find.byKey(RoutineBuilderScreen.addKey));
  await tester.pumpAndSettle();
}

/// Types [value] into the open number dialog and sets it.
Future<void> enterNumber(WidgetTester tester, String value) async {
  await tester.enterText(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), value);
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Save')));
  await tester.pumpAndSettle();
}

/// Sets the weight of every working set of [exercise] (through set
/// [row]'s cell) to [value].
Future<void> setWeight(WidgetTester tester, String exercise, String value, {int row = 1}) async {
  await tapInCard(tester, exercise, 'Set $row weight');
  await enterNumber(tester, value);
}

/// Sets the reps of every working set of [exercise] to [value] (a fixed
/// count, or a range's bottom shown read-only).
Future<void> setReps(WidgetTester tester, String exercise, String value, {int row = 1}) async {
  await tapInCard(tester, exercise, 'Set $row reps');
  // The presets sheet first (owner, 12 Oct); a plan's row opens the dialog.
  final typed = find.descendant(of: find.byType(RepsPresetSheet), matching: find.text('Type a number'));
  if (typed.evaluate().isNotEmpty) {
    await tester.ensureVisible(typed);
    await tester.pumpAndSettle();
    await tester.tap(typed);
    await tester.pumpAndSettle();
  }
  await enterNumber(tester, value);
}

/// Opens the set-type sheet of [row] ("Set 2", "Warm-up 1") on
/// [exercise]'s card and picks [choice] ("Warm-up", "Normal", "Remove
/// set").
Future<void> chooseSetType(WidgetTester tester, String exercise, String row, String choice) async {
  final label = row.startsWith('Set') ? '$row, normal. Change set type' : '$row. Change set type';
  await tapInCard(tester, exercise, label);
  await tester.tap(find.text(choice));
  await tester.pumpAndSettle();
}

/// "+ Add set" on [exercise]'s card.
Future<void> addSet(WidgetTester tester, String exercise, {int times = 1}) async {
  for (var i = 0; i < times; i++) {
    await tapInCard(tester, exercise, 'Add set to $exercise');
  }
}

/// How many W rows [exercise]'s card has.
int warmupRows(String exercise) =>
    find.descendant(of: builderCard(exercise), matching: find.text('W')).evaluate().length;

/// Opens [exercise]'s rest sheet from its rest row.
Future<void> openRestSheet(WidgetTester tester, String exercise) async {
  await tapInCard(tester, exercise, RegExp(r'^Rest .*, change$'));
  expect(find.text('Rest for $exercise'), findsOneWidget);
}

/// The open rest sheet's boxes, in order.
List<RestBox> restBoxes(WidgetTester tester) => tester.widgetList<RestBox>(find.byType(RestBox)).toList();

/// What the open rest sheet's boxes say to a screen reader, in order.
List<String> restBoxLabels(WidgetTester tester) => [for (final b in restBoxes(tester)) b.semanticLabel];

/// Closes the open rest sheet with Done.
Future<void> closeRestSheet(WidgetTester tester) async {
  await tester.tap(find.text('Done').last);
  await tester.pumpAndSettle();
}
