// The set dock folded to its Log row (owner, 12 Oct: "bottom log and
// difficulty could be something the user chooses to collapse"): the ⌄ at
// the end of the Log row hides the effort row and the steppers, ⌃ brings
// them back, the choice is remembered, and the Workout settings sheet has
// the same switch.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/session/effort_row.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session/workout_settings_sheet.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

  Finder fold() => find.bySemanticsLabel(DockFoldButton.foldLabel);
  Finder open() => find.bySemanticsLabel(DockFoldButton.openLabel);
  Finder steppers() => find.byType(DockStepper);

  testWidgets('⌄ folds the effort row and the steppers away, Log says what it logs, ⌃ opens them again',
      (tester) async {
    final s = await pumpSession(tester);
    expect(steppers(), findsNWidgets(2));
    expect(find.byType(EffortRow), findsOneWidget);
    expect(find.text('Back Squat'), findsWidgets);

    await tester.tap(fold());
    await tester.pump();
    expect(steppers(), findsNothing);
    expect(find.byType(EffortRow), findsNothing);
    expect(find.text('Log set 1'), findsOneWidget);
    expect(find.text('100 kg × 5 · Back Squat'), findsOneWidget, reason: 'the values the steppers showed');
    expect(open(), findsOneWidget);
    expect(s.app.settings.compactDock, isTrue);
    expect((await SharedPreferences.getInstance()).getBool(SettingsController.compactDockKey), isTrue);

    // Folded, Log still logs, and the next set's values follow.
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect([for (final e in s.controller.exercises.single.sets) (e.setNumber, e.actualReps, e.actualWeight)],
        [(1, 5, 100.0)]);
    expect(find.text('Log set 2'), findsOneWidget);
    expect(find.text('100 kg × 5 · Back Squat'), findsOneWidget);
    expect(find.bySemanticsLabel('Undo set 1'), findsOneWidget, reason: 'Undo stays in the Log row');

    await tester.tap(open());
    await tester.pump();
    expect(steppers(), findsNWidgets(2));
    expect(find.byType(EffortRow), findsOneWidget);
    expect(fold(), findsOneWidget);
    expect(find.text('100 kg × 5 · Back Squat'), findsNothing, reason: 'the steppers show the values again');
    expect(s.app.settings.compactDock, isFalse);
    s.rest.skip();
  });

  testWidgets('the fold is remembered for the next workout, and Log keeps its place either way',
      (tester) async {
    await pumpSession(tester, prefs: {SettingsController.compactDockKey: true});
    expect(steppers(), findsNothing);
    expect(open(), findsOneWidget);
    final log = tester.getRect(find.byType(LogSetButton));
    final fold = tester.getRect(find.byType(DockFoldButton));
    expect(fold.width, greaterThanOrEqualTo(48));
    expect(fold.height, greaterThanOrEqualTo(48));
    expect(fold.left, greaterThan(log.right), reason: 'at the end of the Log row');
    expect(fold.center.dy, closeTo(log.center.dy, 0.5));

    await tester.tap(open());
    await tester.pump();
    expect(tester.getRect(find.byType(DockFoldButton)).left, fold.left, reason: 'the same place open');
    expect(tester.getSize(find.byType(LogSetButton)).width, log.width, reason: 'Log keeps its width');
  });

  testWidgets('Workout settings switches it too', (tester) async {
    final s = await pumpSession(tester);
    showWorkoutSettings(tester.element(find.byType(SetDock)), s.controller).ignore();
    await tester.pumpAndSettle();
    expect(find.text(compactDockTitle), findsOneWidget);
    expect(find.text(compactDockDetail), findsOneWidget);
    // Under "This screen", at the sheet's end.
    await tester.ensureVisible(find.text(compactDockTitle));
    await tester.pumpAndSettle();
    await tester.tap(find.text(compactDockTitle));
    await tester.pumpAndSettle();
    expect(s.app.settings.compactDock, isTrue);
    expect(steppers(), findsNothing);
    await tester.tap(find.text(compactDockTitle));
    await tester.pumpAndSettle();
    expect(s.app.settings.compactDock, isFalse);
    expect(steppers(), findsNWidgets(2));
  });

  testWidgets('360×640: folded, the dock gives back over 100 dp, so three more set rows show', (tester) async {
    final s = await pumpSession(tester, size: const Size(360, 640), items: [
      testRoutineItems.single.copyWith(targetSets: 10),
    ]);
    final open = tester.getSize(find.byType(DockSurface)).height;
    int rowsDone() => find.bySemanticsLabel(RegExp(r'^Mark set \d+ done$')).evaluate().where((e) {
          final box = e.renderObject! as RenderBox;
          return box.localToGlobal(Offset.zero).dy + box.size.height <= tester.getTopLeft(find.byType(DockSurface)).dy;
        }).length;
    final before = rowsDone();

    await s.app.settings.setCompactDock(true);
    await tester.pump();
    final folded = tester.getSize(find.byType(DockSurface)).height;
    expect(open - folded, greaterThan(100), reason: 'open $open dp, folded $folded dp');
    expect(rowsDone(), greaterThanOrEqualTo(before + 2));
  });

  group('every tracking folds', () {
    Future<void> ownExercises(Database db) async {
      for (final (id, name, equipment, tracking) in const [
        ('my-plank', 'Plank', 'Bodyweight', 'duration'),
        ('my-run', 'Treadmill Run', 'Machine', 'cardio'),
        ('my-dip', 'Dip', 'Bodyweight', 'bodyweight'),
      ]) {
        await db.insert('exercises', {
          'id': id, 'name': name, 'muscle_group': 'Core', 'equipment_type': equipment,
          'is_custom': 1, 'tracking': tracking,
        });
      }
    }

    RoutineExercise item(String id, {int reps = 0, int? seconds, double? metres}) => RoutineExercise(
        id: 'item-$id', routineId: 'routine-legs', exerciseId: id, targetSets: 2, targetReps: reps,
        targetWeight: 0, orderInRoutine: 0, restSeconds: 60,
        targetDurationSeconds: seconds, targetDistanceM: metres);

    // The largest text each Log label stays whole at on a 360 dp phone:
    // the app's own clamp (2.0) for "Log set 1"; 1.3 for a hold, whose
    // "Start 0:45 hold" shares its row with Undo, ⏱̸ and the fold (at 2.0
    // it was cut before the fold too).
    for (final (what, items, log, summary, scale) in [
      ('a hold', [item('my-plank', seconds: 45)], 'Start 0:45 hold', 'Plank', 1.3),
      ('a run', [item('my-run', seconds: 1500, metres: 5000)], 'Log set 1', '5 km · 25:00 · Treadmill Run', 2.0),
      ('bodyweight reps', [item('my-dip', reps: 10)], 'Log set 1', '10 reps · Dip', 2.0),
    ]) {
      testWidgets('$what, folded and open, at text scale $scale on a 360 dp phone', (tester) async {
        final app = await pumpApp(tester,
            size: const Size(360, 640), prefs: {SettingsController.compactDockKey: true}, seed: ownExercises);
        await app.routines.save(testRoutine, items);
        final c = await ActiveSessionController.start(
            repo: app.sessions, routine: testRoutine, items: items, library: app.library.byId);
        Navigator.of(tester.element(find.byType(Scaffold).first))
            .push(MaterialPageRoute<void>(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: ActiveSessionScreen(controller: c),
              ),
            ))
            .ignore();
        await tester.pumpAndSettle();
        expect(steppers(), findsNothing);
        expect(find.text(log), findsOneWidget);
        expect(find.descendant(of: find.byType(LogSetButton), matching: find.text(summary)), findsOneWidget);
        expect(tester.renderObject<RenderParagraph>(find.text(log)).didExceedMaxLines, isFalse,
            reason: '"$log" is whole, folded');

        await tester.tap(open());
        await tester.pumpAndSettle();
        expect(steppers(), findsWidgets);
        expect(tester.renderObject<RenderParagraph>(find.text(log)).didExceedMaxLines, isFalse,
            reason: '"$log" is whole, open');
        for (final button in [find.byType(DockFoldButton), find.byType(UndoLogButton)]) {
          final size = tester.getSize(button);
          expect(size.width >= 48 && size.height >= 48, isTrue, reason: '$button is $size');
        }
        // A RenderFlex overflow anywhere would have failed the test by now.
      });
    }
  });
}
