// Getting around: the bar below 600 dp and the rail from 600, the workout
// bar (not a History badge) while a workout is unfinished, and the drawer
// with the places that aren't tabs.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/body_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/settings_button.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';

import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/workout_bar.dart';

/// A workout started an hour ago with one set logged and never finished,
/// as when the app was closed mid-workout.
Future<void> seedUnfinished(Database db) async {
  final repo = SessionRepository(db);
  final started = DateTime.now().subtract(const Duration(hours: 1));
  await repo.insertSession(WorkoutSession(id: 'open', date: started, durationSeconds: 0));
  await repo.insertSet(const SetEntry(
    id: 'open-1',
    sessionId: 'open',
    exerciseId: 'seed-back-squat',
    actualReps: 5,
    actualWeight: 100,
    setNumber: 1,
  ));
}

int shownTab(WidgetTester tester) => tester
    .widget<IndexedStack>(
        find.descendant(of: find.byType(MainShell), matching: find.byType(IndexedStack)))
    .index!;

Finder get historyBadge => find.ancestor(of: find.byIcon(Icons.calendar_month_outlined), matching: find.byType(Badge));

void main() {
  group('bar or rail', () {
    testWidgets('599 dp wide: the floating tab bar', (tester) async {
      await pumpApp(tester, size: const Size(599, 900));
      expect(find.byType(GlassNavBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
    });

    testWidgets('600 dp wide: a NavigationRail, with the drawer avatar at its foot',
        (tester) async {
      await pumpApp(tester, size: const Size(600, 900));
      expect(find.byType(GlassNavBar), findsNothing);
      final rail = find.descendant(of: find.byType(GlassNavRail), matching: find.byType(NavigationRail));
      expect(rail, findsOneWidget);
      expect(tester.widget<NavigationRail>(rail).labelType, isNull,
          reason: 'labels come from navigationRailTheme');
      expect(find.descendant(of: rail, matching: find.text('Trends')), findsOneWidget);

      // The rail is as tall as its tabs, not the window.
      final height = tester.getSize(rail).height;
      expect(height, lessThan(500), reason: '$height');

      await tester.tap(find.descendant(of: rail, matching: find.text('Trends')));
      await tester.pumpAndSettle();
      expect(shownTab(tester), 3);
      expect(tester.widget<NavigationRail>(rail).selectedIndex, 3);

      await tester.tap(find.descendant(of: rail, matching: find.byType(SettingsButton)));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget, reason: 'Settings from any tab on a tablet');
    });
  });

  for (final height in [420.0, 300.0]) {
    testWidgets('a wide but short window (${height.round()} dp): the rail fits, and its gear '
        'still opens Settings', (tester) async {
      // A resized or split-screen tablet window. At 420 the capsule moves up
      // to fit; at 300 its tabs and avatar scroll inside it.
      await pumpApp(tester, size: Size(1280, height));
      // A RenderFlex overflow would have failed the test by now.
      expect(tester.takeException(), isNull);
      final rail =
          find.descendant(of: find.byType(GlassNavRail), matching: find.byType(NavigationRail));
      expect(tester.getRect(rail).bottom, lessThanOrEqualTo(height));
      final avatar = find.descendant(of: rail, matching: find.byType(SettingsButton));
      if (height < 400) {
        expect(tester.getRect(avatar).bottom, greaterThan(tester.getRect(rail).bottom),
            reason: 'below the fold until the rail is scrolled');
      }
      await tester.dragUntilVisible(
          avatar, find.descendant(of: rail, matching: find.byType(Scrollable)), const Offset(0, -60));
      expect(tester.getRect(avatar).bottom, lessThanOrEqualTo(tester.getRect(rail).bottom));
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    });
  }

  // UX round 2 (one home per action): the workout bar above the tabs says
  // a workout is unfinished on every tab, so History's badge and banner,
  // which pointed at it, are gone.
  group('an unfinished workout', () {
    testWidgets('has the workout bar, not a History badge; History lists no banner', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(tester, seed: seedUnfinished);
      expect(historyBadge, findsNothing);
      expect(find.semantics.byLabel('History'), findsOne);
      expect(workoutBar, findsOneWidget);

      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(HistoryScreen), matching: find.textContaining('Resume')),
          findsNothing);
      expect(workoutBar, findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the bar goes once the workout is discarded', (tester) async {
      await pumpApp(tester, seed: seedUnfinished);
      await discardFromBar(tester);
      expect(workoutBar, findsNothing);
    });

    testWidgets('no badge and no bar without one', (tester) async {
      await pumpApp(tester);
      expect(find.byType(Badge), findsNothing);
      expect(workoutBar, findsNothing);
    });

    testWidgets('beside the rail with no workout open, the tab pages and the rail still keep clear of the '
        "system inset (Android's buttons, the home indicator)", (tester) async {
      for (final height in [768.0, 420.0]) {
        await pumpApp(tester, size: Size(1280, height));
        tester.view.padding = const FakeViewPadding(bottom: 48 * 3);
        addTearDown(tester.view.resetPadding);
        await tester.pumpAndSettle();
        expect(workoutBar, findsNothing);
        final home = tester.element(find.byType(HomeScreen));
        expect(MediaQuery.paddingOf(home).bottom, 48, reason: "the list end's clearance counts the inset");
        expect(navClearance(home), greaterThanOrEqualTo(48 + 16));
        expect(tester.getRect(find.byType(NavigationRail)).bottom, lessThanOrEqualTo(height - 48),
            reason: 'at $height dp');
      }
    });

    testWidgets('beside the rail the bar is alone at the bottom, the rail unbadged', (tester) async {
      await pumpApp(tester, size: const Size(1024, 768), seed: seedUnfinished);
      expect(find.descendant(of: find.byType(NavigationRail), matching: find.byType(Badge)), findsNothing);
      expect(workoutBar, findsOneWidget);
      expect(tester.getRect(workoutBar).bottom, lessThanOrEqualTo(768 - 8));
      expect(tester.getRect(workoutBar).left, greaterThan(tester.getRect(find.byType(NavigationRail)).right),
          reason: 'clear of the rail');
    });
  });

  // Owner, 13 Oct: the side menu is gone. Settings is a gear on Home and
  // the rail, in six groups; Measures and photos are in Trends, Exercises
  // in Routines, the guides and About in Settings › Help & about.
  group('Settings, from the gear', () {
    testWidgets("Home's gear opens Settings: six groups, each its own page", (tester) async {
      await pumpApp(tester);
      expect(find.byTooltip('Settings'), findsOneWidget);
      await openSettings(tester);
      for (final g in SettingsGroup.values) {
        expect(find.text(g.title), findsOneWidget, reason: g.name);
      }
      expect(find.text(testLifterName), findsOneWidget, reason: "Account shows the lifter's name");
      await tester.tap(find.text(SettingsGroup.appearance.title));
      await tester.pumpAndSettle();
      expect(find.text('Theme'), findsOneWidget);
    });

    testWidgets("Help's guide row opens the workout's effort guide, in the scale Settings rates in",
        (tester) async {
      final app = await pumpApp(tester);
      await openSettingsGroup(tester, SettingsGroup.help);
      await tester.tap(find.text('RPE guide'));
      await tester.pumpAndSettle();
      expect(find.text('RPE: how hard was that set?'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      await app.settings.setEffortScale(EffortScale.rir);
      await tester.pumpAndSettle();
      await tester.tap(find.text('RIR guide'));
      await tester.pumpAndSettle();
      expect(find.text('RIR: how many reps were left?'), findsOneWidget);
    });

    testWidgets('no side menu, and a swipe from the edge opens nothing', (tester) async {
      await pumpApp(tester);
      final shell = tester.widget<Scaffold>(
          find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first);
      expect(shell.endDrawer, isNull);
      expect(find.byTooltip('Open navigation menu'), findsNothing);
    });

    testWidgets('Settings opens over the tabs and comes back to them', (tester) async {
      await pumpApp(tester);
      await openSettings(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
      expect(shownTab(tester), 0);
    });

    testWidgets("Android's Back on another tab goes to Home first, then leaves the app (F19)", (tester) async {
      await pumpApp(tester);
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Trends')));
      await tester.pumpAndSettle();
      expect(shownTab(tester), 3);
      expect(await tester.binding.handlePopRoute(), isTrue, reason: 'the shell took it');
      await tester.pumpAndSettle();
      expect(shownTab(tester), 0);
      // Nothing took it: the system's Back, which leaves the app.
      expect(await tester.binding.handlePopRoute(), isFalse);
    });

    testWidgets('Back over the tabs closes only the screen pushed over them (F19)', (tester) async {
      await pumpApp(tester);
      await openFromTrendsBody(tester, 'Measures');
      expect(find.byType(BodyScreen), findsOneWidget);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(BodyScreen), findsNothing);
      expect(shownTab(tester), 3, reason: 'still on Trends');
    });

    testWidgets("Trends' body card reaches Measures and Progress photos", (tester) async {
      await pumpApp(tester);
      MainShell.goTo(
          tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
          AppTab.trends);
      await tester.pumpAndSettle();
      final photos = find.text('Photos');
      await tester.scrollUntilVisible(photos, 300, scrollable: find.byType(Scrollable).last);
      expect(find.text('Measures'), findsWidgets);
      await tester.tap(photos);
      await tester.pumpAndSettle();
      expect(find.byType(ProgressPhotosScreen), findsOneWidget);
    });

    testWidgets('About & licences credits free-exercise-db and lists it with the licences',
        (tester) async {
      await pumpApp(tester);
      await openSettingsGroup(tester, SettingsGroup.help);
      await tester.tap(find.text('About & licences'));
      await tester.pumpAndSettle();
      expect(find.byType(AboutDialog), findsOneWidget);
      expect(find.text(AppInfo.name), findsWidgets);
      expect(find.text(AppInfo.exerciseDataCredit), findsOneWidget);

      AppInfo.registerLicenses();
      final packages = await LicenseRegistry.licenses
          .expand((l) => l.packages)
          .where((p) => p == 'free-exercise-db')
          .toList();
      expect(packages, hasLength(1), reason: 'registered once, however often it is opened');
    });
  });
}
