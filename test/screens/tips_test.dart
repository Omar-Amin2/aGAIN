// First-time tips (owner, 11 Oct): one at a time where the gesture is used,
// each once, never over the rest countdown or with the rest-alert card, all
// off with one switch, and listed in Settings › Tips & gestures.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/screens/free_promise_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/tips_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/state/tips.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/tip_card.dart';

import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/workouts.dart';

const _on = {Tips.enabledKey: true};

void main() {
  testWidgets('the workout shows one tip at a time, each once; PREVIOUS only with a last time', (tester) async {
    final s = await pumpSession(tester, prefs: _on);
    expect(find.byType(TipCard), findsOneWidget, reason: 'never two at once');
    expect(find.text(Tip.swipeSet.text), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text(Tip.setType.text), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text(Tip.previous.text), findsNothing, reason: 'no last time to copy yet');
    expect(find.text(Tip.best.text), findsNothing, reason: 'no best to show yet');
    expect(find.text(Tip.cardMenu.text), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text(Tip.pause.text), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.byType(TipCard), findsNothing);
    expect(s.app.prefs.getStringList(Tips.seenKey), unorderedEquals(['swipeSet', 'setType', 'cardMenu', 'pause']));
  });

  testWidgets('with a last time, holding PREVIOUS for the best is taught after tapping it', (tester) async {
    await pumpSession(tester,
        prefs: {..._on, Tips.seenKey: ['swipeSet', 'setType']},
        beforeStart: (app) => logFinished(app, null, ago: const Duration(days: 2)));
    expect(find.text(Tip.previous.text), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text(Tip.best.text), findsOneWidget);
  });

  testWidgets('a rest counting down hides the tip; it comes back after, not marked seen', (tester) async {
    final s = await pumpSession(tester, prefs: _on);
    await tester.tap(find.text('Log set 1'));
    await tester.pumpAndSettle();
    expect(s.rest.isRunning, isTrue);
    expect(find.byType(TipCard), findsNothing);
    s.rest.skip();
    await tester.pumpAndSettle();
    expect(find.text(Tip.swipeSet.text), findsOneWidget);
    expect(s.app.prefs.getStringList(Tips.seenKey), isNull);
  });

  testWidgets('not beside the rest-alert card of a first workout', (tester) async {
    await pumpSession(tester, prefs: _on, firstWorkout: true);
    expect(find.textContaining('Hear when rest is over'), findsOneWidget);
    expect(find.byType(TipCard), findsNothing);
  });

  testWidgets(
    'Routines shows its tip; History shows the calendar date logging hint', (tester) async {
    final app = await pumpApp(tester, prefs: _on);
    await app.routines.save(testRoutine, testRoutineItems);
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Programs')));
    await tester.pumpAndSettle();
    expect(find.text(Tip.routineMenu.text), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text(Tip.routineMenu.text), findsNothing);

    final day = DateTime.now().subtract(const Duration(days: 2));
    await app.sessions.insertSession(WorkoutSession(
        id: 'w', date: day, durationSeconds: 600, finishedAt: day.add(const Duration(minutes: 10)),
        ),
      );
    await app.sessions.insertSet(const SetEntry(
        id: 'w-1', sessionId: 'w', exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100, setNumber: 1,
        ),
      );
    await app.history.load();
    MainShell.openProgress(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        ProgressSegment.history,
      );
      await tester.pumpAndSettle();
      expect(find.text('Tap a date to log a workout'), findsNothing);
      expect(find.text('Log a past workout'), findsNothing,
          reason: 'History is now a read-only workout calendar');
  });

  testWidgets('Settings › Tips & gestures lists every tip; Show tips off, then Show tips again', (tester) async {
    final app = await pumpApp(tester, prefs: {..._on, Tips.seenKey: ['swipeSet']});
    await openSettingsGroup(tester, SettingsGroup.help);
    final row = find.text('Tips & gestures');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(TipsScreen), findsOneWidget);
    for (final tip in Tip.values) {
      expect(find.text(tip.text), findsOneWidget, reason: tip.name);
    }
    // Below the eight tips.
    await tester.scrollUntilVisible(find.text('Show tips'), 200,
        scrollable: find.descendant(of: find.byType(TipsScreen), matching: find.byType(Scrollable)).first);
    await tester.tap(find.text('Show tips'));
    await tester.pumpAndSettle();
    expect(app.settings.tips.enabled, isFalse);
    expect(app.settings.tips.next(Tip.workout), isNull);

    await tester.ensureVisible(find.text('Show tips again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show tips again'));
    await tester.pumpAndSettle();
    expect(app.settings.tips.enabled, isTrue);
    expect(app.settings.tips.next(Tip.workout), Tip.swipeSet, reason: 'seen ones show again');
    expect(find.text('Tips will show again.'), findsOneWidget);
  });

  group('set types off (a Beginner): no tip teaching the set-number tap (F177)', () {
    const beginner = {..._on, 'training.level': 'beginner'};

    testWidgets('the workout skips it, unseen, and shows it once set types are on', (tester) async {
      final s = await pumpSession(tester, prefs: beginner);
      expect(find.text(Tip.swipeSet.text), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text(Tip.setType.text), findsNothing);
      expect(find.text(Tip.cardMenu.text), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(s.app.prefs.getStringList(Tips.seenKey), unorderedEquals(['swipeSet', 'cardMenu']));

      await s.app.training.setFlag(Feature.setTypePicker, true);
      await tester.pumpAndSettle();
      expect(find.text(Tip.setType.text), findsOneWidget);
    });

    testWidgets('Tips & gestures says it is off, with the way to Training settings', (tester) async {
      await pumpApp(tester, prefs: beginner);
      tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.tips);
      await tester.pumpAndSettle();
      expect(find.text(Tip.setType.text), findsOneWidget, reason: 'every tip still listed');
      expect(find.text('Off at your level.'), findsOneWidget);
      await tester.tap(find.text('Change in Training settings'));
      await tester.pumpAndSettle();
      expect(find.byType(TrainingSettingsScreen), findsOneWidget);
    });

    testWidgets('at Intermediate there is no such line', (tester) async {
      await pumpApp(tester, prefs: _on);
      tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.tips);
      await tester.pumpAndSettle();
      expect(find.text('Off at your level.'), findsNothing);
      expect(find.text('Change in Training settings'), findsNothing);
    });
  });

  group('Settings › Help & about', () {
    testWidgets('lists Guides, Support & legal, What stays free, About version, and quiet footer', (tester) async {
      await pumpApp(tester);
      await openSettingsGroup(tester, SettingsGroup.help);
      expect(find.text('Guides'), findsOneWidget);
      expect(find.text('Tips & gestures'), findsOneWidget);
      expect(find.text('RPE guide'), findsOneWidget);
      expect(find.text('What stays free'), findsOneWidget);
      expect(find.text('Support & legal'), findsOneWidget);
      expect(find.text('Privacy policy'), findsOneWidget);
      expect(find.text('Terms of use'), findsOneWidget);
      expect(find.text('About & licences'), findsOneWidget);
      expect(find.text('${AppInfo.name} · Version ${AppInfo.version.split('+').first}'), findsOneWidget);

      await tester.tap(find.text('What stays free'));
      await tester.pumpAndSettle();
      expect(find.byType(FreePromiseScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('About & licences'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('About & licences'));
      await tester.pumpAndSettle();
      expect(find.text(AppInfo.version), findsOneWidget);
    });
  });
}
