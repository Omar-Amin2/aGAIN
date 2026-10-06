import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/common.dart';

import '../support/harness.dart';

void main() {
  testWidgets('Settings opens cleanly and the rest-alerts switch saves', (tester) async {
    final app = await pumpApp(tester);
    await tester.tap(find.byType(UserAvatar)); // Home's "Profile and settings"
    await tester.pumpAndSettle();
    // A framework error (e.g. a ListTile painting under a glass fill) would
    // have failed the test by now.
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(app.settings.restAlerts, isTrue);

    final alerts = find.widgetWithText(SwitchListTile, 'Alert when rest ends');
    await tester.ensureVisible(alerts);
    await tester.pumpAndSettle();
    await tester.tap(alerts);
    await tester.pumpAndSettle();
    expect(app.settings.restAlerts, isFalse);
    expect(app.prefs.getBool('settings.restAlerts'), isFalse);
  });
}
