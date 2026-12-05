import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/widgets/adaptive.dart';

/// Driving the Programs page's one way to make things in tests (owner
/// feedback, UX round 2): its "+" (the floating Create on Android, the
/// header's + on iOS) opens the Create sheet, whose rows are Program, Day,
/// Starter plan, Plan with AI and Shared day (owner, 5 Dec).

/// The Create sheet.
Finder get createSheet => find.byWidgetPredicate((w) => w is ChooserSheet);

/// The page's "+", whichever the platform shows.
Finder get createButton {
  final fab = find.byType(FloatingActionButton);
  return fab.evaluate().isNotEmpty ? fab : find.byTooltip('Create a program or day');
}

/// Opens Create and taps its [row] ("Program", "Day", …), scrolled into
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
const emptyRoutinesLine = 'None yet. A routine is one workout you can start any time.';

/// A program's header on the Programs tab (owner, 5 Dec): its name, with
/// "N days" on the line under it; [days] when given. The header reads as
/// one: "Split, Your plan · Up next follows it, 2 days".
Finder programHeader(String name, [int? days, bool skipOffstage = true]) => find.byWidgetPredicate(
      (w) {
        if (w is! Semantics) return false;
        final label = w.properties.label;
        if (label == null || !label.startsWith('$name, ')) return false;
        return days == null || label.split(', ').contains(days == 1 ? '1 day' : '$days days');
      },
      description: "$name's header${days == null ? '' : ', $days days'}",
      skipOffstage: skipOffstage,
    );
