import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;
import 'package:workout_tracker/db/repositories/routine_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';
import 'package:workout_tracker/utils/units.dart';

import '../support/fake_live_activities.dart';
import '../support/harness.dart';

/// The iOS card's buttons (iOS 17+; roadmap P8 part 4, hevy-reference §2.12
/// "Lock screen" and S26): Complete set, +15 and Skip act on the workout as
/// the notifications' buttons do. Taken live while the app runs, the rest,
/// its alert and the card follow before the answer goes back; kept by the
/// platform while the app wasn't there to take them, they are drained on
/// launch and on coming back (each once), replayed through the same checks,
/// and the card goes back to the workout's real state.
void main() {
  const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final state in states) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  /// Lets the card follow: a frame, then the service's calls.
  Future<void> settle(WidgetTester tester, AppHarness app) async {
    await tester.pump();
    await app.liveActivities!.settled;
    await tester.pump();
  }

  Future<SessionHarness> start(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
    final s = await pumpSession(tester, prefs: prefs, liveActivities: FakeLiveActivities());
    await settle(tester, s.app);
    return s;
  }

  /// The lifter taps [kind] on the card; whether the app took it live.
  Future<bool> press(WidgetTester tester, SessionHarness s, RestActionKind kind, {DateTime? at, String? id}) async {
    final taken = s.app.cards!.press(kind, at: at, id: id);
    await tester.pump();
    await tester.pump();
    final answer = await taken;
    await settle(tester, s.app);
    return answer;
  }

  Future<List<SetEntry>> stored(SessionHarness s) => s.app.sessions.getSetsForSession(s.controller.session.id);

  String nextUp(ActiveSessionController c) => c.nextUpLabel(WeightUnit.kg)!;

  group('what the buttons act on', () {
    testWidgets('between rests Complete set, on the set that is next; resting +15 and Skip too, on this rest',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      var card = phone.card!;
      expect(card.buttonsAt(clock.now()), [RestActionKind.complete]);
      expect(
        card.target,
        RestActionTarget(sessionId: s.controller.session.id, generation: s.rest.generation, next: nextUp(s.controller)),
      );
      expect(
        card.target!.next,
        'Back Squat · Set 1 · 5 × 100 kg',
        reason: "the dock's words, which a live tap is checked against",
      );
      expect(card.skipTarget, isNull, reason: 'no rest to skip');
      // What its Complete set starts with the app away: set 1's 1:30, timed
      // and alerted on the card by itself.
      expect(
        (card.savedHeadline, card.savedDetail, card.afterSeconds),
        ('Set saved', "It's logged when you open AGAIN. Your next set is up when this ends.", 90),
      );
      expect(card.afterAlert, {'title': 'Rest over', 'body': 'Time for your next set.', 'sound': 'default'});

      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      card = phone.card!;
      expect(card.buttonsAt(clock.now()),
          [RestActionKind.complete, RestActionKind.minus15, RestActionKind.plus15, RestActionKind.skip]);
      expect(card.target!.generation, s.rest.generation);
      expect(card.target!.endsAt, s.rest.endsAt);
      expect(card.target!.next, 'Back Squat · Set 2 · 5 × 100 kg');
      expect(card.skipTarget!.generation, s.rest.generation + 1, reason: "what the app's Skip moves to");
      expect(card.skipTarget!.endsAt, isNull);
      s.rest.skip();
    });

    testWidgets('none while the workout is paused; none to complete once all sets are done', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      s.controller.pause();
      await settle(tester, s.app);
      expect(phone.card!.target, isNull);
      expect(phone.card!.buttonsAt(clock.now()), isEmpty, reason: "Android's countdown is down while paused too");
      s.controller.resumeFromPause();
      await settle(tester, s.app);
      expect(phone.card!.buttonsAt(clock.now()), hasLength(4));
      s.rest.skip();
      await tester.tap(find.text('Log set 2'));
      await settle(tester, s.app);
      s.rest.skip();
      await tester.tap(find.text('Log set 3'));
      await settle(tester, s.app);
      expect(phone.card!.done, isTrue);
      expect(phone.card!.canComplete, isFalse);
    });

    testWidgets('a set logged that starts no rest moves the buttons on to the new generation', (tester) async {
      // The rest timer off: the card still shows the workout, and its
      // Complete set; each set logged skips (a new generation, nothing else).
      final s = await start(tester, prefs: {RestStore.timersEnabledKey: false});
      final phone = s.app.cards!;
      final before = phone.card!.target!.generation;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      expect(s.rest.isActive, isFalse);
      expect(phone.card!.target!.generation, s.rest.generation);
      expect(phone.card!.target!.generation, greaterThan(before));
      expect(await press(tester, s, RestActionKind.complete), isTrue);
      expect(s.controller.exercises.single.sets, hasLength(2), reason: 'not stale: set 2 is logged');
    });
  });

  group('taken live, while the app runs', () {
    testWidgets('+15: the rest, its alert and the card move on 15 s, once per tap', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final end = s.rest.endsAt!;
      final tapped = clock.now();

      expect(await press(tester, s, RestActionKind.plus15, at: tapped, id: 'p1'), isTrue);
      final later = end.add(const Duration(seconds: 15));
      expect(s.rest.endsAt, later);
      expect(s.alerts.endsAt, later, reason: 'the rest-over alert follows');
      expect(s.alerts.end!.inApp, isFalse);
      expect(phone.card!.restEnd, later);
      expect(phone.card!.target!.endsAt, later);
      expect(phone.kept, isEmpty, reason: 'the app had it');

      // The same tap again (it reached the app twice): once.
      expect(
        await phone.tapHandler!(
          RestAction(kind: RestActionKind.plus15, target: phone.card!.target!, at: tapped, id: 'p1'),
        ),
        isTrue,
      );
      await settle(tester, s.app);
      expect(s.rest.endsAt, later);
      // Another tap, two seconds on: 15 more.
      await tester.pump(const Duration(seconds: 2));
      expect(await press(tester, s, RestActionKind.plus15), isTrue);
      expect(s.rest.endsAt, later.add(const Duration(seconds: 15)));
      expect(phone.card!.restEnd, s.rest.endsAt);
      expect(phone.starts, 1, reason: 'one card all along');
      lifecycle(tester, comeBack);
      s.rest.skip();
    });

    testWidgets('Skip: the rest ends, its alert goes, the card is between rests on the new generation', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final predicted = phone.card!.skipTarget!.generation;

      expect(await press(tester, s, RestActionKind.skip), isTrue);
      expect(s.rest.isActive, isFalse);
      expect(s.alerts.end, isNull, reason: 'its alert goes');
      final card = phone.card!;
      expect((card.restStart, card.restEnd), (null, null));
      expect(card.target!.generation, s.rest.generation);
      expect(s.rest.generation, predicted, reason: 'the card predicted the generation right');
      expect(card.buttonsAt(clock.now()), [RestActionKind.complete]);
      expect(s.controller.exercises.single.sets, hasLength(1), reason: 'Skip logs nothing');
      lifecycle(tester, comeBack);
    });

    testWidgets('−15 (Hevy\'s ±15): the rest, its alert and the card lose 15 s, once per tap; down to zero it is a Skip',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final end = s.rest.endsAt!;
      final tapped = clock.now();

      expect(await press(tester, s, RestActionKind.minus15, at: tapped, id: 'm1'), isTrue);
      final sooner = end.subtract(const Duration(seconds: 15));
      expect(s.rest.endsAt, sooner);
      expect(s.alerts.endsAt, sooner, reason: 'the rest-over alert follows');
      expect(phone.card!.restEnd, sooner);
      expect(phone.card!.target!.endsAt, sooner);
      expect(
        await phone.tapHandler!(
          RestAction(kind: RestActionKind.minus15, target: phone.card!.target!, at: tapped, id: 'm1'),
        ),
        isTrue,
      );
      await settle(tester, s.app);
      expect(s.rest.endsAt, sooner, reason: 'the same tap twice is one');

      // 10 s left: −15 ends the rest, as the app's −15 does.
      await tester.pump(sooner.difference(clock.now()) - const Duration(seconds: 10));
      final predicted = phone.card!.skipTarget!.generation;
      expect(await press(tester, s, RestActionKind.minus15), isTrue);
      expect(s.rest.isActive, isFalse);
      expect(s.rest.generation, predicted, reason: 'as the card predicted for a Skip');
      expect(s.alerts.end, isNull);
      expect(phone.card!.restEnd, isNull);
      expect(phone.card!.buttonsAt(clock.now()), [RestActionKind.complete]);
      expect(phone.card!.target!.generation, s.rest.generation);
      expect(s.controller.exercises.single.sets, hasLength(1));
      lifecycle(tester, comeBack);
    });

    testWidgets('Complete set: logs the set as the dock would, starts its rest; the alert and the card follow',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      lifecycle(tester, leave);

      expect(await press(tester, s, RestActionKind.complete), isTrue);
      final squat = s.controller.exercises.single;
      expect(squat.sets.map((e) => (e.setNumber, e.actualReps, e.actualWeight)), [(1, 5, 100.0)]);
      expect(await stored(s), hasLength(1), reason: 'written by the app, as the dock writes');
      expect(s.rest.isRunning, isTrue, reason: "set 1's rest");
      expect(s.alerts.endsAt, s.rest.endsAt);
      final card = phone.card!;
      expect(card.detail, 'Set 2 of 3 · 5 × 100 kg');
      expect(card.restEnd, s.rest.endsAt);
      expect(card.target!.next, 'Back Squat · Set 2 · 5 × 100 kg');

      // Complete set during the rest: set 2, and the rest after it.
      final first = s.rest.endsAt;
      await tester.pump(const Duration(seconds: 20));
      expect(await press(tester, s, RestActionKind.complete), isTrue);
      expect(squat.sets, hasLength(2));
      expect(s.rest.endsAt, isNot(first));
      expect(phone.card!.detail, 'Set 3 of 3 · 5 × 100 kg');
      lifecycle(tester, comeBack);
      s.rest.skip();
    });

    testWidgets('a stale tap is taken but does nothing: another rest, or a set the card no longer names',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      final old = phone.card!.target!;
      s.rest.skip();
      await tester.tap(find.text('Log set 2'));
      await settle(tester, s.app);
      lifecycle(tester, leave);

      for (final kind in RestActionKind.values) {
        expect(
          await phone.tapHandler!(RestAction(kind: kind, target: old, at: clock.now(), id: 'old-${kind.id}')),
          isTrue,
        );
      }
      await settle(tester, s.app);
      expect(s.controller.exercises.single.sets, hasLength(2), reason: 'no set 3 from the older card');
      expect(s.rest.isRunning, isTrue, reason: "the old Skip doesn't end the new rest");

      final current = phone.card!.target!;
      final renamed = RestActionTarget(
        sessionId: current.sessionId,
        generation: current.generation,
        endsAt: current.endsAt,
        next: 'Back Squat · Set 9 · 1 × 1 kg',
      );
      expect(
        await phone.tapHandler!(RestAction(kind: RestActionKind.complete, target: renamed, at: clock.now(), id: 'n')),
        isTrue,
      );
      await settle(tester, s.app);
      expect(s.controller.exercises.single.sets, hasLength(2), reason: 'it never logs a set the lifter didn\'t see');
      lifecycle(tester, comeBack);
      s.rest.skip();
    });

    testWidgets('a minimised workout takes them too, and Home shows the set', (tester) async {
      final s = await start(tester);
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      lifecycle(tester, leave);
      expect(await press(tester, s, RestActionKind.complete), isTrue);
      expect(s.controller.exercises.single.sets, hasLength(2));
      expect(await stored(s), hasLength(2));
      lifecycle(tester, comeBack);
      await tester.pumpAndSettle();
      expect(s.app.history.inProgress.single.id, s.controller.session.id);
      expect(s.app.cards!.card!.detail, 'Set 3 of 3 · 5 × 100 kg');
    });
  });

  group("kept while the app wasn't there", () {
    testWidgets('Complete set kept: replayed when the app comes back, logged when it was tapped; the card re-synced',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final rest = phone.card!.target!;
      final tapped = clock.now();
      // The engine wasn't there to answer: the platform keeps the tap and
      // follows it on the card by itself.
      phone.keep(RestAction(kind: RestActionKind.complete, target: rest, at: tapped, id: 'k1'));
      expect(phone.card!.headline, 'Set saved');
      expect(phone.card!.buttonsAt(clock.now()), isEmpty);
      expect(phone.card!.restEnd, tapped.add(const Duration(seconds: 90)),
          reason: "set 2's rest the app worked out, counting down from the tap");
      await tester.pump(const Duration(seconds: 30));

      lifecycle(tester, comeBack);
      await tester.pump();
      await tester.pump();
      await settle(tester, s.app);
      final squat = s.controller.exercises.single;
      expect(squat.sets, hasLength(2));
      expect(
        squat.sets.last.loggedAt!.millisecondsSinceEpoch,
        tapped.millisecondsSinceEpoch,
        reason: 'logged when it was tapped, not when it was replayed',
      );
      expect(s.rest.isRunning, isTrue);
      expect(s.rest.remainingSeconds, inInclusiveRange(59, 60), reason: 'its rest runs from the tap');
      expect(phone.kept, isEmpty);
      expect(await s.app.settings.rest.loadQueuedActions(), isEmpty);
      final card = phone.card!;
      expect(card.headline, 'Back Squat', reason: 'the card is the workout again');
      expect(card.detail, 'Set 3 of 3 · 5 × 100 kg');
      expect(card.restEnd, s.rest.endsAt);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);

      // Coming back again: drained once.
      lifecycle(tester, leave);
      lifecycle(tester, comeBack);
      await settle(tester, s.app);
      expect(squat.sets, hasLength(2));
      s.rest.skip();
    });

    testWidgets('no double log: a Complete set taken live and kept as well (its answer came late)', (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final rest = phone.card!.target!;
      final tap = RestAction(kind: RestActionKind.complete, target: rest, at: clock.now(), id: 'twice');
      // Live...
      final taken = phone.tapHandler!(tap);
      await tester.pump();
      expect(await taken, isTrue);
      await settle(tester, s.app);
      expect(s.controller.exercises.single.sets, hasLength(2));
      // ...and kept by the platform too, which gave up waiting; plus a copy
      // under another id (the same rest).
      phone.kept
        ..add(tap)
        ..add(RestAction(kind: RestActionKind.complete, target: rest, at: tap.at, id: 'other'));

      lifecycle(tester, comeBack);
      await tester.pump();
      await tester.pump();
      await settle(tester, s.app);
      expect(s.controller.exercises.single.sets, hasLength(2), reason: 'never twice');
      expect(await stored(s), hasLength(2));
      expect(phone.kept, isEmpty);
      expect(find.textContaining('from the lock screen'), findsNothing);
      s.rest.skip();
    });

    testWidgets('+15, Skip, then Complete set, all kept: replayed in order, the set logged after the Skip',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final end = s.rest.endsAt!;
      final t = clock.now();
      phone.keep(RestAction(kind: RestActionKind.plus15, target: phone.card!.target!, at: t, id: 'a'));
      expect(phone.card!.restEnd, end.add(const Duration(seconds: 15)), reason: 'the card moved its countdown on');
      await tester.pump(const Duration(seconds: 5));
      phone.keep(RestAction(kind: RestActionKind.skip, target: phone.card!.target!, at: clock.now(), id: 'b'));
      expect(phone.card!.restEnd, isNull, reason: 'between rests');
      expect(phone.card!.buttonsAt(clock.now()), [RestActionKind.complete]);
      await tester.pump(const Duration(seconds: 5));
      final completed = clock.now();
      phone.keep(RestAction(kind: RestActionKind.complete, target: phone.card!.target!, at: completed, id: 'c'));

      lifecycle(tester, comeBack);
      await tester.pump();
      await tester.pump();
      await settle(tester, s.app);
      final squat = s.controller.exercises.single;
      expect(squat.sets, hasLength(2), reason: "the Skip's generation was the card's to predict");
      expect(squat.sets.last.loggedAt!.millisecondsSinceEpoch, completed.millisecondsSinceEpoch);
      expect(s.rest.isRunning, isTrue, reason: "set 2's rest, from the tap");
      expect(phone.card!.restEnd, s.rest.endsAt);
      expect(phone.card!.detail, 'Set 3 of 3 · 5 × 100 kg');
      expect(s.alerts.endsAt, s.rest.endsAt);
      s.rest.skip();
    });

    testWidgets('+15 kept: the rest and its alert follow when the app comes back; the card shows the same',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final end = s.rest.endsAt!;
      phone.keep(RestAction(kind: RestActionKind.plus15, target: phone.card!.target!, at: clock.now(), id: 'a'));
      final shownByPhone = phone.card!.restEnd;
      lifecycle(tester, comeBack);
      await settle(tester, s.app);
      await settle(tester, s.app);
      expect(s.rest.endsAt, end.add(const Duration(seconds: 15)));
      expect(s.alerts.endsAt, s.rest.endsAt);
      expect(phone.card!.restEnd, s.rest.endsAt);
      expect(shownByPhone, s.rest.endsAt, reason: 'the card and the app agree');
      s.rest.skip();
    });

    testWidgets(
        '+15 kept, taken after the old end but before the card\'s: the rest comes back to the end the card showed',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final end = s.rest.endsAt!;
      // Tapped 5 s before the end; the engine wasn't there to answer.
      await tester.pump(end.difference(clock.now()) - const Duration(seconds: 5));
      phone.keep(RestAction(kind: RestActionKind.plus15, target: phone.card!.target!, at: clock.now(), id: 'late'));
      final later = end.add(const Duration(seconds: 15));
      expect(phone.card!.restEnd, later, reason: 'the card and its alert moved at the tap');

      // Back 5 s after the old end: the timer ran out meanwhile.
      await tester.pump(const Duration(seconds: 10));
      expect(s.rest.isOvertime, isTrue);
      lifecycle(tester, comeBack);
      await tester.pump();
      await tester.pump();
      await settle(tester, s.app);
      expect(s.rest.isRunning, isTrue, reason: '10 s left, as the card says');
      expect(s.rest.endsAt, later);
      expect(s.alerts.endsAt, later);
      expect(phone.card!.restEnd, later);
      s.rest.skip();
    });

    testWidgets('stale or foreign kept taps are dropped: another workout, an older rest, before the workout started',
        (tester) async {
      final s = await start(tester);
      final phone = s.app.cards!;
      await tester.tap(find.text('Log set 1'));
      await settle(tester, s.app);
      lifecycle(tester, leave);
      final rest = phone.card!.target!;
      final end = s.rest.endsAt;
      phone.kept.addAll([
        RestAction(
          kind: RestActionKind.complete,
          target: RestActionTarget(sessionId: 'gone', generation: rest.generation),
          at: clock.now(),
          id: 'gone',
        ),
        RestAction(
          kind: RestActionKind.complete,
          target: RestActionTarget(sessionId: rest.sessionId, generation: rest.generation - 1, next: rest.next),
          at: clock.now(),
          id: 'older',
        ),
      ]);
      // One the card followed by itself (+15 on its countdown), then the
      // app drops: the card goes back to what the app has.
      phone.keep(
        RestAction(
          kind: RestActionKind.plus15,
          target: rest,
          at: s.controller.startedAt.subtract(const Duration(minutes: 1)),
          id: 'before',
        ),
      );
      expect(phone.card!.restEnd, end!.add(const Duration(seconds: 15)));
      lifecycle(tester, comeBack);
      await tester.pump();
      await tester.pump();
      await settle(tester, s.app);
      expect(s.controller.exercises.single.sets, hasLength(1));
      expect(s.rest.endsAt, end, reason: 'a tap from before the workout started is not for it');
      expect(phone.card!.restEnd, end, reason: 'the card is put back, though the workout is as it was');
      expect(phone.kept, isEmpty);
      expect(await s.app.settings.rest.loadQueuedActions(), isEmpty, reason: "another workout's isn't kept for");
      s.rest.skip();
    });

    testWidgets('a workout not in memory: the platform keeps the tap, and the workout replays it when opened',
        (tester) async {
      await FakeClock().run(() async {
        final phone = FakeLiveActivities();
        final left = phone.leave(_leftCard('open', generation: 7));
        final app = await pumpApp(
          tester,
          seed: _openWorkout(),
          liveActivities: phone,
          prefs: {
            RestStore.activeKey: _restLeft(endsAt: FakeClock.defaultStart.add(const Duration(seconds: 60))),
            RestStore.generationKey: 7,
          },
        );
        await settle(tester, app);
        expect(phone.listening, isTrue);
        final tapped = clock.now();
        // On Home, the workout not opened since the launch.
        final taken = phone.press(RestActionKind.complete, sessionId: 'open', at: tapped, id: 'home');
        await tester.pump();
        expect(await taken, isFalse, reason: 'not in memory: the platform keeps it and follows it');
        expect(phone.cards[left]!.headline, 'Set saved');

        lifecycle(tester, leave);
        lifecycle(tester, comeBack);
        await settle(tester, app);
        expect(phone.kept, isEmpty, reason: 'moved to the replay');
        expect(await app.settings.rest.loadQueuedActions(), hasLength(1));

        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        await settle(tester, app);
        final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
        expect(c.exercises.single.sets.map((e) => e.setNumber), [1, 2]);
        expect(c.exercises.single.sets.last.loggedAt, tapped);
        expect(phone.starts, 0, reason: 'its card, taken over');
        expect(phone.cards[left]!.headline, 'Back Squat');
        expect(phone.cards[left]!.detail, 'Set 3 of 3 · 5 × 100 kg');
        _restOf(tester).skip();
      });
    });
  });

  group('after a kill', () {
    testWidgets("launch moves the kept taps to the replay; the workout reopened logs the set when it was tapped",
        (tester) async {
      await FakeClock().run(() async {
        final tapped = FakeClock.defaultStart.subtract(const Duration(seconds: 5));
        final ends = FakeClock.defaultStart.add(const Duration(seconds: 30));
        final phone = FakeLiveActivities();
        final left = phone.leave(_leftCard('open', generation: 7, endsAt: ends));
        phone.kept.add(
          RestAction(
            kind: RestActionKind.complete,
            target: RestActionTarget(
              sessionId: 'open',
              generation: 7,
              endsAt: ends,
              next: 'Back Squat · Set 2 · 5 × 100 kg',
            ),
            at: tapped,
            id: 'k1',
          ),
        );
        final app = await pumpApp(
          tester,
          seed: _openWorkout(),
          liveActivities: phone,
          prefs: {
            RestStore.activeKey: _restLeft(endsAt: ends),
            RestStore.generationKey: 7,
          },
        );
        expect(phone.kept, isEmpty);
        expect(await app.settings.rest.loadQueuedActions(), hasLength(1));

        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        await settle(tester, app);
        final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
        expect(c.exercises.single.sets.map((e) => e.setNumber), [1, 2]);
        expect(c.exercises.single.sets.last.loggedAt, tapped);
        expect(await app.settings.rest.loadQueuedActions(), isEmpty);
        expect(find.text('Logged 1 set from the lock screen.'), findsWidgets);
        final rest = _restOf(tester);
        expect(rest.isRunning, isTrue);
        expect(rest.generation, greaterThan(7));
        expect(phone.calls.last, 'update $left', reason: 'its card, not a second one');
        expect(phone.cards[left]!.restEnd, rest.endsAt);
        rest.skip();
      });
    });

    testWidgets(
      '+15 kept: the stored rest moves on at launch, so the workout reopened late restores the card\'s end, once',
      (tester) async {
        await FakeClock().run(() async {
          final ends = FakeClock.defaultStart.add(const Duration(seconds: 10));
          final phone = FakeLiveActivities();
          phone.leave(_leftCard('open', generation: 7, endsAt: ends));
          phone.kept.add(
            RestAction(
              kind: RestActionKind.plus15,
              target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends),
              at: FakeClock.defaultStart,
              id: 'p1',
            ),
          );
          final app = await pumpApp(
            tester,
            seed: _openWorkout(),
            liveActivities: phone,
            prefs: {
              RestStore.activeKey: _restLeft(endsAt: ends),
              RestStore.generationKey: 7,
            },
          );
          final later = ends.add(const Duration(seconds: 15));
          expect(app.settings.rest.loadSnapshot()!.endsAt, later, reason: 'as the card moved it');

          // Opened after the old end, before the new one.
          await tester.pump(const Duration(seconds: 15));
          unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
          await tester.pumpAndSettle();
          final rest = _restOf(tester);
          expect(rest.isRunning, isTrue, reason: 'not over: the card said 10 s more');
          expect(rest.endsAt, later, reason: 'the replay found the tap taken');
          expect(app.alerts.endsAt, later);
          rest.skip();
        });
      },
    );

    testWidgets("a workout with no set stored yet stays at launch for the card's Complete set", (tester) async {
      await FakeClock().run(() async {
        final ends = FakeClock.defaultStart.add(const Duration(seconds: 30));
        final phone = FakeLiveActivities();
        phone.leave(_leftCard('open', generation: 7, endsAt: ends));
        phone.kept.add(
          RestAction(
            kind: RestActionKind.complete,
            target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends),
            at: FakeClock.defaultStart.subtract(const Duration(seconds: 5)),
            id: 'k1',
          ),
        );
        final app = await pumpApp(
          tester,
          seed: _openWorkout(withSet: false),
          liveActivities: phone,
          prefs: {
            RestStore.activeKey: _restLeft(endsAt: ends),
            RestStore.generationKey: 7,
          },
        );
        expect(app.history.inProgress.map((w) => w.id), ['open'], reason: 'not pruned: a set waits for it');
      });
    });

    testWidgets("+15 kept, drained after the old end but before the card's: the stored rest follows the card",
        (tester) async {
      await FakeClock().run(() async {
        // The rest ended 5 s before the launch; +15 was tapped 5 s before
        // that, so the card (and its alert) moved to 10 s after the launch.
        final ends = FakeClock.defaultStart.subtract(const Duration(seconds: 5));
        final phone = FakeLiveActivities();
        phone.leave(_leftCard('open', generation: 7, endsAt: ends));
        phone.kept.add(RestAction(
          kind: RestActionKind.plus15,
          target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends),
          at: ends.subtract(const Duration(seconds: 5)),
          id: 'p1',
        ));
        final app = await pumpApp(
          tester,
          seed: _openWorkout(),
          liveActivities: phone,
          prefs: {RestStore.activeKey: _restLeft(endsAt: ends), RestStore.generationKey: 7},
        );
        final later = ends.add(const Duration(seconds: 15));
        expect(app.settings.rest.loadSnapshot()!.endsAt, later, reason: 'worked out from the tap, as the card was');

        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        final rest = _restOf(tester);
        expect(rest.isRunning, isTrue, reason: 'the card said 10 s more, not "Rest over"');
        expect(rest.endsAt, later);
        expect(app.alerts.endsAt, later, reason: 'the alert the card moved stays');
        rest.skip();
      });
    });

    testWidgets('−15 kept: the stored rest loses 15 s; down to zero it is skipped, and a Complete set after it logs',
        (tester) async {
      await FakeClock().run(() async {
        final now = FakeClock.defaultStart;
        // 12 s left when −15 was tapped: the card went between rests, its
        // buttons on generation 8, and Complete set was tapped then.
        final ends = now.add(const Duration(seconds: 10));
        final phone = FakeLiveActivities();
        phone.leave(_leftCard('open', generation: 7, endsAt: ends));
        phone.kept.addAll([
          RestAction(
            kind: RestActionKind.minus15,
            target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends),
            at: now.subtract(const Duration(seconds: 2)),
            id: 'm1',
          ),
          RestAction(
            kind: RestActionKind.complete,
            target: const RestActionTarget(sessionId: 'open', generation: 8, next: 'Back Squat · Set 2 · 5 × 100 kg'),
            at: now.subtract(const Duration(seconds: 1)),
            id: 'c1',
          ),
        ]);
        final app = await pumpApp(
          tester,
          seed: _openWorkout(),
          liveActivities: phone,
          prefs: {RestStore.activeKey: _restLeft(endsAt: ends), RestStore.generationKey: 7},
        );
        expect(app.settings.rest.loadSnapshot(), isNull, reason: 'skipped, as the app\'s −15 to zero does');
        expect(app.settings.rest.restGeneration, 8);

        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        await settle(tester, app);
        final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
        expect([for (final e in c.exercises.single.sets) (e.setNumber, e.loggedAt)],
            [(1, now.subtract(const Duration(minutes: 1))), (2, now.subtract(const Duration(seconds: 1)))]);
        expect(await app.settings.rest.loadQueuedActions(), isEmpty);
        _restOf(tester).skip();
      });
    });

    testWidgets('−15 kept with time left: the stored rest ends 15 s sooner, once', (tester) async {
      await FakeClock().run(() async {
        final now = FakeClock.defaultStart;
        final ends = now.add(const Duration(seconds: 60));
        final phone = FakeLiveActivities();
        phone.leave(_leftCard('open', generation: 7, endsAt: ends));
        phone.kept.add(RestAction(
          kind: RestActionKind.minus15,
          target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends),
          at: now.subtract(const Duration(seconds: 2)),
          id: 'm1',
        ));
        final app = await pumpApp(
          tester,
          seed: _openWorkout(),
          liveActivities: phone,
          prefs: {RestStore.activeKey: _restLeft(endsAt: ends), RestStore.generationKey: 7},
        );
        final sooner = ends.subtract(const Duration(seconds: 15));
        expect(app.settings.rest.loadSnapshot()!.endsAt, sooner);
        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        final rest = _restOf(tester);
        expect(rest.endsAt, sooner, reason: 'the replay found the tap taken');
        rest.skip();
      });
    });

    testWidgets("a workout with no set and no rest stays for the card's Complete set between rests, and logs it",
        (tester) async {
      await FakeClock().run(() async {
        final tapped = FakeClock.defaultStart.subtract(const Duration(seconds: 5));
        final phone = FakeLiveActivities();
        final left = phone.leave(_leftCard('open', generation: 7));
        phone.kept.add(RestAction(
          kind: RestActionKind.complete,
          target: const RestActionTarget(sessionId: 'open', generation: 7, next: 'Back Squat · Set 1 · 5 × 100 kg'),
          at: tapped,
          id: 'k1',
        ));
        final app = await pumpApp(tester,
            seed: _openRoutineWorkout(), liveActivities: phone, prefs: {RestStore.generationKey: 7});
        expect(app.history.inProgress.map((w) => w.id), ['open'], reason: 'not pruned: the card said "Set saved"');
        expect(phone.cards.keys, [left], reason: 'its card kept for it');

        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        await settle(tester, app);
        final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
        expect([for (final e in c.exercises.single.sets) (e.setNumber, e.actualReps, e.actualWeight, e.loggedAt)],
            [(1, 5, 100.0, tapped)]);
        expect(await app.sessions.getSetsForSession('open'), hasLength(1));
        expect(phone.calls.last, 'update $left');
        _restOf(tester).skip();
      });
    });

    testWidgets('a workout with no set: kept Skip then Complete set (on the generation the Skip moves to) keep it too',
        (tester) async {
      await FakeClock().run(() async {
        final now = FakeClock.defaultStart;
        final ends = now.add(const Duration(seconds: 30));
        final phone = FakeLiveActivities();
        phone.leave(_leftCard('open', generation: 7, endsAt: ends));
        phone.kept.addAll([
          RestAction(
            kind: RestActionKind.skip,
            target: RestActionTarget(sessionId: 'open', generation: 7, endsAt: ends),
            at: now.subtract(const Duration(seconds: 10)),
            id: 's1',
          ),
          RestAction(
            kind: RestActionKind.complete,
            target: const RestActionTarget(sessionId: 'open', generation: 8, next: 'Back Squat · Set 1 · 5 × 100 kg'),
            at: now.subtract(const Duration(seconds: 5)),
            id: 'c1',
          ),
        ]);
        final app = await pumpApp(
          tester,
          seed: _openRoutineWorkout(),
          liveActivities: phone,
          prefs: {
            // Its rest started by hand before its first set.
            RestStore.activeKey: _restLeft(endsAt: ends, next: 'Back Squat · Set 1 · 5 × 100 kg'),
            RestStore.generationKey: 7,
          },
        );
        expect(app.history.inProgress.map((w) => w.id), ['open']);

        unawaited(resumeWorkout(tester.element(find.byType(MainShell)), app.history.inProgress.single));
        await tester.pumpAndSettle();
        await settle(tester, app);
        final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
        expect([for (final e in c.exercises.single.sets) (e.setNumber, e.loggedAt)],
            [(1, now.subtract(const Duration(seconds: 5)))]);
        _restOf(tester).skip();
      });
    });

    test("a workout awaits the card's Complete set with or without a rest, on the generation the replay will have",
        () async {
      final ends = DateTime(2026, 1, 5, 18, 1);
      RestAction tap(RestActionKind kind, {String session = 'open', int generation = 7, String? id = 'card'}) =>
          RestAction(
            kind: kind,
            target: RestActionTarget(sessionId: session, generation: generation, endsAt: ends),
            at: DateTime(2026, 1, 5, 18),
            id: id,
          );
      Future<Set<String>> awaiting(List<RestAction> queue, {bool rest = false}) async {
        SharedPreferences.setMockInitialValues({
          if (rest) RestStore.activeKey: _restLeft(endsAt: ends),
          RestStore.generationKey: 7,
          RestStore.actionQueueKey: [for (final a in queue) jsonEncode(a.toJson())],
        });
        return RestStore(await SharedPreferences.getInstance()).workoutsAwaitingSet();
      }

      expect(await awaiting([tap(RestActionKind.complete)]), {'open'}, reason: 'between rests: no rest needed');
      expect(await awaiting([tap(RestActionKind.complete, id: null)]), isEmpty,
          reason: "a notification's Complete set needs its rest (P7, unchanged)");
      expect(await awaiting([tap(RestActionKind.complete, generation: 6)]), isEmpty, reason: 'an older rest');
      expect(await awaiting([tap(RestActionKind.skip), tap(RestActionKind.complete, generation: 8)], rest: true),
          {'open'}, reason: "after a kept Skip, on its generation");
      expect(await awaiting([tap(RestActionKind.complete, generation: 8)]), isEmpty, reason: 'no Skip before it');
      expect(await awaiting([tap(RestActionKind.skip, generation: 6), tap(RestActionKind.complete, generation: 7)]),
          {'open'}, reason: 'a stale Skip moves nothing');
      expect(
          await awaiting([
            tap(RestActionKind.complete, session: 'a'),
            tap(RestActionKind.complete, session: 'b', generation: 3),
          ]),
          {'a'});
      expect(await awaiting([tap(RestActionKind.plus15), tap(RestActionKind.minus15)]), isEmpty, reason: 'no set');
    });
  });
}

