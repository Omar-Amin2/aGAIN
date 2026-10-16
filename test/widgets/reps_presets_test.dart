// The routine editor's reps presets (owner, 12 Oct): a reps cell opens the
// common counts, ranges and schemes, "Different reps each set" and "Type a
// number"; a Beginner gets the counts and fixed schemes, and where the rest
// is.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/rep_presets.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/widgets/routine_builder/reps_presets_sheet.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);

  const routineId = 'routine-push';
  const bench = 'Barbell Bench Press';

  const benchItem = RoutineExercise(
    id: 'item-bench',
    routineId: routineId,
    exerciseId: 'seed-bench-press',
    targetSets: 3,
    targetReps: 8,
    targetWeight: 60,
    orderInRoutine: 0,
  );

  Future<AppHarness> open(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
    final app = await pumpApp(tester, prefs: prefs, size: const Size(390, 1600));
    await app.routines.save(Routine(id: routineId, name: 'Push', createdAt: DateTime(2026)), [benchItem]);
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    return app;
  }

  Future<Map<String, Object?>> saved(WidgetTester tester, AppHarness app) async {
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
    return (await app.db.db.query('routine_exercises', where: 'id = ?', whereArgs: ['item-bench'])).single;
  }

  Future<void> choose(WidgetTester tester, String option) async {
    await tapInCard(tester, bench, 'Set 1 reps');
    expect(find.byType(RepsPresetSheet), findsOneWidget);
    final target = find.descendant(of: find.byType(RepsPresetSheet), matching: find.text(option));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('the sheet has every common count, range and scheme, set by set and a typed number', (tester) async {
    await open(tester);
    await tapInCard(tester, bench, 'Set 1 reps');
    Finder inSheet(String text) => find.descendant(of: find.byType(RepsPresetSheet), matching: find.text(text));
    for (final n in repCounts) {
      expect(inSheet('$n'), findsOneWidget, reason: '$n reps');
    }
    for (final (from, to) in repRanges) {
      expect(inSheet('$from–$to'), findsOneWidget);
    }
    for (final s in repSchemes) {
      expect(inSheet(s.label), findsOneWidget);
    }
    expect(inSheet('Different reps each set'), findsOneWidget);
    expect(inSheet('Type a number'), findsOneWidget);
  });

  testWidgets('a count is every working set\'s; a range chip makes a range', (tester) async {
    final app = await open(tester);
    await choose(tester, '10');
    expect(find.descendant(of: builderCard(bench), matching: find.text('10')), findsNWidgets(3));
    await choose(tester, '8–12');
    final row = await saved(tester, app);
    expect((row['target_sets'], row['target_reps'], row['target_reps_max']), (3, 8, 12));
  });

  testWidgets('5 × 5 sets the sets too', (tester) async {
    final app = await open(tester);
    await choose(tester, '5 × 5');
    final row = await saved(tester, app);
    expect((row['target_sets'], row['target_reps'], row['target_reps_max']), (5, 5, null));
  });

  testWidgets('the pyramid and "Different reps each set" plan each set', (tester) async {
    final app = await open(tester);
    await choose(tester, '12 · 10 · 8');
    var row = await saved(tester, app);
    expect(row['target_sets'], 3);
    expect([for (final s in jsonDecode(row['set_plan']! as String) as List) (s as Map)['reps']], [12, 10, 8]);

    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: app.routines.find(routineId)));
    await tester.pumpAndSettle();
    expect(find.descendant(of: builderCard(bench), matching: find.text('12')), findsOneWidget);
  });

  testWidgets('"Different reps each set" starts a plan from the target', (tester) async {
    final app = await open(tester);
    await choose(tester, 'Different reps each set');
    final row = await saved(tester, app);
    expect([for (final s in jsonDecode(row['set_plan']! as String) as List) (s as Map)['reps']], [8, 8, 8]);
  });

  testWidgets('a Beginner gets the counts and the fixed schemes, and where the rest is', (tester) async {
    final app = await open(tester, prefs: {'training.level': 'beginner'});
    await tapInCard(tester, bench, 'Set 1 reps');
    Finder inSheet(String text) => find.descendant(of: find.byType(RepsPresetSheet), matching: find.text(text));
    expect(inSheet('Rep range'), findsNothing);
    expect(inSheet('8–12'), findsNothing);
    expect(inSheet('3 × 8–12'), findsNothing);
    expect(inSheet('Different reps each set'), findsNothing);
    expect(inSheet('5 × 5'), findsOneWidget);
    expect(find.textContaining('Advanced targets'), findsOneWidget);
    await tester.tap(inSheet('12'));
    await tester.pumpAndSettle();
    final row = await saved(tester, app);
    expect((row['target_reps'], row['target_reps_max']), (12, null));
  });

  testWidgets("a Beginner's link opens Training on Advanced targets, with the sheet closed", (tester) async {
    await open(tester, prefs: {'training.level': 'beginner'});
    await choose(tester, 'Change in Training settings');
    expect(find.byType(RepsPresetSheet), findsNothing, reason: 'it would still hide them on the way back');
    final screen = find.byType(TrainingSettingsScreen);
    expect(screen, findsOneWidget);
    expect(tester.widget<TrainingSettingsScreen>(screen).focus, Feature.builderAdvanced);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
}
