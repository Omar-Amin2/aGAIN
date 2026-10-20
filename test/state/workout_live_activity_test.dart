import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart' show Side;
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart' show RestActionKind;
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/fake_live_activities.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

/// The workout's iOS lock-screen card (the Live Activity, roadmap P8,
/// hevy-reference §2.12) as the app keeps it: what it says (the set that is
/// next in the lifter's unit, warm-ups and supersets as the table names
/// them, the rest or the workout's clock), one card per workout, never
/// started from the background, gone at the finish or a discard, an earlier
/// run's card taken over or ended at launch, nothing with Settings' switch
/// or the phone's Live Activities off, and a tap on it opening the workout.
void main() {
  const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  /// Lets the card follow: one frame, then the service's calls.
  Future<void> settle(WidgetTester tester, AppHarness app) async {
    await tester.pump();
    await app.liveActivities!.settled;
    await tester.pump();
  }

  Future<SessionHarness> start(
    WidgetTester tester, {
    FakeLiveActivities? phone,
    List<RoutineExercise>? items,
    Map<String, Object> prefs = const {},
    Future<void> Function(AppHarness app)? beforeStart,
  }) async {
    final s = await pumpSession(tester,
        items: items, prefs: prefs, beforeStart: beforeStart, liveActivities: phone ?? FakeLiveActivities());
    await settle(tester, s.app);
    return s;
  }

  Future<void> logNext(WidgetTester tester, SessionHarness s, String label) async {
    await tester.tap(find.text(label));
    await settle(tester, s.app);
  }

  group('what the card says', () {
    testWidgets('the set that is next, its reps and weight, and the workout\'s clock', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      expect(phone.calls, ['start ${s.controller.session.id}'], reason: 'started as the workout opened, in front');
      final card = phone.card!;
      expect(card.workout, 'Legs');
      expect(card.headline, 'Back Squat');
      expect(card.detail, 'Set 1 of 3 · 5 × 100 kg');
      expect(card.restOver, 'Time for set 1 · 5 × 100 kg');
      expect(card.group, isNull);
      expect((card.restStart, card.restEnd, card.restPausedLeft), (null, null, null), reason: 'between rests');
      expect(card.clockStart, s.controller.activeSince);
      expect(card.clockStart, s.controller.startedAt, reason: 'nothing paused yet');
      expect(card.clockPausedAt, isNull);
      expect(card.done, isFalse);
      s.rest.skip();
    });

    testWidgets('every change the Android countdown follows: a rest, +15, Skip, a set logged, the unit',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;

      await logNext(tester, s, 'Log set 1');
      var card = phone.card!;
      expect(s.rest.isRunning, isTrue);
      expect(card.restEnd, s.rest.endsAt);
      expect(card.restStart, s.rest.startedAt);
      expect(card.resting, isTrue);
      expect(card.detail, 'Set 2 of 3 · 5 × 100 kg', reason: 'the set the rest is before');
      expect(card.restOver, 'Time for set 2 · 5 × 100 kg');

      // The countdown ticks on the card by itself: no update a second.
      final updates = phone.updates;
      await tester.pump(const Duration(seconds: 3));
      await settle(tester, s.app);
      expect(phone.updates, updates);

      s.rest.adjust(15);
      await settle(tester, s.app);
      expect(phone.card!.restEnd, s.rest.endsAt);
      expect(phone.card!.restEnd, card.restEnd!.add(const Duration(seconds: 15)), reason: '+15: the end moves on');

      s.rest.skip();
      await settle(tester, s.app);
      card = phone.card!;
      expect((card.restStart, card.restEnd), (null, null));
      expect(card.detail, 'Set 2 of 3 · 5 × 100 kg');

      await s.app.settings.setUnit(WeightUnit.lb);
      await settle(tester, s.app);
      expect(phone.card!.detail, 'Set 2 of 3 · 5 × 220.5 lb', reason: "in the lifter's unit");
      expect(phone.starts, 1, reason: 'one card all along');
    });

    testWidgets("the set's values follow its tracking and its own unit, as the rest bar names them", (tester) async {
      const plank = RoutineExercise(
          id: 'i-plank', routineId: 'routine-legs', exerciseId: 'fedb-Plank', targetSets: 3, targetReps: 0,
          targetWeight: 0, orderInRoutine: 0, restSeconds: 60, targetDurationSeconds: 45);
      const assisted = RoutineExercise(
          id: 'i-assisted', routineId: 'routine-legs', exerciseId: 'fedb-Band_Assisted_Pull-Up', targetSets: 3,
          targetReps: 8, targetWeight: 20, orderInRoutine: 1, restSeconds: 60);
      const pullups = RoutineExercise(
          id: 'i-pullups', routineId: 'routine-legs', exerciseId: 'fedb-Pullups', targetSets: 3, targetReps: 8,
          targetWeight: 0, orderInRoutine: 2, restSeconds: 60);
      const squat = RoutineExercise(
          id: 'i-squat', routineId: 'routine-legs', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5,
          targetWeight: 100, orderInRoutine: 3, restSeconds: 60);
      final s = await pumpSession(tester,
          items: const [plank, assisted, pullups, squat],
          librarySeed: bundledLibrary,
          liveActivities: FakeLiveActivities(),
          // A rack stacked in pounds under a kg setting.
          beforeStart: (app) => app.library.setUnitOverride('seed-back-squat', WeightUnit.lb));
      await settle(tester, s.app);
      final phone = s.app.cards!;
      final c = s.controller;
      for (final (i, values) in [(0, '0:45'), (1, '−20 kg × 8'), (2, '8 reps'), (3, '5 × 220.5 lb')]) {
        c.focusRow(c.exercises[i], (setNumber: 1, side: null));
        await settle(tester, s.app);
        final card = phone.card!;
        expect(card.detail, 'Set 1 of 3 · $values', reason: c.exercises[i].exercise.name);
        expect(card.restOver, 'Time for set 1 · $values');
        // The same words as the rest bar and the Android countdown, so the
        // two can't drift apart again.
        expect(c.nextUpLabel(WeightUnit.kg), endsWith(' · $values'));
        expect(card.target!.next, c.nextUpLabel(WeightUnit.kg));
      }

      // Arabic counts the reps as the table does.
      L10n.apply(AppLanguage.arabic);
      addTearDown(L10n.reset);
      c.focusRow(c.exercises[2], (setNumber: 1, side: null));
      await settle(tester, s.app);
      expect(phone.card!.detail, endsWith(' · ${plural(8, 'rep')}'));
      expect(plural(8, 'rep'), isNot(contains('rep')));
    });

    testWidgets('in Arabic: every word on it, the exercise, the set and its own words, right to left', (tester) async {
      addTearDown(L10n.reset);
      final s = await start(tester, prefs: {SettingsController.languageKey: AppLanguage.arabic.name});
      await logNext(tester, s, 'تسجيل المجموعة 1');
      final card = s.app.cards!.card!;
      expect(card.headline, 'سكوات خلفي');
      expect(card.detail, 'المجموعة 2 من 3 · 5 × 100 kg');
      expect(card.restOver, 'حان وقت المجموعة 2 · 5 × 100 kg');
      expect(card.target!.next, s.controller.nextUpLabel(WeightUnit.kg));
      expect(card.target!.next, startsWith('سكوات خلفي · '), reason: 'the Complete set it names, in the same words');
      expect(card.words!.byKey['resting'], 'راحة');
      expect(card.words!.byKey['complete'], 'إكمال المجموعة');
      expect(card.rtl, isTrue);
      expect(s.rest.title, 'سكوات خلفي', reason: "the Android countdown's title too");
      s.rest.skip();
    });

    testWidgets("a rest that runs out reads as one: its end has passed", (tester) async {
      final s = await start(tester);
      await logNext(tester, s, 'Log set 1');
      await tester.pump(const Duration(seconds: 91));
      await settle(tester, s.app);
      expect(s.rest.isOvertime, isTrue);
      final card = s.app.cards!.card!;
      expect(card.restEnd!.isBefore(clock.now()), isTrue, reason: 'the card says "Rest over"');
      expect(card.restOver, 'Time for set 2 · 5 × 100 kg');
      s.rest.skip();
    });

    testWidgets('warm-ups and sets are numbered as the table numbers them', (tester) async {
      final s = await start(tester, items: [testRoutineItems.single.copyWith(warmupSets: 2)]);
      final phone = s.app.cards!;
      expect(phone.card!.detail, startsWith('Warm-up 1 of 2 · '));
      expect(phone.card!.restOver, startsWith('Time for warm-up 1 · '));
      await logNext(tester, s, 'Log warm-up');
      expect(phone.card!.detail, startsWith('Warm-up 2 of 2 · '));
      s.rest.skip();
      await logNext(tester, s, 'Log warm-up');
      expect(phone.card!.detail, 'Set 1 of 3 · 5 × 100 kg', reason: 'the working sets count from 1 (W W 1 2 3)');
      s.rest.skip();
    });

    testWidgets('a drop or failure set says so; a single-side set is named as Complete set logs it',
        (tester) async {
      final s = await start(tester,
          beforeStart: (app) => app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right));
      final phone = s.app.cards!;
      // Complete set logs both sides (F240).
      expect(phone.card!.detail, 'Set 1 of 3, both sides · 5 × 100 kg');
      expect(phone.card!.restOver, 'Time for set 1, both sides · 5 × 100 kg');

      final squat = s.controller.exercises.single;
      await s.controller.setSetType(squat, 1, SetType.failure);
      await settle(tester, s.app);
      expect(phone.card!.detail, 'Failure set, both sides · 5 × 100 kg');
      expect(phone.card!.restOver, 'Time for the failure set, both sides · 5 × 100 kg');
      await s.controller.setSetType(squat, 1, SetType.drop);
      await settle(tester, s.app);
      expect(phone.card!.detail, startsWith('Drop set, both sides · '));
      expect(phone.card!.restOver, startsWith('Time for the drop set, both sides · '));

      // The weaker side logged in the app: the card names the side left.
      s.controller.logNext(squat);
      await settle(tester, s.app);
      expect(phone.card!.detail, startsWith('Drop set, left side · '));
      expect(phone.card!.restOver, startsWith('Time for the drop set, left side · '));
    });

    testWidgets("a superset's member carries its pill, and the card follows the round", (tester) async {
      const squat = RoutineExercise(
          id: 'item-squat', routineId: 'routine-legs', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5,
          targetWeight: 100, orderInRoutine: 0, restSeconds: 90, supersetGroup: 0);
      const press = RoutineExercise(
          id: 'item-press', routineId: 'routine-legs', exerciseId: 'seed-leg-press', targetSets: 3, targetReps: 10,
          targetWeight: 160, orderInRoutine: 1, restSeconds: 120, supersetGroup: 0);
      final s = await start(tester, items: const [squat, press]);
      final phone = s.app.cards!;
      expect((phone.card!.headline, phone.card!.group), ('Back Squat', 'Superset A1'));
      await logNext(tester, s, 'Log set 1');
      expect((phone.card!.headline, phone.card!.group), ('Leg Press', 'Superset A2'));
      expect(phone.card!.detail, 'Set 1 of 3 · 10 × 160 kg');
      expect(phone.card!.resting, isFalse, reason: 'no rest between members');
      s.rest.skip();
    });

    testWidgets('paused: the clock stands still, and a rest paused with it shows its time left', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await logNext(tester, s, 'Log set 1');
      s.controller.pause();
      await settle(tester, s.app);
      var card = phone.card!;
      expect(card.clockPausedAt, s.controller.pausedAt);
      expect(card.clockPausedAt, isNotNull);
      expect(card.restPausedLeft, Duration(seconds: s.rest.remainingSeconds));
      expect(card.restEnd, isNull);

      await tester.pump(const Duration(seconds: 20));
      s.controller.resumeFromPause();
      await settle(tester, s.app);
      card = phone.card!;
      expect(card.clockPausedAt, isNull);
      expect(card.clockStart, s.controller.activeSince);
      expect(card.clockStart.difference(s.controller.startedAt), const Duration(seconds: 20),
          reason: 'the pause stays out of the clock');
      expect(card.restEnd, s.rest.endsAt, reason: 'the rest runs again');
      s.rest.skip();
    });

    testWidgets('a value edited, another row or another exercise in focus: the card and its Complete set follow',
        (tester) async {
      const squat = RoutineExercise(
          id: 'item-squat', routineId: 'routine-legs', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5,
          targetWeight: 100, orderInRoutine: 0, restSeconds: 90);
      const press = RoutineExercise(
          id: 'item-press', routineId: 'routine-legs', exerciseId: 'seed-leg-press', targetSets: 3, targetReps: 10,
          targetWeight: 160, orderInRoutine: 1, restSeconds: 120);
      final s = await start(tester, items: const [squat, press]);
      final phone = s.app.cards!;
      final c = s.controller;
      final squatCard = c.exercises.firstWhere((e) => e.exercise.id == 'seed-back-squat');
      final pressCard = c.exercises.firstWhere((e) => e.exercise.id == 'seed-leg-press');
      expect(phone.card!.detail, 'Set 1 of 3 · 5 × 100 kg');

      c.updateDraft(squatCard, reps: 8, weight: 110);
      await settle(tester, s.app);
      expect(phone.card!.detail, 'Set 1 of 3 · 8 × 110 kg', reason: 'the value typed in the table');
      expect(phone.card!.restOver, 'Time for set 1 · 8 × 110 kg');
      expect(phone.card!.target!.next, c.nextUpLabel(WeightUnit.kg), reason: 'its Complete set names what it logs');

      c.focusRow(squatCard, (setNumber: 2, side: null));
      await settle(tester, s.app);
      expect(phone.card!.detail, startsWith('Set 2 of 3 · '), reason: 'another row in focus');
      expect(phone.card!.target!.next, c.nextUpLabel(WeightUnit.kg));

      c.focusRow(pressCard, (setNumber: 1, side: null));
      await settle(tester, s.app);
      expect((phone.card!.headline, phone.card!.detail), ('Leg Press', 'Set 1 of 3 · 10 × 160 kg'),
          reason: 'another exercise in focus');
      expect(phone.card!.target!.next, c.nextUpLabel(WeightUnit.kg));
      expect(phone.starts, 1);
    });

    testWidgets("the level's fresh draft for an untouched row: a level changed mid-workout renames the set",
        (tester) async {
      // A rating scale picked, so only the profile notifies on the change.
      final s = await pumpSession(tester,
          freeform: true, prefs: {'training.effortScale': 'rpe'}, liveActivities: FakeLiveActivities());
      s.controller.addExercise(s.app.library.find('seed-bench-press')!);
      await tester.pumpAndSettle();
      await settle(tester, s.app);
      final phone = s.app.cards!;
      expect(phone.card!.headline, 'Barbell Bench Press');
      expect(phone.card!.detail, endsWith(' · 10 × 0 kg'), reason: "Intermediate's fresh draft");

      await s.app.training.setLevel(ExperienceLevel.beginner);
      await settle(tester, s.app);
      expect(phone.card!.detail, endsWith(' · 10 × 20 kg'), reason: 'the empty bar now');
      expect(phone.card!.target!.next, s.controller.nextUpLabel(WeightUnit.kg));
    });

    testWidgets("time away left out: the card's clock starts later by the gap", (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      final c = s.controller;
      final before = phone.card!.clockStart;
      c.touch();
      await tester.pump(const Duration(minutes: 45));
      final gap = c.excludeTimeAway();
      expect(gap, isNotNull);
      await settle(tester, s.app);
      expect(phone.card!.clockStart, c.activeSince);
      expect(phone.card!.clockStart.difference(before), gap, reason: "the time away isn't the workout's");
      expect(phone.starts, 1);
    });

    testWidgets('all sets done: says so, and how to finish', (tester) async {
      final s = await start(tester, items: [testRoutineItems.single.copyWith(targetSets: 1)]);
      await logNext(tester, s, 'Log set 1');
      final card = s.app.cards!.card!;
      expect(card.headline, 'All sets done');
      expect(card.detail, 'Open AGAIN to finish the workout.');
      expect(card.done, isTrue);
      expect(card.restOver, isNull);
    });

    testWidgets('a past workout typed in after the fact has none (no rest, no lock-screen timer)', (tester) async {
      final phone = FakeLiveActivities();
      final app = await pumpApp(tester, liveActivities: phone);
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      unawaited(startWorkout(tester.element(find.byType(MainShell)),
          loggedFor: DateTime(yesterday.year, yesterday.month, yesterday.day)));
      await tester.pumpAndSettle();
      await settle(tester, app);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(phone.calls, isEmpty);
    });
  });

  group('one card per workout', () {
    testWidgets('minimised and opened again: the same card, never a second', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await logNext(tester, s, 'Log set 1');
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      await settle(tester, s.app);
      expect(phone.cards, hasLength(1), reason: 'the workout goes on, minimised');
      expect(phone.card!.restEnd, isNotNull, reason: 'its rest with it');

      unawaited(resumeWorkout(tester.element(find.byType(MainShell)), s.app.history.inProgress.single));
      await tester.pumpAndSettle();
      await settle(tester, s.app);
      expect((phone.starts, phone.ends), (1, 0));
      expect(phone.cards, hasLength(1));
      s.rest.skip();
    });

    testWidgets("another workout opened ends the minimised one's card first", (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      final first = s.controller.session.id;
      await logNext(tester, s, 'Log set 1');
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();

      unawaited(startWorkout(tester.element(find.byType(MainShell))));
      await tester.pumpAndSettle();
      // The Start asks first (F174).
      await tester.tap(find.text('Start a freeform workout anyway'));
      await tester.pumpAndSettle();
      await settle(tester, s.app);
      final second = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.id;
      expect(second, isNot(first));
      expect(phone.calls, ['start $first', 'update card-1', 'end card-1', 'start $second']);
      expect(phone.card!.sessionId, second);
    });

    testWidgets('finished: the card goes', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await logNext(tester, s, 'Log set 1');
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();
      await settle(tester, s.app);
      expect(phone.cards, isEmpty);
      expect(phone.calls.last, 'end card-1');
      await leaveSummary(tester);
      expect(phone.starts, 1);
    });

    testWidgets('"Erase all data" ends a minimised workout, and its card with it (LiveWorkout.end)', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await logNext(tester, s, 'Log set 1');
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      await settle(tester, s.app);
      expect(phone.cards, hasLength(1), reason: 'minimised: still up');

      await openSettingsGroup(tester, SettingsGroup.data);
      final erase = find.text('Erase all data on this phone');
      await tester.ensureVisible(erase);
      await tester.pumpAndSettle();
      await tester.tap(erase);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'ERASE');
      await tester.pump();
      await tester.tap(find.text('Erase everything'));
      for (var i = 0; i < 200 && find.byType(SettingsGroupScreen).evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      await settle(tester, s.app);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(phone.cards, isEmpty, reason: 'no card for a workout that is gone');
      expect(phone.calls.last, 'end card-1');
    });

    testWidgets('ended for a replacing restore (LiveWorkout.end): the minimised workout\'s card goes', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await logNext(tester, s, 'Log set 1');
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      // As the backup screen does before a replacing restore.
      tester.element(find.byType(MainShell)).read<LiveWorkout>().end();
      await settle(tester, s.app);
      expect(phone.cards, isEmpty);
      expect(phone.calls.last, 'end card-1');
    });

    testWidgets('discarded: the card goes', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await logNext(tester, s, 'Log set 1');
      s.rest.skip();
      await discardFromList(tester);
      await settle(tester, s.app);
      expect(phone.cards, isEmpty);
      expect(phone.ends, 1);
    });
  });

  group('the background', () {
    testWidgets("the lock screen's Complete set updates the card that is up with its rest, never starts one",
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await logNext(tester, s, 'Log set 1');
      lifecycle(tester, leave);
      s.alerts.tapOngoing(RestActionKind.complete);
      await settle(tester, s.app);
      expect(s.controller.exercises.single.sets, hasLength(2));
      final card = phone.card!;
      expect(card.restEnd, s.rest.endsAt, reason: "the new rest, counting down on the card");
      expect(card.detail, 'Set 3 of 3 · 5 × 100 kg');
      expect(phone.starts, 1);
      lifecycle(tester, comeBack);
      await settle(tester, s.app);
      expect(phone.starts, 1);
      s.rest.skip();
    });

    testWidgets('a card that couldn\'t start waits for the app to be in front again', (tester) async {
      // Live Activities off when the workout opened; turned on in the
      // phone's Settings while the app is away.
      final phone = FakeLiveActivities(allowed: false);
      final s = await start(tester, phone: phone);
      expect(phone.calls, hasLength(1));
      expect(phone.cards, isEmpty, reason: 'nothing shows, and nothing is said');
      expect(find.byType(SnackBar), findsNothing);
      await logNext(tester, s, 'Log set 1');
      expect(phone.calls, hasLength(1), reason: 'no new try on every change');

      lifecycle(tester, leave);
      await settle(tester, s.app);
      phone.allowed = true;
      s.alerts.tapOngoing(RestActionKind.complete);
      await settle(tester, s.app);
      expect(phone.calls, hasLength(1), reason: 'ActivityKit starts none from the background');

      lifecycle(tester, comeBack);
      await settle(tester, s.app);
      expect(phone.calls, hasLength(2));
      expect(phone.card!.restEnd, s.rest.endsAt, reason: 'started with the rest under way');
      expect(phone.card!.detail, 'Set 3 of 3 · 5 × 100 kg');
      s.rest.skip();
    });
  });

  group("Settings' switch", () {
    testWidgets('off: no card; on: the card; off again: gone', (tester) async {
      final s = await start(tester, prefs: {'settings.restLockScreen': false});
      final phone = s.app.cards!;
      expect(phone.calls, isEmpty);

      await s.app.settings.setRestLockScreen(true);
      await settle(tester, s.app);
      expect(phone.card!.headline, 'Back Squat');

      await s.app.settings.setRestLockScreen(false);
      await settle(tester, s.app);
      expect(phone.cards, isEmpty);
      expect(phone.calls, ['start ${s.controller.session.id}', 'end card-1']);
    });

    testWidgets('a card swiped away stays away for the workout, until the switch goes off and on',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      phone.dismiss('card-1');
      await logNext(tester, s, 'Log set 1');
      expect(phone.cards, isEmpty);
      s.rest.skip();
      await settle(tester, s.app);
      expect(phone.starts, 1);

      await s.app.settings.setRestLockScreen(false);
      await settle(tester, s.app);
      await s.app.settings.setRestLockScreen(true);
      await settle(tester, s.app);
      expect(phone.starts, 2);
      expect(phone.card!.detail, 'Set 2 of 3 · 5 × 100 kg');
    });
  });

  group('launch', () {
    /// A workout `open` the app was killed in, with set 1 of Back Squat.
    Future<void> openWorkout(Database db) async {
      final now = clock.now();
      final repo = SessionRepository(db);
      await repo.insertSession(
          WorkoutSession(id: 'open', date: now.subtract(const Duration(minutes: 10)), durationSeconds: 0));
      await repo.insertSet(SetEntry(
          id: 'set-1',
          sessionId: 'open',
          exerciseId: 'seed-back-squat',
          actualReps: 5,
          actualWeight: 100,
          setNumber: 1,
          loggedAt: now.subtract(const Duration(minutes: 1))));
    }

    WorkoutCard left(String session) => WorkoutCard(
          sessionId: session,
          workout: 'Freeform workout',
          headline: 'Back Squat',
          clockStart: DateTime(2026, 10, 11, 17),
        );

    testWidgets("an earlier run's card for a workout still open is taken over; any other goes", (tester) async {
      final phone = FakeLiveActivities();
      final kept = phone.leave(left('open'));
      final stale = phone.leave(left('finished-long-ago'));
      final app = await pumpApp(tester, seed: openWorkout, liveActivities: phone);
      expect(phone.calls, ['end $stale']);
      expect(phone.cards.keys, [kept]);

      unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
      await tester.pumpAndSettle();
      await settle(tester, app);
      expect(phone.calls.last, 'update $kept', reason: 'its card, not a second one');
      expect(phone.starts, 0);
      expect(phone.card!.sessionId, 'open');
      expect(phone.card!.clockStart, isNot(left('open').clockStart), reason: 'it shows the workout as it is now');
    });

    testWidgets("an earlier run's card goes once its workout is discarded from Home", (tester) async {
      final phone = FakeLiveActivities();
      final kept = phone.leave(left('open'));
      final app = await pumpApp(tester, seed: openWorkout, liveActivities: phone);
      expect(phone.cards.keys, [kept]);
      await app.history.deleteSession('open');
      await settle(tester, app);
      expect(phone.calls, ['end $kept']);
      expect(phone.cards, isEmpty);
    });

    testWidgets("Settings' switch off: an earlier run's cards all go", (tester) async {
      final phone = FakeLiveActivities();
      phone.leave(left('open'));
      await pumpApp(tester, seed: openWorkout, liveActivities: phone, prefs: {'settings.restLockScreen': false});
      expect(phone.cards, isEmpty);
    });

    testWidgets("Settings' switch turned off later: the card kept at launch goes at once, and opening its workout "
        'brings none', (tester) async {
      final phone = FakeLiveActivities();
      final kept = phone.leave(left('open'));
      final app = await pumpApp(tester, seed: openWorkout, liveActivities: phone);
      expect(phone.cards.keys, [kept], reason: 'kept for its workout, which is not in memory');

      await app.settings.setRestLockScreen(false);
      await settle(tester, app);
      expect(phone.calls, ['end $kept']);
      expect(phone.cards, isEmpty);

      unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
      await tester.pumpAndSettle();
      await settle(tester, app);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(phone.calls, ['end $kept'], reason: 'the switch is off: no card');

      await app.settings.setRestLockScreen(true);
      await settle(tester, app);
      expect(phone.calls.last, 'start open');
      expect(phone.card!.sessionId, 'open');
    });

    testWidgets("another open workout's card kept at launch goes when this one's starts", (tester) async {
      final phone = FakeLiveActivities();
      Future<void> twoOpen(Database db) async {
        await openWorkout(db);
        await SessionRepository(db).insertSession(WorkoutSession(
            id: 'other', date: clock.now().subtract(const Duration(minutes: 30)), durationSeconds: 0));
        await SessionRepository(db).insertSet(SetEntry(
            id: 'set-o',
            sessionId: 'other',
            exerciseId: 'seed-back-squat',
            actualReps: 5,
            actualWeight: 100,
            setNumber: 1,
            loggedAt: clock.now().subtract(const Duration(minutes: 20))));
      }

      final other = phone.leave(left('other'));
      final app = await pumpApp(tester, seed: twoOpen, liveActivities: phone);
      expect(app.history.inProgress, hasLength(2));
      expect(phone.cards.keys, [other]);

      unawaited(resumeWorkout(
          tester.element(find.byType(MainShell)), app.history.inProgress.firstWhere((w) => w.id == 'open')));
      await tester.pumpAndSettle();
      await settle(tester, app);
      expect(phone.calls, ['end $other', 'start open'], reason: 'one card, the workout the lifter is in');
      expect(phone.card!.sessionId, 'open');
    });

    testWidgets('a tap on the card that launched the app opens its workout', (tester) async {
      final phone = FakeLiveActivities()..launchLink = 'open';
      phone.leave(left('open'));
      await pumpApp(tester, seed: openWorkout, liveActivities: phone);
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller.session.id, 'open');
    });
  });

  group('a tap on the card', () {
    testWidgets('opens the minimised workout over the tabs; with it on screen, nothing changes', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      final id = s.controller.session.id;
      await logNext(tester, s, 'Log set 1');
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);

      phone.tap(id);
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(identical(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller, s.controller),
          isTrue, reason: 'the workout as it was left, rest and all');

      phone.tap(id);
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      // A card from a workout no longer open opens nothing.
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      phone.tap('gone');
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(phone.card!.restEnd, isNotNull, reason: 'the minimised rest is still on the card');
    });

    testWidgets('does nothing while a page or a sheet covers the tabs; once they are gone it opens the workout',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      final id = s.controller.session.id;
      await logNext(tester, s, 'Log set 1');
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();

      // A pushed page: Settings.
      await openSettingsGroup(tester, SettingsGroup.workout);
      phone.tap(id);
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing, reason: "the lifter's place there is kept");
      expect(find.byType(SettingsGroupScreen), findsOneWidget);
      await backOrLeaveSettings(tester);
      expect(find.byType(SettingsGroupScreen), findsNothing);

      // A sheet over the tabs.
      unawaited(showModalBottomSheet<void>(
        context: tester.element(find.byType(MainShell)),
        builder: (_) => const SizedBox(height: 200, child: Center(child: Text('A sheet'))),
      ));
      await tester.pumpAndSettle();
      phone.tap(id);
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsNothing, reason: 'a restore must never run under a workout');
      expect(find.text('A sheet'), findsOneWidget);
      Navigator.of(tester.element(find.text('A sheet'))).pop();
      await tester.pumpAndSettle();

      phone.tap(id);
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget, reason: 'the tabs showing: the workout opens');
      expect(identical(tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller, s.controller),
          isTrue);
      s.rest.skip();
    });
  });
}
