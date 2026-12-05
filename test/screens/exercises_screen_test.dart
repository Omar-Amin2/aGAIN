// The Exercises tab (owner, 4 Dec): the exercise library as a tab of its
// own, where it was the Routines tab's second page. Its one "+" makes a new
// exercise: the floating "New exercise" on Android, the header's + on iOS
// (adaptive_test.dart). A re-tap and iOS's status bar scroll it to its top
// (glass_nav_bar_test.dart).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_view.dart';
import 'package:workout_tracker/screens/exercises_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/muscle_grid.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

Future<void> openTab(WidgetTester tester, String tab) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tab)));
  await tester.pumpAndSettle();
}

Finder get fab => find.byType(FloatingActionButton);

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a tab of its own: its header over the library, and a floating "New exercise"', (tester) async {
    await pumpApp(tester);
    // Built the first time it shows (its search field and all), then kept.
    expect(find.byType(ExerciseLibraryView, skipOffstage: false), findsNothing);
    await openTab(tester, 'Exercises');
    final tab = find.byType(ExercisesScreen);
    expect(tab, findsOneWidget);
    expect(find.descendant(of: tab, matching: find.byType(ScreenHeader)), findsOneWidget);
    expect(find.descendant(of: tab, matching: find.text('Exercises')), findsOneWidget, reason: "the header's title");
    expect(find.descendant(of: tab, matching: find.byType(ExerciseLibraryView)), findsOneWidget);
    expect(find.widgetWithText(FloatingActionButton, 'New exercise'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(find.byType(RoutinesScreen), findsNothing, reason: 'Routines is another tab');
  });

  testWidgets('an exercise made on the Exercises tab opens on its How to; back is the library as it was',
      (tester) async {
    final app = await pumpApp(tester);
    await openTab(tester, 'Exercises');
    await tester.tap(find.descendant(of: find.byType(MuscleGrid), matching: find.text('Core')));
    await tester.pumpAndSettle();
    await tester.tap(fab);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Copenhagen Plank');
    await tester.ensureVisible(find.text('Create exercise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create exercise'));
    await tester.pumpAndSettle();

    // Its page says it was made, and holds single side, notes and a photo.
    final detail = find.byType(ExerciseDetailScreen);
    expect(detail, findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Copenhagen Plank')), findsOneWidget);
    expect(DefaultTabController.of(tester.element(find.byType(TabBarView))).index, ExerciseDetailTab.howTo.index);
    expect(app.library.all.singleWhere((e) => e.isCustom).name, 'Copenhagen Plank');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(detail, findsNothing);
    expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Core')).selected, isTrue);
    expect(find.text('Copenhagen Plank'), findsOneWidget);
  });

  testWidgets('the button follows the tab: "New exercise" opens the new-exercise sheet', (tester) async {
    await pumpApp(tester);
    await openTab(tester, 'Exercises');
    expect(find.byType(ExerciseLibraryView), findsOneWidget);
    expect(find.widgetWithText(FloatingActionButton, 'New exercise'), findsOneWidget);

    // Prefilled from the search, as the library's own + is.
    await tester.enterText(find.byType(TextField).first, 'cable fly');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(fab, findsNothing, reason: 'hidden while the keyboard is up');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(fab);
    await tester.pumpAndSettle();
    expect(find.text('New exercise'), findsWidgets);
    expect(tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Name')).controller!.text,
        'Cable Fly');
    Navigator.of(tester.element(find.byType(TextFormField).first)).pop();
    await tester.pumpAndSettle();

    // On Routines, the button is "Create"; on Home there is none.
    await openTab(tester, 'Programs');
    expect(find.widgetWithText(FloatingActionButton, 'Create'), findsOneWidget);
    await openTab(tester, 'Home');
    expect(fab, findsNothing);
  });

  testWidgets('the search and the filters are kept while another tab shows', (tester) async {
    await pumpApp(tester);
    await openTab(tester, 'Exercises');
    await tester.tap(find.descendant(of: find.byType(MuscleGrid), matching: find.text('Core')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'plank');
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    await openTab(tester, 'Home');
    await openTab(tester, 'Exercises');
    final search = tester.widget<TextField>(
        find.descendant(of: find.byType(ExerciseLibraryView), matching: find.byType(TextField)).first);
    expect(search.controller?.text, 'plank');
    expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Core')).selected, isTrue);
  });
}
