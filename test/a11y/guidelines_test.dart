// Flutter's accessibility guidelines on whole screens: every tap target is
// big enough (48 dp on Android, 44 on iOS) and has a label. No pixel-contrast
// check: glass blurs make it meaningless; `test/theme/contrast_test.dart`
// checks the tokens instead.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/exercise_library_view.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/workouts.dart';

/// Routines, a history and an unfinished workout: every part of Home shows.
Future<void> fillHome(WidgetTester tester, AppHarness app) async {
  final [push, pull, _] = await savePushPullLegs(app);
  await logFinished(app, push, ago: const Duration(days: 3));
  await logFinished(app, pull, ago: const Duration(days: 1));
  final started = DateTime.now().subtract(const Duration(hours: 1));
  await app.sessions.insertSession(WorkoutSession(id: 'open', date: started, durationSeconds: 0));
  await app.sessions.insertSet(const SetEntry(
      id: 'open-1', sessionId: 'open', exerciseId: 'seed-back-squat',
      actualReps: 5, actualWeight: 100, setNumber: 1));
  await app.history.load();
  await tester.pumpAndSettle();
}

Future<void> openRoutines(WidgetTester tester) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Programs')));
  await tester.pumpAndSettle();
}

/// The Programs page's list (its sections' reorderable lists in one
/// scroll view) and the exercise library's results.
Finder get routineList => find
    .ancestor(of: find.byType(SliverReorderableList).first, matching: find.byType(Scrollable))
    .first;
Finder get exerciseList => find
    .descendant(
        of: find.descendant(of: find.byType(ExerciseLibraryView), matching: find.byType(CustomScrollView)),
        matching: find.byType(Scrollable))
    .first;

/// Checks [guidelines] on what is on screen, then scrolls the screen's
/// list a page at a time and checks again, to the end. It scrolls the list
/// itself rather than dragging its middle, which on a small phone at large
/// text can be under the floating button and the workout bar.
Future<void> expectGuidelinesWhileScrolling(
  WidgetTester tester,
  Finder screen,
  List<AccessibilityGuideline> guidelines, {
  Finder? scrollable,
}) async {
  // Found once: a finder that goes through the list's first sliver (the
  // Routines page's) finds nothing once that sliver has scrolled away.
  final element = (scrollable ?? find.descendant(of: screen, matching: find.byType(Scrollable)).first)
      .evaluate()
      .first;
  final list = find.byElementPredicate((e) => identical(e, element), description: 'the list');
  for (var page = 0; page < 14; page++) {
    for (final g in guidelines) {
      await expectLater(tester, meetsGuideline(g), reason: 'page $page: ${g.description}');
    }
    final position = tester.state<ScrollableState>(list).position;
    if (position.pixels >= position.maxScrollExtent) return;
    position.jumpTo(math.min(position.pixels + 400, position.maxScrollExtent));
    await tester.pumpAndSettle();
  }
  fail('the list never reached its end');
}