/// An open freeform workout `open` the app was killed in, started 10
/// minutes before [FakeClock.defaultStart]: Back Squat set 1 logged a
/// minute before, unless not [withSet].
Future<void> Function(Database db) _openWorkout({bool withSet = true}) => (db) async {
      final now = FakeClock.defaultStart;
      final repo = SessionRepository(db);
      await repo.insertSession(
        WorkoutSession(id: 'open', date: now.subtract(const Duration(minutes: 10)), durationSeconds: 0),
      );
      if (!withSet) return;
      await repo.insertSet(
        SetEntry(
          id: 'set-1',
          sessionId: 'open',
          exerciseId: 'seed-back-squat',
          actualReps: 5,
          actualWeight: 100,
          setNumber: 1,
          loggedAt: now.subtract(const Duration(minutes: 1)),
        ),
      );
    };

/// An open workout `open` of the Legs routine (Back Squat 3 × 5 at 100
/// kg), started 5 minutes before [FakeClock.defaultStart], nothing logged.
Future<void> Function(Database db) _openRoutineWorkout() => (db) async {
      await RoutineRepository(db).save(testRoutine, testRoutineItems);
      await SessionRepository(db).insertSession(WorkoutSession(
        id: 'open',
        date: FakeClock.defaultStart.subtract(const Duration(minutes: 5)),
        durationSeconds: 0,
        routineId: testRoutine.id,
      ));
    };

