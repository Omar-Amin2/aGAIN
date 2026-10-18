import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

/// An exercise's own unit set in the routine builder (`unit_override`, the
/// workout's KG header and ⋮ row): set before the workout, which shows and
/// logs it in that unit; the targets stay stored in kg.
void main() {
  setUpAll(loadAppFonts);

  const routineId = 'routine-push';
  const bench = 'Barbell Bench Press';
  const benchId = 'seed-bench-press';

  const benchItem = RoutineExercise(
    id: 'item-bench',
    routineId: routineId,
    exerciseId: benchId,
    targetSets: 3,
    targetReps: 8,
    targetWeight: 60,
    orderInRoutine: 0,
  );

  Future<AppHarness> open(WidgetTester tester) async {
    final app = await pumpApp(tester,
        prefs: {RestStore.permissionAskedKey: true}, size: const Size(390, 1600));
    await app.routines.save(Routine(id: routineId, name: 'Push', createdAt: DateTime(2026)), [benchItem]);
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    return app;
  }

  Future<void> openMenu(WidgetTester tester) async {
    final options = find.descendant(of: builderCard(bench), matching: find.byTooltip('Options for $bench'));
    await tester.ensureVisible(options);
    await tester.pumpAndSettle();
    await tester.tap(options);
    await tester.pumpAndSettle();
  }

  String? weightOf(WidgetTester tester) =>
      tester.getSemantics(inCard(bench, 'Set 1 weight')).getSemanticsData().value;

  testWidgets('the ⋮ row puts the exercise in lb: the target reads converted, typed pounds are '
      'stored in kg, and the workout shows and logs it in lb', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await open(tester);
    expect(weightOf(tester), '60 kilograms');

    await openMenu(tester);
    await tester.tap(find.text('Use lb for this exercise'));
    await tester.pumpAndSettle();
    expect(app.library.find(benchId)!.unitOverride, WeightUnit.lb, reason: "the workout's own setting");
    expect(find.descendant(of: builderCard(bench), matching: find.text('LB')), findsOneWidget);
    expect(weightOf(tester), '132.3 pounds', reason: '60 kg, not 60 lb');
    await openMenu(tester);
    expect(find.text('Use kg for this exercise'), findsOneWidget, reason: 'the row says what it would do now');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await setWeight(tester, bench, '135');
    expect(weightOf(tester), '135 pounds');
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    final saved = (await app.db.db.query('routine_exercises', where: 'id = ?', whereArgs: ['item-bench'])).single;
    expect(saved['target_weight'] as double, closeTo(WeightUnit.lb.toKg(135), 1e-9));

    // The workout plans and logs it in pounds.
    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('Weight')).getSemanticsData().value, '135 pounds');
    await tester.tap(find.text('Log set 1'));
    await tester.pumpAndSettle();
    final logged = (await app.db.db.query('set_entries')).single;
    expect(logged['actual_weight'] as double, closeTo(WeightUnit.lb.toKg(135), 1e-6));
    semantics.dispose();
  });

  testWidgets("the KG header's ⇄ switches it too, with Undo; back to Settings' unit clears it",
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await open(tester);
    await tester.tap(find.descendant(of: builderCard(bench), matching: find.text('KG')));
    await tester.pumpAndSettle();
    expect(app.library.find(benchId)!.unitOverride, WeightUnit.lb);
    expect(find.text('$bench now in lb'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.library.find(benchId)!.unitOverride, isNull);
    expect(weightOf(tester), '60 kilograms');

    await tester.tap(find.descendant(of: builderCard(bench), matching: find.text('KG')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: builderCard(bench), matching: find.text('LB')));
    await tester.pumpAndSettle();
    expect(app.library.find(benchId)!.unitOverride, isNull, reason: 'kg is Settings\' unit: no override');
    expect(weightOf(tester), '60 kilograms', reason: 'the stored kg never moved');
    semantics.dispose();
  });
}
