import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The workout header's ⋯ (workout-ui): everything besides logging.
const workoutMenuKey = ValueKey('workout-menu');

/// Opens the workout's ⋯ menu and taps [label] in it ("Start rest",
/// "Change this rest", "Add exercise", …), then lets the sheet go.
Future<void> tapWorkoutMenu(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(workoutMenuKey));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text(label)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Taps the dock's weight value, which opens the keypad.
Future<void> openWeightKeypad(WidgetTester tester, {String label = 'Weight'}) async {
  await tester.tap(find.bySemanticsLabel(label));
  await tester.pumpAndSettle();
}

/// Home's "kg lifted" tile's volume, as spoken: "800". Null when Home
/// isn't showing.
String? homeWeekLifted(WidgetTester tester) {
  final home = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'HomeScreen');
  if (home.evaluate().isEmpty) return null;
  // Home's volume tile speaks "Lifted this week: 800 kg".
  final spoken = RegExp(r'^Lifted this week: (\S+) (kg|lb)$');
  for (final w in tester.widgetList<Semantics>(find.descendant(of: home, matching: find.byType(Semantics)))) {
    final m = spoken.firstMatch(w.properties.label ?? '');
    if (m != null) return m[1];
  }
  return null;
}
