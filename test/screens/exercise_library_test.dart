import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';

import '../support/harness.dart';

/// Opens the library as the routine builder does, picking exercises, and
/// completes with what it returns.
Future<List<Exercise>?> _openPicker(WidgetTester tester) {
  final picked = Navigator.of(tester.element(find.byType(MainShell))).push<List<Exercise>>(
    MaterialPageRoute(builder: (_) => const ExerciseLibraryScreen(pickMode: true)),
  );
  return picked;
}

Finder get _nameField => find.widgetWithText(TextFormField, 'Name');

void main() {
  testWidgets('a search with no match creates that exercise, named from the search',
      (tester) async {
    final app = await pumpApp(tester);
    final picked = _openPicker(tester);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'cable fly');
    await tester.pump();
    expect(find.text('No exercises match.'), findsOneWidget);
    await tester.tap(find.text('Create "cable fly"'));
    await tester.pumpAndSettle();
    expect(find.text('New exercise'), findsOneWidget);
    expect(tester.widget<TextFormField>(_nameField).controller!.text, 'Cable Fly');

    await tester.tap(find.text('Create exercise'));
    await tester.pumpAndSettle();
    expect(find.text('New exercise'), findsNothing);
    final created = app.library.all.singleWhere((e) => e.name == 'Cable Fly');
    // In pick mode it is selected, ready to add.
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();
    expect((await picked)!.single.id, created.id);
  });

  testWidgets('the + button also starts from the search, keeping its capitals', (tester) async {
    await pumpApp(tester);
    unawaited(_openPicker(tester));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '  DB  row ');
    await tester.tap(find.byTooltip('New exercise'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(_nameField).controller!.text, 'DB Row');
  });

  testWidgets('an exercise that fails to save says so and keeps the sheet open', (tester) async {
    late FlakyExerciseRepository repo;
    final app = await pumpApp(tester,
        exerciseRepository: (db) => repo = FlakyExerciseRepository(db)..failInsert = true);
    unawaited(_openPicker(tester));
    await tester.pumpAndSettle();
    final before = app.library.all.length;

    await tester.tap(find.byTooltip('New exercise'));
    await tester.pumpAndSettle();
    await tester.enterText(_nameField, 'Landmine Press');
    await tester.tap(find.text('Create exercise'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Couldn\'t create the exercise. Try again.'), findsOneWidget);
    expect(find.text('New exercise'), findsOneWidget);
    expect(app.library.all.length, before);

    repo.failInsert = false;
    await tester.tap(find.text('Create exercise'));
    await tester.pumpAndSettle();
    expect(find.text('New exercise'), findsNothing);
    expect(app.library.all.map((e) => e.name), contains('Landmine Press'));
    expect(find.text('Add 1 exercise'), findsOneWidget);
  });
}
