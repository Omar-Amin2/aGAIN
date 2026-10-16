// First-time tips (owner, 11 Oct): one at a time where the gesture is used,
// each once, never over the rest countdown or with the rest-alert card, all
// off with one switch, and listed in Settings › Tips & gestures.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/tips_screen.dart';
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

  testWidgets('Routines shows its tip once there is a routine; History its calendar tip', (tester) async {
    final app = await pumpApp(tester, prefs: _on);
    await app.routines.save(testRoutine, testRoutineItems);
    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
    await tester.pumpAndSettle();
    expect(find.text(Tip.routineMenu.text), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text(Tip.routineMenu.text), findsNothing);

    final day = DateTime.now().subtract(const Duration(days: 2));
    await app.sessions.insertSession(WorkoutSession(
        id: 'w', date: day, durationSeconds: 600, finishedAt: day.add(const Duration(minutes: 10))));
    await app.sessions.insertSet(const SetEntry(
        id: 'w-1', sessionId: 'w', exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100, setNumber: 1));
    await app.history.load();
    MainShell.goTo(
        tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
        AppTab.history);
    await tester.pumpAndSettle();
    expect(find.text(Tip.pastDay.text), findsNothing, reason: 'only on the calendar');
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text(Tip.pastDay.text), findsOneWidget);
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
}
