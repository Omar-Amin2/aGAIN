import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  // Real glyph widths, for the layout checks.
  setUpAll(loadAppFonts);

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

  /// Opens Settings from Home's avatar.
  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(find.byType(UserAvatar));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
  }

  testWidgets("'Your name' is saved as it is typed and greets the lifter on Home",
      (tester) async {
    final app = await pumpApp(tester, onboarded: false);
    await tester.ensureVisible(find.text('Start training'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start training'));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
    await openSettings(tester);

    final field = find.widgetWithText(TextField, 'Your name');
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await tester.enterText(field, '  Mona Adel ');
    await tester.pump();
    expect(app.settings.displayName, 'Mona Adel');
    expect(app.prefs.getString('profile.displayName'), 'Mona Adel');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Hi, Mona'), findsOneWidget);
    expect(find.text('MA'), findsOneWidget, reason: "the avatar's initials");

    await openSettings(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Your name'), '');
    await tester.pump();
    expect(app.prefs.containsKey('profile.displayName'), isFalse);
  });

  testWidgets('a name change rebuilds what shows the name, not History or Trends',
      (tester) async {
    final start = DateTime(2026, 1, 5, 18).millisecondsSinceEpoch;
    final app = await pumpApp(tester, seed: (db) async {
      await db.insert('workout_sessions', {
        'id': 's', 'date': start, 'duration_seconds': 600, 'finished_at': start + 600000,
        'last_active_at': start + 600000,
      });
      await db.insert('set_entries', {
        'id': 'e', 'session_id': 's', 'exercise_id': 'seed-back-squat', 'actual_reps': 5,
        'actual_weight': 100, 'set_number': 1, 'logged_at': start,
      });
    });
    // The tabs stay built under Settings, so each keystroke would reach them.
    final underHistory = tester
        .elementList(find.descendant(
            of: find.byType(HistoryScreen, skipOffstage: false),
            matching: find.byType(SessionTile, skipOffstage: false),
            skipOffstage: false))
        .toSet();
    expect(underHistory, isNotEmpty, reason: 'History lists the workout');
    final rebuilt = <Element>{};
    debugOnRebuildDirtyWidget = (e, _) => rebuilt.add(e);
    try {
      await app.settings.setDisplayName('Sam');
      await tester.pumpAndSettle();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    final types = rebuilt.map((e) => e.widget.runtimeType).toSet();
    expect(types, contains(HomeScreen), reason: 'the greeting');
    expect(types, isNot(contains(HistoryScreen)));
    expect(types, isNot(contains(TrendsScreen)));
    expect(rebuilt.intersection(underHistory), isEmpty, reason: 'its tiles only show the unit');
    expect(find.text('Hi, Sam'), findsOneWidget);
  });

  testWidgets('the default rest rows set big lifts and other exercises apart', (tester) async {
    final app = await pumpApp(tester);
    await openSettings(tester);
    expect(find.text('Log out'), findsNothing, reason: 'there is no account to leave');

    final longerBig = find.byTooltip('Longer rest for big lifts');
    await tester.ensureVisible(longerBig);
    await tester.pumpAndSettle();
    expect(find.text('2:00'), findsOneWidget);
    expect(find.text('1:30'), findsOneWidget);

    await tester.tap(longerBig);
    await tester.pump();
    await tester.tap(find.byTooltip('Shorter rest for other exercises'));
    await tester.pump();
    expect(app.training.restCompoundSeconds, 135);
    expect(app.training.restOtherSeconds, 75);
    expect(app.prefs.getInt('training.restCompoundSeconds'), 135);
    expect(app.prefs.getInt('training.restOtherSeconds'), 75);
    expect(find.text('2:15'), findsOneWidget);
    expect(find.text('1:15'), findsOneWidget);
    expect(app.prefs.containsKey(TrainingProfile.legacyRestKey), isFalse);
  });

  testWidgets('Welcome and Settings fit a 360 dp phone at text scale 1.3', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, onboarded: false, size: const Size(360, 640));
    await tester.ensureVisible(find.text('Start training'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start training'));
    await tester.pumpAndSettle();
    await openSettings(tester);
    for (final row in [
      'Your name',
      'Back up & sync',
      'What Pro adds, and what stays free',
      'Other exercises',
      'Alert when rest ends',
    ]) {
      await tester.ensureVisible(find.text(row));
      await tester.pumpAndSettle();
    }
    final longer = find.ancestor(
        of: find.byTooltip('Longer rest for other exercises'), matching: find.byType(IconButton));
    expect(tester.getSize(longer), const Size(48, 48));
    // A RenderFlex overflow would have failed the test by now.
  });

  testWidgets("Welcome's Start training is on the first screen of a phone", (tester) async {
    await pumpApp(tester, onboarded: false);
    final button = tester.getRect(find.text('Start training'));
    expect(button.bottom, lessThanOrEqualTo(phoneSize.height));
  });
}
