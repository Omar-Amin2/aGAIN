import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/onboarding/onboarding_question_page.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  // Real glyph widths, for the layout checks.
  setUpAll(loadAppFonts);

  testWidgets('Settings opens cleanly and the rest-alerts switch saves', (tester) async {
    final app = await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.workout);
    await revealInSettings(tester, find.text('Rest timer & alerts'));
    await tester.tap(find.text('Rest timer & alerts'));
    await tester.pumpAndSettle();
    expect(find.text('Rest & alerts'), findsOneWidget);
    expect(app.settings.restAlerts, isTrue);

    final alerts = find.widgetWithText(SwitchListTile, 'Alert when rest ends');
    await tester.ensureVisible(alerts);
    await tester.pumpAndSettle();
    await tester.tap(alerts);
    await tester.pumpAndSettle();
    expect(app.settings.restAlerts, isFalse);
    expect(app.prefs.getBool('settings.restAlerts'), isFalse);
  });

  testWidgets('Keep screen awake is in Settings › Workout too: off, the next workout lets the screen sleep',
      (tester) async {
    final app = await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.workout);
    final awake = find.widgetWithText(SwitchListTile, 'Keep screen awake');
    await revealInSettings(tester, awake);
    await tester.tap(awake);
    await tester.pumpAndSettle();
    expect(app.settings.keepScreenAwake, isFalse);
    expect(app.prefs.getBool('settings.keepScreenAwake'), isFalse);
    await leaveSettings(tester);

    await app.routines.save(testRoutine, testRoutineItems);
    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine,
        ),
      );
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(app.screenAwake.calls, isEmpty, reason: 'never kept on');
  });

  testWidgets("'Your name' is saved as it is typed and greets the lifter on Home",
      (tester) async {
    final app = await pumpApp(tester, onboarded: false);
    await skipOnboardingFromWelcome(tester);
    expect(find.text('Hello'), findsOneWidget);
    await openSettingsGroup(tester, SettingsGroup.account);

    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'Your name');
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await tester.enterText(field, '  Mona Adel ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(app.settings.displayName, 'Mona Adel');
    expect(app.prefs.getString('profile.displayName'), 'Mona Adel');

    await leaveSettings(tester);
    expect(find.text('Hi, Mona'), findsOneWidget);

    await openSettingsGroup(tester, SettingsGroup.account);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Your name'), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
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
            matching: find.byType(HistoryCalendar, skipOffstage: false),
            skipOffstage: false,
            ),
          )
        .toSet();
    expect(underHistory, isNotEmpty, reason: 'History keeps its calendar mounted',
      );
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
    expect(rebuilt.intersection(underHistory), isEmpty, reason: 'the calendar does not use the lifter name',
      );
    expect(find.text('Hi, Sam'), findsOneWidget);
  });

  testWidgets('the default rest rows set big lifts and other exercises apart', (tester) async {
    final app = await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.workout);
    await revealInSettings(tester, find.text('Rest timer & alerts'));
    await tester.tap(find.text('Rest timer & alerts'));
    await tester.pumpAndSettle();
    expect(find.text('Log out'), findsNothing, reason: 'there is no account to leave');

    // Each opens the rest picker: its stepper, the presets and Done.
    Future<void> step(String row, String button) async {
      await tester.ensureVisible(find.text(row));
      await tester.pumpAndSettle();
      await tester.tap(find.text(row));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(button));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
    }

    await tester.ensureVisible(find.text('Other exercises'));
    await tester.pumpAndSettle();
    expect(find.text('2:00'), findsOneWidget);
    expect(find.text('1:30'), findsOneWidget);

    await step('Big lifts', 'Longer rest');
    await step('Other exercises', 'Shorter rest');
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
    await skipOnboardingFromWelcome(tester);
    for (final (group, rows) in [
      (SettingsGroup.account, ['Your name', 'Sign in or create an account', 'AGAIN Pro', 'About you', 'Height', 'Birth year']),
      (SettingsGroup.data, ['Offline backup files (.wtbackup)', 'Erase all data on this phone']),
      (SettingsGroup.units, ['Preset', 'Workout weights', 'Body weight', 'Height', 'Body measurements']),
      (SettingsGroup.workout, ['Gyms & equipment', 'Body weight in volume', 'Rate each set', 'Keep screen awake']),
    ]) {
      await openSettingsGroup(tester, group);
      for (final row in rows) {
        await revealInSettings(tester, find.text(row));
      }
      if (group == SettingsGroup.workout) {
        await revealInSettings(tester, find.text('Rest timer & alerts'));
        await tester.tap(find.text('Rest timer & alerts'));
        await tester.pumpAndSettle();
        final restScroll = find.byType(Scrollable).last;
        for (final row in ['Other exercises', 'Alert when rest ends', 'Sound', 'Play on silent mode']) {
          await tester.scrollUntilVisible(find.text(row), 200, scrollable: restScroll);
          await tester.pumpAndSettle();
        }
        await tester.scrollUntilVisible(
          find.bySemanticsLabel('Other exercises, 1 minute 30 seconds, change'),
          -200,
          scrollable: restScroll,
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(find.bySemanticsLabel('Other exercises, 1 minute 30 seconds, change')).height,
            greaterThanOrEqualTo(48));
        await tester.pageBack();
        await tester.pumpAndSettle();
      } else {
        await leaveSettings(tester);
      }
    }
    // Back on Workout, check the page's last row.
    await revealInSettings(tester, find.text('Strength charts'));
    // A RenderFlex overflow would have failed the test by now.
  });

  // The 13 Oct regroup left "Settings › Training", "› Backup", "› Data" and
  // "› Body profile" in the copy, none of them a page. Every path the app
  // writes must start at a real group (settingsPath builds them).
  test("every 'Settings › …' in the app's copy names a Settings group", () {
    final groups = {for (final g in SettingsGroup.values) g.title};
    // The phone's own Settings, in the rest alert's help and the import's
    // (Hevy's own language, F136); and the AI apps', where Plan with AI says
    // to add the connector (Claude's Connectors, ChatGPT's Apps & Connectors).
    const phone = {'Apps', 'Battery', 'Notifications', 'Hevy', 'Connectors'};
    final path = RegExp(r"Settings › ([^'\n]*)");
    final stale = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final filePath = f.path.replaceAll(r'\', '/');
      if (!filePath.endsWith('.dart') || filePath.contains('lib/l10n/')) continue;
      for (final line in f.readAsLinesSync()) {
        if (line.trimLeft().startsWith('//')) continue;
        for (final m in path.allMatches(line)) {
          final rest = m[1]!;
          if (![...groups, ...phone].any(rest.startsWith)) stale.add('$filePath: Settings › $rest');
        }
      }
    }
    expect(stale, isEmpty);
    expect(settingsPath(SettingsGroup.data, 'Add a shared routine'), 'Settings › Backup & data › Add a shared routine');
  });

  testWidgets("Language's first choice is System, as Mode's is", (tester) async {
    await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.appearance);
    await revealInSettings(tester, find.text('English'));
    expect(find.text('System'), findsNWidgets(2), reason: 'Mode, then Language');
    expect(find.text('Phone'), findsNothing, reason: 'wrong on a tablet, unclear in English');
  });

  testWidgets("Welcome's Get started is on the first screen of a phone", (tester) async {
    await pumpApp(tester, onboarded: false);
    final button = tester.getRect(find.text('Get started'));
    expect(button.bottom, lessThanOrEqualTo(phoneSize.height));
  });

  // F225: the questions, and the plan's routine names, come in the language
  // of that moment, so Welcome offers the other one.
  testWidgets("Welcome switches to Arabic and back; back to the phone's own is System", (tester) async {
    await L10n.init();
    addTearDown(L10n.reset);
    final app = await pumpApp(tester, onboarded: false);
    await tester.tap(find.text('العربية'));
    await tester.pumpAndSettle();
    expect(L10n.isArabic, isTrue);
    expect(app.prefs.getString(SettingsController.languageKey), 'arabic');
    expect(find.text(tr('Get started')), findsOneWidget);
    expect(find.text('Get started'), findsNothing);
    expect(Directionality.of(tester.element(find.byType(WelcomeScreen))), TextDirection.rtl);
    final button = tester.getRect(find.text(tr('Get started')));
    expect(button.bottom, lessThanOrEqualTo(phoneSize.height), reason: 'on the first screen in Arabic too');
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(L10n.isArabic, isFalse);
    expect(app.prefs.getString(SettingsController.languageKey), 'system', reason: 'an English phone: it follows it again');
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('a language switch after backing out of the questions opens no question by itself', (tester) async {
    await L10n.init();
    addTearDown(L10n.reset);
    final app = await pumpApp(tester, onboarded: false);
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingQuestionPage), findsOneWidget);
    expect(app.training.onboardingStarted, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingQuestionPage), findsNothing);
    await tester.tap(find.text('العربية'));
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeScreen), findsOneWidget);
    expect(find.byType(OnboardingQuestionPage), findsNothing);
  },
  );
}
