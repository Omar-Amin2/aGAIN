// The Plan tab of a client's page (coach-2 T11): the running program, what was
// sent and whether it started, and sending a program: new, or from a template.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/program.dart';
import 'package:workout_tracker/models/public_profile.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/coach/import_plan_screen.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/services/cloud/coach_api.dart';
import 'package:workout_tracker/services/cloud/coach_links.dart';
import 'package:workout_tracker/services/cloud/sync_schema.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/utils/units.dart';

import '../../cloud/client_data_test.dart' show pushed;
import '../../support/harness.dart' show FakeClock;
import 'coach_rig.dart';

// Wednesday 4 November 2026, 7 pm.
final _now = DateTime(2026, 11, 4, 19);

SharedExercise _lift(String name) =>
    SharedExercise(name: name, muscleGroup: 'Chest', equipment: 'Barbell', sets: 3, reps: 8);

/// A program of days named [days], each with one exercise.
CoachProgramPayload _payload(String name, List<String> days) => CoachProgramPayload(
  name: name,
  days: [
    for (var i = 0; i < days.length; i++)
      SharedRoutine(
        name: days[i],
        exercises: [_lift('Bench Press')],
        includesWeights: true,
        program: SharedProgramDay(name: name, day: i),
      ),
  ],
);

PendingProgram _send(CoachRig r, PendingStatus status, {DateTime? acceptedAt}) => PendingProgram(
  id: 'send-1',
  linkId: '${r.me}_mona',
  coachUid: r.me,
  coachName: 'Karim',
  program: _payload('Push Pull Legs', ['Push', 'Pull']),
  status: status,
  update: false,
  sentAt: DateTime(2026, 11, 3),
  acceptedAt: acceptedAt,
);

/// Mona's running "Push Pull Legs": Push (2 exercises) and Pull (1), [fromCoach]
/// or her own.
void _running(CoachRig r, {required bool fromCoach}) {
  final extra = fromCoach ? {'coachLinkId': '${r.me}_mona', 'coachProgramId': 'send-1'} : <String, Object?>{};
  RoutineExercise item(String routine, int n) => RoutineExercise(
    id: '$routine-$n',
    routineId: routine,
    exerciseId: 'e$n',
    targetSets: 3,
    targetReps: 8,
    targetWeight: 0,
    orderInRoutine: n,
  );
  r.app.remote
    ..seed(
      'mona',
      'programs',
      'p1',
      pushed(
        SyncEntity.program,
        Program(id: 'p1', templateId: 'custom', name: 'Push Pull Legs', startedAt: DateTime(2026, 11, 3)).toMap(),
        extra: extra,
      ),
    )
    ..seed(
      'mona',
      'routines',
      'r1',
      pushed(
        SyncEntity.routine,
        Routine(id: 'r1', name: 'Push', createdAt: DateTime(2026, 11, 3), programId: 'p1', programDay: 0).toMap(),
        items: [item('r1', 0).toMap(), item('r1', 1).toMap()],
        extra: extra,
      ),
    )
    ..seed(
      'mona',
      'routines',
      'r2',
      pushed(
        SyncEntity.routine,
        Routine(id: 'r2', name: 'Pull', createdAt: DateTime(2026, 11, 3), programId: 'p1', programDay: 1).toMap(),
        items: [item('r2', 0).toMap()],
        extra: extra,
      ),
    );
}

Future<CoachRig> _rig(WidgetTester tester, {WeightUnit? unit}) async {
  final r = await CoachRig.open(tester, size: const Size(390, 1000));
  await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona', unit: unit));
  await r.client('mona');
  return r;
}

