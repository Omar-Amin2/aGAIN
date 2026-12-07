import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/rest_permission_flow.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/widgets/rest_alert_cards.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// The rest-alert card at the top of the first workout (roadmap §3.12):
/// it replaces the launcher's prompt, asks at most once (shared with
/// P5's onboarding through [RestPermissionFlow]), offers "Exact timing"
/// only where it applies, and never mid-set.
void main() {
  setUpAll(loadAppFonts);

  const ask = 'Hear when rest is over, even with your phone locked.';
  const exact = 'Exact timing (recommended): alerts can be minutes late without it.';

  Future<void> tapAllow(WidgetTester tester) async {
    await tester.tap(find.descendant(of: find.byType(RestPermissionCard), matching: find.text('Allow')));
    await tester.pumpAndSettle();
  }

  Future<void> startAgain(WidgetTester tester) async {
    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
  }

  testWidgets('Start opens the first workout at once; its card asks once, before the first set', (tester) async {
    final app = await pumpApp(tester);
    await app.routines.save(testRoutine, testRoutineItems);
    app.alerts.permissionGate = Completer<void>();

    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget, reason: 'no prompt stands before it');
    expect(app.alerts.permissionRequests, 0);
    expect(find.text(ask), findsOneWidget);

    await tester.tap(find.descendant(of: find.byType(RestPermissionCard), matching: find.text('Allow')));
    await tester.pump();
    expect(app.alerts.permissionRequests, 1);
    expect(app.prefs.getBool(RestStore.permissionAskedKey), isTrue, reason: 'marked before the answer');
    app.alerts.permissionGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(RestPermissionCard, skipOffstage: false), findsOneWidget, reason: 'still before any set');
    expect(find.text(ask), findsNothing, reason: 'answered');
    expect(find.text(exact), findsNothing, reason: 'exact alarms are allowed on this phone');

    // The flow behind P5's onboarding switch knows it was asked.
    final flow = tester.element(find.byType(ActiveSessionScreen)).read<RestPermissionFlow>();
    expect(await flow.run(), RestPermissionOutcome.alreadyAsked);
    expect(app.alerts.permissionRequests, 1);

    await discardFromList(tester, confirm: false);
    await startAgain(tester);
    expect(find.text(ask), findsNothing, reason: 'asked at most once');
    expect(app.alerts.permissionRequests, 1);
  });

  testWidgets('Not now: no prompt, and the card never comes back (nor its exact step)', (tester) async {
    final s = await pumpSession(tester, firstWorkout: true);
    s.alerts.exactAllowed = false;
    expect(find.text(ask), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text(ask), findsNothing);
    expect(s.alerts.permissionRequests, 0);
    expect(s.app.settings.restPermissionAsked, isFalse, reason: 'the OS prompt was never shown');
    expect(s.app.prefs.getBool(RestStore.permissionDeclinedKey), isTrue);

    await discardFromList(tester, confirm: false);
    await startAgain(tester);
    expect(find.text(ask), findsNothing);
    expect(find.text(exact), findsNothing, reason: 'the lifter put the card away');
    expect(s.alerts.permissionRequests, 0);
  });

  testWidgets('denied: the card goes and says what that means', (tester) async {
    final s = await pumpSession(tester, firstWorkout: true);
    s.alerts.grantPermission = false;
    s.alerts.exactAllowed = false;
    await tapAllow(tester);
    expect(find.text(ask), findsNothing);
    expect(find.text(exact), findsNothing, reason: 'no alerts at all: exact timing would change nothing');
    expect(
        find.text("Notifications are off, so rest alerts won't sound, in the app or with the phone locked. "
            'Settings › Workout › Rest & alerts can turn them on.'),
        findsOneWidget);
    // And the way to turn them back on.
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(s.alerts.settingsOpened, 1);
  });

  testWidgets('Android 12+ with exact alarms off: Allow, then "Exact timing", once', (tester) async {
    final s = await pumpSession(tester, firstWorkout: true);
    s.alerts.exactAllowed = false;
    await tapAllow(tester);
    expect(find.text(exact), findsOneWidget);
    await tapAllow(tester);
    expect(s.alerts.exactRequests, 1, reason: 'Alarms & reminders, before any set');
    expect(s.app.prefs.getBool(RestStore.exactAskedKey), isTrue);
    expect(find.text(exact), findsNothing);

    await discardFromList(tester, confirm: false);
    await startAgain(tester);
    expect(find.text(exact), findsNothing, reason: 'offered once');
    expect(s.alerts.exactRequests, 1);
  });

  testWidgets('no "Exact timing" where the phone has no such switch (iOS, Android before 12)', (tester) async {
    final s = await pumpSession(tester, firstWorkout: true);
    s.alerts
      ..exactAllowed = false
      ..exactApplies = false;
    await tapAllow(tester);
    expect(find.text(exact), findsNothing);
    expect(find.text(ask), findsNothing);
    expect(s.app.prefs.getBool(RestStore.exactAskedKey), isNull);
  });

  testWidgets('asked before (onboarding): the next workout offers only "Exact timing", Not now ends it',
      (tester) async {
    final s = await pumpSession(tester, beforeStart: (app) async => app.alerts.exactAllowed = false);
    await tester.pumpAndSettle();
    expect(find.text(ask), findsNothing);
    expect(find.text(exact), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text(exact), findsNothing);
    expect(s.alerts.exactRequests, 0);
    expect(s.app.prefs.getBool(RestStore.exactAskedKey), isTrue);
  });

  testWidgets('logging never asks: the first set takes the card away, and no exact-alarm request is made',
      (tester) async {
    final s = await pumpSession(tester, firstWorkout: true);
    s.alerts.exactAllowed = false;
    expect(find.text(ask), findsOneWidget);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.byType(RestPermissionCard, skipOffstage: false), findsNothing, reason: 'never mid-set');
    await tester.tap(find.text('Log set 2'));
    await tester.pump(const Duration(seconds: 100));
    expect(s.alerts.permissionRequests, 0);
    expect(s.alerts.exactRequests, 0);

    // An undone set doesn't bring it back.
    s.rest.skip();
    s.controller.undoLastLog();
    s.controller.undoLastLog();
    await tester.pump();
    expect(find.byType(RestPermissionCard, skipOffstage: false), findsNothing);
    expect(s.app.settings.restPermissionAsked, isFalse, reason: 'not asked: it waits for the next workout');
  });

  testWidgets('the first set takes the card away without moving the list; its room goes once out of view',
      (tester) async {
    final s = await pumpSession(tester,
        firstWorkout: true, items: [testRoutineItems.single.copyWith(targetSets: 10)]);
    expect(find.text(ask), findsOneWidget);
    final card = find.byType(SessionExerciseCard);
    final top = tester.getTopLeft(card).dy;

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.text(ask), findsNothing, reason: 'nothing asks mid-set');
    expect(tester.getTopLeft(card).dy, top, reason: 'nothing in the list moves (§3.9)');
    final held = tester.getSize(find.byKey(ActiveSessionScreen.heldAlertsKey)).height;
    expect(held, greaterThan(0), reason: "the card's room, empty");
    s.rest.skip();

    // Scrolled partly: it stays.
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    list.position.jumpTo(held / 2);
    await tester.pump();
    expect(find.byKey(ActiveSessionScreen.heldAlertsKey), findsOneWidget);
    // Wholly out of view: it goes, and what is in view stays where it was.
    list.position.jumpTo(held + 20);
    await tester.pump();
    expect(find.byKey(ActiveSessionScreen.heldAlertsKey), findsNothing);
    expect(list.position.pixels, 20);
    expect(tester.getTopLeft(card).dy, top - held - 20);
  });

  testWidgets('asked before, "Exact timing" is there in the first frame: the list never moves for it',
      (tester) async {
    final app = await pumpApp(tester, prefs: {RestStore.permissionAskedKey: true});
    app.alerts
      ..exactAllowed = false
      // A platform call takes a few frames.
      ..statusDelay = const Duration(milliseconds: 60);
    await app.routines.save(testRoutine, testRoutineItems);
    unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: testRoutine));
    for (var i = 0; i < 100 && find.byType(SessionExerciseCard).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text(exact), findsOneWidget, reason: 'worked out before the screen opened');
    final list = find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(ListView));
    double offset() => tester.getTopLeft(find.byType(SessionExerciseCard)).dy - tester.getTopLeft(list).dy;
    final first = offset();
    await tester.pumpAndSettle();
    expect(offset(), first);
    expect(find.text(exact), findsOneWidget);
  });

  testWidgets('with rest alerts off, no card', (tester) async {
    final s = await pumpSession(tester, firstWorkout: true, prefs: {'settings.restAlerts': false});
    expect(find.byType(RestPermissionCard, skipOffstage: false), findsOneWidget, reason: 'its place, empty');
    expect(find.text(ask), findsNothing);
    expect(find.text(exact), findsNothing);
    expect(s.app.settings.restPermissionAsked, isFalse, reason: 'asked once alerts are on');
  });

  testWidgets('a workout resumed with sets in has no card and opens straight away', (tester) async {
    final started = DateTime(2026, 1, 5, 18);
    final app = await pumpApp(tester, seed: (db) async {
      final repo = SessionRepository(db);
      await repo.insertSession(WorkoutSession(id: 'open', date: started, durationSeconds: 0));
      await repo.insertSet(const SetEntry(
          id: 'set-1',
          sessionId: 'open',
          exerciseId: 'seed-back-squat',
          actualReps: 5,
          actualWeight: 100,
          setNumber: 1));
    });
    unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsOneWidget);
    expect(find.text('Log set 2'), findsOneWidget);
    expect(find.byType(RestPermissionCard, skipOffstage: false), findsNothing);
    expect(find.text(ask), findsNothing);
    expect(app.alerts.permissionRequests, 0);
  });
}
