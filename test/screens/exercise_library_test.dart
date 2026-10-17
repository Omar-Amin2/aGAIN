import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/stats_service.dart';
import 'package:workout_tracker/widgets/custom_exercise_actions.dart';
import 'package:workout_tracker/widgets/muscle_map.dart';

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

/// Picks [label] in the open form's Main muscle menu.
Future<void> _pickMainMuscle(WidgetTester tester, String label) async {
  final field = find.byType(MainMuscleField);
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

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

  // logging.md §13.2 and §19.2: the optional Main muscle fills
  // `primary_muscles`, so the exercise counts by muscle and has a map.
  testWidgets('a main muscle picked in the form: hard sets count it by muscle, its detail maps it; '
      'Edit… changes and clears it', (tester) async {
    final app = await pumpApp(tester);
    unawaited(_openPicker(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
    await tester.pumpAndSettle();
    await tester.enterText(_nameField, 'Sled Push');
    expect(find.text('Not set'), findsOneWidget, reason: 'optional, none to start');
    await _pickMainMuscle(tester, 'Quads');
    await _tapVisible(tester, find.text('Create exercise'));
    final sled = app.library.all.singleWhere((e) => e.name == 'Sled Push');
    expect(sled.primaryMuscles, ['quadriceps']);
    expect(StatsService.hardSetShares(sled), {MuscleBucket.quads: 1});

    unawaited(openExerciseDetail(tester.element(find.byType(ExerciseLibraryScreen)), sled));
    await tester.pumpAndSettle();
    expect(find.byType(MuscleMap), findsOneWidget);
    expect(find.text('Primary: Quads'), findsOneWidget);

    await tester.tap(find.byTooltip('More for Sled Push'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit…'));
    await tester.pumpAndSettle();
    expect(tester.widget<MainMuscleField>(find.byType(MainMuscleField)).value, Muscle.quadriceps);
    await _pickMainMuscle(tester, 'Glutes');
    await _tapVisible(tester, find.text('Save'));
    expect(app.library.find(sled.id)!.primaryMuscles, ['glutes']);
    expect(find.text('Primary: Glutes'), findsOneWidget);

    await tester.tap(find.byTooltip('More for Sled Push'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit…'));
    await tester.pumpAndSettle();
    await _pickMainMuscle(tester, 'Not set');
    await _tapVisible(tester, find.text('Save'));
    expect(app.library.find(sled.id)!.primaryMuscles, isEmpty);
    expect(find.byType(MuscleMap), findsNothing, reason: 'no muscle data, no map');
  });

  // The routine builder's + ("Add exercises") opens the picker, whose own
  // action in that corner makes a new exercise: a word, not a second +.
  testWidgets('picking, the app bar says Create, read as "Create a new exercise"', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    unawaited(_openPicker(tester));
    await tester.pumpAndSettle();
    final create = find.byKey(ExerciseLibraryScreen.createKey);
    expect(find.descendant(of: create, matching: find.text('Create')), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.add_rounded)), findsNothing,
        reason: 'no + beside the title');
    expect(find.semantics.byLabel('Create a new exercise'), findsOne);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text('New exercise'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("the form's single-side switch: a one-arm row of the lifter's own logs each side (F210)",
      (tester) async {
    final app = await pumpApp(tester);
    unawaited(_openPicker(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
    await tester.pumpAndSettle();
    await tester.enterText(_nameField, 'Single-Arm Cable Row');
    await _tapVisible(tester, find.text('Log each side separately'));
    await _tapVisible(tester, find.text('Create exercise'));
    expect(app.library.all.singleWhere((e) => e.name == 'Single-Arm Cable Row').isUnilateral, isTrue);
    final saved = (await app.db.db.query('exercises', where: 'name = ?', whereArgs: ['Single-Arm Cable Row'])).single;
    expect(saved['is_unilateral'], 1, reason: 'kept in the database too');
  });

  testWidgets('the + button also starts from the search, keeping its capitals', (tester) async {
    await pumpApp(tester);
    unawaited(_openPicker(tester));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '  DB  row ');
    await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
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

    await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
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

  // logging.md §13.1's name rules, as Edit has them: another of the
  // lifter's names is refused, a library name asks, and 80 characters.
  group('the new exercise\'s name', () {
    Future<void> openForm(WidgetTester tester) async {
      unawaited(_openPicker(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
      await tester.pumpAndSettle();
    }

    testWidgets('one of the lifter\'s own names is refused; a library name asks first', (tester) async {
      final app = await pumpApp(tester);
      await app.library.addCustom(name: 'Meadows Row', muscleGroup: 'Back', equipmentType: 'Barbell');
      await openForm(tester);
      await tester.enterText(_nameField, 'meadows row');
      await _tapVisible(tester, find.text('Create exercise'));
      expect(find.text('You already have an exercise called Meadows Row.'), findsOneWidget);
      expect(app.library.all.where((e) => e.isCustom), hasLength(1));

      await tester.enterText(_nameField, 'Back Squat');
      await _tapVisible(tester, find.text('Create exercise'));
      expect(find.text('The library has a Back Squat'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('New exercise'), findsOneWidget, reason: 'back to the form');
      await _tapVisible(tester, find.text('Create exercise'));
      await tester.tap(find.text('Use it'));
      await tester.pumpAndSettle();
      expect(app.library.all.where((e) => e.isCustom && e.name == 'Back Squat'), hasLength(1));
    });

    testWidgets('a name is cut at 80 characters', (tester) async {
      await pumpApp(tester);
      await openForm(tester);
      await tester.enterText(_nameField, 'x' * 90);
      expect(tester.widget<TextFormField>(_nameField).controller!.text, hasLength(80));
    });

    testWidgets('a hidden exercise of the name is shown again, not made twice', (tester) async {
      final app = await pumpApp(tester);
      final row = await app.library.addCustom(name: 'Meadows Row', muscleGroup: 'Back', equipmentType: 'Barbell');
      await app.library.setHidden(row.id, true);
      unawaited(_openPicker(tester));
      await tester.pumpAndSettle();

      // The search says so before Create (the picker has no Hidden chip).
      await tester.enterText(find.byType(TextField).first, 'meadows');
      await tester.pumpAndSettle();
      expect(find.text('You hid Meadows Row.'), findsOneWidget);
      expect(find.text('Create "meadows"'), findsNothing);

      // So does the form, whose Show it again brings it back, picked.
      await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
      await tester.pumpAndSettle();
      await tester.enterText(_nameField, 'Meadows Row');
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      await _tapVisible(tester, find.text('Create exercise'));
      expect(find.descendant(of: _nameField, matching: find.text('You hid Meadows Row.')), findsOneWidget);
      await _tapVisible(tester, find.text('Show it again'));
      expect(app.library.find(row.id)!.isArchived, isFalse);
      expect(app.library.all.where((e) => e.isCustom), hasLength(1));
      expect(find.text('Add 1 exercise'), findsOneWidget);
    });
  });

  // A new exercise without a filter isn't a Chest · Barbell one: the name
  // says what it can, and a group nothing says is the lifter's to pick.
  group('the new exercise\'s setup, from its name', () {
    Future<void> seedPlank(db) =>
        db.insert('exercises', {
          'id': 'plank', 'name': 'Plank', 'muscle_group': 'Core', 'equipment_type': 'Bodyweight',
          'tracking': 'duration',
        });

    Future<void> name(WidgetTester tester, String text) async {
      await tester.enterText(_nameField, text);
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
    }

    String? dropdown(WidgetTester tester, String label) => tester
        .widget<DropdownButtonFormField<String>>(find.widgetWithText(DropdownButtonFormField<String>, label))
        .initialValue;

    testWidgets('Copenhagen Plank: Core from its words, and one tap sets it up like Plank', (tester) async {
      final app = await pumpApp(tester, seed: seedPlank);
      unawaited(_openPicker(tester));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'copenhagen plank');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create "copenhagen plank"'));
      await tester.pumpAndSettle();
      // Prefilled from the search, so guessed at once.
      expect(dropdown(tester, 'Muscle group'), 'Core');
      expect(dropdown(tester, 'Equipment'), 'Other');
      expect(find.text('Guessed from the name'), findsOneWidget);
      await _tapVisible(tester, find.text('Set up like Plank (Core · Bodyweight · Time)'));
      expect(dropdown(tester, 'Equipment'), 'Bodyweight');
      expect(find.text('Time'), findsOneWidget);
      expect(find.text('Guessed from the name'), findsNothing);
      await _tapVisible(tester, find.text('Create exercise'));
      final made = app.library.all.singleWhere((e) => e.name == 'Copenhagen Plank');
      expect((made.muscleGroup, made.equipmentType, made.tracking.name), ('Core', 'Bodyweight', 'duration'));
    });

    testWidgets('what the lifter picked stays as they type; a filter beats the name', (tester) async {
      await pumpApp(tester);
      unawaited(_openPicker(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
      await tester.pumpAndSettle();
      await name(tester, 'Kettlebell Plank');
      expect((dropdown(tester, 'Muscle group'), dropdown(tester, 'Equipment')), ('Core', 'Kettlebell'));
      await _tapVisible(tester, find.widgetWithText(DropdownButtonFormField<String>, 'Muscle group'));
      await tester.tap(find.text('Arms').last);
      await tester.pumpAndSettle();
      await name(tester, 'Kettlebell Plank Curl');
      expect(dropdown(tester, 'Muscle group'), 'Arms', reason: 'picked, not guessed again');
      Navigator.of(tester.element(_nameField)).pop();
      await tester.pumpAndSettle();

      // A muscle filter is the lifter's pick too (the form starts from it).
      await tester.tap(find.text('Legs').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
      await tester.pumpAndSettle();
      await name(tester, 'Plank Walkout');
      expect(dropdown(tester, 'Muscle group'), 'Legs');
    });

    testWidgets('a name that says nothing waits for a muscle group to be picked', (tester) async {
      final app = await pumpApp(tester);
      unawaited(_openPicker(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
      await tester.pumpAndSettle();
      await name(tester, 'Zercher Carry');
      expect(dropdown(tester, 'Muscle group'), isNull);
      expect(find.text('Pick a muscle group'), findsOneWidget, reason: 'the hint');
      await _tapVisible(tester, find.text('Create exercise'));
      expect(find.text('Pick a muscle group'), findsNWidgets(2), reason: 'and the field\'s error');
      expect(app.library.all.where((e) => e.isCustom), isEmpty);

      await _tapVisible(tester, find.widgetWithText(DropdownButtonFormField<String>, 'Muscle group'));
      await tester.tap(find.text('Core').last);
      await tester.pumpAndSettle();
      await _tapVisible(tester, find.text('Create exercise'));
      expect(app.library.all.singleWhere((e) => e.isCustom).muscleGroup, 'Core');
    });
  });
}
