// Getting around the app as a lifter would, for tests that need Settings.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/settings_button.dart';

import 'harness.dart';

/// Opens the exercise library the way the app does (owner, 5 Dec: no
/// longer a tab): the Programs tab, then its header's Exercises.
Future<void> openExercises(WidgetTester tester) async {
  final bar = find.descendant(of: find.byType(GlassNavBar), matching: find.text('Programs'));
  await tester.tap(bar.evaluate().isNotEmpty
      ? bar
      : find.descendant(of: find.byType(GlassNavRail), matching: find.text('Programs')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(RoutinesScreen.exercisesKey));
  await tester.pumpAndSettle();
  expect(find.byType(ExerciseLibraryScreen), findsOneWidget);
}

/// Opens Settings the way the app does: the gear on Home (or the rail).
Future<void> openSettings(WidgetTester tester) async {
  await tester.tap(find.byType(SettingsButton).first);
  await tester.pumpAndSettle();
  expect(find.byType(SettingsScreen), findsOneWidget);
}

/// Opens Settings, then [group]'s page.
Future<void> openSettingsGroup(WidgetTester tester, SettingsGroup group) async {
  await openSettings(tester);
  // The lifter's card, then the groups (the account's page is the card):
  // at large text the last ones are below the fold, not built until
  // scrolled near.
  final row = group == SettingsGroup.account ? find.byKey(SettingsScreen.accountKey) : find.text(group.title);
  await tester.scrollUntilVisible(row, 200,
      scrollable: find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
  expect(find.byType(SettingsGroupScreen), findsOneWidget);
}

/// Back out of Settings, however deep, to the tabs.
Future<void> leaveSettings(WidgetTester tester) async {
  while (find.byType(SettingsPageScaffold).evaluate().isNotEmpty) {
    await tester.pageBack();
    await tester.pumpAndSettle();
  }
}

/// Scrolls the Settings page open now until [target] shows: a long page
/// (Workout) builds its lower cards only when scrolled near.
Future<void> revealInSettings(WidgetTester tester, Finder target, {double delta = 200}) async {
  if (find.byType(SettingsGroupScreen).evaluate().isEmpty && find.byType(SettingsScreen).evaluate().isEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    return;
  }
  final page = find.byType(SettingsGroupScreen).evaluate().isNotEmpty
      ? find.byType(SettingsGroupScreen)
      : find.byType(SettingsScreen);
  await tester.scrollUntilVisible(target, delta,
      scrollable: find.descendant(of: page, matching: find.byType(Scrollable)).first);
  await tester.pumpAndSettle();
}

/// Opens Progress's Measures page and, for 'Photos', the progress photos
/// from its header (Trends' body card that opened both went on 22 Oct).
Future<void> openFromMeasures(WidgetTester tester, String button) async {
  await openProgress(tester, ProgressSegment.measures);
  if (button == 'Photos') {
    await tester.tap(find.byTooltip('Progress photos'));
    await tester.pumpAndSettle();
  }
}

/// Back once, or, from a Settings page, out of Settings altogether (it is
/// two pages deep now: the hub, then a group).
Future<void> backOrLeaveSettings(WidgetTester tester) async {
  if (find.byType(SettingsGroupScreen).evaluate().isNotEmpty) return leaveSettings(tester);
  await tester.pageBack();
  await tester.pumpAndSettle();
}
