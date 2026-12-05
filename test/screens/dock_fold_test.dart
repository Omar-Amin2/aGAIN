// The set dock folded to its Log row (owner, 12 Oct: "bottom log and
// difficulty could be something the user chooses to collapse"): the
// grabber at the top of the bottom panel (workout-ui) hides the effort row
// and the steppers with a drag down or a tap, brings them back with a drag
// up or a tap, the choice is remembered, and the Workout settings sheet
// has the same switch.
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

  Finder fold() => find.bySemanticsLabel(DockGrabber.foldLabel);
  Finder open() => find.bySemanticsLabel(DockGrabber.openLabel);
  Finder steppers() => find.byType(DockStepper);

  testWidgets('a tap on the grabber folds the effort row and the steppers away, Log says what it logs, '
      'another opens them again', (tester) async {
    final s = await pumpSession(tester);
    expect(steppers(), findsNWidgets(2));
    expect(find.byType(EffortRow), findsOneWidget);
    expect(find.text('Back Squat'), findsWidgets);

    await tester.tap(fold());
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();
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
    final grabber = tester.getRect(find.byKey(DockGrabber.handleKey));
    expect(grabber.width, greaterThanOrEqualTo(48));
    expect(grabber.bottom, lessThanOrEqualTo(log.top), reason: 'at the top of the panel');
    expect(grabber.top, closeTo(tester.getTopLeft(find.byType(DockSurface)).dy, 1.5), reason: 'under the glass edge');

    await tester.tap(open());
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(LogSetButton)), log, reason: 'Log keeps its place and width');
  });

  testWidgets('a drag follows the finger, and the release settles where the flick was heading', (tester) async {
    final s = await pumpSession(tester);
    final log = tester.getRect(find.byType(LogSetButton));
    final top = tester.getTopLeft(find.byType(DockSurface)).dy;

    // Partway down: the panel shrinks with the finger, Log stays put.
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(DockGrabber.handleKey)));
    await gesture.moveBy(const Offset(0, 20));
    await gesture.moveBy(const Offset(0, 12));
    await tester.pump();
    final folded = DockFold.progress.value!;
    expect(folded, inExclusiveRange(0.1, 0.5));
    expect(tester.getTopLeft(find.byType(DockSurface)).dy, closeTo(top + folded * DockFold.extent, 1),
        reason: '1:1 with the finger');
    expect(tester.getRect(find.byType(LogSetButton)), log);
    // Let go slowly, short of halfway: back open.
    await tester.pump(const Duration(seconds: 1));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(DockFold.progress.value, isNull);
    expect(s.app.settings.compactDock, isFalse);
    expect(steppers(), findsNWidgets(2));

    // A quick flick down folds it, however short.
    await tester.timedDrag(find.byKey(DockGrabber.handleKey), const Offset(0, 30), const Duration(milliseconds: 40));
    await tester.pumpAndSettle();
    expect(s.app.settings.compactDock, isTrue);
    expect(steppers(), findsNothing);
    expect(tester.getRect(find.byType(LogSetButton)), log);

    // And a flick up opens it.
    await tester.timedDrag(find.byKey(DockGrabber.handleKey), const Offset(0, -30), const Duration(milliseconds: 40));
    await tester.pumpAndSettle();
    expect(s.app.settings.compactDock, isFalse);
    expect(steppers(), findsNWidgets(2));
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

  testWidgets('360×640: folded, the dock gives back its steppers, so another set row shows', (tester) async {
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
    // The effort row waits for a log (workout-ui), so the open dock is the
    // steppers and Log: folding gives back the steppers' row.
    expect(open - folded, greaterThan(50), reason: 'open $open dp, folded $folded dp');
    expect(rowsDone(), greaterThanOrEqualTo(before + 1));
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
    // "Start 0:45 hold" shares its row with Undo and ⏱̸.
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
        for (final button in [find.byType(UndoLogButton)]) {
          final size = tester.getSize(button);
          expect(size.width >= 48 && size.height >= 48, isTrue, reason: '$button is $size');
        }
        // A RenderFlex overflow anywhere would have failed the test by now.
      });
    }
  });
}