void main() {
  setUpAll(loadAppFonts);

  const all = [androidTapTargetGuideline, iOSTapTargetGuideline, labeledTapTargetGuideline];

  for (final mode in ['dark', 'light']) {
    testWidgets('Settings ($mode) meets the tap-target and label guidelines', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(tester, prefs: {'settings.themeMode': mode});
      await openSettings(tester);
      await expectGuidelinesWhileScrolling(tester, find.byType(SettingsScreen), all);
      semantics.dispose();
    });
  }

  testWidgets('Settings at 360 dp and text scale 1.3 meets them too', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    await pumpApp(tester, size: const Size(360, 640));
    await openSettings(tester);
    await expectGuidelinesWhileScrolling(tester, find.byType(SettingsScreen), all);
    semantics.dispose();
  });

  for (final (name, size, scale) in [
    ('', phoneSize, 1.0),
    (' at 360 dp and text scale 1.3', const Size(360, 640), 1.3),
  ]) {
    testWidgets('Home$name meets the tap-target and label guidelines', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, size: size);
      await fillHome(tester, app);
      await expectGuidelinesWhileScrolling(tester, find.byType(HomeScreen), all);
      semantics.dispose();
    });

    testWidgets("a Beginner's Home$name, with a plan, its goal bar and the plan card, meets them",
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester,
          size: size, librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'});
      await fillHome(tester, app);
      await expectGuidelinesWhileScrolling(tester, find.byType(HomeScreen), all);
      await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
          .install(StarterPrograms.starterFullBody, WeightUnit.kg);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(HomeScreen), const Offset(0, 3000));
      await tester.pumpAndSettle();
      await expectGuidelinesWhileScrolling(tester, find.byType(HomeScreen), all);
      semantics.dispose();
    });

    testWidgets('Routines$name in sections (a program, folders, mine) meets them', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, size: size, librarySeed: bundledLibrary);
      await fillHome(tester, app);
      await app.routines.save(
          Routine(id: 'f', name: 'Arms', createdAt: DateTime(2026), folder: 'Summer'), const []);
      // An empty folder: its "Add a routine" tile and its ⋯ (P7).
      await app.routineSections.keepFolder('Winter');
      await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
          .install(StarterPrograms.starterFullBody, WeightUnit.kg);
      await openRoutines(tester);
      await expectGuidelinesWhileScrolling(tester, find.byType(RoutinesScreen), all,
          scrollable: routineList);
      semantics.dispose();
    });

    testWidgets('Programs$name, and the library from its header, meet them', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, size: size);
      await fillHome(tester, app);
      await openRoutines(tester);
      await expectGuidelinesWhileScrolling(tester, find.byType(RoutinesScreen), all,
          scrollable: routineList);
      await tester.tap(find.byKey(RoutinesScreen.exercisesKey));
      await tester.pumpAndSettle();
      await expectGuidelinesWhileScrolling(tester, find.byType(ExerciseLibraryScreen), all,
          scrollable: exerciseList);
      semantics.dispose();
    });
  }

  /// The library with something in every part: recent workouts, a star, an
  /// exercise of the lifter's own.
  Future<AppHarness> fillLibrary(WidgetTester tester,
      {Size size = phoneSize, String mode = 'dark'}) async {
    final app = await pumpApp(tester, size: size, prefs: {'settings.themeMode': mode});
    await logExercises(app, ['seed-back-squat', 'seed-leg-press', 'seed-lat-pulldown'],
        ago: const Duration(days: 2));
    await app.favorites.toggle('seed-bench-press');
    await app.library.addCustom(name: 'Landmine Press', muscleGroup: 'Shoulders', equipmentType: 'Barbell');
    await tester.pumpAndSettle();
    return app;
  }

  /// Opens `/library` in pick mode with two exercises picked.
  Future<void> openPicker(WidgetTester tester) async {
    unawaited(pickExercises(tester.element(find.byType(MainShell)), alreadyAdded: {'seed-back-squat'}));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leg Press').first);
    await tester.tap(find.text('Lat Pulldown').first);
    await tester.pumpAndSettle();
  }

  for (final (name, size, scale, mode) in [
    ('', phoneSize, 1.0, 'dark'),
    (', light', phoneSize, 1.0, 'light'),
    (' at 360 dp and text scale 1.3', const Size(360, 640), 1.3, 'dark'),
  ]) {
    testWidgets('Library in pick mode$name meets them', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      await fillLibrary(tester, size: size, mode: mode);
      await openPicker(tester);
      await expectGuidelinesWhileScrolling(tester, find.byType(ExerciseLibraryScreen), all,
          scrollable: exerciseList);
      semantics.dispose();
    });
  }

  testWidgets("a day's Move to… and a program's Share meet them (folders became programs, owner 4 Dec)",
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester, size: const Size(390, 1000));
    await savePushPullLegs(app);
    await app.routines.moveToFolder(['push', 'pull'], 'Summer');
    await openRoutines(tester);
    Future<void> check(String what) async {
      for (final g in all) {
        await expectLater(tester, meetsGuideline(g), reason: '$what: ${g.description}');
      }
    }

    final push = find.ancestor(of: find.text('Push'), matching: find.byType(Card)).first;
    await tester.tap(find.descendant(of: push, matching: find.byTooltip('More')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to…'));
    await tester.pumpAndSettle();
    await check('Move to…');
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Summer options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    await check("the program's Share");
    semantics.dispose();
  });

  testWidgets('the library\'s filtered list, its sheets and the details sheet meet them',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await fillLibrary(tester);
    await openRoutines(tester);
    await tester.tap(find.byKey(RoutinesScreen.exercisesKey));
    await tester.pumpAndSettle();

    Future<void> check(String what) async {
      for (final g in all) {
        await expectLater(tester, meetsGuideline(g), reason: '$what: ${g.description}');
      }
    }

    Future<void> dismissSheet() async {
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
    }

    await tester.tap(find.widgetWithText(FilterChip, 'All muscles'));
    await tester.pumpAndSettle();
    await check('the muscle sheet');
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Legs')));
    await tester.pumpAndSettle();
    await check('filtered, with a chip to clear');

    await tester.tap(find.textContaining('Sort:'));
    await tester.pumpAndSettle();
    await check('the sort sheet');
    await dismissSheet();

    await tester.enterText(find.byType(TextField).first, 'squat');
    await tester.pumpAndSettle();
    await check('a search, with its clear button');

    await tester.tap(find.text('Back Squat'));
    await tester.pumpAndSettle();
    await check('the details sheet');
    semantics.dispose();
  });

  testWidgets('iOS: the library in pick mode meets the iOS guidelines', (tester) async {
    const ios = [iOSTapTargetGuideline, labeledTapTargetGuideline];
    final semantics = tester.ensureSemantics();
    await fillLibrary(tester);
    await openPicker(tester);
    await expectGuidelinesWhileScrolling(tester, find.byType(ExerciseLibraryScreen), ios,
        scrollable: exerciseList);
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Settings and its Help page, with Send feedback, meet them', (tester) async {
    AppInfo.debugFeedbackUrl = Uri.parse('https://forms.gle/feedback-test');
    addTearDown(() => AppInfo.debugFeedbackUrl = null);
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    await openSettings(tester);
    for (final g in all) {
      await expectLater(tester, meetsGuideline(g), reason: g.description);
    }
    await tester.tap(find.text(SettingsGroup.help.title));
    await tester.pumpAndSettle();
    for (final g in all) {
      await expectLater(tester, meetsGuideline(g), reason: g.description);
    }
    expect(find.text('Send feedback'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('iOS Home and Routines meet the iOS guidelines', (tester) async {
    const ios = [iOSTapTargetGuideline, labeledTapTargetGuideline];
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    await fillHome(tester, app);
    await expectGuidelinesWhileScrolling(tester, find.byType(HomeScreen), ios);
    await openRoutines(tester);
    await expectGuidelinesWhileScrolling(tester, find.byType(RoutinesScreen), ios,
        scrollable: routineList);
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('iOS Settings meets the iOS tap-target and label guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    await openSettings(tester);
    await expectGuidelinesWhileScrolling(
        tester, find.byType(SettingsScreen), const [iOSTapTargetGuideline, labeledTapTargetGuideline]);
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
