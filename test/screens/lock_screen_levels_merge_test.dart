// P7's lock-screen rest buttons and rest sounds with P5a's levels and
// onboarding and P8's v6 data (decisions.md "Merge: main into p7"): the
// lock screen's Complete set logs what the workout's row shows (a program's
// targets, a Beginner's fresh draft), as v6-valid rows; a hold planned by
// its time (0 reps, which the workout can't log while TimedSets is off)
// gets no Complete set and a tap on an older button logs nothing, while a
// bodyweight set logs its reps; onboarding's one prompt finds the alert's
// channels already made for Settings' sound; Settings › Rest timer's Sound
// and Vibrate sit with a Beginner's one Default rest and the Training row at
// 200% text. From the merge's review: a freeform exercise past its planned
// sets completes the set after the last, live and after a kill, and a
// workout with no set stored yet stays at launch for the set the lock screen
// kept.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;
import 'package:workout_tracker/screens/settings/gym_settings_page.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/main.dart' show linkRestSoundToSettings;
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/onboarding/onboarding_question_page.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/rest_action_bridge.dart' show restActionFallback;
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/services/rest_permission_flow.dart';
import 'package:workout_tracker/services/rest_sounds.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/widgets/rest_alert_cards.dart';
import 'package:workout_tracker/widgets/rest_timer_settings.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/fake_notifications.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

/// Records which Android channels the app had when the OS prompt showed.
class _PromptGateway extends FakeNotificationsGateway {
  final channelsAtPrompt = <Set<String>>[];

  @override
  Future<bool> requestPermission() {
    channelsAtPrompt.add({...androidChannels});
    return super.requestPermission();
  }
}

