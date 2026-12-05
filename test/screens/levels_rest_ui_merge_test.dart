// P4's rest UI and rebuilt builder with P5a's levels, onboarding and
// programs (the P4/P5 merge, decisions.md "Merge: main (P4) into p5"):
// one rest-alert prompt across onboarding and the workout's card; a
// Beginner's workout and builder as the presets say (rest as text, no set
// types, the routine's rest only); the card's target with a program's
// range; Settings' Rest timer and Training settings over the same rest keys;
// program days and folders kept through the builder; new builder items at
// the level's targets and rest.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/onboarding/onboarding_question_page.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/rest_alert_cards.dart';
import 'package:workout_tracker/widgets/rest_timer_settings.dart';

import '../support/builder.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  setUpAll(loadAppFonts);

  const ask = 'Hear when rest is over, even with your phone locked.';
  const exact = 'Exact timing (recommended): alerts can be minutes late without it.';

  /// A fresh install through onboarding as a Beginner (I'm new, 3 days, a
  /// full gym), then Start Full Body A: the 7-tap path's screens. [buzz]
  /// false turns "Alert when rest ends" off on the plan page.
  /// [beforeStart] sets up the phone first.
  Future<AppHarness> onboardBeginner(WidgetTester tester,
      {void Function(AppHarness app)? beforeStart,
      bool buzz = true,
      Size size = const Size(600, 1000)}) async {
    final app = await pumpApp(tester, onboarded: false, librarySeed: bundledLibrary, size: size);
    beforeStart?.call(app);
    for (final label in [
      'Get started',
      "I'm new",
      '3',
      'Full gym',
      if (!buzz) 'Alert when rest ends',
      'Start Full Body A now',
    ]) {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pump(OnboardingQuestionPage.advanceDelay);
      await tester.pumpAndSettle();
    }
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    return app;
  }

  Future<InstalledProgram> install(AppHarness app, ProgramTemplate template) =>
      ProgramInstaller(routines: app.routines, findExercise: app.library.find)
          .install(template, WeightUnit.kg);

  Future<void> openBuilder(WidgetTester tester, Routine routine) async {
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: routine));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
  }

  Future<void> saveBuilder(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsNothing);
  }

  Future<List<Map<String, Object?>>> itemRows(AppHarness app, String routineId) =>
      app.db.db.query('routine_exercises',
          where: 'routine_id = ?', whereArgs: [routineId], orderBy: 'order_in_routine');

  Future<Map<String, Object?>> routineRow(AppHarness app, String id) async =>
      (await app.db.db.query('routines', where: 'id = ?', whereArgs: [id])).single;

  group('one rest-alert prompt across onboarding and the workout', () {
    testWidgets("onboarding asks on the plan page, so the first workout's card doesn't ask again",
        (tester) async {
      final app = await onboardBeginner(tester);
      expect(app.alerts.permissionRequests, 1, reason: 'the plan page, before the workout opened');
      expect(find.byType(RestPermissionCard), findsNothing);
      expect(find.text(ask), findsNothing);
      expect(find.text(exact), findsNothing, reason: 'exact alarms are allowed on this phone');
    });

    testWidgets('with exact alarms off (Android 12+), the card offers only the exact step', (tester) async {
      final app = await onboardBeginner(tester, beforeStart: (app) => app.alerts.exactAllowed = false);
      expect(app.alerts.permissionRequests, 1);
      expect(find.text(ask), findsNothing, reason: 'step 1 was asked by onboarding');
      expect(find.text(exact), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(RestPermissionCard), matching: find.text('Allow')));
      await tester.pumpAndSettle();
      expect(app.alerts.exactRequests, 1);
      expect(app.alerts.permissionRequests, 1, reason: 'never a second OS prompt');
    });
  });

  testWidgets("buzz off in onboarding: no prompt and no card; Settings' alert switch then asks once, "
      'and no workout asks again', (tester) async {
    final app = await onboardBeginner(tester, buzz: false);
    expect(app.settings.restAlerts, isFalse);
    expect(app.alerts.permissionRequests, 0, reason: 'nothing asked: alerts are off');
    expect(find.byType(RestPermissionCard), findsNothing);
    await discardFromList(tester, confirm: false);

    await openSettingsGroup(tester, SettingsGroup.workout);
    await revealInSettings(tester, find.text('Rest timer & alerts'));
    await tester.tap(find.text('Rest timer & alerts'));
    await tester.pumpAndSettle();
    final alertSwitch = find.descendant(
        of: find.byType(RestTimerSettings),
        matching: find.widgetWithText(SwitchListTile, 'Alert when rest ends'));
    await tester.ensureVisible(alertSwitch);
    await tester.pumpAndSettle();
    await tester.tap(alertSwitch);
    await tester.pumpAndSettle();
    expect(app.settings.restAlerts, isTrue);
    expect(app.alerts.permissionRequests, 1, reason: 'asked in context, through the same flow');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);

    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: app.routines.routines.first));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(find.text(ask), findsNothing, reason: 'asked at most once per install');
    expect(app.alerts.permissionRequests, 1);
  });

  testWidgets("a Beginner's first program workout: rest as text, no set types, the range in the target",
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await onboardBeginner(tester);
    expect(app.training.level, ExperienceLevel.beginner);
    expect(app.training.isOn(Feature.restControls), isFalse);
    expect(app.training.isOn(Feature.setTypePicker), isFalse);

    // P4's rest row (H9) is read, never a button, for a Beginner.
    expect(find.bySemanticsLabel(RegExp(r'^Rest .*, change$')), findsNothing);
    expect(find.bySemanticsLabel('Rest 1:30'), findsWidgets);
    // P5a's gate on P4's set table: the SET cell only shows the set.
    expect(find.bySemanticsLabel(RegExp('Change set type')), findsNothing);
    expect(find.bySemanticsLabel('Set 1, normal'), findsWidgets);
    // The program's range, as the plan page showed it.
    expect(find.text('3 × 8–12 · 40 kg'), findsOneWidget, reason: 'Leg Press, Full Body A');

    // An override turns the rest row into P4's control, mid-workout.
    await app.training.setFlag(Feature.restControls, true);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'^Rest 1:30, change$')), findsWidgets);
    semantics.dispose();
  });

  testWidgets('the target line shows a fixed count as before', (tester) async {
    final s = await pumpSession(tester, size: const Size(600, 1000));
    expect(s.controller.exercises.single.target!.hasRange, isFalse);
    expect(find.text('3 × 5 · 100 kg'), findsOneWidget);
  });

  group("a program day in P4's builder", () {
    testWidgets("a Beginner's builder: the routine's rest only, ranges read-only, and the day's "
        'columns, program and folder kept', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester,
          librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'}, size: const Size(390, 3200));
      final plan = await install(app, StarterPrograms.starterFullBody);
      final day = plan.first;
      final beforeItems = await itemRows(app, day.id);
      final beforeRoutine = await routineRow(app, day.id);
      expect(beforeItems.first, containsPair('target_reps_max', 12));
      expect(beforeItems.first, containsPair('progression', isNotNull));

      await openBuilder(tester, day);
      expect(find.text('Rest between sets'), findsOneWidget, reason: 'restControls is off');
      expect(find.text('Rest for new exercises'), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'^Rest .*, change$')), findsNothing, reason: 'no rest rows');
      expect(find.descendant(of: builderCard('Leg Press'), matching: find.text('8–12')), findsNWidgets(3),
          reason: 'builderAdvanced off: the range shows read-only');
      expect(
          find.descendant(
              of: builderCard('Cable Crunch'), matching: find.text('Custom rest on this exercise')),
          findsOneWidget,
          reason: "its 1:00 is not the routine's 1:30");
      // The builder plans warm-ups through its basic sheet at every level.
      expect(inCard('Leg Press', 'Set 1, normal. Change set type'), findsOneWidget);

      await saveBuilder(tester, 'Save changes');
      expect(await itemRows(app, day.id), beforeItems, reason: 'saved unchanged');
      expect(await routineRow(app, day.id), beforeRoutine, reason: 'program_id and program_day kept');

      // An edit changes its value only.
      await openBuilder(tester, app.routines.find(day.id)!);
      await setWeight(tester, 'Leg Press', '45');
      await saveBuilder(tester, 'Save changes');
      final after = await itemRows(app, day.id);
      expect(after.first, {...beforeItems.first, 'target_weight': 45.0});
      expect(after.skip(1).toList(), beforeItems.skip(1).toList());
      expect(app.routines.find(day.id)!.programId, plan.program.id);
      semantics.dispose();
    });

    testWidgets("a Beginner's hidden rest links to Rest controls in Training settings", (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester,
          librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'}, size: const Size(390, 3200));
      final plan = await install(app, StarterPrograms.starterFullBody);
      await openBuilder(tester, plan.first);
      await setWeight(tester, 'Leg Press', '45');

      await tapInCard(tester, 'Cable Crunch', 'Show the custom rest on Cable Crunch');
      final link = find.bySemanticsLabel('Change rest per exercise in Training settings');
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pumpAndSettle();
      final screen = find.byType(TrainingSettingsScreen);
      expect(screen, findsOneWidget);
      expect(ModalRoute.of(tester.element(screen))!.settings.arguments, {'focus': Feature.restControls});

      final tile = find.widgetWithText(SwitchListTile, Feature.restControls.title);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(app.training.isOn(Feature.restControls), isTrue);
      await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);

      // Back in the builder, its edit kept: P4's rest row on every card.
      expect(find.byType(RoutineBuilderScreen), findsOneWidget);
      expect(find.descendant(of: builderCard('Leg Press'), matching: find.text('45')), findsNWidgets(3));
      expect(inCard('Cable Crunch', 'Rest 1:00, change'), findsOneWidget);
      expect(find.text('Custom rest on this exercise'), findsNothing);
      expect(find.text('Rest for new exercises'), findsOneWidget);
      semantics.dispose();
    });

    // B1's days rest some exercises on purpose (the crunch 1:00 on day A,
    // leg curls 1:00 and the dead bug 0:45 on day B). A Beginner's one
    // stepper moves the exercises on the routine's rest and leaves those,
    // as their "Custom rest on this exercise" says.
    testWidgets("a Beginner's \"Rest between sets\" keeps a program's own rests", (tester) async {
      final app = await pumpApp(tester,
          librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'}, size: const Size(390, 3200));
      final plan = await install(app, StarterPrograms.starterFullBody);
      final day = plan.first;
      Future<Map<String, int>> rests() async => {
            for (final r in await itemRows(app, day.id)) r['exercise_id'] as String: r['rest_seconds'] as int,
          };
      final before = await rests();
      expect(before['seed-cable-crunch'], 60);
      expect(before.values.where((r) => r == 90), hasLength(4));

      await openBuilder(tester, day);
      expect(find.text('After each set. 1 exercise keeps its own rest.'), findsOneWidget);
      Future<void> step(String tooltip, int times) async {
        for (var i = 0; i < times; i++) {
          await tester.tap(find.byTooltip(tooltip));
          await tester.pump();
        }
      }

      await step('Longer rest for this routine', 1);
      expect(find.text('1:45'), findsOneWidget);
      expect(
          find.descendant(
              of: builderCard('Cable Crunch'), matching: find.text('Custom rest on this exercise')),
          findsOneWidget,
          reason: 'it keeps its 1:00');
      // Down through the crunch's own 1:00 and past it: still its own.
      await step('Shorter rest for this routine', 3);
      expect(find.text('1:00'), findsOneWidget);
      expect(find.text('Custom rest on this exercise'), findsOneWidget,
          reason: 'its own even while the times match');
      await step('Shorter rest for this routine', 1);
      expect(find.text('0:45'), findsOneWidget);
      await step('Longer rest for this routine', 3);
      expect(find.text('1:30'), findsOneWidget);

      await saveBuilder(tester, 'Save changes');
      expect(await rests(), before, reason: 'back at 1:30, and the crunch never moved');

      // Saved at another time: every exercise on the routine's moves.
      await openBuilder(tester, app.routines.find(day.id)!);
      await step('Longer rest for this routine', 2);
      await saveBuilder(tester, 'Save changes');
      expect(await rests(), {
        for (final e in before.entries) e.key: e.key == 'seed-cable-crunch' ? 60 : 120,
      });
    });

    testWidgets("a Beginner's read-only range links to Advanced targets in Training settings",
        (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester,
          librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'}, size: const Size(390, 3200));
      final plan = await install(app, StarterPrograms.starterFullBody);
      await openBuilder(tester, plan.first);
      await setWeight(tester, 'Leg Press', '45');
      expect(inCard('Leg Press', 'Reps or a rep range for Leg Press'), findsNothing);

      await tapInCard(tester, 'Leg Press', 'About the rep range for Leg Press');
      expect(find.text('Each set aims for 8–12 reps: add reps up to 12, then add weight.'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Change rep ranges in Training settings'));
      await tester.pumpAndSettle();
      final screen = find.byType(TrainingSettingsScreen);
      expect(screen, findsOneWidget);
      expect(ModalRoute.of(tester.element(screen))!.settings.arguments, {'focus': Feature.builderAdvanced});

      final tile = find.widgetWithText(SwitchListTile, Feature.builderAdvanced.title);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(app.training.isOn(Feature.builderAdvanced), isTrue);
      await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);

      // Back in the builder, its edit kept: the REPS header chooses a range.
      expect(find.byType(RoutineBuilderScreen), findsOneWidget);
      expect(find.descendant(of: builderCard('Leg Press'), matching: find.text('45')), findsNWidgets(3));
      expect(inCard('Leg Press', 'Reps or a rep range for Leg Press'), findsOneWidget);
      expect(inCard('Leg Press', 'About the rep range for Leg Press'), findsNothing);
      semantics.dispose();
    });

    testWidgets("a Beginner's reps sheet links to Advanced targets, and opens again with ranges", (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'}, size: const Size(390, 3200));
      final routine = Routine(id: 'push', name: 'Push', createdAt: DateTime(2026));
      await app.routines.save(routine, const [
        RoutineExercise(id: 'b', routineId: 'push', exerciseId: 'seed-bench-press', targetSets: 3, targetReps: 10,
            targetWeight: 40, orderInRoutine: 0),
      ]);
      await openBuilder(tester, routine);
      await setWeight(tester, 'Barbell Bench Press', '45');

      await tapInCard(tester, 'Barbell Bench Press', 'Set 1 reps');
      expect(find.textContaining('Advanced targets'), findsOneWidget, reason: 'the line stays');
      await tester.tap(find.bySemanticsLabel('Change rep ranges in Training settings'));
      await tester.pumpAndSettle();
      final screen = find.byType(TrainingSettingsScreen);
      expect(screen, findsOneWidget);
      expect(ModalRoute.of(tester.element(screen))!.settings.arguments, {'focus': Feature.builderAdvanced});
      final tile = find.widgetWithText(SwitchListTile, Feature.builderAdvanced.title);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);

      // Where it started, now with ranges, and the builder's edit kept.
      expect(find.text('Rep range'), findsOneWidget);
      expect(find.textContaining('Advanced targets'), findsNothing);
      await tester.tap(find.text('8–12'));
      await tester.pumpAndSettle();
      expect(find.byType(RoutineBuilderScreen), findsOneWidget);
      expect(find.descendant(of: builderCard('Barbell Bench Press'), matching: find.text('45')), findsNWidgets(3));
      expect(find.descendant(of: builderCard('Barbell Bench Press'), matching: find.text('8–12')), findsWidgets);
      semantics.dispose();
    });

    testWidgets("a folder routine's folder survives the builder", (tester) async {
      final app = await pumpApp(tester);
      final routine = Routine(id: 'push', name: 'Push', createdAt: DateTime(2026), folder: 'Upper body');
      await app.routines.save(routine, [
        for (final i in testRoutineItems) i.copyWith(routineId: 'push'),
      ]);
      expect(app.routines.find('push')!.folder, 'Upper body');
      await openBuilder(tester, app.routines.find('push')!);
      await setReps(tester, 'Back Squat', '6');
      await saveBuilder(tester, 'Save changes');
      expect(await routineRow(app, 'push'), containsPair('folder', 'Upper body'));
      expect(app.routines.itemsFor('push').single.targetReps, 6);
    });
  });

  // P4's builder has no ± of its own (the KG cell opens the number dialog,
  // H16); its warm-up rows are the workout's ramp, which steps and floors
  // by P5a's TrainingLimits (fineStep, barWeight).
  testWidgets("the builder's warm-up ramp steps by 5 lb from the 45 lb bar (TrainingLimits)",
      (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester, prefs: {'settings.unit': 'lb'}, size: const Size(390, 1600));
    final routine = Routine(id: 'push', name: 'Push', createdAt: DateTime(2026));
    await app.routines.save(routine, [
      RoutineExercise(
        id: 'bench',
        routineId: 'push',
        exerciseId: 'seed-bench-press',
        targetSets: 3,
        targetReps: 5,
        targetWeight: WeightUnit.lb.toKg(95),
        orderInRoutine: 0,
        warmupSets: 3,
      ),
    ]);
    await openBuilder(tester, app.routines.find('push')!);
    const bench = 'Barbell Bench Press';
    // 40% of 95 lb is 38, 40 by the 5 lb step, and never under the bar.
    expect(inCard(bench, 'Warm-up 1, 40% of the working weight: 45 pounds for 10 reps'), findsOneWidget);
    expect(inCard(bench, 'Warm-up 2, 60% of the working weight: 55 pounds for 5 reps'), findsOneWidget);
    expect(inCard(bench, 'Warm-up 3, 80% of the working weight: 75 pounds for 3 reps'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("a new routine's exercises take the level's targets and Settings' rest for their kind",
      (tester) async {
    final app = await pumpApp(tester, prefs: {'training.level': 'advanced'}, size: const Size(390, 1800));
    unawaited(Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.routineBuilder));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Routine name'), 'Heavy');
    await tester.tap(find.text('Add exercises'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back Squat'));
    await tester.tap(find.text('Dumbbell Bicep Curl'));
    await tester.pump();
    await tester.tap(find.text('Add 2 exercises'));
    await tester.pumpAndSettle();

    // Advanced's rest (LevelDefaults, through TrainingProfile): 3:00 / 2:00.
    expect(find.text('Big lifts get 3:00, from Settings.'), findsOneWidget);
    expect(find.descendant(of: builderCard('Back Squat'), matching: find.text('Rest 3:00')), findsOneWidget);
    expect(find.descendant(of: builderCard('Back Squat'), matching: find.text('5–8')), findsNWidgets(3));
    expect(find.descendant(of: builderCard('Dumbbell Bicep Curl'), matching: find.text('Rest 2:00')),
        findsOneWidget);
    expect(find.descendant(of: builderCard('Dumbbell Bicep Curl'), matching: find.text('8–12')),
        findsNWidgets(3));
    await saveBuilder(tester, 'Save routine');

    final routine = app.routines.routines.single;
    final items = app.routines.itemsFor(routine.id);
    expect([for (final i in items) (i.targetReps, i.targetRepsMax, i.targetRpe, i.restSeconds)], [
      (5, 8, 8.0, 180),
      (8, 12, null, 120),
    ]);
  });

  group("Settings' Rest timer and Training settings share the rest keys", () {
    final section = find.byType(RestTimerSettings);
    Finder valueRow(String label) => find.descendant(of: section, matching: find.bySemanticsLabel(label));

    /// Opens [row]'s rest picker and taps [preset], which picks at once.
    Future<void> pick(WidgetTester tester, String row, String preset) async {
      await tester.ensureVisible(valueRow(row));
      await tester.pumpAndSettle();
      await tester.tap(valueRow(row));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.text(preset)));
      await tester.pumpAndSettle();
    }

    Future<void> openRestSettings(WidgetTester tester) async {
      await openSettingsGroup(tester, SettingsGroup.workout);
      await revealInSettings(tester, find.text('Rest timer & alerts'));
      await tester.tap(find.text('Rest timer & alerts'));
      await tester.pumpAndSettle();
    }

    Future<String?> restLineFor(WidgetTester tester, ExperienceLevel level) async {
      unawaited(confirmLevelSwitch(tester.element(find.byType(MainShell)), level));
      await tester.pumpAndSettle();
      final line = find.textContaining('Rest for new exercises');
      final text = line.evaluate().isEmpty ? null : tester.widget<Text>(line).data;
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      return text;
    }

    testWidgets("the level's rest until the lifter sets one; then the switch sheet leaves it out",
        (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, prefs: {'training.level': 'advanced'});

      // Nothing set: Settings shows Advanced's defaults, and the switch sheet
      // says what a Beginner's would be.
      await openRestSettings(tester);
      expect(valueRow('Big lifts, 3 minutes, change'), findsOneWidget);
      expect(valueRow('Other exercises, 2 minutes, change'), findsOneWidget);
      await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);
      expect(await restLineFor(tester, ExperienceLevel.beginner), 'Rest for new exercises: 1:30.');

      // Big lifts set in Settings: the sheet keeps it and moves only the other.
      await openRestSettings(tester);
      await pick(tester, 'Big lifts, 3 minutes, change', '2:00');
      expect(app.prefs.getInt('training.restCompoundSeconds'), 120);
      expect(app.training.ownRest, (compound: 120, other: null));
      await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);
      expect(await restLineFor(tester, ExperienceLevel.beginner),
          'Rest for new exercises: 2:00 after big lifts, 1:30 after the rest.');

      // As a Beginner, Settings' one value is the "other" rest, with the big
      // lifts' own noted; setting it sets both, and then no level moves it.
      await app.training.setLevel(ExperienceLevel.beginner);
      await openRestSettings(tester);
      expect(valueRow('Default rest, 1 minute 30 seconds, change'), findsOneWidget);
      expect(find.text('Big lifts rest 2:00. Changing this sets both.'), findsOneWidget);
      await pick(tester, 'Default rest, 1 minute 30 seconds, change', '1:00');
      expect((app.training.restCompoundSeconds, app.training.restOtherSeconds), (60, 60));
      await tester.pageBack();
    await tester.pumpAndSettle();
    await leaveSettings(tester);
      expect(await restLineFor(tester, ExperienceLevel.advanced), isNull, reason: "the lifter's own rest stays");
      semantics.dispose();
    });
  });
}
