// Home by level and by program (roadmap §4.9): the running program's days
// rotate in Up next ("Starter Full Body · routine 1 of 2", "5 exercises ·
// about 25 min"); a Beginner gets the weekly-goal bar, "Train without a
// plan" as a link and a starter-plan card, Intermediate and Advanced the
// Freeform button; every level the Change sheet. No "Rest day is a good idea".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/program_picker_screen.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/plan_card.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/glass.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

/// The Up next card's title (the 40 pt routine name).
Finder upNext(String name) => find.descendant(
    of: find.byType(HomeScreen),
    matching: find.byWidgetPredicate(
        (w) => w is Text && w.data == name && (w.style?.fontSize ?? 0) >= 40));

Finder onHome(Finder f) => find.descendant(of: find.byType(HomeScreen), matching: f);

Future<AppHarness> pumpAt(WidgetTester tester, String? level, {Map<String, Object> prefs = const {}}) =>
    pumpApp(tester, librarySeed: bundledLibrary, prefs: {'training.level': ?level, ...prefs});

/// Enrolls the lifter in [template] as the plan page does.
/// Installs [template], started [ago] (now by default). Up next counts a
/// program's days from its start (the merge of main into ux1), so a test
/// that logs its days in the past starts it before them.
Future<InstalledProgram> install(AppHarness app, ProgramTemplate template, {Duration ago = Duration.zero}) =>
    ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(template, WeightUnit.kg, now: DateTime.now().subtract(ago));

Future<void> reveal(WidgetTester tester, Finder f) async {
  await Scrollable.ensureVisible(tester.element(f.first), alignment: 0.5);
  await tester.pumpAndSettle();
}