Future<void> _open(WidgetTester tester) async {
  tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.clients);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mona'));
  await tester.pumpAndSettle();
  // A small phone scrolls the tabs: to it first, as a person would.
  await tester.ensureVisible(find.widgetWithText(Tab, 'Plan'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(Tab, 'Plan'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

/// A server whose notify answers wait for the test, one call at a time.
class _GatedApi extends FakeCoachApi {
  _GatedApi({required super.links, required super.profiles, required super.uid});

  final gates = <Completer<void>>[];

  @override
  Future<({bool workouts, bool prs})> setNotify(String linkId, {bool? workouts, bool? prs}) async {
    // The server applies the call at once; only its answer waits.
    final answer = await super.setNotify(linkId, workouts: workouts, prs: prs);
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    return answer;
  }
}

Finder _switch(String title) => find.widgetWithText(SwitchListTile, title);

bool _on(WidgetTester tester, String title) => tester.widget<SwitchListTile>(_switch(title)).value;

Future<void> _flip(WidgetTester tester, String title) async {
  await tester.ensureVisible(_switch(title));
  await tester.pumpAndSettle();
  await tester.tap(_switch(title));
  await tester.pump();
}

const _workouts = 'When Mona finishes a workout';
const _records = 'When Mona sets a personal record';

void main() {
  testWidgets('shows the running coach program with its days', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _running(r, fromCoach: true);
      await _open(tester);

      expect(find.text('Push Pull Legs'), findsOneWidget);
      expect(find.text('From you'), findsOneWidget);
      expect(find.text('Started Nov 3'), findsOneWidget);
      expect(find.text('Push · 2 exercises'), findsOneWidget);
      expect(find.text('Pull · 1 exercise'), findsOneWidget);
      expect(find.text('No program running.'), findsNothing);
    });
  });

  testWidgets("a program the client made is \"Mona's own\"", (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      _running(r, fromCoach: false);
      await _open(tester);

      expect(find.text("Mona's own"), findsOneWidget);
      expect(find.text('From you'), findsNothing);
    });
  });

  testWidgets('no program: "No program running." and no send line', (tester) async {
    await FakeClock(_now).run(() async {
      await _rig(tester);
      await _open(tester);

      expect(find.text('No program running.'), findsOneWidget);
      expect(find.textContaining('Waiting for'), findsNothing);
      expect(find.text('Send a program'), findsOneWidget);
    });
  });

  testWidgets('a pending send shows "Waiting for Mona to start it.", then "Started on Nov 5." after accept', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.programs.put('mona', _send(r, PendingStatus.pending));
      await _open(tester);

      expect(find.text('Sent Push Pull Legs on Nov 3. Waiting for Mona to start it.'), findsOneWidget);

      r.programs.put('mona', _send(r, PendingStatus.accepted, acceptedAt: DateTime(2026, 11, 5)));
      await tester.pumpAndSettle();

      expect(find.textContaining('Waiting for'), findsNothing);
      expect(find.text('Started on Nov 5.'), findsOneWidget);
    });
  });

  testWidgets('a send of another link shows nothing', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.programs.put('mona', _send(r, PendingStatus.pending).copyWith(status: PendingStatus.replaced));
      await _open(tester);

      expect(find.textContaining('Waiting for'), findsNothing);
      expect(find.textContaining('Started on'), findsNothing);
    });
  });

  testWidgets("New program opens the editor for Mona in her unit", (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester, unit: WeightUnit.lb);
      await _open(tester);

      await _tap(tester, 'Send a program');
      expect(find.text('Send a new version'), findsNothing);
      await _tap(tester, 'New program');

      final editor = tester.widget<ProgramEditorScreen>(find.byType(ProgramEditorScreen));
      expect(editor.sendTo!.clientUid, 'mona');
      expect(editor.sendTo!.clientName, 'Mona');
      expect(editor.sendTo!.linkId, '${r.me}_mona');
      expect(editor.sendTo!.unit, WeightUnit.lb);
    });
  });

  testWidgets("a client without a unit gets the coach's own", (tester) async {
    await FakeClock(_now).run(() async {
      await CoachRig.open(tester, size: const Size(390, 1000), prefs: {'settings.unit': 'lb'}).then((r) async {
        await r.client('mona', name: 'Mona');
        await _open(tester);
        await _tap(tester, 'Send a program');
        await _tap(tester, 'New program');
        expect(tester.widget<ProgramEditorScreen>(find.byType(ProgramEditorScreen)).sendTo!.unit, WeightUnit.lb);
      });
    });
  });

  testWidgets('with an earlier send it is "Send a new version"', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      await r.app.settings.coachSent.remember('${r.me}_mona', name: 'Push Pull Legs', dayIds: ['push']);
      await _open(tester);

      await _tap(tester, 'Send a program');

      expect(find.text('Send a new version'), findsOneWidget);
      expect(find.text('New program'), findsNothing);
    });
  });

  testWidgets('a template sends from its preview', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.templates.put(
        r.me,
        CoachTemplate(id: 't1', program: _payload('Push Pull Legs', ['Push', 'Pull']), updatedAt: DateTime(2026, 11, 2)),
      );
      await _open(tester);

      await _tap(tester, 'Send a program');
      expect(find.text('Push Pull Legs'), findsOneWidget);
      expect(find.text('2 days'), findsOneWidget);
      await _tap(tester, 'Push Pull Legs');
      // The preview lists its days.
      expect(find.text('Push · 1 exercise'), findsOneWidget);
      expect(find.text('Pull · 1 exercise'), findsOneWidget);
      expect(r.api.sent, isEmpty);
      await _tap(tester, 'Send to Mona');

      expect(r.api.sent.single.clientUid, 'mona');
      expect(r.api.sent.single.program.name, 'Push Pull Legs');
      expect(r.api.sent.single.program.days.map((d) => d.name), ['Push', 'Pull']);
      // The sheets are closed, and the Plan says it is waiting.
      expect(find.text('Send to Mona'), findsNothing);
      expect(find.text('Sent Push Pull Legs on Nov 4. Waiting for Mona to start it.'), findsOneWidget);
    });
  });

  testWidgets('a template sent clears an import being checked', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      final memory = r.app.settings.coachSent;
      await memory.keepImport('${r.me}_mona', name: 'Imported', dayIds: ['x']);
      await memory.keepPendingImport('${r.me}_mona', {'name': 'Newer import'});
      r.templates.put(r.me, CoachTemplate(id: 't1', program: _payload('Upper', ['A']), updatedAt: DateTime(2026, 11, 2)));
      await _open(tester);
      expect(find.text('Continue checking Newer import'), findsOneWidget);

      await _tap(tester, 'Send a program');
      await _tap(tester, 'Upper');
      await _tap(tester, 'Send to Mona');

      expect(r.api.sent.single.program.name, 'Upper');
      expect(memory.importing('${r.me}_mona'), isNull);
      expect(memory.pendingImport('${r.me}_mona'), isNull);
      expect(find.textContaining('Continue checking'), findsNothing);
    });
  });

  testWidgets('deleting a template removes it live', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.templates.put(r.me, CoachTemplate(id: 't1', program: _payload('Upper', ['A']), updatedAt: DateTime(2026, 11, 2)));
      r.templates.put(r.me, CoachTemplate(id: 't2', program: _payload('Lower', ['B']), updatedAt: DateTime(2026, 11, 1)));
      await _open(tester);
      await _tap(tester, 'Send a program');
      expect(find.text('Upper'), findsOneWidget);

      await tester.tap(find.byTooltip('Upper options'));
      await tester.pumpAndSettle();
      await _tap(tester, 'Delete');
      // Asked first: Cancel keeps it.
      expect(find.text('Delete Upper?'), findsOneWidget);
      await _tap(tester, 'Cancel');
      expect(r.templates['t1'], isNotNull);

      await tester.tap(find.byTooltip('Upper options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Delete')));
      await tester.pumpAndSettle();

      expect(find.text('Upper'), findsNothing);
      expect(find.text('Lower'), findsOneWidget);
      expect(r.templates['t1'], isNull);
    });
  });

  testWidgets('leaving the client page stops listening to sends', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      // Home's own "sent you" card follows this account's pending sends.
      final before = r.programs.listeners;
      await _open(tester);
      expect(r.programs.listeners, before + 1);

      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();

      expect(r.programs.listeners, before);
    });
  });

  testWidgets('no templates: says how to save one', (tester) async {
    await FakeClock(_now).run(() async {
      await _rig(tester);
      await _open(tester);
      await _tap(tester, 'Send a program');

      expect(find.text('No templates yet. Save one from the program editor.'), findsOneWidget);
    });
  });

  testWidgets("templates that can't load say so instead of spinning", (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.templates.failWatches = StateError('unavailable');
      await _open(tester);
      await _tap(tester, 'Send a program');

      expect(find.text("You're offline. Connect and try again."), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  testWidgets('backupOff shows its line and sends nothing', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      final print = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {};
      r.api.backupOff.add('mona');
      r.templates.put(r.me, CoachTemplate(id: 't1', program: _payload('Upper', ['A']), updatedAt: DateTime(2026, 11, 2)));
      await _open(tester);

      await _tap(tester, 'Send a program');
      await _tap(tester, 'Upper');
      await _tap(tester, 'Send to Mona');

      expect(
        find.text('Their Back up & sync is off, so nothing can reach their phone. Ask them to turn it on.'),
        findsOneWidget,
      );
      expect(r.api.sent, isEmpty);
      // Still on the preview, to try again.
      expect(find.text('Send to Mona'), findsOneWidget);
      debugPrint = print;
    });
  });

  testWidgets('Import a PDF is in Send a program', (tester) async {
    await FakeClock(_now).run(() async {
      await _rig(tester);
      await _open(tester);
      await _tap(tester, 'Send a program');
      await _tap(tester, 'Import a PDF');

      expect(find.byType(ImportPlanScreen), findsOneWidget);
      expect(find.text('Choose a PDF'), findsOneWidget);
    });
  });

  testWidgets('Continue checking shows after an import and goes after a send', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      r.api.importAnswer = _payload('Strength Block', ['Day A', 'Day B']);
      await _open(tester);
      expect(find.textContaining('Continue checking'), findsNothing);

      await _tap(tester, 'Send a program');
      await _tap(tester, 'Import a PDF');
      r.app.picker.next = PickedDocument(name: 'plan.pdf', bytes: Uint8List.fromList(utf8.encode('%PDF-1.7 plan')));
      await _tap(tester, 'Choose a PDF');
      // Back from the review, before Open in the editor: the answer waits.
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(find.text('Continue checking Strength Block'), findsOneWidget);

      // It goes back to the review, with no second import.
      await _tap(tester, 'Continue checking Strength Block');
      expect(find.byType(ImportPlanScreen), findsOneWidget);
      await _tap(tester, 'Open in the editor');
      expect(find.byType(ProgramEditorScreen), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();

      // Now it opens the editor on the days made.
      expect(find.text('Continue checking Strength Block'), findsOneWidget);
      await _tap(tester, 'Continue checking Strength Block');
      final editor = tester.widget<ProgramEditorScreen>(find.byType(ProgramEditorScreen));
      expect([for (final id in editor.draft!.days) r.app.routines.find(id)!.name], ['Day A', 'Day B']);
      expect(r.api.imports, 1);

      await _tap(tester, 'Send to Mona');
      expect(r.api.sent.single.program.name, 'Strength Block');
      expect(find.byType(ProgramEditorScreen), findsNothing);
      expect(find.textContaining('Continue checking'), findsNothing);
      expect(r.app.settings.coachSent.importing('${r.me}_mona'), isNull);
    });
  });

  testWidgets('Continue checking goes once its days are deleted', (tester) async {
    await FakeClock(_now).run(() async {
      final r = await _rig(tester);
      await r.app.settings.coachSent.keepImport('${r.me}_mona', name: 'Gone Plan', dayIds: ['nope']);
      await _open(tester);

      expect(find.textContaining('Continue checking'), findsNothing);
    });
  });

  group('Notify me', () {
    testWidgets('both switches start off', (tester) async {
      await FakeClock(_now).run(() async {
        await _rig(tester);
        await _open(tester);
        await tester.ensureVisible(_switch(_records));

        expect(find.text('Notify me'), findsOneWidget);
        expect(_on(tester, _workouts), isFalse);
        expect(_on(tester, _records), isFalse);
      });
    });

    testWidgets('turning on PRs calls setNotify(prs: true) and stays on', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        await _open(tester);

        await _flip(tester, _records);
        await tester.pumpAndSettle();

        expect(r.api.notify.single, ('${r.me}_mona', null, true));
        expect(_on(tester, _records), isTrue);
        expect(_on(tester, _workouts), isFalse);
        expect(r.links['${r.me}_mona']!.notifyPRs, isTrue);
      });
    });

    testWidgets('a failure turns it back with the offline line', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        await _open(tester);
        r.api.offline = true;

        await _flip(tester, _workouts);
        await tester.pumpAndSettle();

        expect(_on(tester, _workouts), isFalse);
        expect(find.text("You're offline. Connect and try again."), findsOneWidget);

        // The next tap clears the line.
        r.api.offline = false;
        await _flip(tester, _workouts);
        await tester.pumpAndSettle();
        expect(find.text("You're offline. Connect and try again."), findsNothing);
        expect(_on(tester, _workouts), isTrue);
      });
    });

    testWidgets('the link changing elsewhere moves the switch', (tester) async {
      await FakeClock(_now).run(() async {
        final r = await _rig(tester);
        await _open(tester);
        await tester.ensureVisible(_switch(_records));

        final id = '${r.me}_mona';
        r.links.put(r.links[id]!.copyWith(notifyPRs: true));
        await tester.pumpAndSettle();
        expect(_on(tester, _records), isTrue);

        r.links.put(r.links[id]!.copyWith(notifyPRs: false));
        await tester.pumpAndSettle();
        expect(_on(tester, _records), isFalse);
      });
    });

    testWidgets('two quick taps: the last tap wins over a stale answer', (tester) async {
      await FakeClock(_now).run(() async {
        late _GatedApi gated;
        final r = await CoachRig.open(
          tester,
          size: const Size(390, 1000),
          apiBuilder: ({required links, required profiles, required uid, int maxClients = 50}) =>
              gated = _GatedApi(links: links, profiles: profiles, uid: uid),
        );
        await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona'));
        await r.client('mona');
        await _open(tester);

        await _flip(tester, _records); // on
        await _flip(tester, _records); // off again
        expect(_on(tester, _records), isFalse);
        expect(gated.gates, hasLength(2));

        // The first answer arrives last: it must not put the switch back on.
        gated.gates[1].complete();
        await tester.pumpAndSettle();
        gated.gates[0].complete();
        await tester.pumpAndSettle();
        expect(_on(tester, _records), isFalse);
      });
    });

    testWidgets('a stale failure does not undo the newer tap', (tester) async {
      await FakeClock(_now).run(() async {
        late _GatedApi gated;
        final r = await CoachRig.open(
          tester,
          size: const Size(390, 1000),
          apiBuilder: ({required links, required profiles, required uid, int maxClients = 50}) =>
              gated = _GatedApi(links: links, profiles: profiles, uid: uid),
        );
        await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona'));
        await r.client('mona');
        await _open(tester);

        await _flip(tester, _workouts); // on, call 0
        await _flip(tester, _workouts); // off, call 1
        expect(_on(tester, _workouts), isFalse);

        // The first call fails after the second was made: no line, no flip.
        gated.gates[0].completeError(const CoachApiException(CoachApiError.offline));
        await tester.pumpAndSettle();
        expect(_on(tester, _workouts), isFalse);
        expect(find.text("You're offline. Connect and try again."), findsNothing);

        gated.gates[1].complete();
        await tester.pumpAndSettle();
        expect(_on(tester, _workouts), isFalse);
      });
    });

    testWidgets('the link moving while the call is out wins over the answer', (tester) async {
      await FakeClock(_now).run(() async {
        late _GatedApi gated;
        final r = await CoachRig.open(
          tester,
          size: const Size(390, 1000),
          apiBuilder: ({required links, required profiles, required uid, int maxClients = 50}) =>
              gated = _GatedApi(links: links, profiles: profiles, uid: uid),
        );
        await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona'));
        await r.client('mona');
        await _open(tester);
        final id = '${r.me}_mona';

        await _flip(tester, _records); // on; the server has it, the answer waits
        // Another phone turns it off before the answer arrives.
        r.links.put(r.links[id]!.copyWith(notifyPRs: false));
        await tester.pumpAndSettle();
        gated.gates[0].complete();
        await tester.pumpAndSettle();

        expect(_on(tester, _records), isFalse);
      });
    });

    testWidgets('an earlier failure keeps its own message when the other switch is tapped after', (tester) async {
      await FakeClock(_now).run(() async {
        late _GatedApi gated;
        final r = await CoachRig.open(
          tester,
          size: const Size(390, 1000),
          apiBuilder: ({required links, required profiles, required uid, int maxClients = 50}) =>
              gated = _GatedApi(links: links, profiles: profiles, uid: uid),
        );
        await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona'));
        await r.client('mona');
        await _open(tester);

        await _flip(tester, _workouts); // call 0
        await _flip(tester, _records); // call 1, started before 0 answers
        gated.gates[0].completeError(const CoachApiException(CoachApiError.offline));
        await tester.pumpAndSettle();

        expect(find.text("You're offline. Connect and try again."), findsOneWidget);
        expect(find.text('Something went wrong. Try again.'), findsNothing);
      });
    });

    testWidgets('Arabic at text scale 2.0: both switches reachable', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await FakeClock(_now).run(() async {
        final r = await CoachRig.open(
          tester,
          size: const Size(320, 568),
          prefs: {SettingsController.languageKey: 'arabic'},
        );
        await r.profiles.save(PublicProfile(uid: 'mona', name: 'Mona'));
        await r.client('mona');
        tester.state<NavigatorState>(find.byType(Navigator).first).pushNamed(AppRoutes.clients);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mona'));
        await tester.pumpAndSettle();
        final plan = find.widgetWithText(Tab, tr('Plan'));
        await tester.ensureVisible(plan);
        await tester.pumpAndSettle();
        await tester.tap(plan);
        await tester.pumpAndSettle();

        expect(L10n.isArabic, isTrue);
        final workouts = find.widgetWithText(SwitchListTile, tr('When {0} finishes a workout', ['Mona']));
        final records = find.widgetWithText(SwitchListTile, tr('When {0} sets a personal record', ['Mona']));
        for (final f in [workouts, records]) {
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          expect(f, findsOneWidget);
        }
        await tester.tap(records);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(records).value, isTrue);
        expect(tester.takeException(), isNull);
      });
    });
  });
}
