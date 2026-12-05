// The client's side of a coach's program (coach-2 T12): the "sent you" card on
// Home and Coach, the preview, and starting it: synced before it says it's ready.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/coach/coach_program_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/fake_sync_remote.dart';
import 'package:workout_tracker/services/cloud/public_profiles.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/coach_program_card.dart';

import '../../support/harness.dart';
import 'coach_rig.dart';

SharedExercise _lift(String id, String name, double kg) => SharedExercise(
  exerciseId: id,
  name: name,
  muscleGroup: 'Chest',
  equipment: 'Barbell',
  sets: 3,
  reps: 5,
  weightKg: kg,
  restSeconds: 120,
);

/// Push, Pull and Legs, one lift each, for 3 days a week.
CoachProgramPayload _ppl() => _program('Push Pull Legs', [
  ('Push', _lift('seed-bench-press', 'Bench Press', 80)),
  ('Pull', _lift('seed-lat-pulldown', 'Lat Pulldown', 55)),
  ('Legs', _lift('seed-back-squat', 'Back Squat', 100)),
]);

CoachProgramPayload _program(String name, List<(String, SharedExercise)> days) => CoachProgramPayload(
  name: name,
  daysPerWeek: days.length,
  days: [
    for (final (i, (day, lift)) in days.indexed)
      SharedRoutine(
        name: day,
        exercises: [lift],
        includesWeights: true,
        program: SharedProgramDay(name: name, day: i, daysPerWeek: days.length),
      ),
  ],
);

/// Mona, linked to Karim, with Back up & sync on and synced to [remote], so
/// what the fake server writes on accept reaches this phone's next sync.
Future<CoachRig> _linked(
  WidgetTester tester, {
  Size size = phoneSize,
  Map<String, Object> prefs = const {},
  FakeCoachApi Function({
    required FakeCoachLinks links,
    required FakePublicProfiles profiles,
    required String? Function() uid,
    int maxClients,
  })? apiBuilder,
}) async {
  final r = await CoachRig.open(tester, size: size, prefs: prefs, syncRemote: FakeSyncRemote(), apiBuilder: apiBuilder);
  await r.profiles.save(const PublicProfile(uid: 'coach-1', name: 'Karim'));
  r.links.put(r.link());
  // The server reads Back up & sync from the head's consent, which this
  // phone writes with its first upload; an empty phone hasn't yet.
  r.app.remote.seedHead(r.me, {
    ...?r.app.remote.headData(r.me),
    'consent': {'cloudAt': 1, 'version': 1},
  });
  await r.app.sync.syncNow();
  await tester.pumpAndSettle();
  return r;
}

Future<void> _openCoach(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.myCoach);
  await tester.pumpAndSettle();
}

/// A workout running on this phone: open, with one set.
Future<void> _openWorkout(CoachRig r) async {
  await r.app.sessions.insertSession(WorkoutSession(id: 'open', date: DateTime.now(), durationSeconds: 0));
  await r.app.sessions.insertSet(const SetEntry(
    id: 'open-1',
    sessionId: 'open',
    exerciseId: 'seed-back-squat',
    actualReps: 5,
    actualWeight: 100,
    setNumber: 1,
  ));
  await r.app.history.load();
}

Future<void> _openFromHome(WidgetTester tester) async {
  // Under This week (workout-ui): brought to the middle, clear of the bars.
  await Scrollable.ensureVisible(tester.element(find.byKey(CoachProgramCard.openKey)), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(CoachProgramCard.openKey));
  await tester.pumpAndSettle();
}