void main() {
  group('Up next follows the running program', () {
    testWidgets('day by day, cyclic, with the program and the time it takes', (tester) async {
      final app = await pumpAt(tester, 'beginner');
      await savePushPullLegs(app);
      final plan = await install(app, StarterPrograms.starterFullBody, ago: const Duration(days: 3));
      await tester.pumpAndSettle();

      expect(upNext('Full Body A'), findsOneWidget);
      expect(find.text('Starter Full Body · routine 1 of 2'), findsOneWidget);
      // 13 sets of 40 s and their rest (90 s, the crunch's 60 s): 26 min.
      expect(find.text('5 exercises · about 25 min · Not done yet'), findsOneWidget);

      await logFinished(app, plan.days[0], ago: const Duration(days: 2));
      // The lifter's own Push doesn't move the plan on.
      await logFinished(app, app.routines.find('push'), ago: const Duration(days: 1));
      await tester.pumpAndSettle();
      expect(upNext('Full Body B'), findsOneWidget);
      expect(find.text('Starter Full Body · routine 2 of 2'), findsOneWidget);

      await logFinished(app, plan.days[1], ago: thisWeeksAgo(app, const Duration(hours: 2)));
      await tester.pumpAndSettle();
      expect(upNext('Full Body A'), findsOneWidget, reason: 'round again, even the same day');
      expect(find.textContaining('Rest day'), findsNothing);

      await tester.tap(onHome(find.text('Start workout')));
      await tester.pumpAndSettle();
      expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.routineId,
          plan.days[0].id);
    });

    testWidgets('a deleted day is skipped; once the program ends, Up next waits for another (owner, 4 Dec)',
        (tester) async {
      final app = await pumpAt(tester, null);
      await savePushPullLegs(app);
      final plan = await install(app, StarterPrograms.upperLower, ago: const Duration(days: 3));
      await logFinished(app, plan.days[0], ago: const Duration(days: 1));
      await app.routines.delete(plan.days[1].id);
      await tester.pumpAndSettle();
      expect(upNext(plan.days[2].name), findsOneWidget);

      await app.routines.endProgram(plan.program.id);
      await tester.pumpAndSettle();
      // As End program's confirm says: Up next waits until a program starts,
      // neither the lifter's own routines nor the ended plan's next day.
      expect(upNext('Push'), findsNothing);
      expect(upNext(plan.days[2].name), findsNothing);
      expect(find.textContaining(' · workout '), findsNothing);
      expect(find.text('No program running'), findsOneWidget);
      expect(onHome(find.widgetWithText(TextButton, 'Change')), findsNothing);

      // Its days stay startable from the Routines tab, and doing one doesn't
      // bring Up next back.
      await logFinished(app, plan.days[2], ago: thisWeeksAgo(app, const Duration(hours: 1)));
      await tester.pumpAndSettle();
      expect(upNext(plan.days[2].name), findsNothing);
      expect(find.text('No program running'), findsOneWidget);
    });
  });

  group('Intermediate and Advanced', () {
    for (final level in [null, 'advanced']) {
      testWidgets('${level ?? 'no level'}: the Change sheet and the Freeform button, no plan card',
          (tester) async {
        final app = await pumpAt(tester, level);
        await savePushPullLegs(app);
        // Change is Up next's: a program running (owner, 4 Dec).
        await app.routines.createProgram('PPL', ['push', 'pull', 'legs']);
        await tester.pumpAndSettle();
        expect(onHome(find.widgetWithText(TextButton, 'Change')), findsOneWidget);
        expect(onHome(find.widgetWithText(OutlinedButton, 'Start freeform workout')), findsOneWidget);
        expect(onHome(find.widgetWithText(TextButton, 'Start freeform workout')), findsNothing,
            reason: 'a button, not the link');
        expect(find.text('Start with a plan'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing, reason: 'the stat tiles instead');
        expect(find.text('Workouts'), findsOneWidget);
      });
    }

    testWidgets('a fresh install: the empty state, Freeform, and a link to the starter plans',
        (tester) async {
      await pumpAt(tester, null);
      expect(find.text('Let\'s build your first routine'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Start freeform workout'), findsOneWidget);
      // One name for it everywhere (UX round 2; it was "Or follow a starter
      // plan" here).
      await tester.tap(find.text('Browse starter plans'));
      await tester.pumpAndSettle();
      expect(find.byType(ProgramPickerScreen), findsOneWidget);
    });
  });

  group('Beginner', () {
    testWidgets('Change too (owner, 13 Oct); freeform is a link, named as everywhere else (UX round '
        '2: it was "Train without a plan")', (tester) async {
      final app = await pumpAt(tester, 'beginner');
      await savePushPullLegs(app);
      // Change is Up next's: a program running (owner, 4 Dec).
      await app.routines.createProgram('PPL', ['push', 'pull', 'legs']);
      await tester.pumpAndSettle();
      expect(onHome(find.widgetWithText(TextButton, 'Change')), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Start freeform workout'), findsNothing);
      expect(find.text('Train without a plan'), findsNothing);
      final link = onHome(find.widgetWithText(TextButton, 'Start freeform workout'));
      expect(link, findsOneWidget);
      await reveal(tester, link);
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.isFreeform,
          isTrue);
    });

    testWidgets("this week is a bar towards the weekly goal, or the days a week answered",
        (tester) async {
      final app = await pumpAt(tester, 'beginner', prefs: {'training.daysPerWeek': 4});
      final [push, _, _] = await savePushPullLegs(app);
      await tester.pumpAndSettle();
      expect(find.text('0 of 4 workouts'), findsOneWidget, reason: 'no goal: the answer');

      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 3);
      await logFinished(app, push, ago: thisWeeksAgo(app, const Duration(minutes: 90)));
      await tester.pumpAndSettle();
      expect(find.text('1 of 3 workouts'), findsOneWidget);
      final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
      expect(bar.value, closeTo(1 / 3, 1e-9));
      expect(find.bySemanticsLabel('This week: 1 of 3 workouts'), findsOneWidget);
      expect(find.text('Workouts'), findsNothing, reason: 'no stat tiles');
    });

    testWidgets('with no plan running, a card offers one: Browse starter plans, the recommended one '
        'first, Start plan', (tester) async {
      final app = await pumpAt(tester, 'beginner');
      await savePushPullLegs(app);
      await tester.pumpAndSettle();
      expect(find.text('Start with a plan'), findsOneWidget);

      await reveal(tester, find.widgetWithText(OutlinedButton, 'Browse starter plans'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Browse starter plans'));
      await tester.pumpAndSettle();
      expect(find.byType(ProgramPickerScreen), findsOneWidget);
      expect(find.text('For you'), findsOneWidget);
      // Beginner, 3 days, a gym: B1 first.
      double top(String t) => tester.getTopLeft(find.text(t)).dy;
      expect(top('Starter Full Body'), lessThan(top('Barbell Basics 3×5')));
      await tester.tap(find.text('Starter Full Body'));
      await tester.pumpAndSettle();
      expect(find.text('Full Body A'), findsWidgets, reason: "the plan's workouts");
      await tester.ensureVisible(find.text('Start plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start plan'));
      await tester.pumpAndSettle();

      expect(app.routines.activeProgram?.templateId, StarterPrograms.starterFullBody.id);
      expect(find.text('Starter Full Body is in your routines. Up next: Full Body A.'), findsOneWidget);
      expect(upNext('Full Body A'), findsOneWidget);
      expect(find.text('Start with a plan'), findsNothing, reason: 'a plan runs now');
    });

    testWidgets('Cancel in the preview starts nothing', (tester) async {
      final app = await pumpAt(tester, 'beginner');
      await savePushPullLegs(app);
      await tester.pumpAndSettle();
      await reveal(tester, find.widgetWithText(OutlinedButton, 'Browse starter plans'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Browse starter plans'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Starter Full Body'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(app.routines.activeProgram, isNull);
      expect(app.routines.programs.map((p) => p.name), ['My workouts'], reason: 'where the 3 are filed');
      expect(app.routines.routines, hasLength(3));
      expect(find.byType(ProgramPickerScreen), findsOneWidget, reason: 'back on the list, not Home');
    });

    testWidgets('Cancel keeps the list as it was, to compare another plan', (tester) async {
      final app = await pumpAt(tester, 'beginner');
      await savePushPullLegs(app);
      await tester.pumpAndSettle();
      await reveal(tester, find.widgetWithText(OutlinedButton, 'Browse starter plans'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Browse starter plans'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show all 10 plans'));
      await tester.pumpAndSettle();
      final list = find.descendant(of: find.byType(ProgramPickerScreen), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.text('Dumbbell Basics'), 200, scrollable: list);
      await tester.tap(find.text('Dumbbell Basics'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Show all 10 plans'), findsNothing, reason: 'every plan still shows');
      await tester.scrollUntilVisible(find.text('No-Equipment Starter'), 200, scrollable: list);
      await tester.tap(find.text('No-Equipment Starter'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Start plan'));
      await tester.tap(find.text('Start plan'));
      await tester.pumpAndSettle();
      expect(find.byType(ProgramPickerScreen), findsNothing);
      expect(app.routines.activeProgram?.templateId, StarterPrograms.noEquipment.id);
    });

    testWidgets('a fresh install leads with the plan card', (tester) async {
      await pumpAt(tester, 'beginner');
      expect(find.text('Start with a plan'), findsOneWidget);
      // Each named as everywhere else (UX round 2: "See plans", "Build my
      // own routine" and "Train without a plan" here).
      expect(find.widgetWithText(ElevatedButton, 'Browse starter plans'), findsOneWidget);
      expect(find.text('Create a routine'), findsOneWidget);
      expect(find.text('Start freeform workout'), findsOneWidget);
      for (final old in ['See plans', 'Build my own routine', 'Train without a plan']) {
        expect(find.text(old), findsNothing, reason: old);
      }
      expect(find.text('Let\'s build your first routine'), findsNothing);
    });

    testWidgets('the compact plan card hides for good with its ×, with Undo (F22)', (tester) async {
      final app = await pumpAt(tester, 'beginner');
      await savePushPullLegs(app);
      await tester.pumpAndSettle();
      final hide = onHome(find.byTooltip('Hide'));
      await reveal(tester, hide);
      await tester.tap(hide);
      await tester.pumpAndSettle();
      expect(find.text('Start with a plan'), findsNothing);
      expect(find.text('Hidden. Starter plans stay in Routines › Create.'), findsOneWidget);
      expect(app.prefs.getBool(PlanCardStore.key), isTrue);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Start with a plan'), findsOneWidget);
      expect(app.prefs.getBool(PlanCardStore.key), isNull);

      // Hidden, it stays hidden on a new Home (the app opened again).
      await tester.pumpWidget(const SizedBox());
      final again = await pumpAt(tester, 'beginner', prefs: {PlanCardStore.key: true});
      await savePushPullLegs(again);
      await tester.pumpAndSettle();
      expect(find.text('Start with a plan'), findsNothing);
      expect(find.text('This week'), findsOneWidget);
    });

    testWidgets("a fresh install's plan card is its way in: hiding the compact one never hides it",
        (tester) async {
      await pumpAt(tester, 'beginner', prefs: {PlanCardStore.key: true});
      expect(find.text('Start with a plan'), findsOneWidget);
      expect(find.byTooltip('Hide'), findsNothing);
      expect(find.widgetWithText(ElevatedButton, 'Browse starter plans'), findsOneWidget);
    });

    testWidgets('the compact plan card with its × fits a 360 × 640 phone at 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester,
          size: const Size(360, 640), librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'});
      await savePushPullLegs(app);
      await tester.pumpAndSettle();
      await reveal(tester, onHome(find.byTooltip('Hide')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits a 360 × 640 phone at 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester,
          size: const Size(360, 640), librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'});
      await install(app, StarterPrograms.starterFullBody);
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 3);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(HomeScreen), const Offset(0, -600));
      await tester.pumpAndSettle();
      // A RenderFlex overflow would have failed the test by now.
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets("the plan preview fits a 360 × 640 phone at 200% text", (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester,
        size: const Size(360, 640), librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'});
    await install(app, StarterPrograms.noEquipment);
    await savePushPullLegs(app);
    await tester.pumpAndSettle();
    // Not awaited: it completes once the sheet is answered.
    startPlan(tester.element(find.byType(HomeScreen)), StarterPrograms.starterFullBody).ignore();
    await tester.pumpAndSettle();
    expect(find.byType(ProgramPreviewSheet), findsOneWidget);
    expect(find.textContaining('No-Equipment Starter ends'), findsOneWidget);
    await tester.ensureVisible(find.text('Start plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start plan'));
    await tester.pumpAndSettle();
    expect(app.routines.activeProgram?.templateId, StarterPrograms.starterFullBody.id);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  group('This week leads to Trends', () {
    /// A Beginner with a weekly goal of 3, one workout done.
    Future<AppHarness> beginnerWeek(WidgetTester tester, {Size size = phoneSize}) async {
      final app = await pumpApp(tester, size: size, librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'});
      final [push, _, _] = await savePushPullLegs(app);
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 3);
      await logFinished(app, push, ago: thisWeeksAgo(app, const Duration(minutes: 90)));
      await tester.pumpAndSettle();
      return app;
    }

    int trendsTab(WidgetTester tester) =>
        DefaultTabController.of(
                tester.element(find.descendant(of: find.byType(TrendsScreen), matching: find.byType(TabBarView))))
            .index;

    testWidgets("a Beginner's bar opens Trends › Goals, and reads as a button that says so", (tester) async {
      final semantics = tester.ensureSemantics();
      await beginnerWeek(tester);
      expect(
        tester.getSemantics(find.bySemanticsLabel('This week: 1 of 3 workouts')),
        isSemantics(label: 'This week: 1 of 3 workouts', hint: 'Opens your goals', isButton: true, hasTapAction: true),
      );
      await reveal(tester, find.text('1 of 3 workouts'));
      await tester.tap(find.text('1 of 3 workouts'));
      await tester.pumpAndSettle();
      expect(find.text('Your goals'), findsOneWidget);
      expect(find.text('Workouts this week'), findsOneWidget, reason: 'the goal, with its menu to change it');
      expect(trendsTab(tester), TrendsSection.goals.index);
      semantics.dispose();
    });

    testWidgets('at large text the bar keeps its label whole, the chevron after it', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await beginnerWeek(tester);
      await reveal(tester, find.text('1 of 3 workouts'));
      expect(tester.takeException(), isNull);
      expect(tester.getTopLeft(find.byIcon(Icons.chevron_right_rounded)).dx,
          greaterThan(tester.getTopRight(find.text('1 of 3 workouts')).dx - 1));
    });

    testWidgets("from 840 dp the bar brings the dashboard's goals into view", (tester) async {
      await beginnerWeek(tester, size: const Size(900, 600));
      await reveal(tester, find.text('1 of 3 workouts'));
      await tester.tap(find.text('1 of 3 workouts'));
      await tester.pumpAndSettle();
      expect(find.byType(TabBar), findsNothing, reason: 'the dashboard');
      final goals = tester.getRect(find.text('Workouts this week'));
      expect(goals.top, greaterThanOrEqualTo(0));
      expect(goals.bottom, lessThanOrEqualTo(600));
    });

    testWidgets('Intermediate keeps the tiles, and "See trends" opens Overview whichever tab was left', (tester) async {
      final app = await pumpAt(tester, 'intermediate');
      final [push, _, _] = await savePushPullLegs(app);
      await logFinished(app, push, ago: thisWeeksAgo(app, const Duration(minutes: 90)));
      await tester.pumpAndSettle();
      MainShell.openProgress(tester.element(find.byType(HomeScreen)), ProgressSegment.trends);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'Goals'));
      await tester.pumpAndSettle();
      MainShell.goTo(tester.element(find.byType(TrendsScreen)), AppTab.home);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(GlassPanel, 'Workouts'), findsOneWidget, reason: "read-only, as Trends' own");
      await reveal(tester, find.widgetWithText(TextButton, 'See trends'));
      await tester.tap(find.widgetWithText(TextButton, 'See trends'));
      await tester.pumpAndSettle();
      expect(trendsTab(tester), TrendsSection.overview.index);
      expect(find.text('Weight lifted per week'), findsOneWidget);
    });
  });
}
