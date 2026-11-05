// The client's phone tells the coach about a finished workout (coach-3 T10):
// written to users/{uid}/coachEvents/{sessionId} once the workout has synced,
// with its PR count; kept per account (Ruling Q7); dropped after 12 hours.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_events.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/coach_workout_events.dart';

import '../support/sync_phone.dart';

class EventsRig {
  EventsRig(this.phone, this.source, this.gate, this.links, this.events, this.coachEvents, this.hooks, this.prefs);
  final SyncPhone phone;
  final FakeCoachAccessSource source;
  final CoachGate gate;
  final FakeCoachLinks links;
  final FakeCoachEvents events;
  final CoachWorkoutEvents coachEvents;
  final CoachEventHooks hooks;
  final SharedPreferences prefs;

  String get uid => phone.account.user!.uid;
  FakeSyncRemote get remote => phone.remote;

  /// The key this account's pending list is kept under.
  String keyOf(String uid) => '${CoachWorkoutEvents.keyPrefix}$uid';

  void linkCoach({bool active = true, String? forUid}) {
    final client = forUid ?? uid;
    links.put(CoachLink(
      id: 'coach1_$client',
      coachUid: 'coach1',
      clientUid: client,
      active: active,
      shareBody: false,
      createdAt: clock.now(),
    ));
  }

  /// A finished workout of one set, as the history holds it, [ago] before now.
  Future<String> history(double weight, {Duration ago = const Duration(days: 2)}) async {
    final id = const Uuid().v4();
    final date = clock.now().subtract(ago);
    await phone.sessions.insertSession(WorkoutSession(id: id, date: date, durationSeconds: 0));
    await _set(id, weight, date);
    await phone.sessions.finishSession(id, 1800, date);
    await phone.history.applyFinished(id);
    return id;
  }

  Future<void> _set(String id, double weight, DateTime at) => phone.sessions.insertSet(SetEntry(
        id: const Uuid().v4(),
        sessionId: id,
        exerciseId: 'seed-bench-press',
        actualReps: 5,
        actualWeight: weight,
        setNumber: 1,
        loggedAt: at,
      ));

  /// Starts, logs one set and finishes a workout as the app does, through the
  /// hooks the app is given.
  Future<String> finish(double weight) async {
    final id = await phone.startWorkout();
    await _set(id, weight, clock.now());
    phone.sync.workoutHooks.setSaved(id);
    await phone.sessions.finishSession(id, 1800, clock.now());
    await hooks.finished(id);
    return id;
  }

  /// Lets the sync that follows a finish run, and the events after it.
  Future<void> sync(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await SyncPhone.settle(tester);
    await coachEvents.idle;
    await SyncPhone.settle(tester);
    await coachEvents.idle;
  }

  Future<void> syncNow(WidgetTester tester) async {
    await phone.sync.syncNow();
    await SyncPhone.settle(tester);
    await coachEvents.idle;
  }

  Future<void> goOffline(bool off) async {
    phone.remote.offline = off;
    phone.network.online = !off;
  }

  Future<void> turnGate(bool on) async {
    source.fleet = on;
    await gate.refresh();
  }
}

