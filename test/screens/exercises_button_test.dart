// The exercise library from the Programs header (owner, 5 Dec): no longer a
// tab, it is the header's Exercises, beside Recently deleted and the "+".
// It opens `/library` to browse, a page over the tabs with a back arrow,
// whose "+" makes a new exercise on both platforms.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/exercise_library_view.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/muscle_grid.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

Future<void> openTab(WidgetTester tester, String tab) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tab)));
  await tester.pumpAndSettle();
}

Finder get exercisesButton => find.byKey(RoutinesScreen.exercisesKey);

void main() {
  setUpAll(loadAppFonts);

  testWidgets('three tabs; Programs\' header has Exercises, which opens the library over the tabs',
      (tester) async {
    await pumpApp(tester);
    final bar = find.byType(GlassNavBar);
    expect(find.descendant(of: bar, matching: find.text('Exercises')), findsNothing, reason: 'not a tab');
    expect(find.byType(ExerciseLibraryView, skipOffstage: false), findsNothing, reason: 'built when opened');

    await openTab(tester, 'Programs');
    final header = find.descendant(of: find.byType(RoutinesScreen), matching: find.byType(ScreenHeader));
    expect(find.descendant(of: header, matching: exercisesButton), findsOneWidget);
    expect(find.byTooltip('Exercises'), findsOneWidget);

    await tester.tap(exercisesButton);
    await tester.pumpAndSettle();
    final page = find.byType(ExerciseLibraryScreen);
    expect(page, findsOneWidget);
    expect(ModalRoute.of(tester.element(page))!.settings.name, AppRoutes.library);
    expect(find.widgetWithText(AppBar, 'Exercises'), findsOneWidget);
    expect(find.byType(ExerciseLibraryView), findsOneWidget);
    expect(find.text('Select exercises'), findsNothing, reason: 'browsing, not picking');
    expect(bar, findsNothing, reason: 'a page over the tabs');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(find.byType(RoutinesScreen), findsOneWidget, reason: 'back on Programs');
  });

  testWidgets('Exercises is there with no programs, and before Recently deleted and the "+"', (tester) async {
    await pumpApp(tester);
    await openTab(tester, 'Programs');
    final header = find.descendant(of: find.byType(RoutinesScreen), matching: find.byType(ScreenHeader));
    final buttons =
        tester.widgetList<GlassIconButton>(find.descendant(of: header, matching: find.byType(GlassIconButton)));
    expect(buttons.first.tooltip, 'Exercises');
  });

  testWidgets('an exercise made from the library opens on its How to; back is the library as it was',
      (tester) async {
    final app = await pumpApp(tester);
    await openExercises(tester);
    await tester.tap(find.descendant(of: find.byType(MuscleGrid), matching: find.text('Core')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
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

  testWidgets('its "+" opens the new-exercise sheet, prefilled from the search', (tester) async {
    await pumpApp(tester);
    await openExercises(tester);
    expect(find.byTooltip('New exercise'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing, reason: 'the app bar has the +');

    await tester.enterText(find.byType(TextField).first, 'cable fly');
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
    await tester.pumpAndSettle();
    expect(find.text('New exercise'), findsWidgets);
    expect(tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Name')).controller!.text,
        'Cable Fly');
  });

  testWidgets("iOS's tap on the status bar scrolls the library to its top (F18)", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await pumpApp(tester, librarySeed: bundledLibrary);
      tester.view.padding = const FakeViewPadding(top: 47 * 3);
      addTearDown(tester.view.resetPadding);
      await openExercises(tester);
      final list = tester
          .state<ScrollableState>(find
              .descendant(
                  of: find.descendant(of: find.byType(ExerciseLibraryView), matching: find.byType(CustomScrollView)),
                  matching: find.byType(Scrollable))
              .first)
          .position;
      list.jumpTo(600);
      await tester.pumpAndSettle();
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(SystemChannels.statusBar.name,
          SystemChannels.statusBar.codec.encodeMethodCall(const MethodCall('handleScrollToTop')), (_) {});
      await tester.pumpAndSettle();
      expect(list.pixels, 0);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