/// Back Squat's rest before [next] (after set 1), as a killed run left it.
String _restLeft({required DateTime endsAt, String next = 'Back Squat · Set 2 · 5 × 100 kg'}) => jsonEncode(
      RestSnapshot(
        sessionId: 'open',
        phase: RestPhase.running,
        totalSeconds: 90,
        endsAt: endsAt,
        title: 'Back Squat',
        next: next,
      ).toJson(),
    );

/// The card a killed run left up for [session], resting until [endsAt]
/// (between rests without), its buttons on [generation].
WorkoutCard _leftCard(String session, {required int generation, DateTime? endsAt}) => WorkoutCard(
      sessionId: session,
      workout: 'Freeform workout',
      headline: 'Back Squat',
      detail: 'Set 2 · 5 × 100 kg',
      restStart: endsAt?.subtract(const Duration(seconds: 90)),
      restEnd: endsAt,
      clockStart: FakeClock.defaultStart.subtract(const Duration(minutes: 10)),
      target: RestActionTarget(
        sessionId: session,
        generation: generation,
        endsAt: endsAt,
        next: 'Back Squat · Set 2 · 5 × 100 kg',
      ),
      skipTarget: RestActionTarget(sessionId: session, generation: generation + 1),
      canComplete: true,
      savedHeadline: 'Set saved',
      savedDetail: "It's logged when you open AGAIN, with your next rest.",
    );

RestTimerController _restOf(WidgetTester tester) {
  final screen = find.byType(ActiveSessionScreen);
  return tester.element(find.descendant(of: screen, matching: find.byType(Scaffold)).first).read<RestTimerController>();
}
