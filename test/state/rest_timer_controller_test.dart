import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/config/rest_limits.dart';
import 'package:workout_tracker/services/rest_alert_service.dart';
import 'package:workout_tracker/services/rest_resolver.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/rest_timer_controller.dart';

import '../support/fake_notifications.dart';
import '../support/harness.dart';

/// Counts the buzz at the end of rest, with when each pulse came.
class FakeHaptics implements RestHaptics {
  final pulses = <DateTime>[];

  @override
  void pulse() => pulses.add(clock.now());
}

/// The rest timer engine (roadmap §3.10, tests §3.17) on fake time.
void main() {
  late RestStore store;
  late SharedPreferences prefs;
  late DebugPrintCallback savedPrint;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = RestStore(prefs);
    savedPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
  });
  tearDown(() => debugPrint = savedPrint);

  /// Runs [body] in fake time, with `clock.now()` at 18:00 following it.
  void inFakeTime(void Function(FakeAsync async) body) => fakeAsync((async) => FakeClock().run(() => body(async)));

  ({RestTimerController rest, FakeRestAlerts alerts, FakeHaptics haptics, List<String> said}) make({
    String? sessionId = 's1',
    bool Function()? alertsEnabled,
    bool Function()? lockScreenEnabled,
    bool Function()? vibrateEnabled,
  }) {
    final alerts = FakeRestAlerts();
    final haptics = FakeHaptics();
    final said = <String>[];
    final rest = RestTimerController(
      sessionId: sessionId,
      alerts: alerts,
      alertsEnabled: alertsEnabled,
      lockScreenEnabled: lockScreenEnabled,
      vibrateEnabled: vibrateEnabled,
      haptics: haptics,
      store: store,
      announce: said.add,
    );
    return (rest: rest, alerts: alerts, haptics: haptics, said: said);
  }

  final start = FakeClock.defaultStart;

  test('start produces a single setEnd at the absolute end of the rest', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(90, title: 'Bench Press');
      expect(t.rest.phase, RestPhase.running);
      expect(t.rest.endsAt, start.add(const Duration(seconds: 90)));
      expect(t.alerts.calls, ['schedule 90s Bench Press']);
      expect(t.alerts.end!.inApp, isTrue, reason: 'the app is in front');
      async.elapse(const Duration(seconds: 30));
      expect(t.alerts.calls, hasLength(1), reason: 'ticks never touch the alert');
      expect(t.rest.remainingSeconds, 60);

      t.rest.adjust(15);
      expect(t.alerts.endsAt, start.add(const Duration(seconds: 105)), reason: 'the alert moves with the timer');
      expect(t.rest.totalSeconds, 105);
      expect(t.rest.adjusted, isTrue);
      t.rest.dispose();
    });
  });

  test('"Keep" marks the adjusted length as the rest; a later ±15 offers it again', () {
    inFakeTime((async) {
      final t = make();
      var notified = 0;
      t.rest
        ..addListener(() => notified++)
        ..start(90);
      t.rest.markKept();
      expect(t.rest.adjusted, isFalse, reason: 'nothing to keep yet');
      t.rest.adjust(-15);
      expect(t.rest.adjusted, isTrue);
      final before = notified;
      t.rest.markKept();
      expect(t.rest.adjusted, isFalse);
      expect(t.rest.totalSeconds, 75);
      expect(notified, before + 1, reason: 'the bar drops its Keep');
      expect(t.alerts.calls, ['schedule 90s', 'schedule 75s'], reason: 'the alert as it was');
      t.rest.adjust(15);
      expect(t.rest.adjusted, isTrue);
      t.rest.dispose();
    });
  });

  test('retime: the same rest, as long as asked from when it started; Keep only when not kept', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(120, title: 'Squat', decision: const RestDecision(120, RestSource.exerciseDefault, setIndex: 1));
      final generation = t.rest.generation;
      async.elapse(const Duration(seconds: 30));
      t.rest.retime(180, kept: true);
      expect(t.rest.endsAt, start.add(const Duration(seconds: 180)), reason: 'from the start, not from now');
      expect((t.rest.totalSeconds, t.rest.remainingSeconds), (180, 150));
      expect(t.rest.adjusted, isFalse, reason: 'the plan holds it already: no Keep');
      expect(t.rest.generation, generation, reason: "the same rest: the lock screen's buttons still act on it");
      expect(t.rest.decision, isNotNull);
      expect(t.alerts.endsAt, start.add(const Duration(seconds: 180)), reason: 'the alert moves with it');
      expect(store.loadSnapshot()!.endsAt, start.add(const Duration(seconds: 180)));

      // The header's picker: this rest only, so Keep is offered.
      t.rest.retime(90);
      expect(t.rest.adjusted, isTrue);
      expect(t.rest.remainingSeconds, 60);

      // Past its new end already: over from it, with no buzz.
      t.rest.retime(20);
      expect(t.rest.phase, RestPhase.overtime);
      expect(t.rest.overtimeSeconds, 10);
      expect(t.haptics.pulses, isEmpty);
      expect(t.alerts.end, isNull);

      // From overtime, longer again: it counts down once more.
      t.rest.retime(RestLimits.max + 60);
      expect(t.rest.phase, RestPhase.running);
      expect(t.rest.totalSeconds, RestLimits.max, reason: 'never past the longest rest');
      expect(t.alerts.end, isNotNull);
      async.elapse(const Duration(seconds: 1));
      expect(t.rest.remainingSeconds, RestLimits.max - 31, reason: 'the ticker runs');

      // Off ends it, as Off does when a set is logged.
      t.rest.retime(0);
      expect(t.rest.phase, RestPhase.idle);
      expect(t.alerts.end, isNull);
      t.rest.retime(60);
      expect(t.rest.phase, RestPhase.idle, reason: 'nothing to retime while idle');
      t.rest.dispose();
    });
  });

  test('retime while the workout is paused: the time left moves by as much', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(120);
      async.elapse(const Duration(seconds: 30));
      t.rest.pause();
      t.rest.retime(180);
      expect((t.rest.isPaused, t.rest.remainingSeconds, t.rest.totalSeconds), (true, 150, 180));
      expect(t.alerts.end, isNull, reason: 'still paused');
      t.rest.retime(20);
      expect(t.rest.phase, RestPhase.idle, reason: 'over already: a paused rest that is over ends');
      t.rest.dispose();
    });
  });

  test('a Skip by hand can come back to its own end; a skip by the workout, or a new rest, offers nothing', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(90, title: 'Squat', decision: const RestDecision(90, RestSource.exerciseDefault, setIndex: 1));
      t.rest.adjust(15);
      final end = t.rest.endsAt;
      async.elapse(const Duration(seconds: 10));
      t.rest.skipByHand();
      expect((t.rest.phase, t.rest.canResumeSkipped, t.rest.skippedLeft), (RestPhase.idle, true, const Duration(seconds: 95)));
      expect(t.alerts.end, isNull, reason: 'skipped: its alert goes');
      final skippedGeneration = t.rest.generation;
      async.elapse(const Duration(seconds: 3));
      t.rest.resumeSkipped();
      expect((t.rest.phase, t.rest.endsAt, t.rest.adjusted), (RestPhase.running, end, true));
      expect(t.rest.decision, isNotNull, reason: 'Keep writes where it would have');
      expect(t.rest.generation, greaterThan(skippedGeneration));
      expect(t.alerts.endsAt, end);
      expect(t.rest.canResumeSkipped, isFalse, reason: 'once');

      // −15 by hand down to zero is a Skip by hand too.
      t.rest.start(20);
      t.rest.adjust(-15, byHand: true);
      t.rest.adjust(-15, byHand: true);
      expect(t.rest.canResumeSkipped, isTrue);
      t.rest.dismissSkipped();
      expect(t.rest.canResumeSkipped, isFalse, reason: "its Undo's time is up");

      // Ended by the workout (a set logged, timers off, the lock screen): no Undo.
      t.rest.start(60);
      t.rest.skip();
      expect(t.rest.canResumeSkipped, isFalse);
      t.rest.start(60);
      t.rest.adjust(-15);
      t.rest.adjust(-60);
      expect(t.rest.canResumeSkipped, isFalse);

      // A new rest, or a set that starts none, clears it.
      t.rest.start(60);
      t.rest.skipByHand();
      t.rest.start(30);
      expect(t.rest.canResumeSkipped, isFalse);
      t.rest.skipByHand();
      t.rest.skip();
      expect(t.rest.canResumeSkipped, isFalse);

      // Its end come and gone, and its overtime too: nothing to bring back.
      t.rest.start(30);
      t.rest.skipByHand();
      async.elapse(const Duration(seconds: 40));
      t.rest.resumeSkipped();
      expect(t.rest.phase, RestPhase.overtime, reason: 'over from its end, without the buzz');
      expect(t.haptics.pulses, isEmpty);
      t.rest.start(30);
      t.rest.skipByHand();
      async.elapse(const Duration(seconds: 30) + RestLimits.overtimeCap);
      expect(t.rest.canResumeSkipped, isFalse);
      t.rest.dispose();
    });
  });

  test('what Complete set starts with the app away is kept with the rest, and again when only it changes', () {
    inFakeTime((async) {
      RestAfter? after = (seconds: 120, workoutDone: false);
      final alerts = FakeRestAlerts();
      final rest = RestTimerController(sessionId: 's1', alerts: alerts, store: store, afterComplete: () => after);
      rest.start(90, next: 'Squat · Set 2 · 5 × 100 kg');
      expect(store.loadSnapshot()!.after, (seconds: 120, workoutDone: false));
      // The rest sheet set the next rest to 3:00: the label is the same.
      after = (seconds: 180, workoutDone: false);
      rest.updateNext('Squat · Set 2 · 5 × 100 kg');
      expect(store.loadSnapshot()!.after, (seconds: 180, workoutDone: false));
      after = (seconds: null, workoutDone: true);
      rest.updateNext('Squat · Set 2 · 5 × 100 kg');
      expect(store.loadSnapshot()!.after!.workoutDone, isTrue);
      rest.dispose();
    });
  });

  test('the rest is timed from the tap, not from when it got started', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(90, startedAt: start.subtract(const Duration(milliseconds: 400)));
      expect(t.rest.endsAt, start.add(const Duration(seconds: 89, milliseconds: 600)));
      t.rest.dispose();
    });
  });

  test('−15 down to 0 (or past it) gives idle and setEnd(null)', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(15);
      t.rest.adjust(-15);
      expect(t.rest.phase, RestPhase.idle);
      expect(t.alerts.calls, ['schedule 15s', 'cancel']);
      expect(t.alerts.end, isNull);

      t.rest.start(20);
      async.elapse(const Duration(seconds: 10));
      t.rest.adjust(-15);
      expect(t.rest.phase, RestPhase.idle);
      expect(t.alerts.calls.last, 'cancel');
      t.rest.dispose();
    });
  });

  test('start(0) does nothing, not even to a rest under way', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(0);
      expect(t.rest.phase, RestPhase.idle);
      expect(t.alerts.calls, isEmpty);
      expect(prefs.getString(RestStore.activeKey), isNull);

      t.rest.start(60);
      t.rest.start(0);
      expect(t.rest.isRunning, isTrue);
      expect(t.alerts.calls, ['schedule 60s']);
      t.rest.dispose();
    });
  });

  test('adjust: never past the maximum; nothing while idle', () {
    inFakeTime((async) {
      final t = make();
      t.rest.adjust(15);
      expect(t.rest.phase, RestPhase.idle, reason: 'no ±15 while idle (H7)');
      t.rest.start(RestLimits.max - 5);
      t.rest.adjust(RestLimits.step);
      expect(t.rest.remainingSeconds, RestLimits.max);
      t.rest.dispose();
    });
  });

  test('reaching zero while visible: overtime, one buzz of three pulses, idle after 5 minutes', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(60, title: 'Bench Press', next: 'Bench Press · Set 3 · 8 × 60 kg');
      async.elapse(const Duration(seconds: 59));
      expect(t.haptics.pulses, isEmpty);
      async.elapse(const Duration(seconds: 1, milliseconds: 600));
      expect(t.rest.phase, RestPhase.overtime);
      expect(t.haptics.pulses, hasLength(RestTimerController.pulses));
      expect(t.haptics.pulses[1].difference(t.haptics.pulses[0]), RestTimerController.pulseGap);
      expect(t.haptics.pulses[2].difference(t.haptics.pulses[1]), RestTimerController.pulseGap);
      expect(t.said, ['Rest over. Next: Bench Press · Set 3 · 8 × 60 kg']);
      expect(t.alerts.calls, ['schedule 60s Bench Press'],
          reason: 'not cancelled at zero: the in-app sound is due now');

      async.elapse(const Duration(seconds: 12));
      expect(t.rest.overtimeSeconds, 12);
      async.elapse(const Duration(minutes: 5));
      expect(t.rest.phase, RestPhase.idle);
      expect(t.haptics.pulses, hasLength(3), reason: 'once');
      expect(t.alerts.calls.last, 'cancel');
      expect(prefs.getString(RestStore.activeKey), isNull);
      t.rest.dispose();
    });
  });

  test('at most 11 notifies in 10 s: only when the second shown or the phase changes', () {
    inFakeTime((async) {
      final t = make();
      var notifies = 0;
      t.rest.addListener(() => notifies++);
      t.rest.start(60);
      async.elapse(const Duration(seconds: 10));
      expect(notifies, lessThanOrEqualTo(11));
      expect(notifies, greaterThanOrEqualTo(10), reason: 'once a second');
      t.rest.dispose();
    });
  });

  test('toggling alertsEnabled and calling resync flips setEnd', () {
    inFakeTime((async) {
      var enabled = false;
      final t = make(alertsEnabled: () => enabled);
      t.rest.start(60);
      expect(t.alerts.calls, isEmpty);

      enabled = true;
      t.rest.resync();
      expect(t.alerts.calls, ['schedule 60s']);
      enabled = false;
      t.rest.resync();
      expect(t.alerts.calls, ['schedule 60s', 'cancel']);
      expect(t.rest.isRunning, isTrue, reason: 'the rest runs on in the app');
      t.rest.dispose();
    });
  });

  test('lifecycle: away moves the alert to the heads-up channel and posts the countdown; back undoes it', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(90, title: 'Bench Press', next: 'Bench Press · Set 2 · 8 × 60 kg');
      expect(t.alerts.ongoing, isNull, reason: 'none while the app is in front');

      t.rest.onLifecycle(AppLifecycleState.inactive);
      expect(t.alerts.calls, hasLength(1), reason: 'a pulled-down shade is not leaving');

      t.rest.onLifecycle(AppLifecycleState.hidden);
      expect(t.alerts.end!.inApp, isFalse);
      expect(t.alerts.ongoing!.title, 'Resting · Bench Press');
      expect(t.alerts.ongoing!.body, 'Next: Bench Press · Set 2 · 8 × 60 kg');
      expect(t.alerts.ongoing!.endsAt, t.rest.endsAt);
      t.rest.onLifecycle(AppLifecycleState.paused);
      expect(t.alerts.calls, ['schedule 90s Bench Press', 'schedule 90s Bench Press hidden'],
          reason: 'hidden then paused is one leave');
      expect(t.alerts.ongoingCalls, ['show 90s Resting · Bench Press']);
      expect(store.loadSnapshot()!.endsAt, t.rest.endsAt, reason: 'the snapshot is saved');

      async.elapse(const Duration(seconds: 20));
      t.rest.onLifecycle(AppLifecycleState.hidden);
      t.rest.onLifecycle(AppLifecycleState.resumed);
      expect(t.alerts.end!.inApp, isTrue);
      expect(t.alerts.ongoing, isNull);
      expect(t.alerts.permissionChecks, 1, reason: 'permissions are read again on resume');
      expect(t.rest.remainingSeconds, 70);
      t.rest.dispose();
    });
  });

  test('the lock-screen switch is read at each sync', () {
    inFakeTime((async) {
      var lockScreen = false;
      final t = make(lockScreenEnabled: () => lockScreen);
      t.rest.start(90);
      t.rest.onLifecycle(AppLifecycleState.paused);
      expect(t.alerts.ongoing, isNull);
      lockScreen = true;
      t.rest.resync();
      expect(t.alerts.ongoing, isNotNull);
      t.rest.dispose();
    });
  });

  test('back after a rest ran out with notifications blocked: its alert never came, and that is said once', () {
    inFakeTime((async) {
      var alertsOn = true;
      final t = make(alertsEnabled: () => alertsOn);
      var blocked = 0;
      t.rest.onBlockedAlert = () => blocked++;
      t.alerts.notificationsShown = false;
      void awayFor(int rest, int seconds) {
        t.rest.start(rest, title: 'Bench Press');
        t.rest.onLifecycle(AppLifecycleState.paused);
        async.elapse(Duration(seconds: seconds));
        t.rest.onLifecycle(AppLifecycleState.resumed);
        async.flushMicrotasks();
      }

      awayFor(60, 90);
      expect(blocked, 1);
      awayFor(60, 30);
      expect(blocked, 1, reason: 'still counting down: nothing missed yet');
      alertsOn = false;
      awayFor(60, 90);
      expect(blocked, 1, reason: 'Settings wants no alert: nothing missed');
      alertsOn = true;
      t.alerts.notificationsShown = true;
      awayFor(60, 90);
      expect(blocked, 1, reason: 'allowed: the alert came');
      t.rest.dispose();
    });
  });

  test('resumed after endsAt gives overtime with no haptic, and drops the alert after the late check', () {
    inFakeTime((async) {
      final t = make();
      var late = 0;
      t.rest.onLateAlert = () => late++;
      t.alerts.late = true;
      t.rest.start(60, title: 'Bench Press');
      t.rest.onLifecycle(AppLifecycleState.paused);
      // Locked: the app's timers may run on, but it doesn't buzz.
      async.elapse(const Duration(seconds: 90));
      expect(t.rest.phase, RestPhase.overtime);
      expect(t.haptics.pulses, isEmpty);
      expect(t.alerts.end, isNotNull, reason: 'an alert running late must still arrive while away');

      t.rest.onLifecycle(AppLifecycleState.resumed);
      async.flushMicrotasks();
      expect(t.rest.phase, RestPhase.overtime);
      expect(t.rest.overtimeSeconds, 30);
      expect(t.haptics.pulses, isEmpty, reason: 'the lifter was not there for it');
      expect(t.alerts.lateChecks, [start.add(const Duration(seconds: 60))]);
      expect(late, 1);
      expect(t.alerts.end, isNull, reason: 'back in the app, a late alert is only noise');
      expect(t.alerts.ongoing, isNull);
      t.rest.dispose();
    });
  });

  test('away past the 5-minute overtime: the alert stays for a late delivery; back, it is checked, then idle', () {
    inFakeTime((async) {
      final t = make();
      var late = 0;
      t.rest.onLateAlert = () => late++;
      t.alerts.late = true;
      t.rest.start(60);
      t.rest.onLifecycle(AppLifecycleState.paused);
      // The app's timers keep running in the background.
      async.elapse(const Duration(minutes: 9));
      expect(t.rest.phase, RestPhase.overtime);
      expect(t.alerts.end, isNotNull, reason: 'an inexact alarm can be minutes late');
      expect(async.periodicTimerCount, 0, reason: 'nothing ticks once there is nothing to count');

      t.rest.onLifecycle(AppLifecycleState.resumed);
      async.flushMicrotasks();
      expect(late, 1);
      expect(t.rest.phase, RestPhase.idle);
      expect(t.alerts.end, isNull);
      t.rest.dispose();
    });
  });

  test('resumed long after the rest: straight to idle', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(60);
      t.rest.onLifecycle(AppLifecycleState.paused);
      // Suspended: no timer ran.
      final clockNow = FakeClock(start.add(const Duration(minutes: 10)));
      clockNow.run(() => t.rest.onLifecycle(AppLifecycleState.resumed));
      expect(t.rest.phase, RestPhase.idle);
      expect(t.alerts.end, isNull);
      t.rest.dispose();
    });
  });

  test('pausing the workout pauses the rest; resuming carries on from there', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(90);
      async.elapse(const Duration(seconds: 30));
      t.rest.pause();
      expect(t.rest.isPaused, isTrue);
      expect(t.alerts.end, isNull, reason: 'no alert for a rest on hold');
      async.elapse(const Duration(minutes: 3));
      expect(t.rest.remainingSeconds, 60);
      expect(t.rest.phase, RestPhase.running);

      t.rest.resume();
      expect(t.rest.endsAt, clock.now().add(const Duration(seconds: 60)));
      expect(t.alerts.calls.last, 'schedule 60s');
      async.elapse(const Duration(seconds: 61));
      expect(t.rest.phase, RestPhase.overtime);

      t.rest.pause();
      expect(t.rest.phase, RestPhase.idle, reason: 'a rest already over just ends');
      t.rest.dispose();
    });
  });

  test('a new rest replaces the one under way (a drop set restarts it)', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(180, decision: const RestDecision(180, RestSource.setOverride, setIndex: 3));
      async.elapse(const Duration(seconds: 40));
      t.rest.start(180, decision: const RestDecision(180, RestSource.setOverride, setIndex: 3));
      expect(t.rest.remainingSeconds, 180);
      expect(t.rest.decision!.setIndex, 3);
      expect(t.alerts.calls, ['schedule 180s', 'schedule 180s']);
      t.rest.dispose();
    });
  });

  group('snapshot', () {
    test('kept while resting, gone when idle', () {
      inFakeTime((async) {
        final t = make();
        t.rest.start(90, title: 'Bench Press', next: 'Set 2');
        final saved = store.loadSnapshot()!;
        expect((saved.sessionId, saved.phase, saved.endsAt, saved.totalSeconds, saved.title, saved.next),
            ('s1', RestPhase.running, start.add(const Duration(seconds: 90)), 90, 'Bench Press', 'Set 2'));
        t.rest.skip();
        expect(store.loadSnapshot(), isNull);
        t.rest.dispose();
      });
    });

    test('restore: the right time left; overtime if it ran out, without haptics', () {
      inFakeTime((async) {
        final first = make();
        first.rest.start(120, title: 'Bench Press');
        final snapshot = store.loadSnapshot();
        // The app is killed: no dispose.
        async.elapse(const Duration(seconds: 50));

        final again = make();
        again.rest.restore(snapshot);
        expect(again.rest.phase, RestPhase.running);
        expect(again.rest.remainingSeconds, 70);
        expect(again.rest.title, 'Bench Press');
        expect(again.alerts.calls, ['schedule 70s Bench Press']);

        final later = make();
        FakeClock(start.add(const Duration(minutes: 3))).run(() => later.rest.restore(snapshot));
        expect(later.rest.phase, RestPhase.overtime);
        expect(later.haptics.pulses, isEmpty);
        expect(later.alerts.lateChecks, hasLength(1), reason: "the killed run's alarm may be late");
        again.rest.dispose();
        later.rest.dispose();
      });
    });

    test('restore: a stale snapshot is cleared; another session’s is ignored', () {
      inFakeTime((async) {
        final first = make();
        first.rest.start(60);
        final snapshot = store.loadSnapshot();

        final other = make(sessionId: 's2');
        other.rest.restore(snapshot);
        expect(other.rest.phase, RestPhase.idle);
        expect(store.loadSnapshot(), isNotNull, reason: 'not ours to clear');

        final stale = make();
        FakeClock(start.add(const Duration(minutes: 7))).run(() => stale.rest.restore(snapshot));
        expect(stale.rest.phase, RestPhase.idle);
        expect(store.loadSnapshot(), isNull, reason: 'past endsAt + 5 min');
        other.rest.dispose();
        stale.rest.dispose();
      });
    });

    test('a paused rest comes back paused', () {
      inFakeTime((async) {
        final first = make();
        first.rest.start(90);
        async.elapse(const Duration(seconds: 10));
        first.rest.pause();
        final snapshot = store.loadSnapshot();
        expect(snapshot!.pausedLeft, const Duration(seconds: 80));

        final again = make();
        FakeClock(start.add(const Duration(hours: 1))).run(() => again.rest.restore(snapshot));
        expect((again.rest.isPaused, again.rest.remainingSeconds), (true, 80));
        again.rest.dispose();
      });
    });
  });

  test('dispose clears the alert, the countdown and the snapshot, also after the countdown ran out', () {
    inFakeTime((async) {
      final t = make();
      t.rest.start(60);
      t.rest.onLifecycle(AppLifecycleState.paused);
      async.elapse(const Duration(seconds: 61));
      expect(t.alerts.end, isNotNull, reason: 'a late alert must still arrive');
      t.rest.dispose();
      expect(t.alerts.end, isNull);
      expect(t.alerts.ongoing, isNull);
      expect(t.alerts.calls.last, 'cancel');
      expect(store.loadSnapshot(), isNull);
      async.elapse(const Duration(seconds: 5));
    });
  });

  test("restColdStart: the countdown always goes; the alert too when its workout isn't open", () async {
    final alerts = FakeRestAlerts();
    final end = DateTime.now().add(const Duration(minutes: 1));
    alerts
      ..setEnd(RestEndAlert(endsAt: end))
      ..setOngoing(RestOngoing(endsAt: end, title: 'Resting', body: ''));
    store.saveSnapshot('open', RestSnapshot(sessionId: 'open', phase: RestPhase.running, totalSeconds: 60, endsAt: end));
    await store.saveSessionPlan('open', const SessionRestPlan(warmupSeconds: 45));
    await store.saveSessionPlan('gone', const SessionRestPlan(warmupSeconds: 30));

    await restColdStart(alerts: alerts, store: store, openSessions: {'open'});
    expect(alerts.ongoing, isNull);
    expect(alerts.end, isNotNull, reason: 'its workout is open: the alarm still fires');
    expect(store.loadSnapshot(), isNotNull);
    expect(store.loadSessionPlan('open'), isNotNull);
    expect(store.loadSessionPlan('gone'), isNull);

    await restColdStart(alerts: alerts, store: store, openSessions: const {});
    expect(alerts.end, isNull);
    expect(store.loadSnapshot(), isNull);
    expect(store.loadSessionPlan('open'), isNull);
  });

  test("stopRest (the erase, a replacing restore): a killed run's alarm and countdown go, with "
      "the snapshot; the phone's flags and the rest edits stay", () async {
    await FakeClock().run(() async {
      final end = clock.now().add(const Duration(minutes: 1));
      // The OS still holds what the killed run posted.
      final os = FakeNotificationsGateway()
        ..pending[RestAlertService.endId] = end
        ..ongoing[RestAlertService.ongoingId] =
            (endsAt: end, title: 'Resting', body: '', timeout: const Duration(minutes: 6));
      final service = RestAlertService(os);
      await service.init();
      store.saveSnapshot('open', RestSnapshot(sessionId: 'open', phase: RestPhase.running, totalSeconds: 60, endsAt: end));
      await store.saveSessionPlan('open', const SessionRestPlan(warmupSeconds: 45));
      await store.markPermissionAsked();
      await store.markExactAsked();
      // Cold start kept the alarm: its workout is open.
      await restColdStart(alerts: service, store: store, openSessions: {'open'});
      await pumpEventQueue();
      expect(os.pending.keys, [RestAlertService.endId]);

      await stopRest(alerts: service, store: store);
      await pumpEventQueue();
      expect(os.pending, isEmpty, reason: 'no alarm for a workout that is gone');
      expect(os.ongoing, isEmpty);
      expect(store.loadSnapshot(), isNull);
      expect(prefs.containsKey(RestStore.activeKey), isFalse);
      expect((store.permissionAsked, store.exactAsked), (true, true), reason: "the phone's own");
      expect(store.loadSessionPlan('open'), isNotNull,
          reason: 'a failed restore leaves its workout; the next cold start drops the rest');
    });
  });

  group('the lock-screen buttons (P7)', () {
    test('every rest started or skipped is a new generation, kept in the store; ±15 and pause are not', () {
      inFakeTime((async) {
        final t = make();
        expect(t.rest.generation, 0);
        t.rest.start(90);
        expect(t.rest.generation, 1);
        t.rest
          ..adjust(15)
          ..pause()
          ..resume();
        expect(t.rest.generation, 1, reason: 'a lock-screen +15 is counted once per tap instead');
        t.rest.skip();
        expect(t.rest.generation, 2);
        // A set logged that starts no rest skips with nothing under way:
        // the lock screen's older buttons go stale all the same.
        t.rest.skip();
        expect(t.rest.generation, 3);
        expect(store.restGeneration, 3);
        t.rest.dispose();
      });
    });

    test("the iOS card hears every new generation, an idle skip's too, and knows the one after a Skip", () {
      inFakeTime((async) {
        final t = make();
        var heard = 0;
        t.rest.addListener(() => heard++);
        t.rest.skip();
        expect((t.rest.generation, heard), (1, 1), reason: 'nothing on screen, but the buttons move on');
        t.rest.start(90);
        final predicted = t.rest.generationAfterSkip;
        expect(predicted, t.rest.generation + 1);
        t.rest
          ..adjust(15)
          ..skip();
        expect(t.rest.generation, predicted);
        t.rest.dispose();
      });
    });

    test("the iOS card's ±15 is worked out from when it was tapped, however late the app takes it", () {
      inFakeTime((async) {
        final t = make();
        t.rest.start(30);
        final end = start.add(const Duration(seconds: 30));
        final tapped = start.add(const Duration(seconds: 25));
        // Taken 8 s after the tap: the rest ran out meanwhile, the card's
        // moved end (+15) is still ahead.
        async.elapse(const Duration(seconds: 33));
        expect(t.rest.isOvertime, isTrue);
        expect(t.rest.adjustFromCard(15, tapped), isTrue);
        expect(t.rest.isRunning, isTrue, reason: 'back to counting down, as the card does');
        expect(t.rest.endsAt, end.add(const Duration(seconds: 15)));
        expect(t.alerts.endsAt, t.rest.endsAt, reason: 'its alert where the card moved it');
        expect(t.rest.totalSeconds, 45);
        expect(t.rest.adjustFromCard(15, tapped), isFalse, reason: 'once per tap');

        // −15, tapped before the end it moves, taken after it: over from there.
        final second = start.add(const Duration(seconds: 28));
        async.elapse(const Duration(seconds: 10));
        expect(t.rest.adjustFromCard(-15, second), isTrue);
        expect(t.rest.endsAt, end, reason: '15 s off the end the card showed');
        expect(t.rest.isOvertime, isTrue);
        expect(t.alerts.endsAt, isNull, reason: 'over: no alert to come');
        // Tapped once the rest was over: the card offered no ±15 then.
        expect(t.rest.adjustFromCard(15, clock.now()), isFalse);
        t.rest.dispose();
      });
    });

    test("the iOS card's −15 down to zero skips the rest, onto the generation its Skip predicted", () {
      inFakeTime((async) {
        final t = make();
        t.rest.start(90);
        final predicted = t.rest.generationAfterSkip;
        async.elapse(const Duration(seconds: 80));
        expect(t.rest.adjustFromCard(-15, clock.now()), isTrue);
        expect(t.rest.phase, RestPhase.idle);
        expect(t.rest.generation, predicted);
        expect(t.alerts.endsAt, isNull);
        expect(t.rest.adjustFromCard(-15, clock.now()), isFalse, reason: 'nothing to take off between rests');

        t.rest.start(90);
        t.rest.pause();
        expect(t.rest.adjustFromCard(15, clock.now()), isFalse, reason: 'paused: the card shows no buttons');
        t.rest.dispose();
      });
    });

    test('the countdown carries this rest; its buttons follow the phase and whether a set is next', () {
      inFakeTime((async) {
        final t = make();
        t.rest.start(90, title: 'Bench Press', next: 'Bench Press · Set 2 · 8 × 60 kg');
        t.rest.onLifecycle(AppLifecycleState.paused);
        var shown = t.alerts.ongoing!;
        expect(
            shown.target,
            RestActionTarget(
              sessionId: 's1',
              generation: 1,
              endsAt: start.add(const Duration(seconds: 90)),
              next: 'Bench Press · Set 2 · 8 × 60 kg',
            ),
            reason: 'the set its Complete set logs, named as on the notification');
        expect([for (final (k, label) in shown.actions) '${k.id}:$label'],
            ['complete:Complete set', 'plus15:+15', 'skip:Skip']);
        expect(t.alerts.end!.target, shown.target);
        expect(t.alerts.end!.canComplete, isTrue);

        // Past zero, still away: the countdown is posted again without +15.
        async.elapse(const Duration(seconds: 91));
        shown = t.alerts.ongoing!;
        expect(shown.overtime, isTrue);
        expect(shown.target!.endsAt, isNull);
        expect([for (final (k, label) in shown.actions) '${k.id}:$label'], ['complete:Complete set', 'skip:Done']);
        // It says what the rest-over alert beside it says, not "Resting".
        expect((shown.title, shown.body), ('Rest over · Bench Press', t.alerts.end!.body));
        t.rest.onLifecycle(AppLifecycleState.resumed);

        // Nothing next (a rest by hand after the last set): no Complete set.
        t.rest.start(60, title: 'Bench Press');
        t.rest.onLifecycle(AppLifecycleState.paused);
        expect([for (final (k, _) in t.alerts.ongoing!.actions) k], [RestActionKind.plus15, RestActionKind.skip]);
        expect(t.alerts.end!.canComplete, isFalse);
        t.rest.dispose();
      });
    });

    test('without a workout the countdown has no buttons', () {
      inFakeTime((async) {
        final t = make(sessionId: null);
        t.rest.start(90, next: 'Set 2');
        t.rest.onLifecycle(AppLifecycleState.paused);
        expect(t.alerts.ongoing!.actions, isEmpty);
        t.rest.dispose();
      });
    });

    test('Vibrate off: no buzz at zero in front, the announcement still made', () {
      inFakeTime((async) {
        var vibrate = false;
        final t = make(vibrateEnabled: () => vibrate);
        t.rest.start(30);
        async.elapse(const Duration(seconds: 31));
        expect(t.rest.isOvertime, isTrue);
        expect(t.haptics.pulses, isEmpty);
        expect(t.said, ['Rest over']);
        vibrate = true;
        t.rest.start(30);
        async.elapse(const Duration(seconds: 31));
        expect(t.haptics.pulses, hasLength(RestTimerController.pulses));
        t.rest.dispose();
      });
    });

    test("the lock screen's +15 counts once per tap: two taps on one countdown are 30 s, kept with the rest", () {
      inFakeTime((async) {
        final t = make();
        t.rest.start(90);
        final end = t.rest.endsAt!;
        final first = clock.now();
        final second = first.add(const Duration(milliseconds: 300));
        expect(t.rest.plus15FromLockScreen(first), isTrue);
        expect(t.rest.plus15FromLockScreen(first), isFalse, reason: 'the same tap again (the port, then the queue)');
        // A second tap made on the same countdown before it was posted again.
        expect(t.rest.plus15FromLockScreen(second), isTrue);
        expect(t.rest.endsAt, end.add(const Duration(seconds: 30)));
        expect(store.loadSnapshot()!.taps, [first.millisecondsSinceEpoch, second.millisecondsSinceEpoch]);

        // A relaunch restores the rest with its taps: a replayed copy adds nothing.
        t.rest.dispose();
        store.saveSnapshot(
            's1',
            RestSnapshot(
              sessionId: 's1',
              phase: RestPhase.running,
              totalSeconds: 120,
              endsAt: end.add(const Duration(seconds: 30)),
              taps: [first.millisecondsSinceEpoch, second.millisecondsSinceEpoch],
            ));
        final again = make();
        again.rest.restore(store.loadSnapshot());
        expect(again.rest.plus15FromLockScreen(second), isFalse);
        expect(again.rest.endsAt, end.add(const Duration(seconds: 30)));
        // A new rest starts with none taken.
        again.rest.start(60);
        expect(store.loadSnapshot()!.taps, isEmpty);
        // Nothing while paused or once the rest is over.
        again.rest.pause();
        expect(again.rest.plus15FromLockScreen(clock.now()), isFalse);
        again.rest.resume();
        async.elapse(const Duration(seconds: 61));
        expect(again.rest.plus15FromLockScreen(clock.now()), isFalse);
        again.rest.dispose();
      });
    });

    test("the rest's next set follows the workout: the countdown and the alert are posted again", () {
      inFakeTime((async) {
        final t = make();
        t.rest.start(90, title: 'Bench Press', next: 'Bench Press · Set 3 · 8 × 60 kg');
        t.rest.onLifecycle(AppLifecycleState.paused);
        final generation = t.rest.generation;
        t.rest.updateNext('Bench Press · Set 4 · 8 × 60 kg');
        expect(t.alerts.ongoing!.body, 'Next: Bench Press · Set 4 · 8 × 60 kg');
        expect(t.alerts.ongoing!.target!.next, 'Bench Press · Set 4 · 8 × 60 kg');
        expect(t.alerts.end!.body, 'Next: Bench Press · Set 4 · 8 × 60 kg');
        expect(t.rest.generation, generation, reason: 'the same rest');
        expect(store.loadSnapshot()!.next, 'Bench Press · Set 4 · 8 × 60 kg');

        // Nothing left to do: no Complete set any more.
        t.rest.updateNext(null);
        expect([for (final (k, _) in t.alerts.ongoing!.actions) k], [RestActionKind.plus15, RestActionKind.skip]);

        // In overtime the alert already due is left alone (it may be late).
        t.rest.updateNext('Squat · Set 1 · 5 × 100 kg');
        async.elapse(const Duration(seconds: 91));
        final due = t.alerts.end;
        t.rest.updateNext('Squat · Set 2 · 5 × 100 kg');
        expect(t.alerts.end, same(due));
        expect(t.alerts.ongoing!.body, 'Next: Squat · Set 2 · 5 × 100 kg');

        // Idle: nothing to say it on.
        t.rest.skip();
        final calls = [...t.alerts.ongoingCalls];
        t.rest.updateNext('Squat · Set 3 · 5 × 100 kg');
        expect(t.alerts.ongoingCalls, calls);
        t.rest.dispose();
      });
    });

    // The merge with P8's v6 data: a hold or a run planned by its time or
    // distance has 0 reps, which the workout can't log yet (TimedSets off).
    test("a next set that can't be logged as it shows: +15 and Skip, no Complete set, through the snapshot "
        'and a restore, and back once it can be', () {
      inFakeTime((async) {
        final t = make();
        t.rest.start(90, title: 'Back Squat', next: 'Plank · Set 1 · 0 × 0 kg', completable: false);
        t.rest.onLifecycle(AppLifecycleState.paused);
        expect(t.rest.completable, isFalse);
        expect([for (final (k, _) in t.alerts.ongoing!.actions) k], [RestActionKind.plus15, RestActionKind.skip]);
        expect(t.alerts.ongoing!.body, 'Next: Plank · Set 1 · 0 × 0 kg', reason: 'still named');
        expect(t.alerts.end!.canComplete, isFalse, reason: "iOS's alert has no Complete set either");
        final saved = store.loadSnapshot()!;
        expect(saved.completable, isFalse);
        expect(saved.toJson(), containsPair('complete', false));
        expect(RestSnapshot.fromJson(jsonDecode(jsonEncode(saved.toJson())))!.completable, isFalse);

        // A relaunch restores it as it was.
        t.rest.dispose();
        store.saveSnapshot('s1', saved);
        final again = make();
        again.rest.restore(store.loadSnapshot());
        again.rest.onLifecycle(AppLifecycleState.paused);
        expect([for (final (k, _) in again.alerts.ongoing!.actions) k], [RestActionKind.plus15, RestActionKind.skip]);

        // The lifter types a rep: the same set can be logged now.
        again.rest.updateNext('Plank · Set 1 · 1 × 0 kg');
        expect(again.rest.completable, isTrue);
        expect([for (final (k, _) in again.alerts.ongoing!.actions) k], [RestActionKind.complete, RestActionKind.plus15, RestActionKind.skip]);
        expect(again.alerts.end!.canComplete, isTrue);
        // Only the flag changing (the same label) posts again too.
        again.rest.updateNext('Plank · Set 1 · 1 × 0 kg', completable: false);
        expect([for (final (k, _) in again.alerts.ongoing!.actions) k], [RestActionKind.plus15, RestActionKind.skip]);
        expect(store.loadSnapshot()!.completable, isFalse);
        // A snapshot from before the flag (no key) reads as completable.
        final older = {...store.loadSnapshot()!.toJson()}..remove('complete');
        expect(RestSnapshot.fromJson(older)!.completable, isTrue);
        // A new rest starts completable unless told.
        again.rest.start(60, next: 'Push-up · Set 1 · 12 × 0 kg');
        expect(again.rest.completable, isTrue);
        expect(store.loadSnapshot()!.toJson().containsKey('complete'), isFalse, reason: 'the old shape');
        again.rest.dispose();
      });
    });

    test('"All sets done" in the countdown\'s place only while away and idle, gone when the app is back', () {
      inFakeTime((async) {
        var lockScreen = true;
        final t = make(lockScreenEnabled: () => lockScreen);
        t.rest.showWorkoutDone();
        expect(t.alerts.ongoing, isNull, reason: 'the app is in front');
        t.rest.onLifecycle(AppLifecycleState.paused);
        t.rest.showWorkoutDone();
        final note = t.alerts.ongoing!;
        expect((note.isNote, note.title), (true, 'All sets done'));
        expect(note.actions, isEmpty, reason: 'no buttons');
        expect(note.body, contains('to finish the workout'));
        t.rest.onLifecycle(AppLifecycleState.resumed);
        expect(t.alerts.ongoing, isNull);

        // Resting, or with the lock-screen countdown off in Settings: none.
        t.rest.start(90);
        t.rest.onLifecycle(AppLifecycleState.paused);
        t.rest.showWorkoutDone();
        expect(t.alerts.ongoing!.isNote, isFalse);
        t.rest.skip();
        lockScreen = false;
        t.rest.showWorkoutDone();
        expect(t.alerts.ongoing, isNull);
        t.rest.dispose();
      });
    });
  });

  group('with the real alert service', () {
    late FakeNotificationsGateway os;
    late RestAlertService service;

    setUp(() async {
      os = FakeNotificationsGateway();
      service = RestAlertService(os);
      await service.init();
    });

    test('a schedule that completes after skip is taken down', () async {
      await FakeClock().run(() async {
        os.scheduleGate = Completer<void>();
        final rest = RestTimerController(alerts: service)..start(90);
        await pumpEventQueue();
        expect(os.log, ['cancel 1114', 'schedule exact 18:01:30 in-app'], reason: 'the platform is busy');

        rest.skip();
        await pumpEventQueue();
        os.scheduleGate!.complete();
        await pumpEventQueue();
        expect(os.pending, isEmpty, reason: 'no alert for a rest that was skipped');
        rest.dispose();
      });
    });

    test('starting, adjusting and leaving never ask for permission', () async {
      await FakeClock().run(() async {
        final rest = RestTimerController(alerts: service)
          ..start(90)
          ..adjust(15)
          ..adjust(-15)
          ..onLifecycle(AppLifecycleState.paused)
          ..onLifecycle(AppLifecycleState.resumed);
        await pumpEventQueue();
        expect(os.log, isNot(anyOf(contains('requestPermission'), contains('requestExactAlarms'))));
        expect(os.pending.values, [clock.now().add(const Duration(seconds: 90))]);
        rest.dispose();
        await pumpEventQueue();
        expect(os.pending, isEmpty);
      });
    });
  });

  group('the lock screen for the whole workout (Android, as the iOS card)', () {
    /// A workout whose next set is Bench Press's set 2, its clock from
    /// 17:40; [paused] and [next] as a test sets them.
    ({RestTimerController rest, FakeRestAlerts alerts}) withWorkout({
      DateTime? Function()? pausedAt,
      String? Function()? next,
      bool Function()? lockScreenEnabled,
    }) {
      final alerts = FakeRestAlerts();
      final rest = RestTimerController(
        sessionId: 's1',
        alerts: alerts,
        lockScreenEnabled: lockScreenEnabled,
        haptics: FakeHaptics(),
        store: store,
        announce: (_) {},
        workout: () => (
          headline: 'Bench Press',
          detail: 'Set 2 of 3 · 8 × 60 kg',
          clockStart: start.subtract(const Duration(minutes: 20)),
          pausedAt: pausedAt?.call(),
          next: next == null ? 'Bench Press · Set 2 · 8 × 60 kg' : next(),
        ),
      );
      return (rest: rest, alerts: alerts);
    }

    test('between rests with the app away: the set that is next and the workout clock, with Complete set', () {
      inFakeTime((async) {
        final t = withWorkout();
        expect(t.alerts.ongoing, isNull);
        t.rest.onLifecycle(AppLifecycleState.paused);
        final shown = t.alerts.ongoing!;
        expect((shown.isWorkout, shown.title, shown.body), (true, 'Bench Press', 'Set 2 of 3 · 8 × 60 kg'));
        expect(shown.clockStart, start.subtract(const Duration(minutes: 20)));
        expect([for (final (k, _) in shown.actions) k], [RestActionKind.complete]);
        expect(shown.target!.generation, t.rest.generation);
        expect(shown.target!.next, 'Bench Press · Set 2 · 8 × 60 kg');
        expect(shown.target!.endsAt, isNull, reason: 'no rest counting down');
        t.rest.onLifecycle(AppLifecycleState.resumed);
        expect(t.alerts.ongoing, isNull, reason: 'none with the app in front');
        t.rest.dispose();
      });
    });

    test('a rest takes its place, and the workout comes back after it; finishing takes it down', () {
      inFakeTime((async) {
        final t = withWorkout();
        t.rest.onLifecycle(AppLifecycleState.paused);
        t.rest.start(90, title: 'Bench Press', next: 'Bench Press · Set 2 · 8 × 60 kg');
        expect(t.alerts.ongoing!.title, 'Resting · Bench Press');
        async.elapse(const Duration(seconds: 91));
        expect(t.alerts.ongoing!.title, 'Rest over · Bench Press', reason: 'counting up past zero');
        async.elapse(RestLimits.overtimeCap);
        expect(t.alerts.ongoing!.isWorkout, isTrue, reason: 'the overtime over: the workout again');
        expect(t.alerts.ongoingCalls,
            ['workout Bench Press', 'show 90s Resting · Bench Press', 'show 0s Rest over · Bench Press', 'workout Bench Press']);
        t.rest.dispose();
        expect(t.alerts.ongoing, isNull);
      });
    });

    test('Skip between rests moves the buttons on to the new generation', () {
      inFakeTime((async) {
        final t = withWorkout();
        t.rest.onLifecycle(AppLifecycleState.paused);
        final before = t.alerts.ongoing!.target!.generation;
        t.rest.skip();
        expect(t.alerts.ongoing!.target!.generation, before + 1);
        t.rest.dispose();
      });
    });

    test('paused: says so, with no clock and no buttons; a paused rest is the workout paused', () {
      inFakeTime((async) {
        DateTime? paused;
        final t = withWorkout(pausedAt: () => paused);
        t.rest.onLifecycle(AppLifecycleState.paused);
        paused = clock.now();
        t.rest.updateNext(null);
        final shown = t.alerts.ongoing!;
        expect((shown.paused, shown.title, shown.body),
            (true, 'Workout paused', 'Bench Press · Set 2 of 3 · 8 × 60 kg'));
        expect(shown.actions, isEmpty);

        paused = null;
        t.rest.start(90, title: 'Bench Press', next: 'Bench Press · Set 2 · 8 × 60 kg');
        expect(t.alerts.ongoing!.paused, isFalse);
        t.rest.pause();
        expect(t.alerts.ongoing!.paused, isTrue, reason: 'the rest paused with the workout');
        t.rest.resume();
        expect(t.alerts.ongoing!.title, 'Resting · Bench Press');
        t.rest.dispose();
      });
    });

    test('a set that can\'t be logged as it shows, or none: no Complete set; the switch off: nothing', () {
      inFakeTime((async) {
        var on = true;
        final t = withWorkout(next: () => null, lockScreenEnabled: () => on);
        t.rest.onLifecycle(AppLifecycleState.paused);
        expect(t.alerts.ongoing!.actions, isEmpty);
        on = false;
        t.rest.resync();
        expect(t.alerts.ongoing, isNull);
        t.rest.dispose();
      });
    });
  });
}
