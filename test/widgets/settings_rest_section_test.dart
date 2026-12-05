import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/rest_permission_flow.dart';
import 'package:workout_tracker/services/rest_sounds.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/rest_alert_cards.dart';
import 'package:workout_tracker/widgets/rest_timer_settings.dart';
import 'package:workout_tracker/widgets/settings_primitives.dart';

import '../support/contrast.dart';
import '../support/fake_live_activities.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

/// Settings › Rest timer (roadmap §3.12): the master switch greys the rest
/// of the section and ends a rest under way; the default, warm-up and
/// before-next rests are stored where the resolver reads them; the alert's
/// status line says what the phone allows and asks through the one
/// permission flow (at most once across this section, the workout's card
/// and onboarding); "Exact timing" and the lock-screen countdown exist on
/// Android only, where iOS has the workout's Live Activity (P8) on the same
/// switch; the permissions are read again whenever the app comes back; and
/// every switch reaches a running rest at once.
void main() {
  setUpAll(loadAppFonts);

  const comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];
  const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  const blockedLine = 'Blocked in the phone\'s settings, so rest alerts won\'t show.';
  const notAskedLine = 'Not asked yet. Allow notifications to hear it with the phone locked.';
  const cardAsk = 'Hear when rest is over, even with your phone locked.';

  final section = find.byType(RestTimerSettings);

  /// A finder inside the section only (Settings has other rows and buttons).
  Finder inSection(Finder f) => find.descendant(of: section, matching: f);

  Finder readinessAction(String label) =>
      find.descendant(of: find.byType(PermissionReadinessCard), matching: find.widgetWithText(TextButton, label));

  Finder valueRow(String semantics) => find.bySemanticsLabel(semantics);

  Future<void> reveal(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  }

  /// The whole section, every row, as Settings › Rest & alerts and the
  /// workout's sheet open it.
  Future<void> openRestSettings(WidgetTester tester) async {
    await openSettings(tester);
    unawaited(Navigator.of(tester.element(find.byType(SettingsScreen))).push(MaterialPageRoute<void>(
      builder: (_) => SettingsPageScaffold(title: 'Rest & alerts', child: ListView(children: const [RestTimerSettings()])),
    )));
    await tester.pumpAndSettle();
    await revealInSettings(tester, inSection(find.widgetWithText(SwitchListTile, 'Rest timer')));
  }

  Future<void> tapSwitch(WidgetTester tester, String title) async {
    final tile = inSection(find.widgetWithText(SwitchListTile, title));
    await reveal(tester, tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  SwitchListTile switchTile(WidgetTester tester, String title) =>
      tester.widget<SwitchListTile>(inSection(find.widgetWithText(SwitchListTile, title)));

  /// Opens a value row's picker and picks [preset] there ("3:00", "Off").
  Future<void> pickPreset(WidgetTester tester, String row, String preset) async {
    await reveal(tester, valueRow(row));
    await tester.tap(valueRow(row));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget, reason: 'the rest picker is up');
    await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.text(preset)));
    await tester.pumpAndSettle();
  }

  Future<void> tapSegment(WidgetTester tester, String label) async {
    final segment = inSection(find.text(label));
    await reveal(tester, segment);
    await tester.tap(segment);
    await tester.pumpAndSettle();
  }

  group('the master switch', () {
    testWidgets('persists, and greys out rows 2–4 (nothing in them responds); the alert rows stay live',
        (tester) async {
      final app = await pumpApp(tester);
      app.alerts.exactAllowed = false;
      await openRestSettings(tester);
      expect(switchTile(tester, 'Rest timer').value, isTrue);
      expect(find.text('Starts by itself after each set you log'), findsOneWidget);

      await tapSwitch(tester, 'Rest timer');
      expect(app.settings.restTimersEnabled, isFalse);
      expect(app.prefs.getBool('settings.restTimersEnabled'), isFalse);
      expect(find.text('Off: no rest starts by itself. The hourglass in a workout still starts one, which alerts as '
          'Sounds & alerts says.'), findsOneWidget);

      // 2–4: the rest values and "Before next exercise".
      for (final label in [
        'Big lifts, 2 minutes, change',
        'Other exercises, 1 minute 30 seconds, change',
        'Warm-up rest, 1 minute, change',
      ]) {
        await reveal(tester, valueRow(label));
        expect(tester.getSemantics(valueRow(label)), isSemantics(isEnabled: false, isButton: true),
            reason: label);
        await tester.tap(valueRow(label), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.text('Done'), findsNothing, reason: 'no picker opens from $label');
      }
      final segmented = tester.widget<GlassSegmented<Object?>>(inSection(find.byWidgetPredicate(
          (w) => w is GlassSegmented && w.values.length == 3)));
      expect(segmented.onChanged, isNull);
      await tapSegment(tester, 'Off');
      expect(app.prefs.containsKey('training.restBeforeNextSeconds'), isFalse);
      // 5–10: a rest started by hand (the hourglass) alerts, buzzes, plays on
      // silent and shows on the lock screen as they say, so they stay live.
      expect(switchTile(tester, 'Alert when rest ends').onChanged, isNotNull);
      expect(switchTile(tester, 'Vibrate').onChanged, isNotNull);
      expect(switchTile(tester, 'Play on silent mode').onChanged, isNotNull);
      expect(switchTile(tester, 'Workout on the lock screen').onChanged, isNotNull);
      final allow = readinessAction('Allow');
      await reveal(tester, allow);
      expect(tester.widget<TextButton>(allow).onPressed, isNotNull);
      await tapSwitch(tester, 'Workout on the lock screen');
      expect(app.settings.restLockScreen, isFalse);
      await tapSwitch(tester, 'Workout on the lock screen');

      // And back.
      await tapSwitch(tester, 'Rest timer');
      expect(app.prefs.getBool('settings.restTimersEnabled'), isTrue);
      expect(switchTile(tester, 'Alert when rest ends').onChanged, isNotNull);
      expect(tester.getSemantics(valueRow('Big lifts, 2 minutes, change')), isSemantics(isEnabled: true));
    });

    testWidgets('Play on silent mode (S-51) stays enabled when Rest timer is off and alerts are on; disables only when alerts are off',
        (tester) async {
      final app = await pumpApp(tester, prefs: {'settings.restTimersEnabled': false});
      await openRestSettings(tester);
      expect(switchTile(tester, 'Play on silent mode').value, isTrue);
      expect(switchTile(tester, 'Play on silent mode').onChanged, isNotNull,
          reason: 'manual rests still alert on silent mode');
      await tapSwitch(tester, 'Play on silent mode');
      expect(app.settings.restOnSilent, isFalse);
      expect(app.prefs.getBool('settings.restOnSilent'), isFalse);

      await tapSwitch(tester, 'Alert when rest ends');
      expect(switchTile(tester, 'Play on silent mode').onChanged, isNull,
          reason: 'disabled strictly when restAlerts is off');
    });

    testWidgets('"Compact rest bar" persists, and stays on hand with the timer off', (tester) async {
      final app = await pumpApp(tester, prefs: {'settings.restTimersEnabled': false});
      await openRestSettings(tester);
      expect(switchTile(tester, 'Compact rest bar').value, isFalse);
      expect(switchTile(tester, 'Compact rest bar').onChanged, isNotNull, reason: 'a rest started by hand uses it');
      await tapSwitch(tester, 'Compact rest bar');
      expect(app.settings.compactRestBar, isTrue);
      expect(app.prefs.getBool('settings.compactRestBar'), isTrue);
    });

    testWidgets('a reload (after "Erase all data") reads the switch again', (tester) async {
      final app = await pumpApp(tester, prefs: {'settings.restTimersEnabled': false});
      await openRestSettings(tester);
      expect(switchTile(tester, 'Rest timer').value, isFalse);
      await app.prefs.remove('settings.restTimersEnabled');
      app.settings.reload();
      await tester.pumpAndSettle();
      expect(switchTile(tester, 'Rest timer').value, isTrue);
    });
  });

  group('the rest times', () {
    testWidgets('Intermediate and Advanced set big lifts and other exercises apart, with presets', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'advanced'});
      await openRestSettings(tester);
      expect(find.text('For new routines and freeform workouts.'), findsOneWidget);
      // Advanced: 3:00 and 2:00 until set.
      expect(valueRow('Big lifts, 3 minutes, change'), findsOneWidget);
      expect(valueRow('Other exercises, 2 minutes, change'), findsOneWidget);

      await pickPreset(tester, 'Big lifts, 3 minutes, change', '5:00');
      expect(app.prefs.getInt('training.restCompoundSeconds'), 300);
      expect(app.prefs.containsKey('training.restOtherSeconds'), isFalse, reason: 'only big lifts moved');
      await pickPreset(tester, 'Other exercises, 2 minutes, change', '1:00');
      expect(app.training.restOtherSeconds, 60);
      expect(valueRow('Other exercises, 1 minute, change'), findsOneWidget);

      // A default rest is never Off (design/rest.md §7): the hourglass in a
      // workout always has something to start.
      for (final row in ['Big lifts, 5 minutes, change', 'Other exercises, 1 minute, change']) {
        await reveal(tester, valueRow(row));
        await tester.tap(valueRow(row));
        await tester.pumpAndSettle();
        expect(find.descendant(of: find.byType(ChoiceChip), matching: find.text('Off')), findsNothing, reason: row);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('a value stepped and closed with the X is kept; stepped there and back, nothing is stored',
        (tester) async {
      final app = await pumpApp(tester);
      await openRestSettings(tester);
      await reveal(tester, valueRow('Big lifts, 2 minutes, change'));
      await tester.tap(valueRow('Big lifts, 2 minutes, change'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Longer rest'));
      await tester.pump();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(app.prefs.getInt('training.restCompoundSeconds'), 135);
      expect(valueRow('Big lifts, 2 minutes 15 seconds, change'), findsOneWidget);

      await reveal(tester, valueRow('Other exercises, 1 minute 30 seconds, change'));
      await tester.tap(valueRow('Other exercises, 1 minute 30 seconds, change'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Longer rest'));
      await tester.pump();
      await tester.tap(find.byTooltip('Shorter rest'));
      await tester.pump();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(app.prefs.containsKey('training.restOtherSeconds'), isFalse, reason: 'it still follows the level');
    });

    testWidgets('a Beginner gets one value, which sets both, and sees a big-lift rest set before', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await openRestSettings(tester);
      expect(inSection(find.text('Big lifts')), findsNothing);
      expect(inSection(find.text('Other exercises')), findsNothing);
      expect(valueRow('Default rest, 1 minute 30 seconds, change'), findsOneWidget);
      expect(find.textContaining('Big lifts rest'), findsNothing, reason: '90/90: nothing hidden');

      await pickPreset(tester, 'Default rest, 1 minute 30 seconds, change', '2:00');
      expect(app.prefs.getInt('training.restCompoundSeconds'), 120);
      expect(app.prefs.getInt('training.restOtherSeconds'), 120);
      await tester.tap(valueRow('Default rest, 2 minutes, change'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(ChoiceChip), matching: find.text('Off')), findsNothing,
          reason: 'a default rest is never Off');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // A big-lift rest of its own (set at another level) isn't hidden.
      await app.training.setRest(compound: 180);
      await tester.pumpAndSettle();
      expect(find.text('Big lifts rest 3:00. Changing this sets both.'), findsOneWidget);
      // The flag decides, not the level.
      await app.training.setFlag(Feature.restControls, true);
      await tester.pumpAndSettle();
      expect(valueRow('Big lifts, 3 minutes, change'), findsOneWidget);
      expect(valueRow('Other exercises, 2 minutes, change'), findsOneWidget);
    });

    // A rest set here outlives a level change (decisions.md, P5), so it says
    // what the level's is, and gives a way back.
    testWidgets("a rest of their own names the level's, and Use {level} rest goes back to it", (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await openRestSettings(tester);
      expect(inSection(find.textContaining('default:')), findsNothing, reason: "the level's own values");
      expect(inSection(find.text('Use Beginner rest')), findsNothing);
      await pickPreset(tester, 'Default rest, 1 minute 30 seconds, change', '2:00');
      expect(inSection(find.text('Beginner default: 1:30')), findsOneWidget);

      await app.training.setLevel(ExperienceLevel.advanced);
      await tester.pumpAndSettle();
      expect(valueRow('Big lifts, 2 minutes, change'), findsOneWidget, reason: 'kept through the switch');
      expect(inSection(find.text('Advanced default: 3:00')), findsOneWidget, reason: 'under Big lifts');
      expect(inSection(find.text('Advanced default: 2:00')), findsNothing, reason: 'Other is 2:00 already');
      final use = inSection(find.widgetWithText(AdaptiveTextButton, 'Use Advanced rest'));
      await reveal(tester, use);
      // Greyed out with the timer off, as the rows are.
      await app.settings.setRestTimersEnabled(false);
      await tester.pumpAndSettle();
      expect(tester.widget<AdaptiveTextButton>(use).onPressed, isNull);
      await app.settings.setRestTimersEnabled(true);
      await tester.pumpAndSettle();
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(valueRow('Big lifts, 3 minutes, change'), findsOneWidget);
      expect(valueRow('Other exercises, 2 minutes, change'), findsOneWidget);
      expect(app.prefs.containsKey('training.restCompoundSeconds'), isFalse);
      expect(app.prefs.containsKey('training.restOtherSeconds'), isFalse);
      expect(use, findsNothing, reason: 'nothing of their own left');
      expect(inSection(find.textContaining('default:')), findsNothing);
    });

    testWidgets("a legacy 90/90 at Intermediate: only big lifts differ from the level's", (tester) async {
      await pumpApp(tester, prefs: {
        'training.level': 'intermediate',
        'training.restCompoundSeconds': 90,
        'training.restOtherSeconds': 90,
      });
      await openRestSettings(tester);
      expect(inSection(find.text('Intermediate default: 2:00')), findsOneWidget);
      expect(inSection(find.text('Intermediate default: 1:30')), findsNothing);
      expect(inSection(find.widgetWithText(AdaptiveTextButton, 'Use Intermediate rest')), findsOneWidget);
    });

    testWidgets('warm-up rest, with the stepper and Off', (tester) async {
      final app = await pumpApp(tester);
      await openRestSettings(tester);
      const row = 'Warm-up rest, 1 minute, change';
      await reveal(tester, valueRow(row));
      await tester.tap(valueRow(row));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Longer rest'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(app.prefs.getInt('training.warmupRestSeconds'), 75);
      await pickPreset(tester, 'Warm-up rest, 1 minute 15 seconds, change', 'Off');
      expect(app.prefs.getInt('training.warmupRestSeconds'), 0);
      expect(app.training.warmupRestSeconds, 0);
    });

    testWidgets('"Before next exercise": Off persists 0, Same as sets removes the key, Custom has its own time',
        (tester) async {
      final app = await pumpApp(tester);
      await openRestSettings(tester);
      const key = 'training.restBeforeNextSeconds';
      expect(app.prefs.containsKey(key), isFalse, reason: 'Same as sets until chosen');

      await tapSegment(tester, 'Off');
      expect(app.prefs.getInt(key), 0);
      expect(app.training.restBeforeNextSeconds, 0);

      await tapSegment(tester, 'Same as sets');
      expect(app.prefs.containsKey(key), isFalse);
      expect(app.training.restBeforeNextSeconds, isNull);

      // Custom starts at a big lift's rest, and its row opens the picker
      // (no Off there: Off is its own choice).
      expect(valueRow('Rest before the next exercise, 2 minutes, change'), findsNothing);
      await tapSegment(tester, 'Custom');
      expect(app.prefs.getInt(key), 120);
      await reveal(tester, valueRow('Rest before the next exercise, 2 minutes, change'));
      await tester.tap(valueRow('Rest before the next exercise, 2 minutes, change'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(ChoiceChip), matching: find.text('Off')), findsNothing);
      await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.text('3:00')));
      await tester.pumpAndSettle();
      expect(app.prefs.getInt(key), 180);

      // Off, then Custom again: the time chosen before.
      await tapSegment(tester, 'Off');
      await tapSegment(tester, 'Custom');
      expect(app.prefs.getInt(key), 180);
    });
  });

  group('PermissionReadinessCard (S-48, S-52, S-54)', () {
    testWidgets('allowed: readiness card disappears completely', (tester) async {
      await pumpApp(tester);
      await openRestSettings(tester);
      expect(inSection(find.text('Open settings')), findsNothing);
      expect(inSection(find.text('Allow')), findsNothing, reason: 'exact alarms are allowed too');
      expect(find.descendant(of: find.byType(PermissionReadinessCard), matching: find.byType(Text)), findsNothing);
    });

    testWidgets('not asked yet: Allow asks once, through the flow, and the card disappears', (tester) async {
      final app = await pumpApp(tester);
      app.alerts.notificationsShown = false;
      await openRestSettings(tester);
      await reveal(tester, find.text(notAskedLine));
      await tester.tap(readinessAction('Allow'));
      await tester.pumpAndSettle();
      expect(app.alerts.permissionRequests, 1);
      expect(app.settings.restPermissionAsked, isTrue);
      expect(find.text(notAskedLine), findsNothing, reason: 'card disappears once allowed');
    });

    testWidgets('blocked: single Open settings for alerts + lock screen, and disappears when app comes back',
        (tester) async {
      final app = await pumpApp(tester, prefs: {RestStore.permissionAskedKey: true});
      app.alerts.grantPermission = false;
      await openRestSettings(tester);
      await reveal(tester, find.text(blockedLine));
      expect(inSection(find.text('Allow')), findsNothing, reason: 'the OS never asks twice');
      expect(readinessAction('Open settings'), findsOneWidget, reason: 'deduplicated across S-48 and S-54');

      await tester.tap(readinessAction('Open settings'));
      await tester.pumpAndSettle();
      expect(app.alerts.settingsOpened, 1);
      expect(app.alerts.permissionRequests, 0);

      // Turned on in the phone's settings, then back to the app.
      app.alerts.grantPermission = true;
      final checks = app.alerts.permissionChecks;
      lifecycle(tester, leave);
      lifecycle(tester, comeBack);
      await tester.pumpAndSettle();
      expect(app.alerts.permissionChecks, greaterThan(checks), reason: 're-checked on resumed');
      expect(find.text(blockedLine), findsNothing);
    });

    testWidgets("Android's lock-screen notifications off with alerts off: single Open settings; gone once allowed or "
        'with the switch off', (tester) async {
      const lockLine = 'Notifications are off for this app, so the lock screen shows nothing.';
      // Alerts off: lock screen still needs notifications.
      final app = await pumpApp(tester, prefs: {'settings.restAlerts': false});
      app.alerts.notificationsShown = false;
      await openRestSettings(tester);
      await reveal(tester, find.text(lockLine));
      expect(inSection(find.text(lockLine)), findsOneWidget);
      await tester.tap(readinessAction('Open settings'));
      await tester.pumpAndSettle();
      expect(app.alerts.settingsOpened, 1, reason: "the app's notification page");
      expect(app.alerts.permissionRequests, 0);

      await app.settings.setRestLockScreen(false);
      await tester.pumpAndSettle();
      expect(inSection(find.text(lockLine)), findsNothing, reason: 'nothing to show anyway');
      await app.settings.setRestLockScreen(true);
      await tester.pumpAndSettle();
      expect(inSection(find.text(lockLine)), findsOneWidget);

      // Turned on in the phone's settings, then back to the app.
      app.alerts.notificationsShown = true;
      lifecycle(tester, leave);
      lifecycle(tester, comeBack);
      await tester.pumpAndSettle();
      expect(inSection(find.text(lockLine)), findsNothing);
    });

    testWidgets('consolidates notifications and exact timing into one PermissionReadinessCard', (tester) async {
      final app = await pumpApp(tester, prefs: {RestStore.permissionAskedKey: true});
      app.alerts
        ..grantPermission = false
        ..exactAllowed = false;
      await openRestSettings(tester);
      expect(find.byType(PermissionReadinessCard), findsOneWidget);
      expect(find.text(blockedLine), findsOneWidget);
      expect(find.text('Off: alerts can be minutes late.'), findsOneWidget);
      expect(readinessAction('Open settings'), findsOneWidget);
      expect(readinessAction('Allow'), findsOneWidget);
    });
  });

  group('asked at most once', () {
    testWidgets('across Settings, the workout\'s card and onboarding', (tester) async {
      final app = await pumpApp(tester);
      app.alerts.notificationsShown = false;
      app.alerts.grantPermission = false;
      await app.routines.save(testRoutine, testRoutineItems);
      await openRestSettings(tester);
      await reveal(tester, find.text(notAskedLine));
      await tester.tap(readinessAction('Allow'));
      await tester.pumpAndSettle();
      expect(app.alerts.permissionRequests, 1);
      expect(find.text(blockedLine), findsOneWidget, reason: 'denied: now only the phone\'s settings can');

      // P5's onboarding switch runs the same flow.
      final flow = tester.element(section).read<RestPermissionFlow>();
      expect(await flow.run(), RestPermissionOutcome.alreadyAsked);

      // The first workout's card doesn't ask again.
      await leaveSettings(tester);
      unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(find.text(cardAsk), findsNothing);
      expect(app.alerts.permissionRequests, 1);
    });

    testWidgets('the card first: Settings then offers no Allow', (tester) async {
      final s = await pumpSession(tester, firstWorkout: true);
      s.alerts.grantPermission = false;
      await tester.tap(find.descendant(of: find.byType(RestPermissionCard), matching: find.text('Allow')));
      await tester.pumpAndSettle();
      expect(s.alerts.permissionRequests, 1);
      await discardFromList(tester, confirm: false);

      await openRestSettings(tester);
      await reveal(tester, find.text(blockedLine));
      expect(inSection(find.text('Allow')), findsNothing);
      // Off and on again: still no second prompt.
      await tapSwitch(tester, 'Alert when rest ends');
      await tapSwitch(tester, 'Alert when rest ends');
      expect(s.alerts.permissionRequests, 1);
    });

    testWidgets("the card's Not now asked nothing: Settings says so and its Allow shows the prompt, once",
        (tester) async {
      // iOS lists no Notifications switch for an app that never asked, so
      // "Blocked … Open settings" would be a dead end there.
      final s = await pumpSession(tester, firstWorkout: true);
      s.alerts.notificationsShown = false;
      await tester.tap(find.descendant(of: find.byType(RestPermissionCard), matching: find.text('Not now')));
      await tester.pumpAndSettle();
      await discardFromList(tester, confirm: false);

      await openRestSettings(tester);
      await reveal(tester, find.text(notAskedLine));
      expect(find.text(blockedLine), findsNothing);
      await tester.tap(readinessAction('Allow'));
      await tester.pumpAndSettle();
      expect(s.alerts.permissionRequests, 1);
      expect(find.text(notAskedLine), findsNothing);
      final flow = tester.element(section).read<RestPermissionFlow>();
      expect(await flow.run(), RestPermissionOutcome.alreadyAsked, reason: 'still once');
    });

    testWidgets("the card's Not now, then alerts off and on in Settings: that shows the prompt", (tester) async {
      final s = await pumpSession(tester, firstWorkout: true);
      s.alerts.notificationsShown = false;
      await tester.tap(find.descendant(of: find.byType(RestPermissionCard), matching: find.text('Not now')));
      await tester.pumpAndSettle();
      await discardFromList(tester, confirm: false);
      await openRestSettings(tester);
      await tapSwitch(tester, 'Alert when rest ends');
      expect(s.alerts.permissionRequests, 0, reason: 'turned off');
      await tapSwitch(tester, 'Alert when rest ends');
      expect(s.alerts.permissionRequests, 1);
    });

    testWidgets('turning alerts on when never asked shows the prompt, once', (tester) async {
      final app = await pumpApp(tester, prefs: {'settings.restAlerts': false});
      app.alerts.notificationsShown = false;
      await openRestSettings(tester);
      await tapSwitch(tester, 'Alert when rest ends');
      expect(app.settings.restAlerts, isTrue);
      expect(app.alerts.permissionRequests, 1);
      expect(find.text(notAskedLine), findsNothing);
      await tapSwitch(tester, 'Alert when rest ends');
      await tapSwitch(tester, 'Alert when rest ends');
      expect(app.alerts.permissionRequests, 1);
    });
  });

  group('exact timing', () {
    testWidgets('logging never asks for it; Settings\' Allow opens it, whenever asked', (tester) async {
      final s = await pumpSession(tester);
      s.alerts.exactAllowed = false;
      for (var i = 1; i <= 3; i++) {
        await tester.tap(find.text('Log set $i'));
        await tester.pumpAndSettle();
        s.rest.skip();
        await tester.pumpAndSettle();
      }
      expect(s.alerts.exactRequests, 0, reason: 'never mid-workout');
      expect(find.byType(RestPermissionCard), findsNothing, reason: 'its offer went with the first set');
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();

      await openRestSettings(tester);
      final allow = readinessAction('Allow');
      await reveal(tester, find.text('Off: alerts can be minutes late.'));
      s.alerts.exactAllowed = true;
      await tester.tap(allow);
      await tester.pumpAndSettle();
      expect(s.alerts.exactRequests, 1);
      expect(s.app.prefs.getBool(RestStore.exactAskedKey), isTrue);
      expect(find.text('Off: alerts can be minutes late.'), findsNothing);
    });

    // The alert service reports no exact-alarm answer below Android 12
    // (rest_alert_service_test), as on iOS.
    testWidgets('only where the phone has the switch: none on Android 11', (tester) async {
      final app = await pumpApp(tester);
      app.alerts
        ..exactApplies = false
        ..exactAllowed = false;
      await openRestSettings(tester);
      await reveal(tester, inSection(find.text('Workout on the lock screen')));
      expect(inSection(find.text('Exact timing')), findsNothing);
    });

    testWidgets('hidden from readiness card when alerts are off: it is only about the alert', (tester) async {
      final app = await pumpApp(tester, prefs: {'settings.restAlerts': false});
      app.alerts.exactAllowed = false;
      await openRestSettings(tester);
      expect(find.text('Off: alerts can be minutes late.'), findsNothing);
      expect(readinessAction('Allow'), findsNothing);
    });
  });

  group('the sound and vibration (P7)', () {
    Finder soundRow(String sound) => valueRow('Sound, $sound, change');
    final picker = find.byType(RestSoundPicker);

    Future<void> openPicker(WidgetTester tester, String current) async {
      await openRestSettings(tester);
      await reveal(tester, soundRow(current));
      await tester.tap(soundRow(current));
      await tester.pumpAndSettle();
    }

    testWidgets("Sound opens the picker; a tap picks and plays it; the alerts follow", (tester) async {
      final app = await pumpApp(tester);
      await openPicker(tester, 'Phone\'s default');
      expect(find.text('Rest-over sound'), findsOneWidget);
      expect(find.descendant(of: picker, matching: find.byType(RadioListTile<RestSound>)),
          findsNWidgets(RestSound.values.length));
      for (final s in RestSound.values) {
        expect(find.descendant(of: picker, matching: find.text(s.label)), findsOneWidget, reason: s.label);
      }

      // The sound already picked plays too (a radio row alone would do
      // nothing), and stays picked.
      await tester.tap(find.descendant(of: picker, matching: find.text('Phone\'s default')));
      await tester.pumpAndSettle();
      expect(app.alerts.previews, [const RestAlertSound(RestSound.phone)]);
      expect(app.settings.restSound, RestSound.phone);

      await tester.tap(find.descendant(of: picker, matching: find.text('Round bell')));
      await tester.pumpAndSettle();
      expect(app.settings.restSound, RestSound.roundBell);
      expect(app.prefs.getString('settings.restSound'), 'round_bell');
      expect(app.alerts.previews.last, const RestAlertSound(RestSound.roundBell), reason: 'heard, through the alert');
      expect(app.alerts.sound, const RestAlertSound(RestSound.roundBell), reason: 'the next alert uses it');
      expect(find.textContaining('Nothing to hear'), findsNothing);

      // Another one: still open, so sounds can be compared; tapped again,
      // heard again.
      await tester.tap(find.descendant(of: picker, matching: find.text('Plates')));
      await tester.pumpAndSettle();
      expect(app.alerts.previews.last.sound, RestSound.plates);
      await tester.tap(find.descendant(of: picker, matching: find.text('Plates')));
      await tester.pumpAndSettle();
      expect([for (final p in app.alerts.previews) p.sound],
          [RestSound.phone, RestSound.roundBell, RestSound.plates, RestSound.plates]);
      expect(app.settings.restSound, RestSound.plates, reason: 'never unpicked');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(soundRow('Plates'), findsOneWidget);

      // Kept, and read back after a reload.
      app.settings.reload();
      expect(app.settings.restAlertSound, const RestAlertSound(RestSound.plates));
    });

    testWidgets('says why there is nothing to hear when notifications are off', (tester) async {
      final app = await pumpApp(tester);
      app.alerts.previewPlays = false;
      await openPicker(tester, 'Phone\'s default');
      await tester.tap(find.descendant(of: picker, matching: find.text('Chime')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nothing to hear'), findsOneWidget);
      expect(app.settings.restSound, RestSound.chime, reason: 'picked all the same');
      // A screen reader says it as it appears (the focus stays on the row).
      expect(
          find.ancestor(
              of: find.textContaining('Nothing to hear'),
              matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true)),
          findsOneWidget);
    });

    testWidgets('Sound is greyed out with settings.restAlerts off', (tester) async {
      await pumpApp(tester, prefs: {'settings.restAlerts': false});
      await openRestSettings(tester);
      await reveal(tester, soundRow('Phone\'s default'));
      await tester.tap(soundRow('Phone\'s default'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(picker, findsNothing);
      expect(tester.getSemantics(soundRow('Phone\'s default')), isSemantics(isEnabled: false, isButton: true));
    });

    testWidgets('with the timer off, Sound and Vibrate still set what a rest started by hand does', (tester) async {
      final app = await pumpApp(tester, prefs: {'settings.restTimersEnabled': false});
      await openRestSettings(tester);
      await reveal(tester, soundRow('Phone\'s default'));
      expect(tester.getSemantics(soundRow('Phone\'s default')), isSemantics(isEnabled: true, isButton: true));
      await tester.tap(soundRow('Phone\'s default'));
      await tester.pumpAndSettle();
      expect(picker, findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tapSwitch(tester, 'Vibrate');
      expect(app.prefs.getBool('settings.restVibrate'), isFalse);
      expect(app.alerts.sound, const RestAlertSound(RestSound.phone, vibrate: false));
    });

    testWidgets('Vibrate persists and reaches the alerts', (tester) async {
      final app = await pumpApp(tester);
      await openRestSettings(tester);
      expect(switchTile(tester, 'Vibrate').value, isTrue);
      expect(inSection(find.text('When rest is over, in the app and on the lock screen')), findsOneWidget);
      await tapSwitch(tester, 'Vibrate');
      expect(app.settings.restVibrate, isFalse);
      expect(app.prefs.getBool('settings.restVibrate'), isFalse);
      expect(app.alerts.sound, const RestAlertSound(RestSound.phone, vibrate: false));
    });

    testWidgets('with Vibrate off, a workout\'s rest ends without the buzz', (tester) async {
      final haptics = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') haptics.add(call.arguments as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await FakeClock().run(() async {
        final s = await pumpSession(tester, prefs: {'settings.restVibrate': false});
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        haptics.clear();
        await tester.pump(const Duration(seconds: 91));
        expect(s.rest.isOvertime, isTrue);
        expect(haptics.where((h) => h == 'HapticFeedbackType.heavyImpact'), isEmpty);
        s.rest.skip();
      });
    });

    testWidgets("iOS: Vibrate says the locked phone follows its own settings", (tester) async {
      await pumpApp(tester);
      await openRestSettings(tester);
      await reveal(tester, inSection(find.text('Vibrate')));
      expect(inSection(find.textContaining('iOS follows its Sounds & Haptics settings')), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('the picker at 200% on a 360 × 640 phone, and its tap targets', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final semantics = tester.ensureSemantics();
      await pumpApp(tester, size: const Size(360, 640));
      await openPicker(tester, 'Phone\'s default');
      for (final s in RestSound.values) {
        final row = find.descendant(of: picker, matching: find.text(s.label));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        expect(tester.getRect(row).right, lessThanOrEqualTo(360), reason: s.label);
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await tester.ensureVisible(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      semantics.dispose();
      // A RenderFlex overflow would have failed the test by now.
    });
  });

  testWidgets("iOS: no Exact timing, and the lock-screen switch is the workout's Live Activity", (tester) async {
    final phone = FakeLiveActivities();
    final app = await pumpApp(tester, liveActivities: phone);
    app.alerts.exactApplies = false;
    await openRestSettings(tester);
    await reveal(tester, inSection(find.text('Alert when rest ends')));
    expect(inSection(find.text('Exact timing')), findsNothing);
    expect(inSection(find.text('Workout on the lock screen')), findsNothing, reason: "Android's notification");
    expect(readinessAction('Open settings'), findsNothing);

    await reveal(tester, inSection(find.text(liveActivityTitle)));
    expect(switchTile(tester, liveActivityTitle).value, isTrue);
    expect(find.textContaining('Live Activities are off'), findsNothing, reason: 'shown: nothing to say');

    await tapSwitch(tester, liveActivityTitle);
    expect(app.settings.restLockScreen, isFalse);
    expect(app.prefs.getBool('settings.restLockScreen'), isFalse);
    await tapSwitch(tester, liveActivityTitle);
    expect(app.settings.restLockScreen, isTrue);

    // The card shows the workout with the rest timer off too.
    await tapSwitch(tester, 'Rest timer');
    expect(switchTile(tester, liveActivityTitle).onChanged, isNotNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets("iOS: Live Activities off in the phone's settings, or none on this iPhone: the readiness card or row says so",
      (tester) async {
    final phone = FakeLiveActivities(allowed: false);
    await pumpApp(tester, liveActivities: phone);
    await openRestSettings(tester);
    const off = 'Live Activities are off for this app in the phone\'s settings, so the lock screen shows none.';
    await reveal(tester, inSection(find.text(off)));
    final open = readinessAction('Open settings');
    await reveal(tester, open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(phone.settingsOpened, 1);

    // Turned on there: the line goes when the app comes back.
    phone.allowed = true;
    lifecycle(tester, leave);
    lifecycle(tester, comeBack);
    await tester.pumpAndSettle();
    expect(find.text(off), findsNothing);

    // With the switch off there is nothing to say.
    phone.allowed = false;
    lifecycle(tester, leave);
    lifecycle(tester, comeBack);
    await tester.pumpAndSettle();
    await tapSwitch(tester, liveActivityTitle);
    expect(find.text(off), findsNothing);
    await tapSwitch(tester, liveActivityTitle);
    expect(find.text(off), findsOneWidget);

    phone.allowed = null;
    lifecycle(tester, leave);
    lifecycle(tester, comeBack);
    await tester.pumpAndSettle();
    expect(find.text('Live Activities need iOS 16.1 or later.'), findsOneWidget);
    expect(find.text(off), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('iOS: the Live Activity row and readiness card at 200% on a 360 × 640 phone, with its tap targets',
      (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: const Size(360, 640), liveActivities: FakeLiveActivities(allowed: false));
    await openRestSettings(tester);
    for (final f in [
      inSection(find.widgetWithText(SwitchListTile, liveActivityTitle)),
      inSection(find.textContaining('Live Activities are off')),
      readinessAction('Open settings'),
    ]) {
      await reveal(tester, f);
      final rect = tester.getRect(f);
      expect(rect.left, greaterThanOrEqualTo(0), reason: '$f');
      expect(rect.right, lessThanOrEqualTo(360), reason: '$f');
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    }
    semantics.dispose();
    // A RenderFlex overflow would have failed the test by now.
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  group('a running rest follows every switch at once', () {
    LiveWorkout live(WidgetTester tester) => tester.element(find.byType(MainShell)).read<LiveWorkout>();

    /// Logs set 1 (a 1:30 rest) and minimises the workout to the tabs, from
    /// where Settings opens.
    Future<SessionHarness> restingMinimised(WidgetTester tester) async {
      final s = await pumpSession(tester);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      expect(s.alerts.calls.last, 'schedule 90s Back Squat');
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      expect(live(tester).keeping, isTrue);
      return s;
    }

    testWidgets('Rest timer off skips the minimised rest and cancels its alert', (tester) async {
      final s = await restingMinimised(tester);
      await openRestSettings(tester);
      await tapSwitch(tester, 'Rest timer');
      expect(s.alerts.calls.last, 'cancel');
      expect(s.alerts.end, isNull);
      expect(s.app.prefs.containsKey(RestStore.activeKey), isFalse, reason: 'no rest to restore');

      // Back in the workout: no rest, and the next set starts none.
      await leaveSettings(tester);
      unawaited(resumeWorkout(tester.element(find.byType(MainShell)), s.app.history.inProgress.single));
      await tester.pumpAndSettle();
      expect(s.rest.phase, RestPhase.idle);
      await tester.tap(find.text('Log set 2'));
      await tester.pump();
      expect(s.alerts.calls.last, 'cancel');
    });

    testWidgets('alerts off and on, and the lock-screen countdown, follow at once', (tester) async {
      final s = await restingMinimised(tester);
      await openRestSettings(tester);
      await tapSwitch(tester, 'Alert when rest ends');
      expect(s.alerts.calls.last, 'cancel', reason: 'resync took the alert down');
      await tapSwitch(tester, 'Alert when rest ends');
      expect(s.alerts.calls.last, startsWith('schedule'), reason: 'and put it back');
      expect(s.alerts.end, isNotNull);

      await tapSwitch(tester, 'Workout on the lock screen');
      expect(s.app.settings.restLockScreen, isFalse);
      lifecycle(tester, leave);
      expect(s.alerts.ongoing, isNull, reason: 'no countdown with the phone locked');
      expect(s.alerts.end?.inApp, isFalse, reason: 'the heads-up alert still goes');
      lifecycle(tester, comeBack);
      await tester.pumpAndSettle();
      await tapSwitch(tester, 'Workout on the lock screen');
      lifecycle(tester, leave);
      expect(s.alerts.ongoing, isNotNull);
      lifecycle(tester, comeBack);
      await tester.pumpAndSettle();
    });

    group('a rest an earlier run left (the app was closed mid-rest)', () {
      Future<AppHarness> killedMidRest(WidgetTester tester) async {
        final app = await pumpApp(tester);
        final now = clock.now();
        final end = now.add(const Duration(minutes: 2));
        final date = now.subtract(const Duration(minutes: 20));
        await app.sessions.insertSession(WorkoutSession(id: 'earlier', date: date, durationSeconds: 0));
        await app.sessions.insertSet(SetEntry(
            id: 'earlier-1', sessionId: 'earlier', exerciseId: 'seed-back-squat', actualReps: 5,
            actualWeight: 100, setNumber: 1, loggedAt: date.add(const Duration(minutes: 1))));
        await app.history.load();
        await app.prefs.setString(
            RestStore.activeKey,
            jsonEncode(RestSnapshot(
                    sessionId: 'earlier', phase: RestPhase.running, totalSeconds: 180, endsAt: end,
                    title: 'Back Squat')
                .toJson()));
        // What the OS still holds from the killed run.
        app.alerts.setEnd(RestEndAlert(endsAt: end, exercise: 'Back Squat', inApp: false));
        await tester.pumpAndSettle();
        expect(live(tester).keeping, isFalse);
        return app;
      }

      testWidgets('Rest timer off takes its alarm and snapshot down', (tester) async {
        final app = await killedMidRest(tester);
        await openRestSettings(tester);
        await tapSwitch(tester, 'Rest timer');
        expect(app.alerts.calls.last, 'cancel');
        expect(app.alerts.end, isNull);
        expect(app.prefs.containsKey(RestStore.activeKey), isFalse);
      });

      testWidgets('alerts off take its alarm down; the rest itself stays for the workout', (tester) async {
        final app = await killedMidRest(tester);
        await openRestSettings(tester);
        await tapSwitch(tester, 'Alert when rest ends');
        expect(app.alerts.calls.last, 'cancel');
        expect(app.prefs.containsKey(RestStore.activeKey), isTrue);
        // Nothing else to do for a switch turned on.
        await tapSwitch(tester, 'Alert when rest ends');
        expect(app.alerts.calls.last, 'cancel');
      });

      testWidgets('with the timer off (a rest started by hand), alerts off take only its alarm down',
          (tester) async {
        final app = await killedMidRest(tester);
        await app.settings.setRestTimersEnabled(false);
        await openRestSettings(tester);
        await tapSwitch(tester, 'Alert when rest ends');
        expect(app.alerts.calls.last, 'cancel');
        expect(app.prefs.containsKey(RestStore.activeKey), isTrue, reason: 'only the timer switch ends it');
      });
    });
  });

  group('accessibility', () {
    testWidgets('every row at 200% on a 360 × 640 phone, nothing cut off or overflowing', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester,
          size: const Size(360, 640), prefs: {'training.restBeforeNextSeconds': 150});
      app.alerts
        ..notificationsShown = false
        ..exactAllowed = false;
      await openRestSettings(tester);
      for (final f in [
        inSection(find.widgetWithText(SwitchListTile, 'Rest timer')),
        valueRow('Big lifts, 2 minutes, change'),
        valueRow('Other exercises, 1 minute 30 seconds, change'),
        valueRow('Warm-up rest, 1 minute, change'),
        // Segments that stack, not three cutting "Same as sets" short.
        inSection(find.descendant(
            of: find.byWidgetPredicate((w) => w is SegmentedButton && w.direction == Axis.vertical),
            matching: find.text('Same as sets'))),
        valueRow('Rest before the next exercise, 2 minutes 30 seconds, change'),
        inSection(find.text('Alert when rest ends')),
        find.text(notAskedLine),
        valueRow('Sound, Phone\'s default, change'),
        inSection(find.text('Vibrate')),
        inSection(find.text('Play on silent mode')),
        inSection(find.text('Exact timing')),
        inSection(find.text('Workout on the lock screen')),
      ]) {
        await reveal(tester, f);
        final rect = tester.getRect(f);
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$f');
        expect(rect.right, lessThanOrEqualTo(360), reason: '$f');
      }
      for (final value in ['2:00', '1:30', '1:00', '2:30']) {
        final text = tester.renderObject<RenderParagraph>(
            inSection(find.descendant(of: find.byType(DecoratedBox), matching: find.text(value))).first);
        expect(text.didExceedMaxLines, isFalse, reason: value);
      }
      // A RenderFlex overflow would have failed the test by now.
    });

    for (final timersOn in [true, false]) {
      testWidgets('tap targets and labels, timer ${timersOn ? 'on' : 'off'}, with every button up',
          (tester) async {
        final semantics = tester.ensureSemantics();
        final app = await pumpApp(tester, prefs: {
          'settings.restTimersEnabled': timersOn,
          'training.restBeforeNextSeconds': 150,
          RestStore.permissionAskedKey: true,
        });
        app.alerts
          ..grantPermission = false
          ..exactAllowed = false;
        await openRestSettings(tester);
        for (final f in [
          inSection(find.widgetWithText(SwitchListTile, 'Rest timer')),
          inSection(find.text('Warm-up rest')),
          inSection(find.text('Alert when rest ends')),
          valueRow('Sound, Phone\'s default, change'),
          inSection(find.text('Play on silent mode')),
          inSection(find.text('Workout on the lock screen')),
        ]) {
          await reveal(tester, f);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        }
        semantics.dispose();
      });
    }

    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('${palette.name} (${palette.brightness.name}): the section\'s text reads at 4.5:1',
          (tester) async {
        final app = await pumpApp(tester, prefs: {
          'settings.theme': palette.id,
          SettingsController.themeModeKey: palette.brightness.name,
          'training.restBeforeNextSeconds': 150,
        });
        app.alerts
          ..notificationsShown = false
          ..exactAllowed = false;
        await openRestSettings(tester);
        final shown = tester.element(section).palette;
        expect((shown.id, shown.brightness), (palette.id, palette.brightness));
        await reveal(tester, find.text(notAskedLine));
        expectReadableText(tester, inSection(find.byType(Text)), palette);

        // Blocked state in PermissionReadinessCard.
        await app.settings.rest.markPermissionAsked();
        app.alerts.notificationsShown = null;
        app.alerts.grantPermission = false;
        lifecycle(tester, leave);
        lifecycle(tester, comeBack);
        await tester.pumpAndSettle();
        expectReadableText(tester, find.text(blockedLine), palette);
        expectReadableText(
          tester,
          find.descendant(of: readinessAction('Open settings'), matching: find.byType(Text)),
          palette,
        );
        app.alerts.grantPermission = true;
        app.alerts.exactAllowed = true;
        lifecycle(tester, leave);
        lifecycle(tester, comeBack);
        await tester.pumpAndSettle();
        expect(find.text(blockedLine), findsNothing);
        expectReadableText(tester, inSection(find.byType(Text)), palette);
      });
    }
  });

  testWidgets('Settings › Workout › Rest & alerts renders the 3 cards (Rest timer, Sounds & alerts, Lock screen) and readiness card',
      (tester) async {
    final app = await pumpApp(tester);
    app.alerts.exactAllowed = false;
    await openSettingsGroup(tester, SettingsGroup.workout);
    await revealInSettings(tester, find.text('Rest timer & alerts'));
    await tester.tap(find.text('Rest timer & alerts'));
    await tester.pumpAndSettle();
    expect(find.byType(PermissionReadinessCard), findsOneWidget);
    expect(find.descendant(of: find.byType(SectionLabel), matching: find.text('Rest timer')), findsOneWidget);
    expect(find.descendant(of: find.byType(SectionLabel), matching: find.text('Sounds & alerts')), findsOneWidget);
    expect(find.descendant(of: find.byType(SectionLabel), matching: find.text('Lock screen')), findsOneWidget);
    await revealInSettings(tester, find.text('Compact rest bar'));
    await revealInSettings(tester, find.text('Play on silent mode'));
    await revealInSettings(tester, find.text('Workout on the lock screen'));
  });
}
