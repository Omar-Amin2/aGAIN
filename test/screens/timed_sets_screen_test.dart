// p8b on screen (logging.md §14.2, hevy-reference §2.3–2.4, §2.19): the set
// table's columns and the dock by tracking, the hold timer, the keypad and
// an exercise's own unit.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session/set_keypad.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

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

  RoutineExercise item(String id, int order,
          {int sets = 2, int reps = 0, int? seconds, double? metres, double kg = 0}) =>
      RoutineExercise(
          id: 'item-$id', routineId: 'routine-legs', exerciseId: id, targetSets: sets, targetReps: reps,
          targetWeight: kg, orderInRoutine: order, restSeconds: 60,
          targetDurationSeconds: seconds, targetDistanceM: metres);

  Finder key(String label) => find.descendant(of: find.byType(SetKeypad), matching: find.text(label));

  testWidgets('a hold: TIME column, Start 0:45 hold, the time counting on its row, Done logs it',
      (tester) async {
    final haptics = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final s = await pumpSession(tester, items: [item('my-plank', 0, seconds: 45)], seed: ownExercises);
    expect(find.text('TIME'), findsOneWidget);
    expect(find.text('REPS'), findsNothing, reason: 'a hold has no reps');
    expect(find.text('Start 0:45 hold'), findsOneWidget);
    expect(find.byTooltip('Log without timer'), findsOneWidget);
    expect(find.text('Add weight'), findsOneWidget, reason: 'a hold may carry weight, folded at first');

    await tester.tap(find.text('Start 0:45 hold'));
    await tester.pump();
    expect(find.text('Done · 0:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 46));
    expect(haptics, contains('HapticFeedbackType.heavyImpact'), reason: 'at the target');
    expect(find.text('0:46 / 0:45', findRichText: true), findsWidgets, reason: 'on its row and in the dock');
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.textContaining('Done · '));
    await tester.pump();
    final stored = await s.app.sessions.getAllSets();
    expect((stored.single.actualReps, stored.single.durationSeconds), (0, 50));
    expect(s.rest.isRunning, isTrue, reason: 'Done starts the rest, as a logged set does');
    s.rest.skip();
  });

  testWidgets("the row's ✓ while its hold runs logs the time held, as Done does (F26)", (tester) async {
    final s = await pumpSession(tester, items: [item('my-plank', 0, seconds: 45)], seed: ownExercises);
    final plank = s.controller.exercises.single;
    await tester.tap(find.text('Start 0:45 hold'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 65));
    await tester.tap(find.bySemanticsLabel('Mark set 1 done').first);
    await tester.pump();
    final stored = await s.app.sessions.getAllSets();
    expect(stored.single.durationSeconds, 65, reason: 'not the 0:45 target');
    expect(s.controller.holds.isRunning(plank, (setNumber: 1, side: null)), isFalse);
    expect(s.rest.isRunning, isTrue);
    s.rest.skip();
  });

  testWidgets("Log without timer logs the row's time; a hold's time is typed on the keypad", (tester) async {
    final s = await pumpSession(tester, items: [item('my-plank', 0, seconds: 45)], seed: ownExercises);
    await tester.tap(find.bySemanticsLabel('Time'));
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsOneWidget);
    for (final k in ['1', '3', '0']) {
      await tester.tap(key(k));
    }
    await tester.pump();
    expect(key('1:30▏'), findsOneWidget, reason: 'digits fill the clock from the right');
    await tester.tap(find.bySemanticsLabel('Hide keypad'));
    await tester.pumpAndSettle();
    expect(find.text('Start 1:30 hold'), findsOneWidget);
    await tester.tap(find.byTooltip('Log without timer'));
    await tester.pump();
    expect((await s.app.sessions.getAllSets()).single.durationSeconds, 90);
    s.rest.skip();
  });

  testWidgets('a run: KM and TIME with the pace under it; the dock steps the distance', (tester) async {
    final s = await pumpSession(tester,
        items: [item('my-run', 0, sets: 1, seconds: 1500, metres: 5000)], seed: ownExercises);
    expect(find.text('KM'), findsOneWidget);
    expect(find.text('TIME'), findsOneWidget);
    expect(find.text('5:00 /km'), findsWidgets, reason: 'the pace, in the table and the dock');
    await tester.tap(find.bySemanticsLabel('Increase Distance (km)'));
    await tester.pump();
    expect(s.controller.draftOf(s.controller.exercises.single).metres, closeTo(5100, 1e-6));
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final set = (await s.app.sessions.getAllSets()).single;
    expect((set.actualReps, set.actualWeight, set.durationSeconds), (0, 0.0, 1500));
    expect(set.distanceM, closeTo(5100, 1e-6));
    s.rest.skip();
  });

  testWidgets('a bodyweight exercise: REPS alone until "Add weight" opens +KG', (tester) async {
    final s = await pumpSession(tester, items: [item('my-dip', 0, reps: 10)], seed: ownExercises);
    expect(find.text('REPS'), findsOneWidget);
    expect(find.text('+KG'), findsNothing);
    await tester.tap(find.text('Add weight'));
    await tester.pump();
    expect(find.text('+KG'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Increase Added (kg)'));
    await tester.pump();
    expect(find.text('+2.5'), findsWidgets, reason: 'the dock and the row');
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final set = (await s.app.sessions.getAllSets()).single;
    expect((set.actualReps, set.actualWeight), (10, 2.5));
    s.rest.skip();
  });

  testWidgets('the keypad fits a 360 dp phone at text scale 2, every key a 48 dp target', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSession(tester, size: const Size(360, 740));
    await tester.tap(find.bySemanticsLabel('Weight'));
    await tester.pumpAndSettle();
    expect(find.byType(SetKeypad), findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final label in ['1', '0', 'Next', 'Delete', 'Minus 2.5 kg', 'Hide keypad']) {
      final size = tester.getSize(find.bySemanticsLabel(label).last);
      expect(size.width, greaterThanOrEqualTo(48), reason: '$label is $size');
      expect(size.height, greaterThanOrEqualTo(48), reason: '$label is $size');
    }
    expect(find.descendant(of: find.byType(SetKeypad), matching: find.text('20 + 2×25 + 2×15')), findsOneWidget,
        reason: "a barbell's plates above the keys (100 kg)");
  });

  testWidgets("the KG header and the ⋮ menu switch an exercise's own unit", (tester) async {
    final s = await pumpSession(tester); // Back Squat 3 × 5 at 100 kg
    await tester.tap(find.text('KG'));
    await tester.pumpAndSettle();
    expect(s.app.library.find('seed-back-squat')!.unitOverride, WeightUnit.lb);
    expect(find.text('LB'), findsOneWidget);
    expect(find.text('220.5'), findsWidgets, reason: '100 kg in pounds');
    expect(s.controller.exercises.single.draftWeight, 100, reason: 'stored in kg, unchanged');
    // A stray tap on the small header is said, with Undo (F34).
    expect(find.text('Back Squat now in lb'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(s.app.library.find('seed-back-squat')!.unitOverride, isNull, reason: "Undo: Settings' unit again");
    expect(find.text('KG'), findsOneWidget);
    await tester.tap(find.text('KG'));
    await tester.pumpAndSettle();
    expect(find.text('LB'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.text('LB'))).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Options for Back Squat').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use kg for this exercise'));
    await tester.pumpAndSettle();
    expect(s.app.library.find('seed-back-squat')!.unitOverride, isNull, reason: "back to Settings' unit");
    expect(find.text('KG'), findsOneWidget);
    expect(find.text('Back Squat now in kg'), findsNothing, reason: 'the menu, a choice made on purpose, has no Undo');
  });

  testWidgets('the dock has no dotted underline under its values (owner, 12 Oct)', (tester) async {
    await pumpSession(tester);
    final values = tester.widgetList<Text>(find.descendant(of: find.byType(DockStepper), matching: find.byType(Text)));
    expect(values.where((t) => t.style?.decoration == TextDecoration.underline), isEmpty);
  });

  testWidgets('the dock keeps one height for a lift, a hold and a running hold (§7.6)', (tester) async {
    final s = await pumpSession(tester,
        items: [...testRoutineItems, item('my-plank', 1, seconds: 45)], seed: ownExercises);
    final c = s.controller;
    double dock() => tester.getSize(find.byType(SetDock)).height;
    final lift = dock();
    c.focusRow(c.exercises.last, (setNumber: 1, side: null));
    await tester.pump();
    expect(find.text('Start 0:45 hold'), findsOneWidget);
    expect(dock(), lift, reason: 'a hold');
    await tester.tap(find.text('Start 0:45 hold'));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Done · 0:03'), findsOneWidget, reason: 'the time held, on the button too');
    expect(dock(), lift, reason: 'a running hold');
    c.cancelHold(c.exercises.last);
    await tester.pump();
  });
}
