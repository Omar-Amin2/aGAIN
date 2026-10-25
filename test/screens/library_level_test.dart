// The library's "Beginner-friendly" chip (roadmap §4.9, §4.13): on by itself
// for a Beginner browsing with nothing typed, with "N beginner-friendly ·
// Show all 876"; a typed search finds everything, the beginner-friendly
// matches first; it combines with the muscle and equipment filters; and the
// lifter's own lists (Favorites) show whole.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';

Future<AppHarness> openLibrary(WidgetTester tester, {String? level}) async {
  final app = await pumpApp(tester, librarySeed: bundledLibrary, prefs: {'training.level': ?level});
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(Tab, 'Exercises'));
  await tester.pumpAndSettle();
  return app;
}

Finder get chip => find.widgetWithText(FilterChip, 'Beginner-friendly');
Finder get chipRow =>
    find.ancestor(of: find.byType(FilterChip).first, matching: find.byType(Scrollable)).first;

/// Whether "Beginner-friendly" is on, scrolling the (lazily built) chip row
/// to it first.
Future<bool> chipOn(WidgetTester tester) async {
  await tester.drag(chipRow, const Offset(2000, 0));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(chip, 100, scrollable: chipRow);
  await tester.pumpAndSettle();
  return tester.widget<FilterChip>(chip).selected;
}

Future<void> tapChip(WidgetTester tester, Finder f) async {
  await tester.drag(chipRow, const Offset(2000, 0));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(f, 100, scrollable: chipRow);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pumpAndSettle();
}

/// How many of [list] are beginner-friendly and not hidden.
int friendly(AppHarness app, Iterable<Exercise> list) =>
    list.where((e) => !e.isArchived && app.library.beginnerFriendlyIds.contains(e.id)).length;

