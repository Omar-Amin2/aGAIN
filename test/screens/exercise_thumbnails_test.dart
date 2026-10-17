// Exercise thumbnails where exercises are listed (owner feedback: "the icons
// of training look weird"): the library and picker rows, the builder's and
// the workout's cards, History's workout sheet and Trends' records show the
// exercise's own demo photo when it is on the phone and the muscle
// pictogram otherwise, never a stock icon; each is read once by a screen
// reader, with the exercise's name.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/exercise_demo.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/muscle_pictogram.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

/// The bundled start frame [thumb] shows, or null for the pictogram.
String? _frameOf(WidgetTester tester, Finder thumb) {
  final images = find.descendant(of: thumb, matching: find.byType(Image));
  if (images.evaluate().isEmpty) {
    expect(find.descendant(of: thumb, matching: find.byType(MusclePictogram)), findsOneWidget);
    return null;
  }
  final provider = tester.widget<Image>(images).image;
  final inner = provider is ResizeImage ? provider.imageProvider : provider;
  return (inner as AssetImage).assetName;
}

Finder _thumbBeside(String name) => find.descendant(
      of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first,
      matching: find.byType(ExerciseThumb),
    );

void main() {
  setUpAll(loadAppFonts);

  testWidgets('the library: a starter exercise shows its photo, another its pictogram; '
      'the row reads the name once', (tester) async {
    await pumpApp(tester, librarySeed: bundledLibrary);
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Exercises'));
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();

    await tester.enterText(find.byType(TextField).first, 'back squat');
    await tester.pumpAndSettle();
    final squat = _thumbBeside('Back Squat');
    expect(_frameOf(tester, squat), 'assets/demos/Barbell_Squat_0.webp');
    final rows = find.bySemanticsLabel(RegExp('Back Squat'));
    expect(rows, findsOneWidget, reason: 'one node for the row');
    final label = tester.getSemantics(rows).label;
    expect(RegExp('Back Squat').allMatches(label), hasLength(1), reason: label);

    await tester.enterText(find.byType(TextField).first, 'barbell shrug');
    await tester.pumpAndSettle();
    expect(_frameOf(tester, _thumbBeside('Barbell Shrug')), isNull,
        reason: 'not on the phone: the pictogram, at once');
    expect(find.byIcon(Icons.directions_run_rounded), findsNothing);
    expect(find.byIcon(Icons.self_improvement_rounded), findsNothing);
    semantics.dispose();
  });

  testWidgets('the builder\'s card: the photo, a 48 dp "Details for" button that opens the demo',
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    await app.routines.save(testRoutine, testRoutineItems);
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    final thumb = find.byType(ExerciseThumb).first;
    expect(_frameOf(tester, thumb), 'assets/demos/Barbell_Squat_0.webp');
    expect(tester.getSize(thumb), const Size.square(48));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Details for Back Squat'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Details for Back Squat'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseDemo), findsOneWidget, reason: 'the details sheet, demo first');
    semantics.dispose();
  });

  testWidgets('the workout\'s card shows the photo under its "Details for" button', (tester) async {
    await pumpSession(tester, librarySeed: bundledLibrary);
    expect(_frameOf(tester, find.byType(ExerciseThumb).first), 'assets/demos/Barbell_Squat_0.webp');
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Details for Back Squat'), findsOneWidget,
        reason: 'one node: the button names the exercise');
    semantics.dispose();
  });

  testWidgets('History\'s workout sheet puts each exercise\'s thumbnail by its name', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    final WorkoutSession past =
        await logExercises(app, ['seed-back-squat', 'seed-bicep-curl'], ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    showSessionDetail(tester.element(find.byType(MainShell)), past).ignore();
    await tester.pumpAndSettle();
    final sheet = find.byType(GlassSheet);
    final thumbs = find.descendant(of: sheet, matching: find.byType(ExerciseThumb));
    expect(thumbs, findsNWidgets(2));
    expect(tester.getSize(thumbs.first), const Size.square(32));
    expect(_frameOf(tester, thumbs.first), 'assets/demos/Barbell_Squat_0.webp');
    expect(_frameOf(tester, thumbs.last), 'assets/demos/Dumbbell_Bicep_Curl_0.webp');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Trends\' records lead with the exercise\'s thumbnail', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    await logExercises(app, ['seed-back-squat', 'seed-bench-press'], ago: const Duration(days: 1));
    MainShell.openProgress(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        ProgressSegment.trends);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    // The record's row, the one tapped: the lift picker above it reads
    // "Back Squat" too, and every tab's body sits in a Row (F281).
    final records = find.ancestor(of: find.text('Back Squat'), matching: find.byType(InkWell)).first;
    final thumb = find.descendant(of: records, matching: find.byType(ExerciseThumb));
    expect(thumb, findsOneWidget);
    expect(_frameOf(tester, thumb), 'assets/demos/Barbell_Squat_0.webp');
    expect(find.byIcon(Icons.emoji_events_rounded), findsNothing, reason: 'the thumbnails lead now');
    expect(tester.takeException(), isNull);
  });
}
