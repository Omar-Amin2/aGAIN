// Getting around the app as a lifter would, for tests that need a screen
// behind the drawer.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/main_drawer.dart';

/// Opens the drawer from the first avatar button (Home's header, or the
/// tablet rail's).
Future<void> openDrawer(WidgetTester tester) async {
  await tester.tap(find.byType(MenuAvatarButton).first);
  await tester.pumpAndSettle();
  expect(find.byType(MainDrawer), findsOneWidget);
}

/// Opens Settings the way the app does: avatar, then Settings in the drawer.
Future<void> openSettings(WidgetTester tester) async {
  await openDrawer(tester);
  await tester.tap(find.descendant(of: find.byType(Drawer), matching: find.text('Settings')));
  await tester.pumpAndSettle();
  expect(find.byType(SettingsScreen), findsOneWidget);
}