void main() {
  setUpAll(loadAppFonts);

  const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  List<RestActionKind> buttons(FakeRestAlerts alerts) => [for (final (k, _) in alerts.ongoing!.actions) k];

  /// The set rows [sessionId] has in the database, oldest first.
  Future<List<Map<String, Object?>>> setRows(Database db, String sessionId) =>
      db.query('set_entries', where: 'session_id = ?', whereArgs: [sessionId], orderBy: 'rowid');

  /// Every row meets v6's CHECKs the way the workout writes them: reps, and
  /// no time or distance (0 is stored as NULL).
  void expectV6Rows(List<Map<String, Object?>> rows) {
    for (final row in rows) {
      expect(row['actual_reps'] as int, greaterThan(0), reason: '$row');
      expect(row['actual_weight'] as num, greaterThanOrEqualTo(0), reason: '$row');
      expect(row['duration_seconds'], isNull, reason: '$row');
      expect(row['distance_m'], isNull, reason: '$row');
    }
  }

  group("the lock screen's Complete set logs what the row shows", () {
    testWidgets("a Beginner's first program workout after onboarding: one prompt, then the program's targets",
        (tester) async {
      final app = await pumpApp(tester, onboarded: false, librarySeed: bundledLibrary, size: const Size(600, 1000));
      for (final label in ['Get started', "I'm new", '3', 'Full gym', 'Start Full Body A now']) {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pump(OnboardingQuestionPage.advanceDelay);
        await tester.pumpAndSettle();
      }
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(app.alerts.permissionRequests, 1, reason: "the plan page's alert switch, before the workout");
      expect(find.byType(RestPermissionCard), findsNothing);
      expect(app.alerts.sound, app.settings.restAlertSound, reason: "the alerts carry Settings' sound");
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;

      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      lifecycle(tester, leave);
      final shown = c.nextUpLabel(app.settings.unit)!;
      expect(shown, 'Leg Press · Set 2 · 8 × 40 kg', reason: "B1's leg press, 8–12 from 40 kg (roadmap §4.6)");
      expect(app.alerts.ongoing!.body, 'Next: $shown');
      expect(buttons(app.alerts), [RestActionKind.complete, RestActionKind.plus15, RestActionKind.skip]);

      app.alerts.tapOngoing(RestActionKind.complete);
      await tester.pump();
      final press = c.exercises.first;
      expect([for (final e in press.sets) (e.setNumber, e.actualReps, e.actualWeight)], [(1, 8, 40.0), (2, 8, 40.0)]);
      final rows = await setRows(app.db.db, c.session.id);
      expect(rows, hasLength(2));
      expectV6Rows(rows);
      expect(app.alerts.ongoing!.body, 'Next: Leg Press · Set 3 · 8 × 40 kg', reason: 'its rest, for set 3');
      lifecycle(tester, comeBack);
      await tester.pump();
      tester
          .element(find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scaffold)).first)
          .read<RestTimerController>()
          .skip();
    });

    testWidgets("a Beginner's freeform exercise: the level's fresh draft (10 at the empty bar)", (tester) async {
      final s = await pumpSession(tester, freeform: true, prefs: {'training.level': 'beginner'});
      s.controller.addExercise(s.app.library.find('seed-back-squat')!);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      expect(s.rest.isRunning, isTrue);
      lifecycle(tester, leave);
      expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 2 · 10 × 20 kg');

      s.alerts.tapOngoing(RestActionKind.complete);
      await tester.pump();
      final squat = s.controller.exercises.single;
      expect([for (final e in squat.sets) (e.actualReps, e.actualWeight)], [(10, 20.0), (10, 20.0)]);
      final rows = await setRows(s.app.db.db, s.controller.session.id);
      expect(rows, hasLength(2));
      expectV6Rows(rows);
      lifecycle(tester, comeBack);
      s.rest.skip();
    });
  });

  testWidgets("a level changed mid-rest renames an untouched row's set on the lock screen, and Complete set "
      'logs it at the new level', (tester) async {
    // A rating scale picked, so Settings doesn't notify on the level change:
    // only the profile does.
    final s = await pumpSession(tester, freeform: true, prefs: {'training.effortScale': 'rpe'});
    final c = s.controller;
    c.addExercise(s.app.library.find('seed-back-squat')!);
    c.addExercise(s.app.library.find('seed-bench-press')!);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log set 1').first);
    await tester.pump();
    expect(s.rest.isRunning, isTrue);
    final bench = c.exercises.firstWhere((e) => e.exercise.id == 'seed-bench-press');
    c.focusRow(bench, (setNumber: 1, side: null));
    await tester.pump();
    lifecycle(tester, leave);
    expect(s.alerts.ongoing!.body, 'Next: Barbell Bench Press · Set 1 · 10 × 0 kg', reason: 'Intermediate: 10 × 0');

    await s.app.training.setLevel(ExperienceLevel.beginner);
    await tester.pump();
    expect(s.alerts.ongoing!.body, 'Next: Barbell Bench Press · Set 1 · 10 × 20 kg', reason: 'the empty bar now');
    s.alerts.tapOngoing(RestActionKind.complete);
    await tester.pump();
    expect([for (final e in bench.sets) (e.actualReps, e.actualWeight)], [(10, 20.0)]);
    expectV6Rows(await setRows(s.app.db.db, c.session.id));
    lifecycle(tester, comeBack);
    s.rest.skip();
  });

  group("P8's tracking", () {
    /// A hold and a bodyweight exercise of the lifter's own, tracked as v6
    /// has them.
    Future<void> ownExercises(Database db) async {
      await db.insert('exercises', {
        'id': 'my-plank', 'name': 'Plank', 'muscle_group': 'Core', 'equipment_type': 'Bodyweight',
        'is_custom': 1, 'tracking': 'duration',
      });
      await db.insert('exercises', {
        'id': 'my-push-up', 'name': 'Push-up', 'muscle_group': 'Chest', 'equipment_type': 'Bodyweight',
        'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 0.65,
      });
    }

    // Back Squat once, then a Plank planned by its time (0 reps, schema
    // v6; the workout logs it as a hold since p8b), then push-ups by reps at
    // no added weight.
    const items = [
      RoutineExercise(
          id: 'item-squat', routineId: 'routine-legs', exerciseId: 'seed-back-squat',
          targetSets: 1, targetReps: 5, targetWeight: 100, orderInRoutine: 0, restSeconds: 90),
      RoutineExercise(
          id: 'item-plank', routineId: 'routine-legs', exerciseId: 'my-plank',
          targetSets: 2, targetReps: 0, targetWeight: 0, orderInRoutine: 1, restSeconds: 60,
          targetDurationSeconds: 45),
      RoutineExercise(
          id: 'item-push', routineId: 'routine-legs', exerciseId: 'my-push-up',
          targetSets: 2, targetReps: 12, targetWeight: 0, orderInRoutine: 2, restSeconds: 60),
    ];

    SessionExercise item(ActiveSessionController c, String exerciseId) =>
        c.exercises.firstWhere((e) => e.exercise.id == exerciseId);

    testWidgets("a hold planned by time is completed from the lock screen as its time; a bodyweight "
        "set logs its reps at no added weight", (tester) async {
      final s = await pumpSession(tester, items: items, seed: ownExercises, size: const Size(600, 1000));
      final c = s.controller;
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      expect(s.rest.isRunning, isTrue);
      lifecycle(tester, leave);

      expect(c.nextUpLabel(s.app.settings.unit), 'Plank · Set 1 · 0:45');
      expect(c.nextUpLoggable, isTrue, reason: 'a hold logs its time');
      expect(s.alerts.ongoing!.body, 'Next: Plank · Set 1 · 0:45');
      expect(buttons(s.alerts), [RestActionKind.complete, RestActionKind.plus15, RestActionKind.skip]);
      expect(s.alerts.end!.canComplete, isTrue);

      s.alerts.tapOngoing(RestActionKind.complete);
      await tester.pump();
      expect([for (final e in item(c, 'my-plank').sets) (e.actualReps, e.durationSeconds)], [(0, 45)]);
      var rows = await setRows(s.app.db.db, c.session.id);
      expect([for (final r in rows) r['exercise_id']], ['seed-back-squat', 'my-plank']);
      expect((rows.last['actual_reps'], rows.last['duration_seconds'], rows.last['distance_m']), (0, 45, null),
          reason: 'a v6 hold: no reps, its time');

      // The lifter moves on to the push-ups: the countdown follows, with
      // Complete set.
      c.focusRow(item(c, 'my-push-up'), (setNumber: 1, side: null));
      await tester.pump();
      expect(s.alerts.ongoing!.body, 'Next: Push-up · Set 1 · 12 reps');
      expect(buttons(s.alerts), [RestActionKind.complete, RestActionKind.plus15, RestActionKind.skip]);

      s.alerts.tapOngoing(RestActionKind.complete);
      await tester.pump();
      expect([for (final e in item(c, 'my-push-up').sets) (e.actualReps, e.actualWeight)], [(12, 0.0)]);
      rows = await setRows(s.app.db.db, c.session.id);
      expect([for (final r in rows) r['exercise_id']], ['seed-back-squat', 'my-plank', 'my-push-up']);
      expectV6Rows([rows.first, rows.last]);
      expect(s.rest.isRunning, isTrue, reason: 'the rest after the push-ups');
      lifecycle(tester, comeBack);
      s.rest.skip();
    });

    testWidgets('a Complete set kept for a hold planned by time is logged on replay as its time', (tester) async {
      final s = await pumpSession(tester, items: items, seed: ownExercises, size: const Size(600, 1000));
      final c = s.controller;
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      final live = tester.element(find.byType(ActiveSessionScreen)).read<LiveWorkout>();
      // What the background isolate keeps when the app doesn't answer.
      await s.app.settings.rest.queueAction(RestAction(
        kind: RestActionKind.complete,
        target: RestActionTarget(
            sessionId: c.session.id, generation: s.rest.generation, next: c.nextUpLabel(s.app.settings.unit)),
        at: clock.now(),
      ));
      await live.replayKeptActions();
      await tester.pump();
      expect([for (final e in item(c, 'my-plank').sets) (e.actualReps, e.durationSeconds)], [(0, 45)]);
      expect(await setRows(s.app.db.db, c.session.id), hasLength(2));
      expect(await s.app.settings.rest.loadQueuedActions(), isEmpty, reason: 'taken, and logged');
      s.rest.skip();
    });
  });

  group("onboarding's prompt and P7's channels", () {
    // `main`'s order: Settings, then the alerts with its sound (the pair of
    // channels made before anything shows), then the prompt, from
    // onboarding's alert switch (RestPermissionFlow), at most once.
    Future<(SettingsController, RestAlertService, RestPermissionFlow, _PromptGateway)> launch(
        Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      final shared = await SharedPreferences.getInstance();
      final settings = SettingsController(shared, training: TrainingProfile(shared));
      final os = _PromptGateway();
      final service = RestAlertService(os);
      await service.init(sound: settings.restAlertSound);
      addTearDown(linkRestSoundToSettings(settings, service));
      final flow = RestPermissionFlow(store: settings.rest, alerts: service, alertsEnabled: () => settings.restAlerts);
      return (settings, service, flow, os);
    }

    test("a fresh install: the prompt finds the default sound's pair (P4's gone), and shows once", () async {
      final (settings, _, flow, os) = await launch({});
      const sound = RestAlertSound.fallback;
      expect(settings.restAlertSound, sound);
      expect(await flow.run(), RestPermissionOutcome.granted);
      expect(os.channelsAtPrompt, [
        {RestChannels.alarmId(sound), RestChannels.inAppId(sound.sound), 'workout_ongoing'},
      ]);
      expect(await flow.run(), RestPermissionOutcome.alreadyAsked);
      expect(os.log.where((l) => l == 'requestPermission'), hasLength(1));
    });

    test("a sound already chosen (a restored backup): its pair, still, before the prompt; a later pick follows",
        () async {
      final (settings, service, flow, os) =
          await launch({'settings.restSound': 'bell', 'settings.restVibrate': false});
      const bell = RestAlertSound(RestSound.bell, vibrate: false);
      expect(await flow.run(), RestPermissionOutcome.granted);
      expect(os.channelsAtPrompt.single, {RestChannels.alarmId(bell), RestChannels.inAppId(RestSound.bell), 'workout_ongoing'});

      await settings.setRestSound(RestSound.plates);
      await service.settled;
      const plates = RestAlertSound(RestSound.plates, vibrate: false);
      expect(os.androidChannels, {RestChannels.alarmId(plates), RestChannels.inAppId(RestSound.plates), 'workout_ongoing'});
      expect(os.log.where((l) => l == 'requestPermission'), hasLength(1), reason: 'a new sound asks nothing');
    });

    test('Onboarding alerts off: no prompt, and Settings turning alerts on later asks once', () async {
      final (settings, _, flow, os) = await launch({});
      await settings.setRestAlerts(false);
      expect(await flow.run(), RestPermissionOutcome.alertsOff);
      expect(os.channelsAtPrompt, isEmpty);
      await settings.setRestAlerts(true);
      expect(await flow.run(), RestPermissionOutcome.granted);
      expect(await flow.run(), RestPermissionOutcome.alreadyAsked);
      expect(os.channelsAtPrompt, hasLength(1));
    });
  });

  test("main's launch order: the port, the database (and its library refresh), the stores, Settings, the "
      "alerts on its sound, the data, then the rest left by an earlier run", () {
    final main = File('lib/main.dart').readAsStringSync().replaceAll('\r\n', '\n');
    final steps = [
      'RestAlertService()..listenForActions()',
      'await DatabaseHelper.instance',
      'SharedPreferences.getInstance()',
      'await initHive()',
      'await RestStore(prefs).workoutsAwaitingSet()',
      'SessionLayoutStore(prefs).withExercises()',
      'await sessionRepo.pruneEmptySessions(keep: {...awaitingSet, ...putTogether}, deviceId: installId)',
      'LegacyAuthMigration.run(db, prefs)',
      'InstallMarker.resetIfNewInstall(',
      'final training = TrainingProfile(prefs)',
      'final settings = SettingsController(',
      'await restAlerts.init(sound: settings.restAlertSound)',
      'linkRestSoundToSettings(settings, restAlerts)',
      'restAlerts.setOngoing(null)',
      'DemoSeeder(db)',
      'HistoryStore(sessionRepo,\n      awaitingSet: await settings.rest.workoutsAwaitingSet(),\n'
          '      withExercises: settings.sessionLayouts.withExercises())',
      'library.load()',
      'await restColdStart(',
      'await routineSections.prune(',
      'AppStorage.register(',
      'eraser.addStep(RestStore.eraseStep',
      'runApp(',
    ];
    final at = [for (final step in steps) main.indexOf(step)];
    for (var i = 0; i < steps.length; i++) {
      expect(at[i], greaterThan(0), reason: steps[i]);
      if (i > 0) expect(at[i], greaterThan(at[i - 1]), reason: '${steps[i]} after ${steps[i - 1]}');
    }
    expect(main.indexOf('restAlerts.init('), main.lastIndexOf('restAlerts.init('), reason: 'started once');
    // LiveWorkout, made at launch, hears the lock screen and follows the
    // level's drafts.
    expect(main, contains('training: context.read<TrainingProfile>(),\n            alerts: restAlerts'));
  });

  testWidgets("Settings at 200% on a 360 × 640 phone, a Beginner: Training setup, one Default rest, Sound "
      'and Vibrate, nothing cut off', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester, size: const Size(360, 640), prefs: {'training.level': 'beginner'});
    await openSettingsGroup(tester, SettingsGroup.workout);
    await revealInSettings(tester, find.byType(GymSettingsEntry));
    expect(find.text('Gyms & equipment'), findsWidgets);
    expect(find.textContaining('Full gym'), findsOneWidget);
    expect(tester.getTopLeft(find.byType(GymSettingsEntry)).dy,
        lessThan(tester.getTopLeft(find.text('Weights & progression')).dy),
        reason: 'Gyms & equipment at top, Weights & progression below');
    final entryRect = tester.getRect(find.byType(GymSettingsEntry));
    expect(entryRect.left, greaterThanOrEqualTo(0));
    expect(entryRect.right, lessThanOrEqualTo(360));

    // Rest timer, Alert, Sound and Vibrate live together in Workout › Rest & alerts.
    await revealInSettings(tester, find.text('Rest timer & alerts'));
    await tester.tap(find.text('Rest timer & alerts'));
    await tester.pumpAndSettle();
    final section = find.byType(RestTimerSettings);
    Finder inSection(Finder f) => find.descendant(of: section, matching: f);
    Future<void> fits(List<Finder> rows) async {
      for (final f in rows) {
        await revealInSettings(tester, f);
        final rect = tester.getRect(f);
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$f');
        expect(rect.right, lessThanOrEqualTo(360), reason: '$f');
      }
    }

    await fits([
      inSection(find.widgetWithText(SwitchListTile, 'Rest timer')),
      find.bySemanticsLabel('Default rest, 1 minute 30 seconds, change'),
    ]);
    expect(inSection(find.text('Big lifts')), findsNothing, reason: 'restControls is off for a Beginner');
    await fits([
      inSection(find.text('Alert when rest ends')),
      find.bySemanticsLabel("Sound, Phone's default, change"),
      inSection(find.text('Vibrate')),
    ]);
    // The sound picker opens and closes at this size too.
    await tester.ensureVisible(find.bySemanticsLabel("Sound, Phone's default, change"));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel("Sound, Phone's default, change"));
    await tester.pumpAndSettle();
    expect(find.byType(RestSoundPicker), findsOneWidget);
    await tester.ensureVisible(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(app.settings.restSound, RestSound.phone);
    semantics.dispose();
    // A RenderFlex overflow would have failed the test by now.
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
  group("the merge's review", () {
    RestTimerController screenRest(WidgetTester tester) => tester
        .element(find.descendant(of: find.byType(ActiveSessionScreen), matching: find.byType(Scaffold)).first)
        .read<RestTimerController>();

    String restLeft(String sessionId, {required DateTime endsAt, required String title, required String next}) =>
        jsonEncode(RestSnapshot(
          sessionId: sessionId,
          phase: RestPhase.running,
          totalSeconds: 90,
          endsAt: endsAt,
          title: title,
          next: next,
        ).toJson());

    testWidgets("a freeform exercise past its planned sets: Complete set logs the set after the last, as the "
        "dock's Log set 4 would", (tester) async {
      final s = await pumpSession(tester, freeform: true, prefs: {'training.level': 'beginner'});
      s.controller.addExercise(s.app.library.find('seed-back-squat')!);
      await tester.pumpAndSettle();
      for (var set = 1; set <= 3; set++) {
        await tester.tap(find.text('Log set $set'));
        await tester.pump();
      }
      // Every row is in: the dock's Finish takes Log's place, and the set
      // after the 3 planned is a tap above it (F164), which the lock screen
      // still offers. The rest goes on: the next exercise may be added yet.
      expect(find.text(SetDock.finishLabel), findsOneWidget);
      expect(find.text('Log set 4 · Back Squat'), findsOneWidget, reason: 'the dock offers a set after the 3 planned');
      expect(s.rest.isRunning, isTrue);
      lifecycle(tester, leave);
      expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 4 · 10 × 20 kg');
      expect(buttons(s.alerts), [RestActionKind.complete, RestActionKind.plus15, RestActionKind.skip]);
      expect(s.alerts.end!.canComplete, isTrue);

      s.alerts.tapOngoing(RestActionKind.complete);
      await tester.pump();
      final squat = s.controller.exercises.single;
      expect([for (final e in squat.sets) (e.setNumber, e.actualReps, e.actualWeight)],
          [(1, 10, 20.0), (2, 10, 20.0), (3, 10, 20.0), (4, 10, 20.0)]);
      final rows = await setRows(s.app.db.db, s.controller.session.id);
      expect(rows, hasLength(4));
      expectV6Rows(rows);
      expect(s.rest.isRunning, isTrue, reason: "set 4's rest");
      expect(s.alerts.ongoing!.body, 'Next: Back Squat · Set 5 · 10 × 20 kg');
      lifecycle(tester, comeBack);
      await tester.pump();
      expect(find.text('Log set 5 · Back Squat'), findsOneWidget);
      s.rest.skip();
    });

    testWidgets('after a kill: a Complete set kept for a freeform workout past its planned sets logs the set '
        'after the last, on the exercise the lock screen named', (tester) async {
      await FakeClock().run(() async {
        final now = FakeClock.defaultStart;
        final ends = now.add(const Duration(seconds: 60));
        final tapped = now.subtract(const Duration(seconds: 5));
        const next = 'Barbell Bench Press · Set 4 · 5 × 60 kg';
        final complete = RestAction(
          kind: RestActionKind.complete,
          target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends, next: next),
          at: tapped,
        );
        final app = await pumpApp(tester, prefs: {
          RestStore.activeKey: restLeft('open', endsAt: ends, title: 'Barbell Bench Press', next: next),
          RestStore.generationKey: 7,
          RestStore.actionQueueKey: [jsonEncode(complete.toJson())],
        }, seed: (db) async {
          final repo = SessionRepository(db);
          await repo.insertSession(
              WorkoutSession(id: 'open', date: now.subtract(const Duration(minutes: 30)), durationSeconds: 0));
          // Three squat sets, then three bench sets, the last logged two
          // minutes ago: every planned row done.
          var ago = 7;
          for (final (id, reps, kg) in [('seed-back-squat', 5, 100.0), ('seed-bench-press', 5, 60.0)]) {
            for (var n = 1; n <= 3; n++) {
              await repo.insertSet(SetEntry(
                  id: '$id-$n',
                  sessionId: 'open',
                  exerciseId: id,
                  actualReps: reps,
                  actualWeight: kg,
                  setNumber: n,
                  loggedAt: now.subtract(Duration(minutes: ago--))));
            }
          }
        });
        // The lock screen followed the tap while the app was dead: the
        // replay logs that set, so "Set saved" is true.
        final os = FakeNotificationsGateway();
        await restActionFallback(complete, store: app.settings.rest, alerts: RestAlertService(os));
        expect(os.notes[RestAlertService.ongoingId]!.title, 'Set saved');

        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
        SessionExercise of(String id) => c.exercises.firstWhere((e) => e.exercise.id == id);
        final bench = of('seed-bench-press').sets;
        expect([for (final e in bench) e.setNumber], [1, 2, 3, 4]);
        expect((bench.last.actualReps, bench.last.actualWeight, bench.last.loggedAt), (5, 60.0, tapped));
        expect(of('seed-back-squat').sets, hasLength(3), reason: 'the bench, which the lock screen named');
        expect(await app.sessions.getSetsForSession('open'), hasLength(7));
        expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);
        screenRest(tester).skip();
      });
    });

    testWidgets('after a kill: a workout with no set stored yet stays for the Complete set the lock screen kept, '
        'and logs it when resumed', (tester) async {
      await FakeClock().run(() async {
        final now = FakeClock.defaultStart;
        final ends = now.add(const Duration(seconds: 60));
        final tapped = now.subtract(const Duration(seconds: 5));
        const next = 'Back Squat · Set 1 · 5 × 100 kg';
        final complete = RestAction(
          kind: RestActionKind.complete,
          target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends, next: next),
          at: tapped,
        );
        final app = await pumpApp(tester, prefs: {
          RestStore.activeKey: restLeft('open', endsAt: ends, title: 'Back Squat', next: next),
          RestStore.generationKey: 7,
          RestStore.actionQueueKey: [jsonEncode(complete.toJson())],
        }, seed: (db) async {
          await RoutineRepository(db).save(testRoutine, testRoutineItems);
          final repo = SessionRepository(db);
          // Its rest started by hand (the header's ⏱) before its first set.
          await repo.insertSession(WorkoutSession(
              id: 'open',
              date: now.subtract(const Duration(minutes: 5)),
              durationSeconds: 0,
              routineId: testRoutine.id));
          // Another, left with nothing logged and no tap: pruned, as before.
          await repo.insertSession(
              WorkoutSession(id: 'left', date: now.subtract(const Duration(days: 1)), durationSeconds: 0));
        });
        expect(await app.db.db.query('workout_sessions', columns: ['id']), [
          {'id': 'open'}
        ]);
        expect([for (final s in app.history.inProgress) s.id], ['open']);
        // As `main` goes on: the workout is open, so its rest and its tap stay.
        await restColdStart(
            alerts: app.alerts, store: app.settings.rest, openSessions: {for (final s in app.history.inProgress) s.id});
        expect(app.settings.rest.loadSnapshot(), isNotNull);
        expect(await app.settings.rest.loadQueuedActions(), [complete]);
        await tester.pumpAndSettle();
        // The workout bar: a screen reader hears "Your set from the lock
        // screen is logged when you resume".
        expect(find.textContaining('Set from the lock screen waiting'), findsOneWidget, reason: 'not "No sets yet"');
        expect(find.textContaining('No sets yet'), findsNothing);

        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
        expect([for (final e in c.exercises.single.sets) (e.setNumber, e.actualReps, e.actualWeight, e.loggedAt)],
            [(1, 5, 100.0, tapped)]);
        expect(await app.sessions.getSetsForSession('open'), hasLength(1));
        expect(await app.settings.rest.loadQueuedActions(), isEmpty);
        expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);
        screenRest(tester).skip();
      });
    });

    test('a workout awaits its set only for a Complete set on the rest under way, while its next set can be logged',
        () async {
      final ends = DateTime(2026, 1, 5, 18, 1);
      RestAction tap(RestActionKind kind, {String session = 'open', int generation = 7}) => RestAction(
            kind: kind,
            target: RestActionTarget(sessionId: session, generation: generation, endsAt: ends),
            at: DateTime(2026, 1, 5, 18),
          );
      Future<Set<String>> awaiting(List<RestAction> queue, {bool completable = true, bool rest = true}) async {
        SharedPreferences.setMockInitialValues({
          if (rest)
            RestStore.activeKey: jsonEncode(RestSnapshot(
              sessionId: 'open',
              phase: RestPhase.running,
              totalSeconds: 90,
              endsAt: ends,
              next: 'Back Squat · Set 1 · 5 × 100 kg',
              completable: completable,
            ).toJson()),
          RestStore.generationKey: 7,
          RestStore.actionQueueKey: [for (final a in queue) jsonEncode(a.toJson())],
        });
        return RestStore(await SharedPreferences.getInstance()).workoutsAwaitingSet();
      }

      expect(await awaiting([tap(RestActionKind.plus15), tap(RestActionKind.complete)]), {'open'});
      expect(await awaiting([]), isEmpty);
      expect(await awaiting([tap(RestActionKind.plus15), tap(RestActionKind.skip)]), isEmpty, reason: 'no set');
      expect(await awaiting([tap(RestActionKind.complete, generation: 6)]), isEmpty, reason: 'an older rest');
      expect(await awaiting([tap(RestActionKind.complete, session: 'other')]), isEmpty, reason: 'not its rest');
      expect(await awaiting([tap(RestActionKind.complete)], completable: false), isEmpty,
          reason: 'a hold planned by time: the replay logs nothing');
      expect(await awaiting([tap(RestActionKind.complete)], rest: false), isEmpty, reason: 'its rest is gone');
    });
  });
}
