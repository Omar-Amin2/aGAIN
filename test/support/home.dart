import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/widgets/home/start_workout_sheet.dart';

/// Home's Start workout: opens the sheet of ways in.
Future<void> openStartSheet(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(HomeScreen.startKey));
  await tester.tap(find.byKey(HomeScreen.startKey));
  await tester.pumpAndSettle();
}

/// Starts Up next from Home: Start workout, then the sheet's first row.
/// No settle after, for callers that time the workout's first frames.
Future<void> startUpNext(WidgetTester tester, {bool settle = true}) async {
  await openStartSheet(tester);
  await tester.tap(find.byType(StartOption).first);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

/// Starts the Start sheet's row titled [title] ("Freeform workout").
Future<void> startFromSheet(WidgetTester tester, String title) async {
  await openStartSheet(tester);
  await tester.tap(find.widgetWithText(StartOption, title));
  await tester.pumpAndSettle();
}

/// Up next as Home's Start sheet offers it (its highlighted first row), read
/// and the sheet closed again; null when the sheet has none. Home's day card
/// shows Done once today has a workout, so the sheet is where Up next always is.
Future<String?> homeUpNext(WidgetTester tester) async {
  await openStartSheet(tester);
  final first = find.byType(StartOption);
  final option = first.evaluate().isEmpty ? null : tester.widget<StartOption>(first.first);
  Navigator.of(tester.element(first.first)).pop();
  await tester.pumpAndSettle();
  return option != null && option.highlighted ? option.title : null;
}
