import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/utils/validators.dart';

import '../support/harness.dart';

/// Opens Trends and the New goal sheet.
Future<void> _openGoalSheet(WidgetTester tester) async {
  await tester.tap(find.text('Trends'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('+ Add goal'));
  await tester.tap(find.text('+ Add goal'));
  await tester.pumpAndSettle();
  expect(find.text('New goal'), findsOneWidget);
}

Finder get _target => find.widgetWithText(TextFormField, 'Workouts per week');

void main() {
  test('weekly goals take whole numbers from 1', () {
    expect(Validators.wholeNumber('3', max: 14), isNull);
    expect(Validators.wholeNumber(' 14 ', max: 14), isNull);
    expect(Validators.wholeNumber('0.4', max: 14), 'Enter a whole number');
    expect(Validators.wholeNumber('2,5', max: 14), 'Enter a whole number');
    expect(Validators.wholeNumber('0', max: 14), 'At least 1');
    expect(Validators.wholeNumber('15', max: 14), 'At most 14');
    expect(Validators.wholeNumber('', max: 14), 'Enter a number');
  });

  testWidgets('a weekly goal of 0.4 is refused instead of saving 0', (tester) async {
    final app = await pumpApp(tester);
    await _openGoalSheet(tester);

    await tester.enterText(_target, '0.4');
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Enter a whole number'), findsOneWidget);
    expect(find.text('New goal'), findsOneWidget, reason: 'the sheet stays open');

    await tester.enterText(_target, '0');
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(find.text('At least 1'), findsOneWidget);
    expect(app.goals.goals, isEmpty);

    await tester.enterText(_target, '3');
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(find.text('New goal'), findsNothing);
    final goal = app.goals.goals.single;
    expect(goal.type, GoalType.weeklySessionCount);
    expect(goal.targetValue, 3);
    expect(find.text('Workouts this week'), findsOneWidget);
  });

  testWidgets('the 1RM goal\'s exercise picker leaves hidden exercises out', (tester) async {
    await pumpApp(tester, seed: (db) async {
      for (final (id, name, hidden) in [('shown', 'Meadows Row', false), ('hid', 'Zercher Hold', true)]) {
        await db.insert('exercises', {
          'id': id, 'name': name, 'muscle_group': 'Back', 'equipment_type': 'Barbell',
          'is_custom': 1, if (hidden) 'archived_at': DateTime(2026).millisecondsSinceEpoch,
        });
      }
    });
    await _openGoalSheet(tester);
    await tester.tap(find.text('Target 1RM'));
    await tester.pumpAndSettle();
    final names = [
      for (final item in tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>)).items!)
        ((item.child as Text).data),
    ];
    expect(names, contains('Meadows Row'));
    expect(names, contains('Back Squat'));
    expect(names, isNot(contains('Zercher Hold')));
  });

  testWidgets('a goal that fails to save says so and keeps the sheet open', (tester) async {
    late FlakyGoalRepository repo;
    final app = await pumpApp(tester,
        goalRepository: (db) => repo = FlakyGoalRepository(db)..failInsert = true);
    await _openGoalSheet(tester);

    await tester.enterText(_target, '3');
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Couldn\'t save the goal. Try again.'), findsOneWidget);
    expect(find.text('New goal'), findsOneWidget);
    expect(app.goals.goals, isEmpty);

    // Saving again once the database recovers works.
    repo.failInsert = false;
    await tester.tap(find.text('Save goal'));
    await tester.pumpAndSettle();
    expect(find.text('New goal'), findsNothing);
    expect(app.goals.goals.single.targetValue, 3);
  });
}
