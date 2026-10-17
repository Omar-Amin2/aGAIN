// The exercise library (Routines › Exercises, and `/library` in pick mode):
// browsing, Hevy's muscle and equipment filters, the sort sheet, Hive
// favorites, and pick mode's checkboxes and preview.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/widgets/custom_exercise_actions.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/muscle_grid.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

Future<void> openExercises(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(Tab, 'Exercises'));
  await tester.pumpAndSettle();
}

/// Opens `/library` to pick exercises and completes with what it returns.
Future<List<Exercise>?> openPicker(WidgetTester tester, {Set<String> alreadyAdded = const {}}) {
  final picked = pickExercises(tester.element(find.byType(MainShell)), alreadyAdded: alreadyAdded);
  return picked;
}

/// The row (or grid card) showing [name].
Finder card(String name) => find.ancestor(of: find.text(name), matching: find.byType(Card)).first;
Finder inCard(String name, Finder f) => find.descendant(of: card(name), matching: f);

/// The browse grid's card for [label].
Finder tile(String label) =>
    find.descendant(of: find.byType(MuscleGrid), matching: find.text(label));
Finder tileCard(String label) => find.ancestor(of: tile(label), matching: find.byType(Card));

/// Scrolls [f] to the middle of the screen, clear of the floating tab bar.
Future<void> reveal(WidgetTester tester, Finder f) async {
  await Scrollable.ensureVisible(tester.element(f.first), alignment: 0.5);
  await tester.pumpAndSettle();
}

/// Taps the filter chip reading [label], scrolling the chip row to it.
Future<void> tapChip(WidgetTester tester, String label) async {
  final chip = find.widgetWithText(FilterChip, label);
  final row = find.ancestor(of: find.byType(FilterChip).first, matching: find.byType(Scrollable));
  await tester.scrollUntilVisible(chip, 100, scrollable: row.first);
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

/// The library's scrolling list.
Finder get results =>
    find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first;

Finder inSheet(Finder f) => find.descendant(of: find.byType(BottomSheet), matching: f);

/// [f] on the exercise detail screen (H18), which a row and ⓘ open.
Finder inDetail(Finder f) => find.descendant(of: find.byType(ExerciseDetailScreen), matching: f);

/// The exercise names on screen, top to bottom.
List<String> namesInOrder(WidgetTester tester, List<String> names) => [...names]
  ..sort(
    (a, b) => tester
        .getTopLeft(find.text(a).first)
        .dy
        .compareTo(tester.getTopLeft(find.text(b).first).dy),
  );

Future<void> search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pumpAndSettle();
}

