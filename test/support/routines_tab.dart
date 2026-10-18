import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/widgets/adaptive.dart';

/// Driving the Routines page's one way to make things in tests (owner
/// feedback, UX round 2): its "+" (the floating Create on Android, the
/// header's + on iOS) opens the Create sheet, whose rows are Routine,
/// Program, Starter plan, Plan with AI, Folder and Shared routine.

/// The Create sheet.
Finder get createSheet => find.byWidgetPredicate((w) => w is ChooserSheet);

/// The page's "+", whichever the platform shows.
Finder get createButton {
  final fab = find.byType(FloatingActionButton);
  return fab.evaluate().isNotEmpty ? fab : find.byTooltip('Create a routine, program or folder');
}

/// Opens Create and taps its [row] ("Program", "Folder", …), scrolled into
/// view first (at large text the sheet scrolls).
Future<void> createFromRoutines(WidgetTester tester, String row) async {
  await tester.tap(createButton);
  await tester.pumpAndSettle();
  final target = find.descendant(of: createSheet, matching: find.text(row));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// The empty groups' lines: Programs' and Routines'.
const emptyProgramsLine = 'None yet. A program is routines that take turns on Home, in order.';
const emptyRoutinesLine = 'None yet. A routine is one workout you can start any time.';
