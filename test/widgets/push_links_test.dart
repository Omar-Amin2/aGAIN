// Coach pushes in the app (coach-3 T7): taps open the right screen once the
// coach switch is known, and a push that arrives with the app open shows a
// banner with Open.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/checkin.dart';
import 'package:workout_tracker/models/coach_link.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/checkin_screen.dart';
import 'package:workout_tracker/screens/coach/client_checkins_tab.dart';
import 'package:workout_tracker/screens/coach/client_screen.dart';
import 'package:workout_tracker/screens/coach/coach_checkin_screen.dart';
import 'package:workout_tracker/screens/coach/coach_program_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/services/cloud/checkin_requests.dart';
import 'package:workout_tracker/services/cloud/coach_access.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/push/push_messaging.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/coach_gate.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/push_links.dart';
import 'package:workout_tracker/widgets/route_guard.dart';

import '../cloud/client_data_test.dart' show pushed;
import '../screens/coach/coach_rig.dart';
import '../support/harness.dart';

CoachProgramPayload _program() => CoachProgramPayload(
  name: 'Push Pull Legs',
  daysPerWeek: 1,
  days: [
    SharedRoutine(
      name: 'Push',
      exercises: const [
        SharedExercise(
          exerciseId: 'seed-bench-press',
          name: 'Bench Press',
          muscleGroup: 'Chest',
          equipment: 'Barbell',
          sets: 3,
          reps: 5,
          weightKg: 80,
          restSeconds: 120,
        ),
      ],
      includesWeights: true,
      program: SharedProgramDay(name: 'Push Pull Legs', day: 0, daysPerWeek: 1),
    ),
  ],
);

/// Mona, linked to Karim, who has sent a program: its send id.
Future<(CoachRig, String)> _linked(
  WidgetTester tester, {
  FakePushMessaging? push,
  Size size = phoneSize,
  Map<String, Object> prefs = const {},
}) async {
  final r = await CoachRig.open(tester, push: push, size: size, prefs: prefs);
  await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
  r.links.put(r.link());
  final id = await r.send(_program());
  await tester.pumpAndSettle();
  return (r, id);
}

FakePushMessaging _push(CoachRig r) => r.app.push as FakePushMessaging;

PushPayload _sent(CoachRig r, String id, {String? title, String? body}) =>
    PushPayload(type: 'programSent', linkId: r.linkId, targetId: id, title: title, body: body);

/// The banner's Open (Home's program card has an Open of its own).
final _open = find.byType(SnackBarAction);

NavigatorState _nav(WidgetTester tester) => tester.state<NavigatorState>(find.byType(Navigator).first);

