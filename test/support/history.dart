import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

/// Opens a recent workout day in History's calendar.
Future<void> tapCalendarWorkoutDay(WidgetTester tester, DateTime day) async {
  final date = RegExp.escape(DateFormat.MMMMEEEEd().format(day));
  final workout = find.bySemanticsLabel(RegExp('^$date.*\$'));

  expect(workout, findsOneWidget, reason: 'the day is marked with its workout');
  await tester.ensureVisible(workout);
  await tester.pumpAndSettle();
  await tester.tap(workout);
  await tester.pumpAndSettle();
}