void main() {
  testWidgets('a Beginner browses beginner-friendly exercises, with the count and Show all',
      (tester) async {
    final app = await openLibrary(tester, level: 'beginner');
    final all = app.library.all.where((e) => !e.isArchived).length;
    final n = friendly(app, app.library.all);
    expect(all, 881, reason: '10 seeds, 866 from free-exercise-db, 5 of the app\'s own');
    expect(n, greaterThan(50));

    expect(await chipOn(tester), isTrue);
    expect(tester.getTopLeft(chip).dx, lessThan(tester.getTopLeft(find.text('All muscles')).dx),
        reason: "a Beginner's chip leads the row");
    expect(find.text('$n beginner-friendly · '), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Show all $all'), findsOneWidget);
    expect(find.text('Beginner-friendly'), findsWidgets, reason: 'the list is titled so');

    await tester.tap(find.widgetWithText(TextButton, 'Show all $all'));
    await tester.pumpAndSettle();
    expect(await chipOn(tester), isFalse);
    expect(find.textContaining('beginner-friendly · '), findsNothing);
    await tester.scrollUntilVisible(find.text('All exercises'), 300,
        scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first);
    expect(find.text('All exercises'), findsOneWidget);
  });

  testWidgets('it combines with the muscle filter, and the counts follow', (tester) async {
    final app = await openLibrary(tester, level: 'beginner');
    await tester.tap(find.text('All muscles'));
    await tester.pumpAndSettle();
    final chest = app.library.all.where((e) => e.muscleGroup == 'Chest' && !e.isArchived).toList();
    final n = friendly(app, chest);
    expect(find.text('$n exercises'), findsOneWidget, reason: "the sheet counts the chip's exercises");
    await tester.tap(find.text('Chest').last);
    await tester.pumpAndSettle();

    expect(await chipOn(tester), isTrue);
    expect(find.text('$n exercises'), findsOneWidget);
    expect(find.text('$n beginner-friendly · '), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Show all ${chest.length}'), findsOneWidget);
  });

  testWidgets('typing searches everything, the beginner-friendly matches first; "pec deck" finds '
      'Butterfly', (tester) async {
    final app = await openLibrary(tester, level: 'beginner');
    await search(tester, 'bench press');
    expect(await chipOn(tester), isFalse, reason: 'only while browsing with nothing typed');
    final everything = app.library.search(query: 'bench press');
    expect(find.text('${everything.length} exercises'), findsOneWidget);
    final shown = app.library.search(query: 'bench press', beginnerFirst: true);
    final firstOther = shown.indexWhere((e) => !app.library.beginnerFriendlyIds.contains(e.id));
    expect(firstOther, greaterThan(0));
    // The first rows on screen are the ranked list's.
    final rows = shown.take(3).map((e) => e.name).toList();
    expect(
        [...rows]..sort((a, b) =>
            tester.getTopLeft(find.text(a).first).dy.compareTo(tester.getTopLeft(find.text(b).first).dy)),
        rows);
    expect(rows.first, 'Barbell Bench Press');

    await search(tester, 'pec deck');
    final first = app.library.search(query: 'pec deck', beginnerFirst: true).first;
    expect(first.name, 'Butterfly');
    expect(find.text('Butterfly'), findsOneWidget);

    await search(tester, '');
    expect(await chipOn(tester), isTrue, reason: 'browsing again');
  });

  testWidgets("a Beginner's favourites show whole; the chip set by hand narrows them",
      (tester) async {
    final app = await openLibrary(tester, level: 'beginner');
    final stretch = app.library.all.firstWhere(
        (e) => e.category == 'stretching' && !app.library.beginnerFriendlyIds.contains(e.id));
    await app.favorites.toggle(stretch.id);
    await app.favorites.toggle('seed-back-squat');
    await tester.pumpAndSettle();

    await tapChip(tester, find.widgetWithText(FilterChip, 'Favorites'));
    expect(await chipOn(tester), isFalse, reason: 'their own list');
    expect(find.text('2 exercises'), findsOneWidget);
    expect(find.text(stretch.name), findsOneWidget);

    await tapChip(tester, chip);
    expect(await chipOn(tester), isTrue);
    expect(find.text('1 exercises'), findsNothing);
    expect(find.text('1 exercise'), findsOneWidget);
    expect(find.text(stretch.name), findsNothing);
    expect(find.text('1 beginner-friendly · '), findsOneWidget);
  });

  testWidgets('Intermediate: off until tapped, last in the row; then it filters a search too',
      (tester) async {
    final app = await openLibrary(tester);
    expect(find.textContaining('beginner-friendly · '), findsNothing);
    expect(await chipOn(tester), isFalse);
    // Last in the row: at its end, nothing comes after it.
    await tester.drag(chipRow, const Offset(-2000, 0));
    await tester.pumpAndSettle();
    final ends = [
      for (final e in find.byType(FilterChip).evaluate()) tester.getTopRight(find.byWidget(e.widget)).dx,
    ];
    expect(tester.getTopRight(chip).dx, ends.reduce((a, b) => a > b ? a : b));

    await tapChip(tester, chip);
    expect(await chipOn(tester), isTrue);
    await search(tester, 'bench press');
    expect(await chipOn(tester), isTrue, reason: 'set by hand, it stays');
    final narrowed = app.library.search(query: 'bench press', beginnerOnly: true);
    expect(find.text('${narrowed.length} exercises'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Show all ${app.library.search(query: 'bench press').length}'),
        findsOneWidget);

    // Nothing beginner-friendly matches: say so, and offer the rest.
    await search(tester, 'snatch');
    expect(find.text('No beginner-friendly exercises match.'), findsOneWidget);
    await tester.tap(find.textContaining('Show all'));
    await tester.pumpAndSettle();
    expect(await chipOn(tester), isFalse);
    expect(find.textContaining('Snatch'), findsWidgets);
  });

  testWidgets("a Beginner's exercise picker starts on it too", (tester) async {
    await pumpApp(tester, librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'});
    pickExercises(tester.element(find.byType(MainShell)));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseLibraryScreen), findsOneWidget);
    expect(await chipOn(tester), isTrue);
  });
}
