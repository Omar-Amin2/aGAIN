import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/services/live_activity_service.dart';
import 'package:workout_tracker/services/rest_action_bridge.dart';

import '../support/fake_live_activities.dart';

/// The iOS lock-screen card's service (roadmap P8): the latest wish reaches
/// the phone one call at a time; one card per workout; never started from
/// the background; Live Activities off or a card swiped away is no card,
/// silently; an earlier run's card is taken over for its workout, or ended.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final t0 = DateTime(2026, 10, 11, 18);

  WorkoutCard card(String session, {String headline = 'Bench Press', DateTime? restEnd, String? detail}) => WorkoutCard(
        sessionId: session,
        workout: 'Push Day',
        headline: headline,
        detail: detail ?? 'Set 1 of 3 · 8 × 60 kg',
        restStart: restEnd == null ? null : t0,
        restEnd: restEnd,
        clockStart: t0,
      );

  late FakeLiveActivities phone;
  late bool inFront;
  late LiveActivityService service;

  setUp(() {
    phone = FakeLiveActivities();
    inFront = true;
    service = LiveActivityService(phone, isForeground: () => inFront);
  });

  test('started once, updated on a change, nothing for the same card, ended when none is wanted', () async {
    service.show(card('w1'));
    await service.settled;
    expect(phone.calls, ['start w1']);
    expect(phone.card, card('w1'));

    service.show(card('w1'));
    await service.settled;
    expect(phone.calls, hasLength(1), reason: 'the same card twice is one call');

    final resting = card('w1', restEnd: t0.add(const Duration(seconds: 90)), detail: 'Set 2 of 3 · 8 × 60 kg');
    service.show(resting);
    await service.settled;
    expect(phone.calls.last, 'update card-1');
    expect(phone.card, resting);
    expect(service.shown, resting);

    service.show(null);
    await service.settled;
    expect(phone.calls.last, 'end card-1');
    expect(phone.cards, isEmpty);
  });

  test('one card per workout: another workout\'s goes before its own starts', () async {
    service.show(card('w1'));
    await service.settled;
    service.show(card('w2'));
    await service.settled;
    expect(phone.calls, ['start w1', 'end card-1', 'start w2']);
    expect(phone.card!.sessionId, 'w2');
  });

  test('a finish that lands while the start is on its way ends the card it started', () async {
    final gate = phone.startGate = Completer<void>();
    service.show(card('w1'));
    service.show(card('w1', headline: 'Squat'));
    service.show(null);
    gate.complete();
    await service.settled;
    expect(phone.calls, ['start w1', 'end card-1']);
    expect(phone.cards, isEmpty);
  });

  test('never started from the background: it waits until the app is in front', () async {
    inFront = false;
    service.show(card('w1'));
    await service.settled;
    expect(phone.calls, isEmpty);

    // A change away (the lock screen's Complete set) still starts none.
    service.show(card('w1', restEnd: t0.add(const Duration(minutes: 2))));
    await service.settled;
    expect(phone.calls, isEmpty);

    inFront = true;
    service.onForeground();
    await service.settled;
    expect(phone.calls, ['start w1']);
    expect(phone.card!.restEnd, t0.add(const Duration(minutes: 2)));
  });

  test('away, a card already up is updated', () async {
    service.show(card('w1'));
    await service.settled;
    inFront = false;
    service.show(card('w1', restEnd: t0.add(const Duration(minutes: 2))));
    await service.settled;
    expect(phone.calls, ['start w1', 'update card-1']);
  });

  test('Live Activities off: no card, silently, and no new try until the app is next in front', () async {
    phone.allowed = false;
    service.show(card('w1'));
    await service.settled;
    expect(phone.calls, ['start w1']);
    expect(phone.cards, isEmpty);

    service.show(card('w1', headline: 'Squat'));
    await service.settled;
    expect(phone.calls, hasLength(1), reason: 'no retry on every change');

    // Turned on in the phone's Settings, then back to the app.
    phone.allowed = true;
    service.onForeground();
    await service.settled;
    expect(phone.calls, ['start w1', 'start w1']);
    expect(phone.card!.headline, 'Squat');
  });

  test('swiped away: not started again for that workout, until Settings\' switch goes off and on', () async {
    service.show(card('w1'));
    await service.settled;
    phone.dismiss('card-1');

    service.show(card('w1', headline: 'Squat'));
    await service.settled;
    expect(phone.calls, ['start w1', 'update card-1']);
    expect(service.shown, isNull);

    service.show(card('w1', headline: 'Deadlift'));
    service.onForeground();
    await service.settled;
    expect(phone.starts, 1, reason: 'the lifter took it down');

    // Another workout gets its card.
    service.show(card('w2'));
    await service.settled;
    expect(phone.starts, 2);

    // Settings' switch off (no card wanted) and on again.
    service.show(null);
    service.forgetDismissed();
    service.show(card('w1'));
    await service.settled;
    expect(phone.card!.sessionId, 'w1');
  });

  group('launch (cleanUp)', () {
    test("an open workout's card stays and is taken over, even from the background; the rest end", () async {
      final open = phone.leave(card('open'));
      final closed = phone.leave(card('closed'));
      final twice = phone.leave(card('open', headline: 'Second'));
      await service.cleanUp({'open'});
      expect(phone.calls, ['end $closed', 'end $twice']);
      expect(phone.cards.keys, [open]);

      inFront = false;
      service.show(card('open', headline: 'Squat'));
      await service.settled;
      expect(phone.calls.last, 'update $open', reason: 'its card, updated: not a second one');
      expect(phone.starts, 0);
      expect(phone.card!.headline, 'Squat');
    });

    test('Settings\' switch off: every card goes', () async {
      phone.leave(card('open'));
      await service.cleanUp(const {});
      expect(phone.cards, isEmpty);
    });

    test('a card taken over that was swiped away since is the lifter\'s choice', () async {
      final open = phone.leave(card('open'));
      await service.cleanUp({'open'});
      phone.dismiss(open);
      service.show(card('open'));
      await service.settled;
      expect(phone.calls, ['update $open']);
      expect(phone.starts, 0);
    });

    test('an earlier card whose workout closes before it opens again goes (retain)', () async {
      final open = phone.leave(card('open'));
      final other = phone.leave(card('other'));
      await service.cleanUp({'open', 'other'});
      service.retain({'other'});
      await service.settled;
      expect(phone.calls, ['end $open']);
      expect(phone.cards.keys, [other]);
      service.retain({'other'});
      await service.settled;
      expect(phone.calls, hasLength(1));
    });

    test("another open workout's card goes before this one's starts: one card at a time", () async {
      final b = phone.leave(card('b'));
      await service.cleanUp({'a', 'b'});
      expect(phone.calls, isEmpty);
      service.show(card('a'));
      await service.settled;
      expect(phone.calls, ['end $b', 'start a'], reason: "B's buttons would act on a workout the lifter isn't in");
      expect(phone.card!.sessionId, 'a');

      // B opened later gets a card of its own.
      service.show(card('b'));
      await service.settled;
      expect(phone.calls.skip(2), ['end card-2', 'start b']);
      expect(phone.card!.sessionId, 'b');
    });

    test("another open workout's card goes before this one's is taken over too", () async {
      final a = phone.leave(card('a'));
      final b = phone.leave(card('b'));
      await service.cleanUp({'a', 'b'});
      service.show(card('a', headline: 'Squat'));
      await service.settled;
      expect(phone.calls, ['end $b', 'update $a']);
      expect(phone.starts, 0);
    });

    test("Settings' switch turned off while the app runs: an earlier run's cards go at once", () async {
      final open = phone.leave(card('open'));
      await service.cleanUp({'open'});
      // Nothing in memory: nothing was wanted before, and nothing is now.
      service
        ..forgetDismissed()
        ..endAdopted()
        ..show(null);
      await service.settled;
      expect(phone.calls, ['end $open']);
      expect(phone.cards, isEmpty);
      service.endAdopted();
      await service.settled;
      expect(phone.calls, hasLength(1), reason: 'once');
    });
  });

  test('a platform that throws never throws here', () async {
    phone.failWith = PlatformException(code: 'boom');
    service.show(card('w1'));
    await service.settled;
    expect(await service.availability(), LiveActivityAvailability.unknown);
    await service.cleanUp({'w1'});
    phone.failWith = null;
    service.onForeground();
    await service.settled;
    expect(phone.card!.sessionId, 'w1');

    phone.failWith = PlatformException(code: 'boom');
    service.show(card('w1', headline: 'Squat'));
    await service.settled;
    phone.failWith = null;
    service.show(card('w1', headline: 'Deadlift'));
    await service.settled;
    expect(phone.card!.headline, 'Deadlift', reason: 'a failed update is tried again with the next change');
  });

  test('a card the platform changed by itself is put back to the wish, even an unchanged one', () async {
    service.show(card('w1'));
    await service.settled;
    phone.cards['card-1'] = card('w1', headline: 'Set saved');
    service.show(card('w1'));
    await service.settled;
    expect(phone.card!.headline, 'Set saved', reason: 'the same wish: nothing to send');
    service.shownChanged();
    await service.settled;
    expect(phone.card, card('w1'));
    expect(phone.calls, ['start w1', 'update card-1']);
    service.shownChanged();
    service.show(null);
    await service.settled;
    service.shownChanged();
    await service.settled;
    expect(phone.calls.last, 'end card-1', reason: 'nothing up: nothing to put back');
  });

  test('availability: on, off, none before iOS 16.1', () async {
    expect(await service.availability(), LiveActivityAvailability.on);
    phone.allowed = false;
    expect(await service.availability(), LiveActivityAvailability.off);
    phone.allowed = null;
    expect(await service.availability(), LiveActivityAvailability.unsupported);
  });

  test("the state as the extension reads it: milliseconds since the epoch, a paused rest's seconds", () {
    final end = t0.add(const Duration(seconds: 90));
    final map = WorkoutCard(
      sessionId: 's',
      workout: 'Push Day',
      headline: 'Bench Press',
      detail: 'Set 2 of 3 · 8 × 60 kg',
      group: 'Superset A1',
      restOver: 'Time for set 2 · 8 × 60 kg',
      restStart: t0,
      restEnd: end,
      clockStart: t0,
      clockPausedAt: end,
      target: RestActionTarget(sessionId: 's', generation: 4, endsAt: end, next: 'Bench Press · Set 2 · 8 × 60 kg'),
      skipTarget: const RestActionTarget(sessionId: 's', generation: 5, next: 'Bench Press · Set 2 · 8 × 60 kg'),
      canComplete: true,
      savedHeadline: 'Set saved',
      savedDetail: "It's logged when you open aGAIN, with your next rest.",
      words: const WorkoutCardWords({'resting': 'راحة', 'complete': 'إكمال المجموعة'}),
      rtl: true,
      afterSeconds: 120,
      afterAlert: const {'title': 'Rest over', 'body': 'Time for your next set.', 'sound': 'default'},
    ).stateMap();
    expect(map, {
      'headline': 'Bench Press',
      'detail': 'Set 2 of 3 · 8 × 60 kg',
      'group': 'Superset A1',
      'restOver': 'Time for set 2 · 8 × 60 kg',
      'restStart': t0.millisecondsSinceEpoch,
      'restEnd': end.millisecondsSinceEpoch,
      'restPausedLeft': null,
      'clockStart': t0.millisecondsSinceEpoch,
      'clockPausedAt': end.millisecondsSinceEpoch,
      'done': false,
      // The buttons' payloads as the notifications' carry them.
      'target': RestActionTarget(
        sessionId: 's',
        generation: 4,
        endsAt: end,
        next: 'Bench Press · Set 2 · 8 × 60 kg',
      ).encode(),
      'skipTarget': const RestActionTarget(
        sessionId: 's',
        generation: 5,
        next: 'Bench Press · Set 2 · 8 × 60 kg',
      ).encode(),
      'canComplete': true,
      'savedHeadline': 'Set saved',
      'savedDetail': "It's logged when you open aGAIN, with your next rest.",
      // The card's own words, and right to left for Arabic.
      'words': {'resting': 'راحة', 'complete': 'إكمال المجموعة'},
      'rtl': true,
      // What its Complete set starts with the app away, and that rest's alert.
      'afterSeconds': 120,
      'afterAlert': {'title': 'Rest over', 'body': 'Time for your next set.', 'sound': 'default'},
    });
    expect(RestActionTarget.decode(map['target'] as String)!.endsAt, end);
    final paused = WorkoutCard(
      sessionId: 's',
      workout: 'Push Day',
      headline: 'Bench Press',
      restPausedLeft: const Duration(milliseconds: 61500),
      clockStart: t0,
    );
    expect(paused.stateMap()['restPausedLeft'], 61.5);
    expect(paused.resting, isFalse);
    expect((paused.stateMap()['words'], paused.stateMap()['rtl']), (null, false), reason: "the extension's English");
  });

  test("the card's own words: English as the extension has them, Arabic in Arabic, the buttons' as theirs", () {
    expect(WorkoutCardWords.now().byKey, WorkoutCardWords.english);
    expect(WorkoutCardWords.english['complete'], RestActionKind.complete.label);
    expect(WorkoutCardWords.english['skip'], RestActionKind.skip.label);
    L10n.apply(AppLanguage.arabic);
    addTearDown(L10n.reset);
    final arabic = WorkoutCardWords.now().byKey;
    expect(arabic.keys, WorkoutCardWords.english.keys);
    for (final MapEntry(:key, :value) in arabic.entries) {
      expect(value, isNot(WorkoutCardWords.english[key]), reason: '$key has its Arabic');
    }
    expect(arabic['complete'], 'إكمال المجموعة', reason: "Settings' own words for it");
  });

  group("the card's buttons", () {
    final end = t0.add(const Duration(seconds: 90));
    const next = 'Bench Press · Set 2 · 8 × 60 kg';
    final rest = RestActionTarget(sessionId: 'w1', generation: 4, endsAt: end, next: next);

    WorkoutCard withButtons({DateTime? restEnd, bool canComplete = true, Duration? pausedLeft, DateTime? pausedAt}) =>
        WorkoutCard(
          sessionId: 'w1',
          workout: 'Push Day',
          headline: 'Bench Press',
          restStart: restEnd == null ? null : t0,
          restEnd: restEnd,
          restPausedLeft: pausedLeft,
          clockStart: t0,
          clockPausedAt: pausedAt,
          target: rest,
          canComplete: canComplete,
        );

    test('Complete set, ±15 and Skip while resting; Complete set and Done once over; Complete set between rests', () {
      final resting = withButtons(restEnd: end);
      expect(resting.buttonsAt(t0),
          [RestActionKind.complete, RestActionKind.minus15, RestActionKind.plus15, RestActionKind.skip]);
      expect(
          resting.buttonsAt(end),
          [
            RestActionKind.complete,
            RestActionKind.skip,
          ],
          reason: 'over: no ±15, and Skip reads Done (the extension words it)');
      expect(withButtons().buttonsAt(t0), [RestActionKind.complete]);
      expect(
          withButtons(restEnd: end, canComplete: false).buttonsAt(t0),
          [
            RestActionKind.minus15,
            RestActionKind.plus15,
            RestActionKind.skip,
          ],
          reason: 'a set that can\'t be logged as it shows (a hold by time) has none');
      expect(withButtons(pausedLeft: const Duration(seconds: 40)).buttonsAt(t0), isEmpty, reason: 'rest paused');
      expect(withButtons(pausedAt: t0).buttonsAt(t0), isEmpty, reason: 'workout paused');
      expect(card('w1').buttonsAt(t0), isEmpty, reason: 'nothing to act on');
    });

    RestAction tap(RestActionKind kind, String id) => RestAction(kind: kind, target: rest, at: t0, id: id);

    test('a tap reaches the handler while the app runs: taken when it says so, once per id', () async {
      final heard = <RestAction>[];
      final done = Completer<void>();
      service.handleTaps((t) {
        if (t.sessionId != 'w1') return null;
        heard.add(t);
        return done.future;
      });
      expect(phone.listening, isTrue);

      final answer = phone.tapHandler!(tap(RestActionKind.plus15, 'a'));
      var answered = false;
      unawaited(answer.then((_) => answered = true));
      await Future<void>.delayed(Duration.zero);
      expect(answered, isFalse, reason: 'the platform waits for the lock screen to follow');
      done.complete();
      expect(await answer, isTrue);
      expect(heard, hasLength(1));

      expect(await phone.tapHandler!(tap(RestActionKind.plus15, 'a')), isTrue, reason: 'taken already');
      expect(heard, hasLength(1));
      final other = RestAction(
        kind: RestActionKind.skip,
        target: const RestActionTarget(sessionId: 'w2', generation: 1),
        at: t0,
        id: 'b',
      );
      expect(await phone.tapHandler!(other), isFalse, reason: 'not its workout: the platform keeps it');
    });

    test("the handler answers within its time, done or not; stopping clears only its own", () {
      fakeAsync((async) {
        final stop = service.handleTaps((_) => Completer<void>().future);
        bool? taken;
        phone.tapHandler!(tap(RestActionKind.skip, 'slow')).then((v) => taken = v);
        async.elapse(LiveActivityService.tapAnswerWithin);
        expect(taken, isTrue, reason: 'within the platform\'s 4 s');

        final newer = service.handleTaps((_) => null);
        stop();
        expect(phone.listening, isTrue, reason: 'a newer handler stays');
        newer();
        expect(phone.listening, isFalse);
      });
    });

    test('kept taps are handed over once each, oldest first, then forgotten; one taken live is skipped', () async {
      service.handleTaps((t) => t.id == 'live' ? Future<void>.value() : null);
      await phone.tapHandler!(tap(RestActionKind.plus15, 'live'));
      phone.kept.addAll([
        tap(RestActionKind.plus15, 'k1'),
        tap(RestActionKind.plus15, 'live'),
        tap(RestActionKind.skip, 'k2'),
      ]);
      final handed = <List<String?>>[];
      Future<void> keep(List<RestAction> taps) async => handed.add([for (final t in taps) t.id]);

      // Two drains at once (launch and a resume): one after the other.
      await Future.wait([service.drainTaps(keep), service.drainTaps(keep)]);
      expect(
          handed,
          [
            ['k1', 'k2'],
          ],
          reason: "the live one's copy (its answer came late) isn't handed over again");
      expect(phone.kept, isEmpty);

      // The platform kept a copy again (it didn't hear it was forgotten).
      phone.kept.add(tap(RestActionKind.plus15, 'k1'));
      await service.drainTaps(keep);
      expect(handed, hasLength(1), reason: 'taken already');
      expect(phone.kept, isEmpty);
    });

    test("nothing is forgotten when they can't be kept; the next drain hands them over again", () async {
      phone.kept.add(tap(RestActionKind.complete, 'k1'));
      var tries = 0;
      await service.drainTaps((_) async {
        tries++;
        throw StateError('no room');
      });
      expect(phone.kept, hasLength(1));
      await service.drainTaps((taps) async => tries++);
      expect(tries, 2);
      expect(phone.kept, isEmpty);
      phone.failWith = StateError('gone');
      await service.drainTaps((_) async => fail('nothing to read'));
    });
  });

  group('the platform channel', () {
    const channel = MethodChannelLiveActivityGateway.channel;
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'supported' => true,
          'enabled' => false,
          'start' => 'abc',
          'update' => true,
          'running' => [
              {'id': 'abc', 'session': 's1'},
              {'id': 7},
            ],
          'takeLink' => 's1',
          'openSettings' => true,
          _ => null,
        };
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('sends the card and reads the answers', () async {
      final gateway = MethodChannelLiveActivityGateway();
      final c = card('s1');
      expect(await gateway.start(c), 'abc');
      expect(calls.last.arguments, {'session': 's1', 'workout': 'Push Day', 'state': c.stateMap()});
      expect(await gateway.update('abc', c), isTrue);
      expect(calls.last.arguments, {'id': 'abc', 'state': c.stateMap()});
      await gateway.end('abc');
      expect(calls.last.arguments, {'id': 'abc'});
      expect(await gateway.running(), [(id: 'abc', sessionId: 's1')], reason: 'junk is skipped');
      expect(await gateway.enabled(), isFalse);
      expect(await gateway.takeLink(), 's1');
      expect(await gateway.openSettings(), isTrue);
    });

    test('no Live Activities before iOS 16.1', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'supported' ? false : true);
      expect(await MethodChannelLiveActivityGateway().enabled(), isNull);
    });

    test("the buttons: listening, a tap handed over and answered, the kept taps read and forgotten", () async {
      final gateway = MethodChannelLiveActivityGateway();
      Future<Object?> send(Object? arguments) async {
        Object? answer;
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(MethodChannelLiveActivityGateway.tapMethod, arguments)),
          (data) => answer = data == null ? null : channel.codec.decodeEnvelope(data),
        );
        return answer;
      }

      final rest = const RestActionTarget(sessionId: 's1', generation: 2).encode();
      final map = {'i': 'x1', 'a': 'plus15', 'p': rest, 't': t0.millisecondsSinceEpoch};
      expect(await send(map), isFalse, reason: 'nobody listens yet: the platform keeps it');

      final heard = <RestAction>[];
      gateway.listenForTaps((t) async {
        heard.add(t);
        return true;
      });
      expect(calls.last.method, 'listenTaps');
      expect(calls.last.arguments, {'on': true});
      expect(await send(map), isTrue);
      expect(
        heard.single,
        RestAction(kind: RestActionKind.plus15, target: RestActionTarget.decode(rest)!, at: t0, id: 'x1'),
      );
      expect(await send({'a': 'plus15', 'p': rest, 't': 1}), isFalse, reason: 'no id');
      expect(await send('junk'), isFalse);
      gateway.listenForTaps(null);
      expect(calls.last.arguments, {'on': false});

      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'pendingTaps'
            ? [
                map,
                {'a': 'skip', 'p': rest, 't': 2},
                'junk',
                {'i': 'x2', 'a': 'nope', 'p': rest, 't': 3},
              ]
            : null;
      });
      expect(await gateway.pendingTaps(), [heard.single], reason: 'junk and taps without an id are skipped');
      await gateway.removeTaps(['x1']);
      expect(calls.last.method, 'removeTaps');
      expect(calls.last.arguments, {
        'ids': ['x1'],
      });
    });

    test('a tap on a card reaches the links', () async {
      final gateway = MethodChannelLiveActivityGateway();
      final heard = <String>[];
      final sub = gateway.links.listen(heard.add);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall(MethodChannelLiveActivityGateway.openLinkMethod, 's9')),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);
      expect(heard, ['s9']);
      await sub.cancel();
    });
  });
}
