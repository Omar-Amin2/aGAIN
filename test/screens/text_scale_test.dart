import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/data_settings.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/exercise_library_view.dart';
import 'package:workout_tracker/screens/free_promise_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/recently_deleted_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/settings/gym_settings_page.dart';
import 'package:workout_tracker/screens/settings/rest_alerts_settings_page.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/exercise_details_sheet.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';
import 'package:workout_tracker/widgets/routine_builder/routine_exercise_card.dart';
import 'package:workout_tracker/widgets/settings_button.dart';
import 'package:workout_tracker/widgets/session_tile.dart';
import 'package:workout_tracker/widgets/workout_timing.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

/// Large text (roadmap P3 item 12): the app follows the system up to 200%,
/// and the main screens hold up there on a 360 × 640 phone.
void main() {
  setUpAll(loadAppFonts);

  const small = Size(360, 640);

  // Both platforms: iOS draws its text buttons as CupertinoButtons, wider
  // than Material's, and its routes and sheets are its own.
  final platforms = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

  testWidgets('the system text size is followed up to 200%, no further', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: small);
    final scaler = MediaQuery.textScalerOf(tester.element(find.byType(MainShell)));
    expect(scaler.scale(10), 10 * WorkoutTrackerApp.maxTextScale);
    expect(WorkoutTrackerApp.maxTextScale, 2.0);
  });

  testWidgets('every tab, with a history, lays out at 200% on a 360 × 640 phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester,
        size: small, seed: (db) => DemoSeeder(db).seedIfEmpty(now: FakeClock.defaultStart));
    expect(app.history.sessions, isNotEmpty, reason: 'a real history to lay out');
    Future<void> scrollAll({required bool toEnd}) async {
      final lists = find.descendant(of: find.byType(MainShell), matching: find.byType(Scrollable));
      // Scrolling can build and drop lists (a page's), so each is checked
      // as it comes.
      for (final state in tester.stateList<ScrollableState>(lists).toList()) {
        if (!state.mounted || state.position.axis != Axis.vertical) continue;
        state.position.jumpTo(toEnd ? state.position.maxScrollExtent : 0);
        await tester.pumpAndSettle();
      }
    }

    Future<void> toEnd() => scrollAll(toEnd: true);

    // The tabs share an IndexedStack, which lays out all three, and
    // Progress's pages theirs; each is brought up and scrolled to its end so
      // every row is built. P2's History calendar is its only view; Trends
      // still has its own pages. The exercise library, Programs' header's
      // Exercises, comes after (a page over the tabs).
      for (final (tab, pages) in [
      ('Home', const <String>[]),
      ('Programs', const <String>[]),
      ('History', const <String>[]),
        ('Trends', ['Lifts', 'Goals']),
        ('Measures', const <String>[]),
      ]) {
      final progressPage = ProgressSegment.values.asNameMap()[tab.toLowerCase()];
      if (progressPage != null) {
        await openProgress(tester, progressPage);
      } else {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
      }
      if (tab == 'History') {
          expect(find.byType(HistoryCalendar), findsOneWidget);
        }
        await toEnd();
      for (final page in pages) {
        // Back to the top, where the page's tab is.
        await scrollAll(toEnd: false);
        final label = find.text(page).first;
        await tester.ensureVisible(label);
        await tester.pumpAndSettle();
        await tester.tap(label);
        await tester.pumpAndSettle();
        if (page == 'Calendar') {
            expect(find.byType(HistoryCalendar), findsOneWidget);
          }
          await toEnd();
      }
    }
    // The exercise library, from Programs' header (owner, 5 Dec: no
    // longer a tab), scrolled to its end, then back.
    await openExercises(tester);
    expect(find.byType(ExerciseLibraryView), findsOneWidget);
    for (final state in tester
        .stateList<ScrollableState>(
            find.descendant(of: find.byType(ExerciseLibraryScreen), matching: find.byType(Scrollable)))
        .toList()) {
      if (!state.mounted || state.position.axis != Axis.vertical) continue;
      state.position.jumpTo(state.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    // Settings, from Home's gear at the top.
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
        find.byType(SettingsButton), find.byType(Scrollable).first, const Offset(0, 300));
    await tester.pumpAndSettle();
    await openSettings(tester);
    final settings = tester.state<ScrollableState>(
        find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first);
    settings.position.jumpTo(settings.position.maxScrollExtent);
    await tester.pumpAndSettle();
    // A RenderFlex overflow anywhere would have failed the test by now.
  }, variant: platforms);

  testWidgets('the routine builder and the exercise picker lay out at 200% on a 360 × 640 phone',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester,
        size: small, seed: (db) => DemoSeeder(db).seedIfEmpty(now: FakeClock.defaultStart));
    final shell = tester.element(find.byType(MainShell));
    Future<void> toEnd() async {
      for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
        if (!list.mounted || list.position.axis != Axis.vertical) continue;
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
    }

    // Each card's muscle and equipment line wraps instead of overflowing.
    final legs = app.routines.routines.firstWhere((r) => r.name == 'Leg Day');
    unawaited(openRoutineBuilder(shell, routine: legs));
    await tester.pumpAndSettle();
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    await toEnd();
    Navigator.of(tester.element(find.byType(RoutineBuilderScreen))).pop();
    await tester.pumpAndSettle();

    unawaited(Navigator.of(shell)
        .push(MaterialPageRoute<void>(builder: (_) => const ExerciseLibraryScreen(pickMode: true),
          ),
        ),
      );
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseLibraryScreen), findsOneWidget);
    await toEnd();
    // A RenderFlex overflow anywhere would have failed the test by now.
  }, variant: platforms);

  testWidgets("the builder card's name gets two lines above 100% text, so two incline lifts differ (F223)",
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, size: small, librarySeed: bundledLibrary);
    const lifts = {'fedb-Incline_Dumbbell_Press': 'Incline Dumbbell Press', 'fedb-Incline_Dumbbell_Flyes': 'Incline Dumbbell Flyes'};
    await app.routines.save(testRoutine, [
      for (final (i, id) in lifts.keys.indexed)
        RoutineExercise(
            id: 'item-$i', routineId: testRoutine.id, exerciseId: id, targetSets: 3, targetReps: 10, targetWeight: 20, orderInRoutine: i),
    ]);
    unawaited(openRoutineBuilder(tester.element(find.byType(MainShell)), routine: testRoutine,
        ),
      );
    await tester.pumpAndSettle();
    for (final name in lifts.values) {
      final text = find.descendant(of: find.byType(RoutineExerciseCard), matching: find.text(name));
      await tester.ensureVisible(text);
      await tester.pumpAndSettle();
      expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse, reason: name);
    }
  }, variant: platforms);

  testWidgets("main's screens behind Settings and the drawer lay out at 200% too", (tester) async {
    // They were built for P2's 1.3 clamp; P3's is 2.0.
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester,
        size: small, seed: (db) => DemoSeeder(db).seedIfEmpty(now: FakeClock.defaultStart));
    final shell = tester.element(find.byType(MainShell));
    final screens = <String, Future<void> Function()>{
      // P3's Repeat and Save as routine beside P2's Change date and Delete.
      'Session detail': () => showSessionDetail(shell, app.history.sessions.first),
      // Its Date and time (F59): the date, start and length rows.
      'Date and time': () => showWorkoutTimingSheet(shell, app.history.sessions.first),
      'Back up and restore': () => openBackupScreen(shell),
      'Recently deleted': () => openRecentlyDeleted(shell),
      'Import': () => openWorkoutImport(shell),
      'Progress photos': () => Navigator.of(shell).pushNamed(AppRoutes.progressPhotos),
      // P8: the demo's weigh-ins and waist.
      'Measures': () => Navigator.of(shell).pushNamed(AppRoutes.body),
      'Account': () => AccountScreen.push(shell),
      'Pro': () => ProScreen.push(shell),
      'Free promise': () => FreePromiseScreen.push(shell),
      'Export': () => showExportSheet(shell),
    };
    for (final MapEntry(key: name, value: open) in screens.entries) {
      unawaited(open());
      await tester.pumpAndSettle();
      expect(Navigator.of(shell).canPop(), isTrue, reason: '$name opened');
      for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
        if (!list.mounted || list.position.axis != Axis.vertical) continue;
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
      Navigator.of(shell).popUntil((r) => r.isFirst);
      await tester.pumpAndSettle();
      expect(find.byType(MainShell), findsOneWidget, reason: 'back from $name');
    }
    // A RenderFlex overflow anywhere would have failed the test by now.
  }, variant: platforms);

  testWidgets('the exercise details sheet, offline, lays out at 200%: from the library and '
      "from a workout's card", (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    // The app's own library, so exercises have demos. The harness's
    // downloads fail, so a library exercise's sheet shows the offline box;
    // a starter program's (Back Squat) ships its frames, so it shows them.
    final app = await pumpApp(tester,
        size: small,
        librarySeed: bundledLibrary,
        // The rest-alert card answered, as after the first workout: at 200%
        // it would push the card's thumbnail under the dock.
        prefs: {RestStore.permissionAskedKey: true},
        seed: (db) => DemoSeeder(db).seedIfEmpty(now: FakeClock.defaultStart));
    final shell = tester.element(find.byType(MainShell));
    Future<void> checkSheet(String from) async {
      expect(find.textContaining('Connect to the internet once'), findsOneWidget, reason: from);
      for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
        if (!list.mounted || list.position.axis != Axis.vertical) continue;
        list.position.jumpTo(0);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Try again').hitTestable(), findsOneWidget, reason: 'in reach, $from');
      expect(tester.getSize(find.widgetWithText(TextButton, 'Try again')).height,
          greaterThanOrEqualTo(48));
      for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
        if (!list.mounted || list.position.axis != Axis.vertical) continue;
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
    }

    for (final id in ['fedb-Barbell_Shrug', 'fedb-Bent-Arm_Barbell_Pullover']) {
      unawaited(showExerciseDetails(shell, app.library.find(id)!));
      await tester.pumpAndSettle();
      await checkSheet(id);
      Navigator.of(shell).popUntil((r) => r.isFirst);
      await tester.pumpAndSettle();
    }
    // P3's card opens it from its thumbnail.
    final legs = app.routines.routines.firstWhere((r) => r.name == 'Leg Day');
    unawaited(startWorkout(shell, routine: legs));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Details for Back Squat'));
    // Not pumpAndSettle: the bundled frames loop.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Connect to the internet once'), findsNothing);
    expect(
        tester.widgetList<Image>(find.byType(Image)).map((i) => i.image).whereType<AssetImage>(),
        isNotEmpty,
        reason: 'the bundled start frame, offline');
    for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
      if (!list.mounted || list.position.axis != Axis.vertical) continue;
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pump();
    }
    semantics.dispose();
    // Close the sheet and the workout: the loop's timer must not outlive the test.
    Navigator.of(shell).popUntil((r) => r.isFirst);
    await tester.pump(const Duration(seconds: 1));
    // A RenderFlex overflow anywhere would have failed the test by now.
  }, variant: platforms);

  testWidgets('Welcome lays out at 200% on a 360 × 640 phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: small, onboarded: false);
    expect(find.byType(MainShell), findsNothing);
    final welcome = tester.state<ScrollableState>(find.byType(Scrollable).first);
    welcome.position.jumpTo(welcome.position.maxScrollExtent);
    await tester.pumpAndSettle();
  }, variant: platforms);

  testWidgets("at 200% Up next's Start is on screen with no scroll, on a 390 × 844 phone (F16)",
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(tester, librarySeed: bundledLibrary, prefs: {'training.level': 'beginner'});
    await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.starterFullBody, WeightUnit.kg);
    await tester.pumpAndSettle();
    Finder onHome(Finder f) => find.descendant(of: find.byType(HomeScreen), matching: f);
    expect(onHome(find.text('Starter Full Body · day 1 of 2')), findsOneWidget, reason: 'its program line too');
    final start = tester.getRect(onHome(find.text('Start workout')));
    expect(start.bottom, lessThan(tester.getRect(find.byType(GlassNavBar)).top));
    expect(onHome(find.textContaining('Leg Press')), findsNothing, reason: 'no exercise list at large text');
  }, variant: platforms);

  // F123: an ellipsis is no overflow, so the layout tests above miss a cut
  // label; this reads every segment's text instead.
  for (final scale in [1.15, 2.0]) {
    testWidgets('no segmented control cuts a label short at ${(scale * 100).round()}% on a 360 × 640 phone (F123)',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, size: small, seed: (db) => DemoSeeder(db).seedIfEmpty(now: FakeClock.defaultStart));
      final cut = <String>{};
      void read(String where) {
        final segmented = find.byWidgetPredicate((w) => w is GlassSegmented);
        for (final e in find.descendant(of: segmented, matching: find.byType(RichText)).evaluate()) {
          final paragraph = e.renderObject! as RenderParagraph;
          if (paragraph.didExceedMaxLines) {
              cut.add('$where: ${paragraph.text.toPlainText()}');
            }
          }
      }

      // Each list from top to end, a screen at a time, so every control is
      // built and laid out.
      Future<void> look(String where) async {
        await tester.pumpAndSettle();
        read(where);
        for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
          if (!list.mounted || list.position.axis != Axis.vertical) continue;
          while (list.mounted && list.position.pixels < list.position.maxScrollExtent) {
            list.position.jumpTo(math.min(list.position.pixels + 300, list.position.maxScrollExtent,
                ),
              );
            await tester.pumpAndSettle();
            read(where);
          }
        }
      }

      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      for (final (name, page) in <(String, Widget)>[
        ('Training', const TrainingSettingsScreen()),
        ('Gyms & equipment', const GymSettingsScreen()),
        ('Account', const SettingsGroupScreen(group: SettingsGroup.account)),
        ('Workout', const SettingsGroupScreen(group: SettingsGroup.workout)),
        ('Rest & alerts', SettingsPageScaffold(title: 'Rest & alerts', child: const RestAlertsSettingsPage())),
        ('Units', const SettingsGroupScreen(group: SettingsGroup.units)),
        ('Language & appearance', const SettingsGroupScreen(group: SettingsGroup.appearance)),
        ('Backup & data', const SettingsGroupScreen(group: SettingsGroup.data)),
        ('Connections', const SettingsGroupScreen(group: SettingsGroup.connections)),
        ('Help & about', const SettingsGroupScreen(group: SettingsGroup.help)),
      ]) {
        unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => page)));
        await look(name);
        nav.pop();
        await tester.pumpAndSettle();
      }
      await openProgress(tester, ProgressSegment.history);
      await look('History');
      expect(cut, isEmpty, reason: 'labels cut short:\n${cut.join('\n')}');
    },
    );
  }
}
