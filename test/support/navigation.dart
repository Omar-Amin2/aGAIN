// Getting around the app as a lifter would, for tests that need Settings.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/settings_button.dart';

import 'harness.dart';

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

/// Trends, then [button] on its body card ('Measures' or 'Photos'), as a
/// lifter reaches Measures (the Progress tab's page) and Progress photos.
Future<void> openFromTrendsBody(WidgetTester tester, String button) async {
  await openProgress(tester, ProgressSegment.trends);
  final trends = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'TrendsScreen');
  final target = find.descendant(of: trends, matching: find.text(button));
  await tester.scrollUntilVisible(target, 300, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
  await tester.tap(target.last);
  await tester.pumpAndSettle();
}

/// Back once, or, from a Settings page, out of Settings altogether (it is
/// two pages deep now: the hub, then a group).
Future<void> backOrLeaveSettings(WidgetTester tester) async {
  if (find.byType(SettingsGroupScreen).evaluate().isNotEmpty) return leaveSettings(tester);
  await tester.pageBack();
  await tester.pumpAndSettle();
}