void main() {
  group('browsing', () {
    testWidgets('Recent\'s Clear empties it, history kept; the next exercise done comes back', (tester) async {
      final app = await pumpApp(tester);
      await logExercises(app, ['seed-leg-press'], ago: const Duration(days: 1));
      await openExercises(tester);
      expect(find.text('Recent'), findsOneWidget);
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Recent'), findsNothing);
      expect(app.history.sessions, hasLength(1), reason: 'only the list is cleared');

      // Undo puts it back as it was (owner, UX round 1: "an undo for
      // removing anything"), then Clear again.
      expect(find.text('Recent cleared'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Recent'), findsOneWidget);
      expect(app.settings.recentExercisesClearedAt, isNull);
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Recent'), findsNothing);

      // A minute on: pumping moves the test's clock ahead of the wall clock.
      await logExercises(app, ['seed-lat-pulldown'], ago: const Duration(minutes: -1));
      await tester.pumpAndSettle();
      expect(find.text('Recent'), findsOneWidget);
      expect(namesInOrder(tester, ['Lat Pulldown']), ['Lat Pulldown']);
    });

    testWidgets('Recent first, then Browse by muscle with counts, then every exercise', (
      tester,
    ) async {
      final app = await pumpApp(tester);
      await logExercises(app, ['seed-leg-press'], ago: const Duration(days: 3));
      await logExercises(app, ['seed-lat-pulldown'], ago: const Duration(days: 1));
      await openExercises(tester);

      expect(find.text('Search 10 exercises'), findsOneWidget);
      final recent = tester.getTopLeft(find.text('Recent')).dy;
      final grid = tester.getTopLeft(find.text('Browse by muscle')).dy;
      expect(recent, lessThan(grid));
      // Last done first.
      expect(namesInOrder(tester, ['Leg Press', 'Lat Pulldown']), ['Lat Pulldown', 'Leg Press']);
      expect(tester.getTopLeft(find.text('Lat Pulldown').first).dy, lessThan(grid));

      // Six muscle groups, then Favorites and the lifter's own.
      for (final (label, count) in [
        ('Chest', '2 exercises'),
        ('Back', '2 exercises'),
        ('Legs', '2 exercises'),
        ('Shoulders', '1 exercise'),
        ('Arms', '2 exercises'),
        ('Core', '1 exercise'),
        ('Favorites', 'None yet'),
        ('My exercises', 'None yet'),
      ]) {
        expect(
          find.descendant(of: tileCard(label), matching: find.text(count)),
          findsOneWidget,
          reason: label,
        );
      }
      // Muscle art: the bundled masks, tinted.
      expect(
        find.descendant(
          of: find.byType(MuscleArt).first,
          matching: find.byWidgetPredicate(
            (w) => w is Image && (w.image as AssetImage).assetName.endsWith('chest.png'),
          ),
        ),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.text('All exercises'),
        200,
        scrollable: results,
      );
      expect(find.text('Sort: Relevance'), findsOneWidget);
    });

    testWidgets('a grid card filters by its muscle; the chip\'s ✕ goes back to browsing', (
      tester,
    ) async {
      await pumpApp(tester);
      await openExercises(tester);
      await tester.tap(tile('Chest'));
      await tester.pumpAndSettle();

      expect(find.text('Browse by muscle'), findsNothing);
      expect(find.text('2 exercises'), findsOneWidget);
      expect(find.text('Barbell Bench Press'), findsOneWidget);
      expect(find.text('Chest Press Machine'), findsOneWidget);
      expect(find.text('Back Squat'), findsNothing);
      final chip = tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Chest'));
      expect(chip.selected, isTrue);

      await tester.tap(find.byTooltip('Clear muscle filter'));
      await tester.pumpAndSettle();
      expect(find.text('Browse by muscle'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'All muscles'), findsOneWidget);
    });

    testWidgets('Favorites and My exercises cards filter too', (tester) async {
      final app = await pumpApp(tester);
      await app.library.addCustom(
        name: 'Landmine Press',
        muscleGroup: 'Shoulders',
        equipmentType: 'Barbell',
      );
      await app.favorites.toggle('seed-cable-crunch');
      await tester.pumpAndSettle();
      await openExercises(tester);

      await reveal(tester, tile('My exercises'));
      await tester.tap(tile('My exercises'));
      await tester.pumpAndSettle();
      expect(find.text('Landmine Press'), findsOneWidget);
      expect(find.text('Custom'), findsOneWidget, reason: 'the badge on the lifter\'s own');
      expect(find.text('1 exercise'), findsOneWidget);

      await tapChip(tester, 'My exercises');
      await reveal(tester, tile('Favorites'));
      await tester.tap(tile('Favorites'));
      await tester.pumpAndSettle();
      expect(find.text('Cable Crunch'), findsOneWidget);
      expect(find.text('1 exercise'), findsOneWidget);
    });
  });

  testWidgets('muscle and equipment combine: each sheet counts within the other', (tester) async {
    await pumpApp(tester);
    await openExercises(tester);

    await tester.tap(find.widgetWithText(FilterChip, 'All muscles'));
    await tester.pumpAndSettle();
    expect(inSheet(find.text('Muscle')), findsOneWidget);
    expect(inSheet(find.text('10 exercises')), findsOneWidget, reason: 'All muscles');
    await tester.tap(inSheet(find.text('Back')));
    await tester.pumpAndSettle();
    expect(find.text('2 exercises'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'All equipment'));
    await tester.pumpAndSettle();
    // Only what Back has: a machine and a cable exercise.
    expect(inSheet(find.text('Machine')), findsOneWidget);
    expect(inSheet(find.text('Cable')), findsOneWidget);
    expect(inSheet(find.text('Barbell')), findsNothing);
    expect(inSheet(find.text('2 exercises')), findsOneWidget, reason: 'All equipment, within Back');
    await tester.tap(inSheet(find.text('Cable')));
    await tester.pumpAndSettle();

    expect(find.text('1 exercise'), findsOneWidget);
    expect(find.text('Seated Cable Row'), findsOneWidget);
    expect(find.text('Lat Pulldown'), findsNothing);

    // "All" in the sheet clears just that filter.
    await tester.tap(find.widgetWithText(FilterChip, 'Back'));
    await tester.pumpAndSettle();
    await tester.tap(inSheet(find.text('All muscles')));
    await tester.pumpAndSettle();
    expect(find.text('3 exercises'), findsOneWidget, reason: 'every cable exercise');
    expect(find.widgetWithText(FilterChip, 'Cable'), findsOneWidget);
  });

  testWidgets('the sort sheet: Relevance, A–Z or Recently used', (tester) async {
    final app = await pumpApp(tester);
    await logExercises(app, ['seed-chest-press-machine'], ago: const Duration(days: 5));
    await logExercises(app, ['seed-chest-press-machine'], ago: const Duration(days: 4));
    await logExercises(app, ['seed-bench-press'], ago: const Duration(days: 1));
    await openExercises(tester);
    await tester.tap(tile('Chest'));
    await tester.pumpAndSettle();
    const both = ['Barbell Bench Press', 'Chest Press Machine'];

    // Done most often first.
    expect(namesInOrder(tester, both), ['Chest Press Machine', 'Barbell Bench Press']);

    Future<void> sortBy(String label) async {
      await tester.tap(find.textContaining('Sort:'));
      await tester.pumpAndSettle();
      expect(inSheet(find.text('Sort by')), findsOneWidget);
      await tester.tap(inSheet(find.text(label)));
      await tester.pumpAndSettle();
      expect(find.text('Sort: $label'), findsOneWidget);
    }

    await sortBy('A–Z');
    expect(namesInOrder(tester, both), ['Barbell Bench Press', 'Chest Press Machine']);
    await sortBy('Recently used');
    expect(namesInOrder(tester, both), ['Barbell Bench Press', 'Chest Press Machine']);
    // Last done three days apart the other way round.
    await logExercises(app, ['seed-chest-press-machine'], ago: const Duration(hours: 2));
    await tester.pumpAndSettle();
    expect(namesInOrder(tester, both), ['Chest Press Machine', 'Barbell Bench Press']);
  });

  testWidgets('shorthand works in the search bar, and ✕ clears it back to browsing', (
    tester,
  ) async {
    await pumpApp(tester);
    await openExercises(tester);
    await search(tester, 'ohp');
    expect(find.text('1 exercise'), findsOneWidget);
    expect(find.text('Overhead Press'), findsOneWidget);

    await search(tester, 'pull down');
    expect(find.text('Lat Pulldown'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Browse by muscle'), findsOneWidget);
  });

  group('favorites', () {
    testWidgets('a star shows at once in the row, the exercise detail, the grid and the filter', (
      tester,
    ) async {
      final app = await pumpApp(tester);
      await openExercises(tester);
      await tester.scrollUntilVisible(find.text('Back Squat'), 300, scrollable: results);
      await reveal(tester, find.text('Back Squat'));

      await tester.tap(find.byTooltip('Add Back Squat to favorites'));
      await tester.pumpAndSettle();
      expect(app.favorites.contains('seed-back-squat'), isTrue);
      expect(find.byTooltip('Remove Back Squat from favorites'), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.star_rounded)).isSelected,
        isTrue,
      );

      // The exercise detail's star is the same star.
      await tester.tap(find.text('Back Squat'));
      await tester.pumpAndSettle();
      expect(inDetail(find.byTooltip('Remove Back Squat from favorites')), findsOneWidget);
      await tester.tap(inDetail(find.byTooltip('Remove Back Squat from favorites')));
      await tester.pumpAndSettle();
      expect(app.favorites.contains('seed-back-squat'), isFalse);
      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Add Back Squat to favorites'), findsOneWidget);

      // Starred from anywhere, the Favorites filter lists it.
      await app.favorites.toggle('seed-leg-press');
      await tester.pumpAndSettle();
      await tapChip(tester, 'Favorites');
      expect(find.text('1 exercise'), findsOneWidget);
      expect(find.text('Leg Press'), findsOneWidget);

      // Unstarring it there takes it off the list.
      await tester.tap(find.byTooltip('Remove Leg Press from favorites'));
      await tester.pumpAndSettle();
      expect(find.text('Leg Press'), findsNothing);
      expect(find.text('No favorites yet. Tap ☆ on an exercise to keep it here.'), findsOneWidget);
    });
  });

  group('pick mode', () {
    testWidgets('a row is a checkbox; ⓘ previews the exercise without picking it', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(tester);
      final picked = openPicker(tester);
      await tester.pumpAndSettle();
      await search(tester, 'press');

      Checkbox box(String name) => tester.widget<Checkbox>(inCard(name, find.byType(Checkbox)));
      expect(box('Leg Press').value, isFalse);
      await tester.tap(find.text('Leg Press'));
      await tester.pumpAndSettle();
      expect(box('Leg Press').value, isTrue);
      expect(find.text('Add 1 exercise'), findsOneWidget);
      // One node: the exercise, checked.
      expect(
        tester.getSemantics(
          find.ancestor(of: find.text('Leg Press'), matching: find.byType(InkWell)).first,
        ),
        isSemantics(
          label: 'Leg Press\nLegs\nMachine',
          hasCheckedState: true,
          isChecked: true,
        ),
      );

      // The checkbox itself toggles too.
      await tester.tap(inCard('Overhead Press', find.byType(Checkbox)));
      await tester.pumpAndSettle();
      expect(box('Overhead Press').value, isTrue);
      await tester.tap(inCard('Overhead Press', find.byType(Checkbox)));
      await tester.pumpAndSettle();
      expect(box('Overhead Press').value, isFalse);

      await tester.tap(find.byTooltip('About Overhead Press'));
      await tester.pumpAndSettle();
      // The exercise's detail (H18), on Summary.
      expect(inDetail(find.text('Overhead Press')), findsWidgets);
      expect(inDetail(find.widgetWithText(Tab, 'Summary')), findsOneWidget);
      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();
      expect(box('Overhead Press').value, isFalse, reason: 'previewing doesn\'t pick');

      await tester.tap(find.text('Add 1 exercise'));
      await tester.pumpAndSettle();
      expect((await picked)!.map((e) => e.id), ['seed-leg-press']);
      semantics.dispose();
    });

    // A custom exercise previewed from the picker: the screen that opened it
    // (the routine builder or a workout) holds exercise ids until it is
    // done, so Merge and Delete wait (main's ExerciseHolder), while the
    // library itself offers them.
    for (final (holder, why) in [
      (ExerciseHolder.routineBuilder, 'outside the routine editor'),
      (ExerciseHolder.workout, 'after your workout'),
    ]) {
      testWidgets('previewed from the ${holder.name} picker, a custom exercise can\'t be merged '
          'or deleted', (tester) async {
        await pumpApp(tester, seed: (db) => db.insert('exercises', {
              'id': 'band', 'name': 'Band Pull Apart', 'muscle_group': 'Shoulders',
              'equipment_type': 'Band', 'is_custom': 1,
            }));
        unawaited(pickExercises(tester.element(find.byType(MainShell)), holder: holder));
        await tester.pumpAndSettle();
        await search(tester, 'band pull');
        await tester.tap(find.byTooltip('About Band Pull Apart'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('More for Band Pull Apart'));
        await tester.pumpAndSettle();
        expect(find.text('Edit…'), findsOneWidget);
        expect(find.text('Hide from library'), findsOneWidget);
        expect(find.text('Merge into…'), findsNothing);
        expect(find.text('Delete'), findsNothing);
        expect(find.textContaining(why), findsWidgets, reason: 'the detail says where they are');
      });
    }

    testWidgets('from the library itself, Merge and Delete are offered', (tester) async {
      await pumpApp(tester, seed: (db) => db.insert('exercises', {
            'id': 'band', 'name': 'Band Pull Apart', 'muscle_group': 'Shoulders',
            'equipment_type': 'Band', 'is_custom': 1,
          }));
      await openExercises(tester);
      await search(tester, 'band pull');
      await tester.tap(find.text('Band Pull Apart').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More for Band Pull Apart'));
      await tester.pumpAndSettle();
      expect(find.text('Merge into…'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });

    // Typing with the keyboard up, on a small phone: what is between the
    // chips and the keyboard goes to the results.
    testWidgets('typing: no disabled button above the keyboard, the count on a short line', (tester) async {
      await pumpApp(tester);
      unawaited(openPicker(tester));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      addTearDown(tester.view.resetViewInsets);
      await search(tester, 'press');
      expect(find.text('Select exercises'), findsNothing);
      expect(find.text('4 exercises'), findsOneWidget, reason: 'still counted');
      expect(find.textContaining('Sort:'), findsNothing, reason: 'once the keyboard is down');

      await tester.tap(find.text('Leg Press'));
      await tester.pumpAndSettle();
      expect(find.text('Add 1 exercise'), findsOneWidget, reason: 'back once something is picked');

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.textContaining('Sort:'), findsOneWidget);
    });

    testWidgets('no favorites yet: the picker points at ⓘ, its rows having no ☆, and Clear filters goes back',
        (tester) async {
      await pumpApp(tester);
      unawaited(openPicker(tester));
      await tester.pumpAndSettle();
      await tapChip(tester, 'Favorites');
      expect(find.text('No favorites yet. Open an exercise with ⓘ and tap its ☆ to keep it here.'), findsOneWidget);
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(find.text('Browse by muscle'), findsOneWidget);
      expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Favorites')).selected, isFalse);
    });

    testWidgets('Recent respects alreadyAdded: shown, marked Added, not pickable', (tester) async {
      final app = await pumpApp(tester);
      await logExercises(app, ['seed-back-squat', 'seed-leg-press'], ago: const Duration(days: 1));
      unawaited(openPicker(tester, alreadyAdded: {'seed-back-squat'}));
      await tester.pumpAndSettle();

      final grid = tester.getTopLeft(find.text('Browse by muscle')).dy;
      expect(tester.getTopLeft(find.text('Back Squat').first).dy, lessThan(grid));
      expect(inCard('Back Squat', find.text('Added')), findsOneWidget);
      expect(inCard('Back Squat', find.byType(Checkbox)), findsNothing);
      await tester.tap(find.text('Back Squat').first);
      await tester.pumpAndSettle();
      expect(find.text('Select exercises'), findsOneWidget);

      await tester.tap(find.text('Leg Press').first);
      await tester.pumpAndSettle();
      expect(find.text('Add 1 exercise'), findsOneWidget);
      expect(find.text('Clear'), findsNothing, reason: 'Recent can be cleared from the library, not the picker');
    });
  });

  testWidgets('Legs splits by muscle: chips with counts, "Legs · Hamstrings", rows tagged by muscle',
      (tester) async {
    await pumpApp(tester, seed: (db) async {
      for (final (id, name, muscle) in [
        ('nordic', 'Nordic Curl', 'hamstrings'),
        ('rdl', 'Single Leg RDL', 'hamstrings'),
        ('sissy', 'Sissy Squat', 'quadriceps'),
      ]) {
        await db.insert('exercises', {
          'id': id, 'name': name, 'muscle_group': 'Legs', 'equipment_type': 'Bodyweight',
          'primary_muscles': jsonEncode([muscle]),
        });
      }
    });
    await openExercises(tester);
    await tester.tap(tile('Legs'));
    await tester.pumpAndSettle();
    // Back Squat and Leg Press have no muscle data: under All only.
    expect(find.widgetWithText(ChoiceChip, 'All 5'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Hamstrings 2'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Quads 1'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Calves 0'), findsNothing, reason: 'none, so no chip');
    expect(inCard('Nordic Curl', find.text('Hamstrings')), findsOneWidget, reason: 'the row names the muscle');
    expect(inCard('Back Squat', find.text('Legs')), findsOneWidget, reason: 'the group without muscle data');

    await tester.tap(find.widgetWithText(ChoiceChip, 'Hamstrings 2'));
    await tester.pumpAndSettle();
    expect(find.text('2 exercises'), findsOneWidget);
    expect(find.text('Sissy Squat'), findsNothing);
    expect(find.widgetWithText(FilterChip, 'Legs · Hamstrings'), findsOneWidget);

    // A new exercise starts from it: Legs, its main muscle Hamstrings.
    await tester.tap(find.widgetWithText(FloatingActionButton, 'New exercise'));
    await tester.pumpAndSettle();
    expect(tester.widget<MainMuscleField>(find.byType(MainMuscleField)).value, Muscle.hamstrings);
    Navigator.of(tester.element(find.byType(MainMuscleField))).pop();
    await tester.pumpAndSettle();

    // The ✕ clears both.
    await tester.tap(find.byTooltip('Clear muscle filter'));
    await tester.pumpAndSettle();
    expect(find.text('Browse by muscle'), findsOneWidget);
    await tester.tap(tile('Legs'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All 5')).selected, isTrue);
  });

  testWidgets('a search a filter hides offers Show all, not Create', (tester) async {
    final app = await pumpApp(tester);
    unawaited(openPicker(tester));
    await tester.pumpAndSettle();
    await tester.tap(tile('Chest'));
    await tester.pumpAndSettle();
    await search(tester, 'squat');
    expect(find.text('No exercises match these filters.'), findsOneWidget);
    expect(find.textContaining('Create "'), findsNothing, reason: 'not a second Back Squat');
    final everywhere = app.library.search(query: 'squat').length;
    await tester.tap(find.text('Show all $everywhere'));
    await tester.pumpAndSettle();
    expect(find.text('Back Squat'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, 'All muscles'), findsOneWidget);
    expect(find.text(everywhere == 1 ? '1 exercise' : '$everywhere exercises'), findsOneWidget);

    // Nothing anywhere: Create, as before.
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.tap(tile('Chest'));
    await tester.pumpAndSettle();
    await search(tester, 'zottman');
    expect(find.text('No exercises match.'), findsOneWidget);
    expect(find.text('Create "zottman"'), findsOneWidget);
  });

  testWidgets('a new exercise starts from the search and the filters', (tester) async {
    await pumpApp(tester);
    await openExercises(tester);
    await tester.tap(find.widgetWithText(FilterChip, 'All equipment'));
    await tester.pumpAndSettle();
    await tester.tap(inSheet(find.text('Dumbbell')));
    await tester.pumpAndSettle();
    await search(tester, 'zottman curl');
    expect(find.text('No exercises match.'), findsOneWidget);
    await tester.tap(find.text('Create "zottman curl"'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Name')).controller!.text,
      'Zottman Curl',
    );
    expect(find.widgetWithText(DropdownButtonFormField<String>, 'Dumbbell'), findsOneWidget);
  });
  testWidgets('a search in Arabic offers to create it, and the new exercise is found by it',
      (tester) async {
    final app = await pumpApp(tester);
    await openExercises(tester);
    // The library's Arabic names (lib/l10n/ar_exercises.dart) are searched too.
    await search(tester, 'ضغط');
    expect(find.text('No exercises match.'), findsNothing, reason: 'presses, by their Arabic names');
    await search(tester, 'زتمن');
    expect(find.text('No exercises match.'), findsOneWidget,
        reason: 'not the whole library under "876 exercises"');
    expect(find.text('Create "زتمن"'), findsOneWidget);

    await app.library.addCustom(name: 'زتمن كيرل', muscleGroup: 'Arms', equipmentType: 'Dumbbell');
    await search(tester, 'زتمن');
    expect(find.text('1 exercise'), findsOneWidget);
    expect(find.text('زتمن كيرل'), findsOneWidget);
  });
}