/// A signed-in phone with Coach on and a coach linked, closed with the test.
Future<void> withRig(
  WidgetTester tester,
  Future<void> Function(EventsRig r) body, {
  bool gateOn = true,
  bool linked = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final phone = await SyncPhone.open('A', remote: testRemote(), prefs: prefs);
  final source = FakeCoachAccessSource()..fleet = gateOn;
  final gate = CoachGate(account: phone.account, source: source);
  final links = FakeCoachLinks();
  final events = FakeCoachEvents();
  final coachEvents = CoachWorkoutEvents(
    prefs: prefs,
    account: phone.account,
    gate: gate,
    sync: phone.sync,
    history: phone.history,
    library: phone.library,
    links: links,
    events: events,
  );
  final rig = EventsRig(phone, source, gate, links, events, coachEvents, CoachEventHooks(phone.sync.workoutHooks, coachEvents), prefs);
  try {
    await phone.signIn(tester);
    source.allowed.add(rig.uid);
    await gate.refresh();
    await SyncPhone.settle(tester);
    if (linked) rig.linkCoach();
    await body(rig);
  } finally {
    coachEvents.dispose();
    gate.dispose();
    await phone.close();
  }
}

void main() {
  testWidgets('no coach: nothing kept, nothing written', (tester) async {
    await withRig(tester, gateOn: false, (r) async {
      await r.history(100);
      await r.finish(105);
      expect(r.prefs.getKeys().where((k) => k.startsWith(CoachWorkoutEvents.keyPrefix)), isEmpty);
      await r.sync(tester);
      expect(r.events.written, isEmpty);
      expect(r.events.calls, 0);
    });
  });

  testWidgets('a finished workout is written after the sync that uploads it, with its PR count', (tester) async {
    await withRig(tester, (r) async {
      await r.history(100);
      final id = await r.finish(105);
      expect(r.events.written, isEmpty, reason: 'not before the sync');
      await r.sync(tester);
      expect(r.events.written.single.prs, 1);
      expect(r.events.written.single.sessionId, id);
      expect(r.events.written.single.uid, r.uid);
      expect(r.prefs.getString(r.keyOf(r.uid)), isNull, reason: 'forgotten once written');
    });
  });

  testWidgets('a workout without a record writes prs 0', (tester) async {
    await withRig(tester, (r) async {
      await r.history(100);
      await r.finish(90);
      await r.sync(tester);
      expect(r.events.written.single.prs, 0);
    });
  });

  testWidgets('nothing written while the sync still has pending writes', (tester) async {
    await withRig(tester, (r) async {
      await r.history(100);
      await r.goOffline(true);
      await r.finish(105);
      await r.sync(tester);
      expect(r.phone.sync.pending, greaterThan(0));
      expect(r.events.written, isEmpty);
      expect(r.prefs.getString(r.keyOf(r.uid)), isNotNull, reason: 'kept for the sync that goes through');
    });
  });

  testWidgets('offline finish, online 2 h later: written once', (tester) async {
    await withRig(tester, (r) async {
      await r.history(100);
      await r.goOffline(true);
      await r.finish(105);
      await r.sync(tester);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(minutes: 30));
      }
      await SyncPhone.settle(tester);
      expect(r.events.written, isEmpty);
      await r.goOffline(false);
      await SyncPhone.settle(tester);
      await r.coachEvents.idle;
      expect(r.events.written.single.prs, 1);
      await r.syncNow(tester);
      expect(r.events.written, hasLength(1));
    });
  });

  testWidgets('offline finish, online 13 h later: dropped, nothing written', (tester) async {
    await withRig(tester, (r) async {
      await r.history(100);
      await r.goOffline(true);
      await r.finish(105);
      await r.sync(tester);
      for (var i = 0; i < 26; i++) {
        await tester.pump(const Duration(minutes: 30));
      }
      await r.goOffline(false);
      await SyncPhone.settle(tester);
      await r.coachEvents.idle;
      expect(r.events.written, isEmpty);
      expect(r.events.calls, 0);
      expect(r.prefs.getString(r.keyOf(r.uid)), isNull);
    });
  });

  testWidgets('the link ended before the sync: dropped', (tester) async {
    await withRig(tester, (r) async {
      await r.history(100);
      await r.finish(105);
      r.linkCoach(active: false);
      await r.sync(tester);
      expect(r.events.written, isEmpty);
      expect(r.prefs.getString(r.keyOf(r.uid)), isNull);
    });
  });

  testWidgets('never linked: dropped too', (tester) async {
    await withRig(tester, linked: false, (r) async {
      await r.finish(105);
      await r.sync(tester);
      expect(r.events.written, isEmpty);
      expect(r.prefs.getString(r.keyOf(r.uid)), isNull);
    });
  });

  testWidgets('a failed write is retried at the next sync', (tester) async {
    await withRig(tester, (r) async {
      await r.history(100);
      r.events.failNext = 1;
      await r.finish(105);
      await r.sync(tester);
      expect(r.events.written, isEmpty);
      expect(r.prefs.getString(r.keyOf(r.uid)), isNotNull);
      await r.syncNow(tester);
      expect(r.events.written.single.prs, 1);
      expect(r.events.calls, 2);
    });
  });

  testWidgets('the same session never twice', (tester) async {
    await withRig(tester, (r) async {
      await r.finish(105);
      await r.sync(tester);
      await r.syncNow(tester);
      await r.syncNow(tester);
      expect(r.events.written.length, 1);
      expect(r.events.calls, 1);
    });
  });

  testWidgets('a sync notice during a run runs again after it, never in parallel', (tester) async {
    await withRig(tester, (r) async {
      await r.finish(105);
      // The coach lookup is held, so a run is going while syncs report.
      r.links.holdCoachOf = Completer<void>();
      await tester.pump(const Duration(seconds: 3));
      await SyncPhone.settle(tester);
      await r.phone.sync.syncNow();
      await SyncPhone.settle(tester);
      expect(r.events.calls, 0);
      r.links.holdCoachOf!.complete();
      await SyncPhone.settle(tester);
      await r.coachEvents.idle;
      expect(r.events.written.length, 1);
      expect(r.events.calls, 1);
    });
  });

  testWidgets("one account's workout is never written under another (Ruling Q7)", (tester) async {
    await withRig(tester, (r) async {
      final a = r.uid;
      await r.history(100);
      await r.goOffline(true);
      await r.finish(105);
      await r.sync(tester);
      expect(r.prefs.getString(r.keyOf(a)), isNotNull);

      // B signs in on the same phone, with a coach and Coach on.
      expect(await drive(tester, r.phone.account.signOut()), isTrue);
      r.phone.auth.addAccount(email: 'bea@example.com', password: 'secret123');
      expect(await drive(tester, r.phone.account.signInWithEmail(email: 'bea@example.com', password: 'secret123')),
          isTrue);
      final b = r.uid;
      expect(b, isNot(a));
      r.source.allowed.add(b);
      await r.gate.refresh();
      r.linkCoach(forUid: b);
      await r.goOffline(false);
      await r.syncNow(tester);
      await r.sync(tester);
      expect(r.events.written, isEmpty, reason: "A's workout is not B's to report");
      expect(r.prefs.getString(r.keyOf(b)), isNull);
      expect(r.prefs.getString(r.keyOf(a)), isNotNull, reason: "A's entry waits for A");

      // A comes back inside the 12 hours: the workout is reported for A.
      expect(await drive(tester, r.phone.account.signOut()), isTrue);
      expect(await drive(tester, r.phone.account.signInWithEmail(email: syncEmail, password: syncPassword)), isTrue);
      expect(r.uid, a);
      r.linkCoach(forUid: a);
      await r.gate.refresh();
      await r.syncNow(tester);
      await r.sync(tester);
      expect(r.events.written.map((w) => w.uid), [a]);
    });
  });
}