Future<void> _start(WidgetTester tester) async {
  await tester.tap(find.byKey(CoachProgramScreen.startKey));
  // The accept, then the sync the controller waits for.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home and Coach show "Karim sent you Push Pull Legs"', (tester) async {
    final r = await _linked(tester);
    await r.send(_ppl());
    await tester.pumpAndSettle();

    expect(find.text('Karim sent you Push Pull Legs'), findsOneWidget, reason: 'Home');
    await _openCoach(tester);
    expect(find.text('Karim sent you Push Pull Legs'), findsOneWidget, reason: 'Settings › Account › Coach');
  });

  testWidgets("the preview lists each day's exercises in kg for a kg client", (tester) async {
    final r = await _linked(tester);
    await r.app.settings.setUnit(WeightUnit.kg);
    await r.send(_ppl());
    await tester.pumpAndSettle();
    await _openFromHome(tester);

    expect(find.byType(CoachProgramScreen), findsOneWidget);
    expect(find.text('Push Pull Legs'), findsWidgets);
    expect(find.text('From Coach Karim'), findsOneWidget);
    expect(find.text('3 days a week'), findsOneWidget);
    for (final day in ['Push', 'Pull', 'Legs']) {
      expect(find.text(day), findsOneWidget);
    }
    for (final name in ['Bench Press', 'Lat Pulldown', 'Back Squat']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('3 × 5 at 80 kg, rest 2:00'), findsOneWidget);
    expect(find.text('3 × 5 at 100 kg, rest 2:00'), findsOneWidget);
    expect(find.textContaining('lb'), findsNothing);
    expect(find.text('Start this program'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
  });

  testWidgets(
      'Start this program calls accept with folder "From Coach Karim", syncs, and the program is running locally '
      'with three days', (tester) async {
    final r = await _linked(tester);
    final id = await r.send(_ppl());
    await tester.pumpAndSettle();
    await _openFromHome(tester);

    await _start(tester);

    expect(r.api.accepted, [id]);
    final program = r.app.routines.activeProgram;
    expect(program?.name, 'Push Pull Legs');
    final days = r.app.routines.routinesIn(program!.id);
    expect([for (final d in days) d.name], ['Push', 'Pull', 'Legs']);
    expect({for (final d in days) d.folder}, {'From Coach Karim'});
    expect(find.byType(CoachProgramScreen), findsNothing, reason: 'back to Home');
    expect(find.text('Push Pull Legs is your plan. Up next: Push.'), findsOneWidget);
    expect(find.text('Karim sent you Push Pull Legs'), findsNothing, reason: 'started: no longer pending');
  });

  testWidgets('started from the Routines tab lands on Home with the snack', (tester) async {
    final r = await _linked(tester);
    final id = await r.send(_ppl());
    await tester.pumpAndSettle();
    MainShell.goTo(tester.element(find.byType(HomeScreen)), AppTab.routines);
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen).hitTestable(), findsNothing);
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.coachProgram, arguments: {'id': id});
    await tester.pumpAndSettle();

    await _start(tester);

    expect(find.byType(CoachProgramScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(HomeScreen).hitTestable(), findsOneWidget);
    expect(find.text('Push Pull Legs is your plan. Up next: Push.'), findsOneWidget);
  });

  testWidgets('an update says "Coach updated Push A."', (tester) async {
    final r = await _linked(tester);
    final pushA = _program('Upper', [('Push A', _lift('seed-bench-press', 'Bench Press', 80))]);
    await r.send(pushA);
    await tester.pumpAndSettle();
    await _openFromHome(tester);
    await _start(tester);
    expect(find.text('Upper is your plan. Up next: Push A.'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first)).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    await r.send(_program('Upper', [('Push A', _lift('seed-bench-press', 'Bench Press', 85))]));
    await tester.pumpAndSettle();
    await _openFromHome(tester);
    expect(find.text('Use the new version'), findsOneWidget);
    expect(find.text('Start this program'), findsNothing);
    await _start(tester);

    expect(find.text('Coach updated Push A.'), findsOneWidget);
    final days = r.app.routines.routinesIn(r.app.routines.activeProgram!.id);
    expect([for (final d in days) d.name], ['Push A']);
    expect(r.app.routines.itemsFor(days.single.id).single.targetWeight, 85);
  });

  testWidgets(
      'a running workout turns the button off with "Finish your workout first. The new version starts with your '
      'next one."', (tester) async {
    final r = await _linked(tester);
    await r.send(_ppl());
    await _openWorkout(r);
    await tester.pumpAndSettle();
    expect(r.app.history.inProgress, isNotEmpty);
    await _openFromHome(tester);

    expect(find.text('Finish your workout first. The new version starts with your next one.'), findsOneWidget);
    await tester.tap(find.byKey(CoachProgramScreen.startKey), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(r.api.accepted, isEmpty);
    expect(r.app.routines.activeProgram, isNull);
    expect(find.byType(CoachProgramScreen), findsOneWidget);
  });

  testWidgets("Not now hides the Home card for that send but not Coach's", (tester) async {
    final r = await _linked(tester);
    await r.send(_ppl());
    await tester.pumpAndSettle();
    await _openFromHome(tester);

    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();

    expect(find.byType(CoachProgramScreen), findsNothing);
    expect(find.text('Karim sent you Push Pull Legs'), findsNothing, reason: 'Home');
    expect(r.api.accepted, isEmpty);
    await _openCoach(tester);
    expect(find.text('Karim sent you Push Pull Legs'), findsOneWidget, reason: 'Coach');

    // A newer send is a new card on Home.
    Navigator.of(tester.element(find.text('Karim sent you Push Pull Legs'))).pop();
    await tester.pumpAndSettle();
    await r.send(_program('Upper', [('Push A', _lift('seed-bench-press', 'Bench Press', 80))]));
    await tester.pumpAndSettle();
    expect(find.text('Karim sent you Upper'), findsOneWidget);
    expect(r.app.prefs.getKeys().where((k) => k.startsWith('coach.programSeen.')), isEmpty,
        reason: 'the Not now of a send no longer pending is forgotten');
  });

  testWidgets('an update whose sync never finishes says it is on its way', (tester) async {
    final r = await _linked(tester);
    await r.send(_program('Upper', [('Push A', _lift('seed-bench-press', 'Bench Press', 80))]));
    await tester.pumpAndSettle();
    await _openFromHome(tester);
    await _start(tester);
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first)).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    await r.send(_program('Upper', [('Push A', _lift('seed-bench-press', 'Bench Press', 85))]));
    await tester.pumpAndSettle();
    await _openFromHome(tester);
    // From here every sync waits on the server forever.
    final hold = Completer<void>();
    r.app.remote.beforeQuery = (_) => hold.future;
    // The controller says the sync didn't finish: expected here.
    final print = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    await tester.tap(find.byKey(CoachProgramScreen.startKey));
    await tester.pump();
    expect(r.api.accepted, hasLength(2));
    await tester.pump(const Duration(seconds: 14));
    expect(find.byType(CoachProgramScreen), findsOneWidget, reason: 'still waiting for the sync');
    await tester.pump(const Duration(seconds: 2));
    // The pop's transition.
    await tester.pump(const Duration(seconds: 1));
    debugPrint = print;

    expect(find.byType(CoachProgramScreen), findsNothing);
    expect(find.text("It's on its way. It shows when your phone syncs."), findsOneWidget);
    expect(find.text('Coach updated Push A.'), findsNothing);
    r.app.remote.beforeQuery = null;
    hold.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a workout started after the preview opened turns Start off', (tester) async {
    final r = await _linked(tester);
    await r.send(_ppl());
    await tester.pumpAndSettle();
    await _openFromHome(tester);
    expect(tester.widget<PrimaryButton>(find.byKey(CoachProgramScreen.startKey)).onPressed, isNotNull);

    await _openWorkout(r);
    await tester.pumpAndSettle();

    expect(tester.widget<PrimaryButton>(find.byKey(CoachProgramScreen.startKey)).onPressed, isNull);
    expect(find.text('Finish your workout first. The new version starts with your next one.'), findsOneWidget);
    await tester.tap(find.byKey(CoachProgramScreen.startKey), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(r.api.accepted, isEmpty);
  });

  testWidgets('programReplaced shows its line', (tester) async {
    final r = await _linked(
      tester,
      apiBuilder: ({required links, required profiles, required uid, maxClients = 50}) =>
          _RefusingApi(CoachApiError.programReplaced, links: links, profiles: profiles, uid: uid),
    );
    r.programs.put(
      r.me,
      PendingProgram(
        id: 'send-1',
        linkId: r.linkId,
        coachUid: 'coach-1',
        coachName: 'Karim',
        program: _ppl(),
        status: PendingStatus.pending,
        update: false,
        sentAt: DateTime(2026, 11, 3),
      ),
    );
    await tester.pumpAndSettle();
    await _openFromHome(tester);

    await _start(tester);

    expect(find.byType(CoachProgramScreen), findsOneWidget);
    expect(find.text('Your coach sent a newer version. Open that one instead.'), findsOneWidget);
    expect(r.app.routines.activeProgram, isNull);
  });

  testWidgets('offline shows the offline line and writes nothing', (tester) async {
    final r = await _linked(tester);
    await r.send(_ppl());
    await tester.pumpAndSettle();
    await _openFromHome(tester);
    r.api.offline = true;

    await _start(tester);

    expect(find.byType(CoachProgramScreen), findsOneWidget);
    expect(find.text("You're offline. Connect and try again."), findsOneWidget);
    expect(r.api.accepted, isEmpty);
    expect(r.app.remote.docs(r.me, 'programs'), isEmpty);
    expect(r.app.routines.activeProgram, isNull);
  });

  testWidgets('a send no longer pending says it isn\'t available', (tester) async {
    final r = await _linked(tester);
    await r.send(_ppl());
    await tester.pumpAndSettle();
    await _openFromHome(tester);

    // The coach sends a newer version meanwhile: this one is replaced.
    await r.send(_program('Upper', [('Push A', _lift('seed-bench-press', 'Bench Press', 80))]));
    await tester.pumpAndSettle();

    expect(find.text("This program isn't available any more."), findsOneWidget);
    expect(find.byKey(CoachProgramScreen.startKey), findsNothing);
  });

  testWidgets('Arabic at text scale 2.0 on 320×568: Start reachable', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final r = await _linked(tester, size: const Size(320, 568), prefs: {SettingsController.languageKey: 'arabic'});
    final id = await r.send(_ppl());
    await tester.pumpAndSettle();
    expect(L10n.isArabic, isTrue);
    tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.coachProgram, arguments: {'id': id});
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final start = find.byKey(CoachProgramScreen.startKey);
    expect(start, findsOneWidget);
    expect(find.text('ابدأ هذا البرنامج'), findsOneWidget);
    final box = tester.getRect(start);
    expect(box.top, greaterThanOrEqualTo(0));
    expect(box.bottom, lessThanOrEqualTo(568));
    await _start(tester);
    expect(r.api.accepted, [id]);
  });
}

/// A server that refuses every accept with [error].
class _RefusingApi extends FakeCoachApi {
  _RefusingApi(this.error, {required super.links, required super.profiles, required super.uid});
  final CoachApiError error;

  @override
  Future<AcceptedProgram> acceptProgram(String id, {required String folder}) async =>
      throw CoachApiException(error);
}
