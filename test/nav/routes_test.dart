// The named routes (`lib/app_routes.dart`): what each one opens, the
// arguments it reads through `ModalRoute`, what it returns, and where an
// unknown name lands. The workout screen isn't named: it gets its
// controller through `adaptiveFullscreenRoute`.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/body_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';

import '../support/harness.dart';

NavigatorState navigator(WidgetTester tester) => Navigator.of(tester.element(find.byType(MainShell)));

/// The route [screen] is shown in.
ModalRoute<Object?> routeOf(WidgetTester tester, Finder screen) => ModalRoute.of(tester.element(screen))!;

void main() {
  testWidgets("the app starts on '/', the tabs, with nothing to go back to", (tester) async {
    await pumpApp(tester);
    expect(find.byType(MainShell), findsOneWidget);
    expect(routeOf(tester, find.byType(MainShell)).settings.name, AppRoutes.home);
    expect(navigator(tester).canPop(), isFalse);
  });

  testWidgets("'/settings' opens Settings", (tester) async {
    await pumpApp(tester);
    unawaited(navigator(tester).pushNamed(AppRoutes.settings));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets("'/progress-photos' opens Progress photos", (tester) async {
    await pumpApp(tester);
    unawaited(navigator(tester).pushNamed(AppRoutes.progressPhotos));
    await tester.pumpAndSettle();
    expect(find.byType(ProgressPhotosScreen), findsOneWidget);
    expect(routeOf(tester, find.byType(ProgressPhotosScreen)).settings.name, '/progress-photos');
  });

  testWidgets("'/body' opens Measures, on body weight or on the kind it is given", (tester) async {
    await pumpApp(tester);
    final nav = navigator(tester);
    unawaited(nav.pushNamed(AppRoutes.body));
    await tester.pumpAndSettle();
    expect(find.byType(BodyScreen), findsOneWidget);
    expect(routeOf(tester, find.byType(BodyScreen)).settings.name, '/body');
    expect(tester.widget<BodyScreen>(find.byType(BodyScreen)).initialKind, MeasurementKind.weight);
    nav.pop();
    await tester.pumpAndSettle();

    unawaited(openBodyScreen(tester.element(find.byType(MainShell)), kind: MeasurementKind.waist));
    await tester.pumpAndSettle();
    expect(routeOf(tester, find.byType(BodyScreen)).settings.arguments, {'kind': MeasurementKind.waist});
    expect(tester.widget<BodyScreen>(find.byType(BodyScreen)).initialKind, MeasurementKind.waist);
  });

  testWidgets("'/exercise' opens an exercise's detail on the tab it is given", (tester) async {
    await pumpApp(tester);
    final nav = navigator(tester);
    unawaited(nav.pushNamed(AppRoutes.exerciseDetail, arguments: {'exerciseId': 'seed-back-squat'}));
    await tester.pumpAndSettle();
    final screen = find.byType(ExerciseDetailScreen);
    expect(routeOf(tester, screen).settings.name, '/exercise');
    expect(tester.widget<ExerciseDetailScreen>(screen).initialTab, ExerciseDetailTab.summary);
    nav.pop();
    await tester.pumpAndSettle();

    unawaited(openExerciseDetail(tester.element(find.byType(MainShell)),
        const Exercise(id: 'seed-back-squat', name: 'Back Squat', muscleGroup: 'Legs', equipmentType: 'Barbell'),
        tab: ExerciseDetailTab.howTo));
    await tester.pumpAndSettle();
    expect(routeOf(tester, screen).settings.arguments,
        {'exerciseId': 'seed-back-squat', 'tab': ExerciseDetailTab.howTo});
    expect(find.text('Notes'), findsOneWidget);
  });

  group("'/routine-builder'", () {
    testWidgets("with {'routine': r} edits r", (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(testRoutine, testRoutineItems);
      unawaited(navigator(tester)
          .pushNamed(AppRoutes.routineBuilder, arguments: {'routine': testRoutine}));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Edit routine'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Legs'), findsOneWidget);
      expect(find.text('Back Squat'), findsWidgets);
    });

    testWidgets('with no arguments starts a new routine', (tester) async {
      await pumpApp(tester);
      unawaited(navigator(tester).pushNamed(AppRoutes.routineBuilder));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'New routine'), findsOneWidget);
    });

    testWidgets('openRoutineBuilder goes through it, reading the routine with ModalRoute',
        (tester) async {
      final app = await pumpApp(tester);
      await app.routines.save(testRoutine, testRoutineItems);
      unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: testRoutine));
      await tester.pumpAndSettle();
      final route = routeOf(tester, find.byType(RoutineBuilderScreen));
      expect(route.settings.name, AppRoutes.routineBuilder);
      expect(route.settings.arguments, {'routine': testRoutine});
      expect(find.widgetWithText(AppBar, 'Edit routine'), findsOneWidget);
    });
  });

  group("'/library'", () {
    testWidgets('in pick mode returns the exercises picked, as a List<Exercise>', (tester) async {
      await pumpApp(tester);
      final picked =
          pickExercises(tester.element(find.byType(MainShell)), alreadyAdded: {'seed-back-squat'});
      await tester.pumpAndSettle();
      final route = routeOf(tester, find.byType(ExerciseLibraryScreen));
      expect(route.settings.name, AppRoutes.library);
      expect(find.widgetWithText(AppBar, 'Add exercises'), findsOneWidget);

      // Already in the routine: shown, but not pickable.
      await tester.enterText(find.byType(TextField).first, 'squat');
      await tester.pumpAndSettle();
      expect(find.text('Added'), findsOneWidget);
      await tester.tap(find.text('Back Squat'));
      await tester.pumpAndSettle();
      expect(find.text('Select exercises'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'leg press');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leg Press'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 1 exercise'));
      await tester.pumpAndSettle();

      final result = await picked;
      expect(result, isA<List<Exercise>>());
      expect(result!.map((e) => e.id), ['seed-leg-press']);
      expect(find.byType(ExerciseLibraryScreen), findsNothing);
    });

    testWidgets('backing out returns null', (tester) async {
      await pumpApp(tester);
      final picked = pickExercises(tester.element(find.byType(MainShell)));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await picked, isNull);
    });

    // Backing out drops picks nothing else brings back: it asks first.
    group('back with exercises picked asks', () {
      Future<Future<List<Exercise>?>> pickTwo(WidgetTester tester) async {
        final picked = pickExercises(tester.element(find.byType(MainShell)));
        await tester.pumpAndSettle();
        for (final (query, name) in [('leg press', 'Leg Press'), ('squat', 'Back Squat')]) {
          await tester.enterText(find.byType(TextField).first, query);
          await tester.pumpAndSettle();
          await tester.tap(find.text(name));
          await tester.pumpAndSettle();
        }
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Add 2 exercises?'), findsOneWidget);
        return picked;
      }

      testWidgets('Keep picking stays, the picks kept', (tester) async {
        await pumpApp(tester);
        final picked = await pickTwo(tester);
        await tester.tap(find.text('Keep picking'));
        await tester.pumpAndSettle();
        expect(find.byType(ExerciseLibraryScreen), findsOneWidget);
        await tester.tap(find.text('Add 2 exercises'));
        await tester.pumpAndSettle();
        expect((await picked)!.map((e) => e.id), ['seed-leg-press', 'seed-back-squat']);
      });

      testWidgets('Discard picks returns null', (tester) async {
        await pumpApp(tester);
        final picked = await pickTwo(tester);
        await tester.tap(find.text('Discard picks'));
        await tester.pumpAndSettle();
        expect(await picked, isNull);
        expect(find.byType(ExerciseLibraryScreen), findsNothing);
      });

      testWidgets('Add returns them, in the order picked', (tester) async {
        await pumpApp(tester);
        final picked = await pickTwo(tester);
        await tester.tap(find.widgetWithText(TextButton, 'Add 2 exercises'));
        await tester.pumpAndSettle();
        expect((await picked)!.map((e) => e.id), ['seed-leg-press', 'seed-back-squat']);
      });
    });

    testWidgets('picking one (Replace), back just goes', (tester) async {
      await pumpApp(tester);
      final picked = pickExercises(tester.element(find.byType(MainShell)), single: true);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'leg press');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leg Press'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await picked, isNull);
    });

    testWidgets('without arguments it browses', (tester) async {
      await pumpApp(tester);
      unawaited(navigator(tester).pushNamed(AppRoutes.library));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Exercises'), findsOneWidget);
      expect(find.text('Select exercises'), findsNothing);
    });
  });

  group('an unknown route lands on /', () {
    testWidgets('pushed from the tabs: back on the same tabs, not a second copy', (tester) async {
      await pumpApp(tester);
      unawaited(navigator(tester).pushNamed('/no-such-screen'));
      await tester.pumpAndSettle();
      expect(find.byType(MainShell), findsOneWidget);
      expect(navigator(tester).canPop(), isFalse);
    });

    testWidgets('pushed from a screen above them: that screen closes too', (tester) async {
      await pumpApp(tester);
      unawaited(navigator(tester).pushNamed(AppRoutes.settings));
      await tester.pumpAndSettle();
      unawaited(Navigator.of(tester.element(find.byType(SettingsScreen))).pushNamed('/typo'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byType(MainShell), findsOneWidget);
      expect(navigator(tester).canPop(), isFalse);
    });

    testWidgets('as the only route (a link at launch), it is Home itself', (tester) async {
      await pumpApp(tester);
      unawaited(navigator(tester).pushNamedAndRemoveUntil('/from-a-link', (_) => false));
      await tester.pumpAndSettle();
      expect(find.byType(MainShell), findsOneWidget);
      expect(routeOf(tester, find.byType(MainShell)).settings.name, '/from-a-link');
      expect(navigator(tester).canPop(), isFalse);
    });
  });

  group('the workout screen keeps constructor injection', () {
    testWidgets('a full-screen MaterialPageRoute on Android', (tester) async {
      await pumpSession(tester);
      final route = routeOf(tester, find.byType(ActiveSessionScreen));
      expect(route, isA<MaterialPageRoute<void>>());
      expect((route as PageRoute).fullscreenDialog, isTrue);
      expect(route.settings.name, isNull, reason: 'not a named route');
    });

    testWidgets('a full-screen CupertinoPageRoute on iOS', (tester) async {
      await pumpSession(tester);
      final route = routeOf(tester, find.byType(ActiveSessionScreen));
      expect(route, isA<CupertinoPageRoute<void>>());
      expect((route as PageRoute).fullscreenDialog, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