void main() {
  tearDown(L10n.reset);

  testWidgets('a tap opens the program preview', (tester) async {
    final (r, id) = await _linked(tester);
    _push(r).tap(_sent(r, id));
    await tester.pumpAndSettle();

    expect(find.byType(CoachProgramScreen), findsOneWidget);
    expect(find.text('From Coach Karim'), findsOneWidget);
  });

  testWidgets('a tap for an ended link shows Coach with "That coaching has ended."', (tester) async {
    final (r, id) = await _linked(tester);
    r.links.put(r.link().copyWith(active: false));
    await tester.pumpAndSettle();
    _push(r).tap(_sent(r, id));
    await tester.pumpAndSettle();

    expect(find.byType(CoachProgramScreen), findsNothing);
    expect(find.byType(RouteGuard), findsOneWidget);
    expect(find.text('That coaching has ended.'), findsOneWidget);
  });

  testWidgets('a coach\'s tap on a client opens the client page', (tester) async {
    final r = await CoachRig.open(tester);
    final link = await r.client('mona', name: 'Mona');
    _push(r).tap(PushPayload(type: 'inviteAccepted', linkId: link.id));
    await tester.pumpAndSettle();

    expect(find.byType(ClientScreen), findsOneWidget);
  });

  testWidgets('gate off: a tap does nothing, and no banner shows', (tester) async {
    final (r, id) = await _linked(tester);
    r.source.fleet = false;
    await r.gate.refresh();
    await tester.pumpAndSettle();
    expect(r.gate.settled, isTrue);
    expect(r.gate.enabled, isFalse);

    _push(r)
      ..tap(_sent(r, id))
      ..receive(_sent(r, id, title: 'Karim', body: 'Sent you Push Pull Legs'));
    await tester.pumpAndSettle();

    expect(_nav(tester).canPop(), isFalse);
    expect(find.byType(CoachProgramScreen), findsNothing);
    expect(_open, findsNothing);
    expect(find.text('Karim'), findsNothing);
  });

  group('a banner', () {
    testWidgets('shows the title, the body under it, and Open, which routes as a tap', (tester) async {
      final (r, id) = await _linked(tester);
      _push(r).receive(_sent(r, id, title: 'Karim sent you a program', body: 'Push Pull Legs'));
      await tester.pumpAndSettle();

      final title = find.text('Karim sent you a program'), body = find.text('Push Pull Legs');
      expect(title, findsOneWidget);
      expect(body, findsOneWidget);
      expect(tester.getTopLeft(body).dy, greaterThan(tester.getTopLeft(title).dy));
      expect(find.byType(CoachProgramScreen), findsNothing);

      await tester.tap(_open);
      await tester.pumpAndSettle();
      expect(find.byType(CoachProgramScreen), findsOneWidget);
    });

    testWidgets('stays up for 6 seconds', (tester) async {
      final (r, id) = await _linked(tester);
      _push(r).receive(_sent(r, id, title: 'Karim', body: 'Hello'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Hello'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Hello'), findsNothing);
    });

    testWidgets('during a workout: Open pushes over it and Back returns to the workout', (tester) async {
      final (r, id) = await _linked(tester);
      unawaited(startWorkout(tester.element(find.byType(MainShell)), routine: null));
      await tester.pumpAndSettle();
      expect(find.byType(ActiveSessionScreen), findsOneWidget);

      _push(r).receive(_sent(r, id, title: 'Karim sent you a program', body: 'Push Pull Legs'));
      await tester.pumpAndSettle();
      await tester.tap(_open);
      await tester.pumpAndSettle();
      expect(find.byType(CoachProgramScreen), findsOneWidget);

      await _nav(tester).maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(CoachProgramScreen), findsNothing);
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
    });

    testWidgets('Arabic at text scale 2.0 on 320×568: Open is reachable', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final (r, id) = await _linked(
        tester,
        size: const Size(320, 568),
        prefs: {SettingsController.languageKey: 'arabic'},
      );
      expect(L10n.isArabic, isTrue);
      _push(
        r,
      ).receive(_sent(r, id, title: 'أرسل لك المدرّب كريم برنامجًا جديدًا', body: 'برنامج دفع وسحب وأرجل لثلاثة أيام'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final open = _open;
      expect(open, findsOneWidget);
      final box = tester.getRect(open);
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(320));
      expect(box.bottom, lessThanOrEqualTo(568));
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.byType(CoachProgramScreen), findsOneWidget);
    });
  });

  group('the coach switch decides', () {
    /// Signed in as the app starts, with a coach check [source] answers as
    /// the test says; `uid` is the account's.
    Future<({AppHarness app, FakePushMessaging push, FakeCoachAccessSource source, String uid, CoachGate gate})> start(
      WidgetTester tester, {
      required bool fails,
      PushPayload Function(String uid)? launch,
      FakeCoachAccessSource? checks,
      FakePushMessaging? messaging,
    }) async {
      final source = (checks ?? FakeCoachAccessSource())
        ..fleet = true
        ..fails = fails;
      final push = messaging ?? FakePushMessaging();
      late CoachGate gate;
      late String uid;
      final app = await pumpApp(
        tester,
        push: push,
        beforeLaunch: (auth, remote) {
          uid = auth.addAccount(email: 'mona@example.com', password: 'secret123').uid;
          source.allowed.add(uid);
          auth.signInAs('mona@example.com');
          if (launch != null) push.launchedWith = launch(uid);
        },
        coachGate: (a) => gate = CoachGate(account: a, source: source),
      );
      return (app: app, push: push, source: source, uid: uid, gate: gate);
    }

    PushPayload endedByCoach(String uid) => PushPayload(type: 'linkEndedByCoach', linkId: 'coach-1_$uid');

    Future<T> quietly<T>(Future<T> Function() body) async {
      final saved = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {};
      try {
        return await body();
      } finally {
        debugPrint = saved;
      }
    }

    testWidgets('a cold-start tap waits for the gate and opens the page once Coach is on', (tester) async {
      await quietly(() async {
        final t = await start(tester, fails: false, launch: endedByCoach);
        // The check answers once the app is up; before it, the tap is held.
        await tester.pumpAndSettle();
        expect(t.gate.settled, isTrue);
        expect(find.byType(RouteGuard), findsOneWidget);
      });
    });

    testWidgets('nothing is routed before the gate check answers', (tester) async {
      final checks = _SlowSource();
      final t = await start(tester, fails: false, launch: endedByCoach, checks: checks);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 1));
      expect(t.gate.settled, isFalse);
      expect(find.byType(RouteGuard), findsNothing);
      expect(find.text('Sign in to see this.'), findsNothing);

      checks.answer.complete();
      await tester.pumpAndSettle();
      expect(t.gate.enabled, isTrue);
      expect(find.byType(RouteGuard), findsOneWidget);
    });

    testWidgets('a launch tap read while the State is gone goes to the one built after it', (tester) async {
      final push = _SlowLaunchPush();
      final t = await start(tester, fails: false, messaging: push);
      await tester.pumpAndSettle();
      // The first route built again while initial() is still being read.
      unawaited(_nav(tester).pushReplacementNamed<void, void>(AppRoutes.home));
      await tester.pumpAndSettle();
      expect(find.byType(RouteGuard), findsNothing);

      push.launch.complete(PushPayload(type: 'linkEndedByCoach', linkId: 'coach-1_${t.uid}'));
      await tester.pumpAndSettle();
      expect(find.byType(RouteGuard), findsOneWidget);
    });

    testWidgets("a launch tap read after the first State was disposed isn't lost", (tester) async {
      final push = _SlowLaunchPush();
      final t = await start(tester, fails: false, messaging: push);
      await tester.pumpAndSettle();
      // The only route is replaced by one that has no PushLinks.
      unawaited(_nav(tester).pushReplacement<void, void>(MaterialPageRoute(builder: (_) => const Scaffold())));
      await tester.pumpAndSettle();
      push.launch.complete(PushPayload(type: 'linkEndedByCoach', linkId: 'coach-1_${t.uid}'));
      await tester.pumpAndSettle();
      expect(find.byType(RouteGuard), findsNothing, reason: 'nobody to route it yet');

      unawaited(_nav(tester).pushReplacementNamed<void, void>(AppRoutes.home));
      await tester.pumpAndSettle();
      expect(find.byType(RouteGuard), findsOneWidget);
    });

    testWidgets("a banner's Open after the app was built again still routes", (tester) async {
      final (r, id) = await _linked(tester);
      _push(r).receive(_sent(r, id, title: 'Karim', body: 'Sent you a program'));
      await tester.pumpAndSettle();
      unawaited(_nav(tester).pushReplacementNamed<void, void>(AppRoutes.home));
      await tester.pumpAndSettle();
      expect(_open, findsOneWidget);
      await tester.tap(_open);
      await tester.pumpAndSettle();
      expect(find.byType(CoachProgramScreen), findsOneWidget);
    });

    testWidgets('is read once: a language switch or an AppGate built again does not replay it', (tester) async {
      final t = await start(tester, fails: false, launch: endedByCoach);
      await tester.pumpAndSettle();
      expect(find.byType(RouteGuard), findsOneWidget, reason: 'routed to Coach once');

      _nav(tester).popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(find.byType(RouteGuard), findsNothing);

      await t.app.settings.setLanguage(AppLanguage.arabic);
      await tester.pumpAndSettle();
      expect(find.byType(RouteGuard), findsNothing, reason: 'a language switch');

      // The first route built again, as a rebuild of the gate would.
      unawaited(_nav(tester).pushReplacementNamed<void, void>(AppRoutes.home));
      await tester.pumpAndSettle();
      expect(find.byType(RouteGuard), findsNothing, reason: 'a new AppGate');
    });

    testWidgets('a tap held while offline routes once the gate settles on', (tester) async {
      await quietly(() async {
        final t = await start(tester, fails: true, launch: endedByCoach);
        await tester.pumpAndSettle();
        expect(t.gate.settled, isFalse);
        expect(t.gate.checkFailed, isTrue);
        expect(find.byType(RouteGuard), findsNothing, reason: 'never routed on a guess');

        await tester.pump(const Duration(minutes: 5));
        expect(find.byType(RouteGuard), findsNothing, reason: 'still offline after 5 minutes');

        t.source.fails = false;
        await t.gate.refresh();
        await tester.pumpAndSettle();
        expect(t.gate.enabled, isTrue);
        expect(find.byType(RouteGuard), findsOneWidget);
      });
    });

    testWidgets('a tap held for 10 minutes is dropped, and not routed when the gate settles later', (tester) async {
      await quietly(() async {
        final t = await start(tester, fails: true, launch: endedByCoach);
        await tester.pump(PushLinks.heldFor - const Duration(seconds: 1));
        expect(t.gate.settled, isFalse);
        await tester.pump(const Duration(seconds: 2));

        t.source.fails = false;
        await t.gate.refresh();
        await tester.pumpAndSettle();
        expect(t.gate.enabled, isTrue);
        expect(find.byType(RouteGuard), findsNothing);
        expect(find.text('Sign in to see this.'), findsNothing);
      });
    });

    testWidgets('a held tap is dropped when the gate settles off', (tester) async {
      await quietly(() async {
        final t = await start(tester, fails: true, launch: endedByCoach);
        await tester.pumpAndSettle();
        t.source
          ..fails = false
          ..fleet = false;
        await t.gate.refresh();
        await tester.pumpAndSettle();
        expect(t.gate.settled, isTrue);
        expect(t.gate.enabled, isFalse);
        expect(find.byType(RouteGuard), findsNothing);

        // Nor does turning it on later bring the tap back.
        t.source.fleet = true;
        await t.gate.refresh();
        await tester.pumpAndSettle();
        expect(find.byType(RouteGuard), findsNothing);
      });
    });

    testWidgets('a newer tap replaces the held one', (tester) async {
      await quietly(() async {
        final t = await start(tester, fails: true);
        t.push
          ..tap(PushPayload(type: 'linkEndedByCoach', linkId: 'coach-1_${t.uid}'))
          ..tap(const PushPayload(type: 'linkEndedByCoach', linkId: 'coach-1_someone-else'));
        await tester.pumpAndSettle();
        t.source.fails = false;
        await t.gate.refresh();
        await tester.pumpAndSettle();

        expect(find.byType(RouteGuard), findsOneWidget, reason: 'one page, not two');
        expect(find.text('That notification was for another account.'), findsOneWidget);
      });
    });
  });

  group('check-in taps (coach-4 T10)', () {
    testWidgets('a tapped checkinRequested cold start waits for the gate and opens the check-in screen', (tester) async {
      final checks = _SlowSource()..fleet = true;
      final links = FakeCoachLinks();
      final requests = FakeCheckinRequests();
      final push = FakePushMessaging();
      late CoachGate gate;
      final app = await pumpApp(
        tester,
        push: push,
        coachLinks: links,
        checkinRequests: requests,
        beforeLaunch: (auth, remote) {
          final uid = auth.addAccount(email: 'mona@example.com', password: 'secret123').uid;
          checks.allowed.add(uid);
          auth.signInAs('mona@example.com');
          final linkId = 'coach-1_$uid';
          links.put(CoachLink(
            id: linkId,
            coachUid: 'coach-1',
            clientUid: uid,
            active: true,
            shareBody: false,
            createdAt: DateTime(2026, 11, 1),
          ));
          requests.put(
            uid,
            PendingCheckin(
              id: 'rq1',
              linkId: linkId,
              coachName: 'Karim',
              parts: const {CheckinPart.weight},
              createdAt: DateTime(2026, 11, 4, 9),
              dueAt: DateTime(2026, 11, 4, 9),
            ),
          );
          push.launchedWith = PushPayload(type: 'checkinRequested', linkId: linkId, targetId: 'rq1');
        },
        coachGate: (a) => gate = CoachGate(account: a, source: checks),
      );
      // Back up & sync on, as the check-in screen needs it.
      await app.account.recordConsent(bodyData: false);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 1));
      // Held while the coach switch isn't known.
      expect(gate.settled, isFalse);
      expect(find.byType(CheckinScreen), findsNothing);
      expect(find.byType(RouteGuard), findsNothing);

      checks.answer.complete();
      await tester.pumpAndSettle();
      expect(gate.enabled, isTrue);
      expect(find.byType(CheckinScreen), findsOneWidget);
      expect(tester.widget<CheckinScreen>(find.byType(CheckinScreen)).requestId, 'rq1');
    });

    testWidgets("a checkinSubmitted banner's Open lands on the review over the client's Check-ins tab", (tester) async {
      final r = await CoachRig.open(tester);
      final link = await r.client('mona', name: 'Mona');
      r.app.remote.seed(
        'mona',
        'checkins',
        'k1',
        pushed(
          SyncEntity.checkin,
          Checkin(id: 'k1', linkId: link.id, submittedAt: DateTime(2026, 11, 5, 9), weightKg: 80.4).toRow(),
        ),
      );
      await tester.pumpAndSettle();
      _push(r).receive(PushPayload(
        type: 'checkinSubmitted',
        linkId: link.id,
        targetId: 'k1',
        title: 'Mona sent a check-in',
        body: 'Open it to see',
      ));
      await tester.pumpAndSettle();
      expect(find.text('Mona sent a check-in'), findsOneWidget);
      expect(find.byType(CoachCheckinScreen), findsNothing);

      await tester.tap(_open);
      await tester.pumpAndSettle();
      expect(find.byType(CoachCheckinScreen), findsOneWidget);
      expect(find.text('80.4 kg'), findsOneWidget);

      await _nav(tester).maybePop();
      await tester.pumpAndSettle();
      expect(find.byType(CoachCheckinScreen), findsNothing);
      expect(find.byType(ClientScreen), findsOneWidget);
      expect(find.byType(ClientCheckinsTab), findsOneWidget);
    });
  });

  group('the wait for MyCoach', () {
    Future<(CoachRig, String, Completer<void>)> held(WidgetTester tester) async {
      final hold = Completer<void>();
      final links = FakeCoachLinks()..holdCoachOf = hold;
      final r = await CoachRig.open(tester, coachLinks: links);
      await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
      links.put(r.link());
      final id = await r.send(_program());
      await tester.pump();
      return (r, id, hold);
    }

    testWidgets('gives up after 10 seconds and goes with what is known', (tester) async {
      final (r, id, _) = await held(tester);
      _push(r).tap(_sent(r, id));
      await tester.pump(const Duration(seconds: 9));
      expect(find.byType(CoachProgramScreen), findsNothing);
      expect(find.byType(RouteGuard), findsNothing);

      await tester.pump(const Duration(seconds: 2));
      // Coach itself still shows its progress, so there is nothing to settle.
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CoachProgramScreen), findsNothing);
      expect(find.byType(RouteGuard), findsOneWidget);
      expect(find.text('That coaching has ended.'), findsOneWidget);
    });

    testWidgets('routes as soon as MyCoach loads', (tester) async {
      final (r, id, hold) = await held(tester);
      _push(r).tap(_sent(r, id));
      await tester.pump(const Duration(seconds: 3));
      expect(find.byType(CoachProgramScreen), findsNothing);

      hold.complete();
      await tester.pumpAndSettle();
      expect(find.byType(CoachProgramScreen), findsOneWidget);
    });
  });
}

/// A coach check that answers when the test says.
class _SlowSource extends FakeCoachAccessSource {
  final answer = Completer<void>();

  @override
  Future<bool> fleetEnabled() async {
    await answer.future;
    return super.fleetEnabled();
  }
}

/// `initial()` answers when the test says.
class _SlowLaunchPush extends FakePushMessaging {
  final launch = Completer<PushPayload?>();

  @override
  Future<PushPayload?> initial() => launch.future;
}
