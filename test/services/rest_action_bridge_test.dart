import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/services/rest_action_bridge.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';

import '../support/fake_notifications.dart';
import '../support/harness.dart';

/// The lock screen's buttons on their way in (roadmap P7): the payload, the
/// background isolate's handler handing a tap to the main isolate's port
/// when it answers and queueing it in `rest.actionQueue` when it doesn't,
/// and what the lock screen does by itself for a queued tap.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final end = DateTime(2026, 1, 5, 18, 1, 30);
  final target = RestActionTarget(sessionId: 's1', generation: 4, endsAt: end);
  final at = DateTime(2026, 1, 5, 18, 0, 40);
  RestAction tap(RestActionKind kind) => RestAction(kind: kind, target: target, at: at);

  NotificationResponse response(String? actionId, String? payload,
          {NotificationResponseType type = NotificationResponseType.selectedNotificationAction}) =>
      NotificationResponse(notificationResponseType: type, id: 1115, actionId: actionId, payload: payload);

  tearDown(() => IsolateNameServer.removePortNameMapping(restActionPortName));

  group('the payload', () {
    test('a target and a tap round-trip; anything else is no rest action', () {
      expect(RestActionTarget.decode(target.encode()), target);
      const overtime = RestActionTarget(sessionId: 's1', generation: 4);
      expect(RestActionTarget.decode(overtime.encode()), overtime);
      for (final bad in [null, '', 'x', '[]', '{"v":2,"s":"s1","g":4}', '{"v":1,"s":1,"g":4}', '{"v":1,"s":"s1"}']) {
        expect(RestActionTarget.decode(bad), isNull, reason: '$bad');
      }
      final a = tap(RestActionKind.plus15);
      expect(RestAction.fromJson(jsonDecode(jsonEncode(a.toJson()))), a);
      expect(a.toJson().containsKey('i'), isFalse, reason: "the notifications' taps have no id");
      expect(RestAction.fromJson({'a': 'nap', 'p': target.encode(), 't': 1}), isNull);
      expect(RestAction.fromJson({'a': 7, 'p': target.encode(), 't': 1}), isNull, reason: 'junk, not a throw');
    });

    test("the iOS card's taps carry an id, which tells two taps apart and survives the queue", () {
      final card = RestAction(kind: RestActionKind.complete, target: target, at: at, id: 'tap-1');
      expect(card.toJson()['i'], 'tap-1');
      expect(RestAction.fromJson(jsonDecode(jsonEncode(card.toJson()))), card);
      expect(card, isNot(RestAction(kind: RestActionKind.complete, target: target, at: at, id: 'tap-2')));
      expect(RestAction.fromJson({...card.toJson(), 'i': ''})!.id, isNull);
      expect(RestAction.fromJson({...card.toJson(), 'i': 3})!.id, isNull);
    });

    test('a button with our payload is an action; a tap on the notification or a stranger is not', () {
      final a = RestAction.fromResponse(response('complete', target.encode()), at: at)!;
      expect((a.kind, a.target, a.at), (RestActionKind.complete, target, at));
      expect(RestAction.fromResponse(response(null, target.encode(), type: NotificationResponseType.selectedNotification), at: at),
          isNull);
      expect(RestAction.fromResponse(response('reply', target.encode()), at: at), isNull);
      expect(RestAction.fromResponse(response('skip', null), at: at), isNull);
    });
  });

  group('the background handler', () {
    test("live: the main isolate's port answers, so nothing is queued", () async {
      final heard = <RestAction>[];
      final port = RestActionPort(onAction: heard.add)..open();
      addTearDown(port.close);
      final queued = <RestAction>[];
      final how = await deliverRestAction(
        tap(RestActionKind.complete),
        lookup: IsolateNameServer.lookupPortByName,
        enqueue: (a) async => queued.add(a),
      );
      expect(how, RestDelivery.live);
      await pumpEventQueue();
      expect(heard, [tap(RestActionKind.complete)]);
      expect(queued, isEmpty);
    });

    test('queued: no app to answer (no port)', () async {
      final queued = <RestAction>[];
      final how = await deliverRestAction(
        tap(RestActionKind.skip),
        lookup: IsolateNameServer.lookupPortByName,
        enqueue: (a) async => queued.add(a),
      );
      expect(how, RestDelivery.queued);
      expect(queued, [tap(RestActionKind.skip)]);
    });

    test("queued: a port left by an isolate that's gone never answers", () async {
      final dead = ReceivePort();
      addTearDown(dead.close);
      IsolateNameServer.registerPortWithName(dead.sendPort, restActionPortName);
      final queued = <RestAction>[];
      final how = await deliverRestAction(
        tap(RestActionKind.plus15),
        lookup: IsolateNameServer.lookupPortByName,
        enqueue: (a) async => queued.add(a),
        ackTimeout: const Duration(milliseconds: 50),
      );
      expect(how, RestDelivery.queued);
      expect(queued, [tap(RestActionKind.plus15)]);
    });

    test('the port replaces a mapping an earlier engine left, answers no to junk, and unregisters', () async {
      final stale = ReceivePort();
      addTearDown(stale.close);
      IsolateNameServer.registerPortWithName(stale.sendPort, restActionPortName);
      final heard = <RestAction>[];
      final port = RestActionPort(onAction: heard.add)..open();
      expect(IsolateNameServer.lookupPortByName(restActionPortName), isNot(stale.sendPort));

      final reply = ReceivePort();
      IsolateNameServer.lookupPortByName(restActionPortName)!.send([
        {'a': 'complete'},
        reply.sendPort,
      ]);
      expect(await reply.first, isFalse);
      expect(heard, isEmpty);

      port.close();
      expect(IsolateNameServer.lookupPortByName(restActionPortName), isNull);
    });

    test('the entry point itself: through the port when the app runs, else into rest.actionQueue', () async {
      // The rest the tap is for is under way.
      SharedPreferences.setMockInitialValues({
        RestStore.activeKey: jsonEncode(RestSnapshot(
          sessionId: 's1',
          phase: RestPhase.running,
          totalSeconds: 90,
          endsAt: end,
        ).toJson()),
        RestStore.generationKey: target.generation,
        RestStore.languageKey: 'arabic',
      });
      addTearDown(L10n.reset);
      final heard = <RestAction>[];
      final port = RestActionPort(onAction: heard.add)..open();
      await restNotificationBackgroundHandler(response('skip', target.encode()));
      await pumpEventQueue();
      expect(heard.single.kind, RestActionKind.skip);
      port.close();

      // The app isn't running: kept for it. The plugin isn't there in a
      // test, so the lock screen's own follow-up fails quietly.
      final printed = <String?>[];
      final savedPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add(message);
      addTearDown(() => debugPrint = savedPrint);
      await restNotificationBackgroundHandler(response('complete', target.encode()));
      expect(printed, [startsWith('Rest alerts unavailable')]);
      expect(L10n.isArabic, isTrue, reason: "a new isolate starts in English: Settings' language, read from the prefs");
      final store = RestStore(await SharedPreferences.getInstance());
      expect((await store.loadQueuedActions()).map((a) => (a.kind, a.target)), [(RestActionKind.complete, target)]);
      // A tap that isn't a rest button is ignored.
      await restNotificationBackgroundHandler(response('complete', null));
      expect(await store.loadQueuedActions(), hasLength(1));
    });

    test("main opens the port before it reads the preferences: a tap during launch reaches it, not the queue", () {
      final main = File('lib/main.dart').readAsStringSync();
      final port = main.indexOf('RestAlertService()..listenForActions()');
      expect(port, greaterThan(0));
      expect(port, lessThan(main.indexOf('SharedPreferences.getInstance()')));
    });

    test('is a top-level entry point, handed to the plugin for background taps', () {
      final bridge = File('lib/services/rest_action_bridge.dart').readAsStringSync().replaceAll('\r\n', '\n');
      expect(bridge, contains("@pragma('vm:entry-point')\nFuture<void> restNotificationBackgroundHandler("));
      final service = File('lib/services/rest_alert_service.dart').readAsStringSync();
      expect(service, contains('onDidReceiveBackgroundNotificationResponse: restNotificationBackgroundHandler'));
    });
  });

  group('the queue', () {
    late SharedPreferences prefs;
    late RestStore store;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      store = RestStore(prefs);
    });

    test('keeps taps in order, at most 20; takes one workout\'s and leaves the others', () async {
      for (var i = 0; i < 22; i++) {
        await store.queueAction(RestAction(
          kind: RestActionKind.plus15,
          target: RestActionTarget(sessionId: i.isEven ? 'a' : 'b', generation: i),
          at: at,
        ));
      }
      expect((await store.loadQueuedActions()).map((a) => a.generation), [for (var i = 2; i < 22; i++) i],
          reason: 'the oldest go first');
      final a = await store.takeQueuedActions('a');
      expect(a.map((x) => x.generation), [for (var i = 2; i < 22; i += 2) i]);
      expect((await store.loadQueuedActions()).map((x) => x.sessionId).toSet(), {'b'});
      expect(await store.takeQueuedActions('a'), isEmpty);
      await store.takeQueuedActions('b');
      expect(prefs.containsKey(RestStore.actionQueueKey), isFalse);
    });

    test("is read from the phone, past this isolate's copy: a tap the background isolate kept after launch is "
        'seen, and kept by the writes made here', () async {
      // The background isolate's own copy writes it to the phone; this
      // isolate's, read before, never sees it.
      final background = tap(RestActionKind.complete);
      await SharedPreferencesStorePlatform.instance
          .setValue('StringList', 'flutter.${RestStore.actionQueueKey}', [jsonEncode(background.toJson())]);
      expect(prefs.getStringList(RestStore.actionQueueKey), isNull);
      expect(await store.loadQueuedActions(), [background]);

      final mine = RestAction(
          kind: RestActionKind.skip, target: const RestActionTarget(sessionId: 'b', generation: 1), at: at);
      await store.queueAction(mine);
      expect(await store.loadQueuedActions(), [background, mine]);
      expect(await store.takeQueuedActions('s1'), [background]);
      await store.dropQueuedActionsExcept({'s1'});
      expect(await store.loadQueuedActions(), isEmpty);
      expect(prefs.containsKey(RestStore.actionQueueKey), isFalse);
    });

    test('the generation survives a relaunch', () async {
      expect(store.restGeneration, 0);
      final timer = RestTimerController(sessionId: 's1', store: store);
      timer.start(90);
      timer.skip();
      expect(timer.generation, 2);
      timer.dispose();
      expect(RestTimerController(sessionId: 's1', store: RestStore(prefs)).generation, 2);
    });
  });

  group("the lock screen's own follow-up for a queued tap", () {
    late FakeNotificationsGateway os;
    late RestStore store;

    /// Back Squat's rest under way (generation 4, as the tap's), ending at
    /// [end]: what the app left in the preferences before it went.
    Future<void> withRest(
        {int generation = 4,
        String next = 'Back Squat · Set 2 · 5 × 100 kg',
        bool completable = true,
        RestAfter? after}) async {
      SharedPreferences.setMockInitialValues({
        RestStore.activeKey: jsonEncode(RestSnapshot(
          sessionId: 's1',
          phase: RestPhase.running,
          totalSeconds: 90,
          endsAt: end,
          title: 'Back Squat',
          next: next,
          completable: completable,
          after: after,
        ).toJson()),
        RestStore.generationKey: generation,
      });
      store = RestStore(await SharedPreferences.getInstance());
      os = FakeNotificationsGateway();
    }

    Future<void> fallback(RestAction action) =>
        restActionFallback(action, store: store, alerts: RestAlertService(os));

    test('Skip takes the alarm down', () async {
      await FakeClock(at).run(() async {
        await withRest();
        os.pending[RestAlertService.endId] = end;
        await fallback(tap(RestActionKind.skip));
        expect(os.pending, isEmpty);
        expect(os.log, containsAllInOrder(['cancel 1114', 'cancel 1115']));
        expect(store.loadSnapshot(), isNotNull, reason: 'the replay ends the rest itself');
      });
    });

    test('+15 moves the alarm, the countdown and the stored rest on, the buttons acting on the new end', () async {
      await FakeClock(at).run(() async {
        await withRest();
        await fallback(tap(RestActionKind.plus15));
        final later = end.add(const Duration(seconds: 15));
        expect(os.pending[RestAlertService.endId], later);
        expect(os.channels[RestAlertService.endId], 'heads-up');
        final countdown = os.ongoing[RestAlertService.ongoingId]!;
        expect((countdown.endsAt, countdown.title, countdown.body),
            (later, 'Resting · Back Squat', 'Next: Back Squat · Set 2 · 5 × 100 kg'));
        final next = RestActionTarget.decode(os.ongoingPayloads[RestAlertService.ongoingId])!;
        expect((next.generation, next.endsAt), (4, later));
        expect([for (final (k, _) in os.ongoingActions[RestAlertService.ongoingId]!) k], [RestActionKind.complete, RestActionKind.plus15, RestActionKind.skip]);
        final rest = store.loadSnapshot()!;
        expect((rest.endsAt, rest.totalSeconds, rest.phase), (later, 105, RestPhase.running));
        expect(rest.taps, [at.millisecondsSinceEpoch], reason: 'so the replay finds the tap taken and adds nothing');

        // A second +15, on the countdown as it is now: 15 s more.
        final again = RestAction(kind: RestActionKind.plus15, target: next, at: at.add(const Duration(seconds: 2)));
        await fallback(again);
        expect(os.pending[RestAlertService.endId], later.add(const Duration(seconds: 15)));
        expect(store.loadSnapshot()!.endsAt, later.add(const Duration(seconds: 15)));
      });
    });

    test("+15 with Settings' alert switch off moves the countdown and the rest, and posts no alarm", () async {
      await FakeClock(at).run(() async {
        await withRest();
        await (await SharedPreferences.getInstance()).setBool(RestStore.alertsKey, false);
        await fallback(tap(RestActionKind.plus15));
        final later = end.add(const Duration(seconds: 15));
        expect(os.pending, isEmpty, reason: 'the app would post none either');
        expect(os.ongoing[RestAlertService.ongoingId]!.endsAt, later);
        expect(store.loadSnapshot()!.endsAt, later);
      });
    });

    test('+15 on a rest started by hand with the timer off moves the alarm and the countdown, as the app would',
        () async {
      await FakeClock(at).run(() async {
        await withRest();
        await (await SharedPreferences.getInstance()).setBool(RestStore.timersEnabledKey, false);
        await fallback(tap(RestActionKind.plus15));
        final later = end.add(const Duration(seconds: 15));
        expect(os.pending[RestAlertService.endId], later);
        expect(os.ongoing[RestAlertService.ongoingId]!.endsAt, later);
      });
    });

    test('+15 stops at the longest rest, and does nothing once the rest is over', () async {
      await FakeClock(at).run(() async {
        // Nearly the longest rest left already: only 5 s more.
        await withRest();
        final farEnd = at.add(const Duration(seconds: RestLimits.max - 5));
        await store.writeSnapshot(
            RestSnapshot(sessionId: 's1', phase: RestPhase.running, totalSeconds: RestLimits.max - 5, endsAt: farEnd));
        await fallback(RestAction(
          kind: RestActionKind.plus15,
          target: RestActionTarget(sessionId: 's1', generation: 4, endsAt: farEnd),
          at: at,
        ));
        expect(store.loadSnapshot()!.endsAt, at.add(const Duration(seconds: RestLimits.max)));
        expect(store.loadSnapshot()!.totalSeconds, RestLimits.max);
        expect(os.pending[RestAlertService.endId], at.add(const Duration(seconds: RestLimits.max)));
      });

      // The rest ended 20 s ago: the countdown still offered +15 (the app
      // wasn't there to take it off), but there is no rest left to lengthen.
      await FakeClock(end.add(const Duration(seconds: 20))).run(() async {
        await withRest();
        await fallback(tap(RestActionKind.plus15));
        expect(os.pending, isEmpty);
        expect(os.ongoing, isEmpty);
        expect(store.loadSnapshot()!.endsAt, end);
      });
    });

    test('+15 counts each tap once: one already taken does nothing, a second on the same countdown adds 15 s',
        () async {
      await FakeClock(at).run(() async {
        await withRest();
        // Taken already (by the app, or by an earlier follow-up).
        await store.writeSnapshot(RestSnapshot(
          sessionId: 's1',
          phase: RestPhase.running,
          totalSeconds: 90,
          endsAt: end,
          taps: [at.millisecondsSinceEpoch],
        ));
        await fallback(tap(RestActionKind.plus15));
        expect(os.pending, isEmpty);
        expect(os.ongoing, isEmpty);
        expect(store.loadSnapshot()!.endsAt, end);

        // Two quick taps on a countdown that wasn't posted again in between
        // (the plugin hands both over once its engine is up): both carry the
        // end it showed, and each is 15 s.
        await withRest();
        for (final ms in [0, 400]) {
          await fallback(
              RestAction(kind: RestActionKind.plus15, target: target, at: at.add(Duration(milliseconds: ms))));
        }
        final later = end.add(const Duration(seconds: 30));
        expect(store.loadSnapshot()!.endsAt, later);
        expect(os.pending[RestAlertService.endId], later);
        expect(os.ongoing[RestAlertService.ongoingId]!.endsAt, later);
      });
    });

    test("a tap on another rest or workout leaves the phone alone (iOS keeps an old alert's button)", () async {
      await FakeClock(at).run(() async {
        final elsewhere = RestActionTarget(sessionId: 'another', generation: 4, endsAt: end);
        // [tap]'s rest is generation 4: the app has moved on to 5.
        for (final (generation, target) in [(5, target), (4, elsewhere)]) {
          for (final kind in RestActionKind.values) {
            await withRest(generation: generation);
            os.pending[RestAlertService.endId] = end;
            await fallback(RestAction(kind: kind, target: target, at: at));
            expect(os.log, isEmpty, reason: '${kind.id} on ${target.sessionId}#${target.generation}');
            expect(os.pending, contains(RestAlertService.endId), reason: 'the rest under way keeps its alarm');
            expect(store.loadSnapshot()!.endsAt, end);
          }
        }

        // No rest under way at all.
        SharedPreferences.setMockInitialValues({RestStore.generationKey: 4});
        store = RestStore(await SharedPreferences.getInstance());
        os = FakeNotificationsGateway();
        await fallback(tap(RestActionKind.complete));
        expect(os.log, isEmpty);
      });
    });

    test("Complete set between rests (the workout's notification, no rest kept) says the set is kept; "
        'a tap on an older posting, or +15 and Skip, leave the phone alone', () async {
      await FakeClock(at).run(() async {
        const between = RestActionTarget(sessionId: 's1', generation: 4, next: 'Back Squat · Set 2 · 5 × 100 kg');
        Future<void> noRest({int generation = 4}) async {
          SharedPreferences.setMockInitialValues({RestStore.generationKey: generation});
          store = RestStore(await SharedPreferences.getInstance());
          os = FakeNotificationsGateway();
        }

        await noRest();
        await fallback(RestAction(kind: RestActionKind.complete, target: between, at: at));
        expect(os.notes[RestAlertService.ongoingId]!.title, 'Set saved');
        expect(os.pending, isEmpty, reason: 'no rest is known here, so no alarm');

        for (final kind in [RestActionKind.plus15, RestActionKind.skip]) {
          await noRest();
          await fallback(RestAction(kind: kind, target: between, at: at));
          expect(os.log, isEmpty, reason: kind.id);
        }
        await noRest(generation: 5);
        await fallback(RestAction(kind: RestActionKind.complete, target: between, at: at));
        expect(os.log, isEmpty, reason: 'a set was logged in the app since');
      });
    });

    test('iOS: nothing to follow (no countdown; the alert was delivered), the plugin not started again', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await FakeClock(at).run(() async {
        await withRest();
        for (final kind in RestActionKind.values) {
          await fallback(tap(kind));
        }
        expect(os.log, isEmpty);
      });
    });

    // The merge with P8's v6 data: the next set is a hold planned by time
    // (0 reps), which the workout can't log yet, so its rest has no
    // Complete set (RestSnapshot.completable).
    test("a rest whose next set can't be logged: +15 keeps it without Complete set, and a Complete set "
        'tap on an older posting says nothing was saved', () async {
      await FakeClock(at).run(() async {
        await withRest(next: 'Plank · Set 1 · 0 × 0 kg', completable: false);
        await fallback(tap(RestActionKind.plus15));
        expect([for (final (k, _) in os.ongoingActions[RestAlertService.ongoingId]!) k],
            [RestActionKind.plus15, RestActionKind.skip]);
        expect(os.completeActions[RestAlertService.endId], isFalse);
        expect(store.loadSnapshot()!.completable, isFalse, reason: 'kept through the rewrite');

        os.log.clear();
        os.pending[RestAlertService.endId] = end;
        await fallback(tap(RestActionKind.complete));
        expect(os.notes, isEmpty, reason: 'no "Set saved": the replay logs nothing for it');
        expect(os.pending, contains(RestAlertService.endId), reason: 'its rest is still on');
        expect(os.log.where((l) => l.startsWith('cancel')), isEmpty);
      });
    });

    test("in Arabic (Settings' language, as the background isolate applies it), +15's countdown is Arabic", () async {
      await FakeClock(at).run(() async {
        await withRest();
        await (await SharedPreferences.getInstance()).setString(RestStore.languageKey, AppLanguage.arabic.name);
        addTearDown(L10n.reset);
        L10n.apply(store.language);
        await fallback(tap(RestActionKind.plus15));
        final countdown = os.ongoing[RestAlertService.ongoingId]!;
        expect((countdown.title, countdown.body), ('راحة · Back Squat', 'التالي: Back Squat · Set 2 · 5 × 100 kg'));
        expect([for (final (_, label) in os.ongoingActions[RestAlertService.ongoingId]!) label],
            ['إكمال المجموعة', '+15', 'تخطَّ']);
      });
    });

    test('Complete set starts the next rest the app worked out: its countdown from the tap, no buttons, its alarm',
        () async {
      await FakeClock(at).run(() async {
        await withRest(after: (seconds: 120, workoutDone: false));
        os.pending[RestAlertService.endId] = end;
        await fallback(tap(RestActionKind.complete));
        final next = at.add(const Duration(seconds: 120));
        expect(os.pending[RestAlertService.endId], next, reason: "the ended rest's alarm replaced by the new one's");
        expect(os.channels[RestAlertService.endId], 'heads-up');
        expect(os.completeActions[RestAlertService.endId], isFalse, reason: 'no set to name, nothing to complete');
        final countdown = os.ongoing[RestAlertService.ongoingId]!;
        expect((countdown.endsAt, countdown.title), (next, 'Set saved · Resting'));
        expect(os.ongoingActions[RestAlertService.ongoingId], isEmpty, reason: 'no rest of the app\'s to act on');
        expect(store.loadSnapshot()!.endsAt, end, reason: 'the stored rest is left for the replay');
        expect(store.restGeneration, 4);
      });
    });

    test("Complete set's next rest follows Settings' switches; a rest already over by then is only the note",
        () async {
      await FakeClock(at).run(() async {
        await withRest(after: (seconds: 120, workoutDone: false));
        await (await SharedPreferences.getInstance()).setBool(RestStore.alertsKey, false);
        await fallback(tap(RestActionKind.complete));
        expect(os.pending, isEmpty, reason: 'alerts off');
        expect(os.ongoing[RestAlertService.ongoingId]!.endsAt, at.add(const Duration(seconds: 120)));

        await withRest(after: (seconds: 120, workoutDone: false));
        await (await SharedPreferences.getInstance()).setBool(RestStore.lockScreenKey, false);
        await fallback(tap(RestActionKind.complete));
        expect(os.pending[RestAlertService.endId], at.add(const Duration(seconds: 120)));
        expect(os.ongoing, isEmpty, reason: 'the lock-screen countdown off');
      });
      // Handled long after the tap: the next rest is over too.
      await FakeClock(at.add(const Duration(minutes: 10))).run(() async {
        await withRest(after: (seconds: 120, workoutDone: false));
        await fallback(tap(RestActionKind.complete));
        expect(os.pending, isEmpty);
        expect(os.notes[RestAlertService.ongoingId]!.title, 'Set saved');
      });
    });

    test("Complete set with no rest after it (a superset's next member) says the set is kept; the last one, "
        'All sets done', () async {
      await FakeClock(at).run(() async {
        await withRest(after: (seconds: null, workoutDone: false));
        await fallback(tap(RestActionKind.complete));
        expect(os.pending, isEmpty);
        expect(os.notes[RestAlertService.ongoingId]!.title, 'Set saved');

        await withRest(after: (seconds: null, workoutDone: true));
        await fallback(tap(RestActionKind.complete));
        expect(os.pending, isEmpty);
        expect(os.notes[RestAlertService.ongoingId]!.title, 'All sets done');
      });
    });

    test("in Arabic, Complete set's countdown says so in Arabic", () async {
      await FakeClock(at).run(() async {
        await withRest(after: (seconds: 120, workoutDone: false));
        addTearDown(L10n.reset);
        L10n.apply(AppLanguage.arabic);
        await fallback(tap(RestActionKind.complete));
        expect(os.ongoing[RestAlertService.ongoingId]!.title, 'حُفظت المجموعة · راحة');
      });
    });

    test('a snapshot keeps what Complete set starts, and an older one reads as not known', () {
      const after = (seconds: 120, workoutDone: false);
      final snapshot = RestSnapshot(sessionId: 's1', phase: RestPhase.running, totalSeconds: 90, endsAt: end, after: after);
      expect(RestSnapshot.fromJson(jsonDecode(jsonEncode(snapshot.toJson())))!.after, after);
      expect(snapshot.plus15(at, now: at)!.after, after, reason: "the lock screen's +15 keeps it");
      final older = RestSnapshot(sessionId: 's1', phase: RestPhase.running, totalSeconds: 90, endsAt: end).toJson();
      expect(older.containsKey('after'), isFalse);
      expect(RestSnapshot.fromJson(older)!.after, isNull);
      const done = (seconds: null, workoutDone: true);
      expect(RestSnapshot.fromJson(RestSnapshot(
                  sessionId: 's1', phase: RestPhase.running, totalSeconds: 90, endsAt: end, after: done)
              .toJson())!
          .after, done);
    });

    test("Complete set on an older build's rest (nothing kept of the next): the alarm down, a note that the set "
        'is kept', () async {
      await FakeClock(at).run(() async {
        await withRest();
        os.pending[RestAlertService.endId] = end;
        os.ongoing[RestAlertService.ongoingId] = (endsAt: end, title: 'Resting', body: '', timeout: Duration.zero);
        await fallback(tap(RestActionKind.complete));
        expect(os.pending, isEmpty, reason: '"Rest over" for the rest the set ended would mislead');
        expect(os.ongoing, isEmpty);
        expect(os.notes[RestAlertService.ongoingId]!.title, 'Set saved');
        expect(os.notes[RestAlertService.ongoingId]!.timeout, RestAlertService.noteFor);
        expect(store.loadSnapshot(), isNotNull, reason: 'the replay logs the set and starts its rest');
      });
    });
  });

  test("the main isolate's service passes port taps on, and taps on the notification itself are no action",
      () async {
    final os = FakeNotificationsGateway();
    final service = RestAlertService(os);
    await service.init();
    service.listenForActions();
    addTearDown(service.closeActionPort);
    final heard = <RestAction>[];
    final sub = service.actions.listen(heard.add);
    addTearDown(sub.cancel);

    expect(
      await deliverRestAction(tap(RestActionKind.skip),
          lookup: IsolateNameServer.lookupPortByName, enqueue: (_) async => fail('queued')),
      RestDelivery.live,
    );
    os.onResponse!(response(null, target.encode(), type: NotificationResponseType.selectedNotification));
    await withClock(Clock.fixed(at), () async {
      os.onResponse!(response('plus15', target.encode()));
    });
    await pumpEventQueue();
    expect(heard.map((a) => a.kind), [RestActionKind.skip, RestActionKind.plus15]);
  });

  test('a tap before anybody listens waits for the first listener; listening again later works', () async {
    final service = RestAlertService(FakeNotificationsGateway());
    await service.init();
    service.receive(tap(RestActionKind.complete));
    final first = <RestAction>[];
    final sub = service.actions.listen(first.add);
    await pumpEventQueue();
    expect(first, [tap(RestActionKind.complete)], reason: 'early in launch, before LiveWorkout listens');
    await sub.cancel();

    // A provider tree made again: a new listener, no "already listened to".
    final second = <RestAction>[];
    final again = service.actions.listen(second.add);
    addTearDown(again.cancel);
    service.receive(tap(RestActionKind.skip));
    await pumpEventQueue();
    expect(second, [tap(RestActionKind.skip)]);
    expect(first, hasLength(1));
  });
}
