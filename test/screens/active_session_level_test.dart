// The workout's card by level (roadmap §4.9 "Session", §4.13
// active_session_level_test, §4.7 "UI", §4.8): a Beginner's draft is the
// plan with "↑ 5 kg · Why?" and Undo, rest as text, a form cue and the
// effort faces, and a first workout finds its weight from the sets and their
// ratings, a weight set by hand included; an Intermediate's suggestion waits for Use; the
// "Why?" sheet says why; "Switch exercise" after sets keeps the logged
// sets (§4.9).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/services/demo_media.dart';
import 'package:workout_tracker/services/demo_service.dart';
import 'package:workout_tracker/services/prefill_policy.dart';
import 'package:workout_tracker/services/workout_summary.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/widgets/exercise_demo.dart';
import 'package:workout_tracker/widgets/session/effort_row.dart';
import 'package:workout_tracker/widgets/session/pr_chip.dart';
import 'package:workout_tracker/widgets/session/pr_toast.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

/// Wide enough for the chip's long form beside the rest row and the
/// target (a tablet).
const _wide = Size(600, 1000);

/// Wide enough for calibration's long copy too.
const _wider = Size(800, 1000);

const _beginner = {'training.level': 'beginner'};

/// Leg Press 3 × 10–12 at 40 kg, rep range rule (B1's, roadmap §4.6).
const _legPress = RoutineExercise(
  id: 'item-leg-press',
  routineId: 'routine-legs',
  exerciseId: 'seed-leg-press',
  targetSets: 3,
  targetReps: 10,
  targetRepsMax: 12,
  targetWeight: 40,
  orderInRoutine: 0,
  restSeconds: 90,
  progression: ProgressionRule.doubleProgression,
);

/// Back Squat 3 × 5 at 100 kg, linear: what an Intermediate's or
/// Advanced lifter's program names (roadmap §4.7: the installer writes
/// explicit rules).
final _squatLinear = testRoutineItems.single.copyWith(progression: () => ProgressionRule.linear);

var _workouts = 0;

/// A finished workout [daysAgo] days ago: [exercise] at [kg] × each of
/// [reps]. History reloads.
Future<void> _finished(AppHarness app, String exercise, double kg, List<int> reps,
    {int daysAgo = 3, Effort? effort}) async {
  final id = 'past-${_workouts++}';
  final start = DateTime.now().subtract(Duration(days: daysAgo));
  await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0, routineId: 'routine-legs'));
  for (final (i, r) in reps.indexed) {
    await app.sessions.insertSet(SetEntry(
      id: '$id-$i',
      sessionId: id,
      exerciseId: exercise,
      actualReps: r,
      actualWeight: kg,
      setNumber: i + 1,
      effort: effort,
      loggedAt: start.add(Duration(minutes: i * 3)),
    ));
  }
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
}

/// Back Squat 100 kg × 5, 5, 5 three days ago.
Future<void> _squatHistory(AppHarness app) => _finished(app, 'seed-back-squat', 100, [5, 5, 5]);

/// What each row of [e] shows, set 1 first: logged values, else the
/// values it would log.
List<(int, double)> _rows(ActiveSessionController c, SessionExercise e) => [
      for (final r in e.rowKeys(unilateral: false))
        if (e.entryFor(r) case final logged?)
          (logged.actualReps, logged.actualWeight)
        else
          switch (c.rowValues(e, r)) { final d => (d.reps, d.weightKg) },
    ];

Finder _effort(String label) => find.descendant(of: find.byType(EffortRow), matching: find.text(label));

/// Leg Press's page is open on How to (its notes and setup), over the
/// workout (the card and the dock still there, offstage).
void _expectHowTo(WidgetTester tester) {
  final screen = find.byType(ExerciseDetailScreen);
  expect(screen, findsOneWidget, reason: 'its details, over the workout');
  expect(DefaultTabController.of(tester.element(find.descendant(of: screen, matching: find.byType(TabBar)))).index,
      ExerciseDetailTab.howTo.index);
  expect(find.descendant(of: screen, matching: find.text('Leg Press')), findsWidgets);
  expect(find.byType(ActiveSessionScreen, skipOffstage: false), findsOneWidget);
  expect(
      find.descendant(
          of: find.byType(ActiveSessionScreen, skipOffstage: false),
          matching: find.text('Leg Press', skipOffstage: false),
          skipOffstage: false),
      findsNWidgets(2),
      reason: 'the card and the dock, under it');
}

void main() {
  setUpAll(loadAppFonts);

  group('Beginner', () {
    testWidgets(
        'the plan is the draft, "↑ 5 kg · Why?" with Undo; rest is text; a cue; the effort faces',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final s = await pumpSession(tester, size: _wide, prefs: _beginner, beforeStart: _squatHistory);
      final c = s.controller;
      final e = c.exercises.single;

      // Linear on a lower-body barbell lift: +5 kg, already in the rows.
      expect(find.text('↑ 5 kg · Why?'), findsOneWidget);
      expect(find.text('Not today'), findsOneWidget);
      expect(_rows(c, e), [(5, 105.0), (5, 105.0), (5, 105.0)]);
      expect(c.draftOf(e).source, PrefillSource.suggested);
      expect(find.bySemanticsLabel(RegExp(r'^Today 105 kg × 5, 5 kg more than last time\.')), findsOneWidget);

      // No rest control (P4's row is text without `restControls`).
      expect(find.bySemanticsLabel(RegExp(r'^Rest .*, change$')), findsNothing);
      expect(find.bySemanticsLabel('Rest 1:30'), findsWidgets);
      // The form cue, on its line; the other tips are in the ⋮ sheet.
      expect(find.text('Brace, sit down between your heels, then drive up.'), findsOneWidget);
      expect(find.bySemanticsLabel('Form tip: Brace, sit down between your heels, then drive up.'), findsOneWidget);
      expect(find.text('Knees follow your toes.'), findsNothing);
      // The effort faces in the dock.
      for (final face in ['Easy', 'Good', 'Hard']) {
        expect(_effort(face), findsOneWidget, reason: face);
      }

      // Undo: last time's numbers, and Use offers the suggestion again.
      await tester.tap(find.text('Not today'));
      await tester.pump();
      expect(_rows(c, e), [(5, 100.0), (5, 100.0), (5, 100.0)]);
      expect(find.text('Try 105 kg × 5 (+5)'), findsOneWidget);
      expect(tester.takeAnnouncements().map((a) => a.message), contains("Back Squat: back to last time's numbers"));
      await tester.tap(find.text('Use'));
      await tester.pump();
      expect(_rows(c, e), [(5, 105.0), (5, 105.0), (5, 105.0)]);
      expect(find.text('↑ 5 kg · Why?'), findsOneWidget);
      expect(tester.takeAnnouncements().map((a) => a.message), contains('Back Squat: suggestion in use'));
      semantics.dispose();
    });

    testWidgets('with a rest controls override the rest row is the control again', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSession(tester,
          size: _wide, prefs: {..._beginner, 'training.flag.restControls': true}, beforeStart: _squatHistory);
      expect(find.bySemanticsLabel(RegExp(r'^Rest 1:30, change$')), findsOneWidget);
      expect(find.text('↑ 5 kg · Why?'), findsOneWidget, reason: 'the chip beside it');
      semantics.dispose();
    });

    testWidgets("Undo takes the rows still to do back to last time's numbers, typed ones too",
        (tester) async {
      final s = await pumpSession(tester, size: _wide, prefs: _beginner, beforeStart: _squatHistory);
      final c = s.controller;
      final e = c.exercises.single;
      await tester.tap(find.bySemanticsLabel('Increase Weight (kg)'));
      await tester.pump();
      expect(_rows(c, e).first, (5, 107.5), reason: 'set 1 by hand');
      await tester.tap(find.text('Not today'));
      await tester.pump();
      expect(_rows(c, e), [(5, 100.0), (5, 100.0), (5, 100.0)]);
    });

    testWidgets("Undo after sets puts every set still to do at last time's numbers; none once all are done",
        (tester) async {
      final s = await pumpSession(tester, size: _wide, prefs: _beginner, beforeStart: _squatHistory);
      final c = s.controller;
      final e = c.exercises.single;
      for (var n = 1; n <= 2; n++) {
        await tester.tap(find.text('Log set $n'));
        await tester.pump();
        s.rest.skip();
        await tester.pump();
      }
      expect(e.sets.map((x) => x.actualWeight), [105, 105]);
      // The record's toast, over the top of the list, goes first.
      for (var i = 0; i < 40 && find.byType(PrToast).evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.text('Not today'));
      await tester.pump();
      expect(_rows(c, e).last, (5, 100.0), reason: "the sets logged at 105 don't carry it to set 3");
      expect(find.text('Try 105 kg × 5 (+5)'), findsOneWidget);
      await tester.tap(find.text('Use'));
      await tester.pump();
      expect(_rows(c, e).last, (5, 105.0));
      await tester.tap(find.text('Log set 3'));
      await tester.pump();
      s.rest.skip();
      await tester.pump();
      expect(find.text('Not today'), findsNothing, reason: 'nothing left to do');
      expect(find.text('↑ 5 kg · Why?'), findsOneWidget);
    });

    group('calibration (§4.8): a first workout finds its weight', () {
      testWidgets('a machine: "Pick a weight or pin for 10–12 reps.", the reps its rows show; Easy moves the next sets up',
          (tester) async {
        final s = await pumpSession(tester, size: _wider, prefs: _beginner, items: const [_legPress]);
        final c = s.controller;
        final e = c.exercises.single;
        expect(find.text('Pick a weight or pin for 10–12 reps.'), findsOneWidget);
        expect(_rows(c, e), [(10, 40.0), (10, 40.0), (10, 40.0)]);

        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        await tester.tap(_effort('Easy'));
        await tester.pump();
        expect(_rows(c, e).skip(1), [(10, 45.0), (10, 45.0)], reason: 'one machine step');
        expect(find.text('Finding your weight. Next set: 45 kg.'), findsOneWidget);
        expect(c.draftOf(e).weightKg, 45, reason: 'the dock too');

        await tester.tap(_effort('Good'));
        await tester.pump();
        expect(_rows(c, e).skip(1), [(10, 40.0), (10, 40.0)], reason: 'Good on the 40: it stays');
        await tester.tap(_effort('Hard'));
        await tester.pump();
        expect(_rows(c, e).skip(1), [(10, 40.0), (10, 40.0)], reason: 'Hard at all 10 reps holds');
        s.rest.skip();
      });

      testWidgets("the steps it finds are no records: no medal, no toast, and the summary's plan says so (F266)",
          (tester) async {
        final s = await pumpSession(tester, size: _wider, prefs: _beginner, items: const [_legPress]);
        final c = s.controller;
        final e = c.exercises.single;
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        await tester.tap(_effort('Easy'));
        await tester.pump();
        await tester.tap(find.text('Log set 2'));
        await tester.pump();
        expect(e.sets.map((x) => x.actualWeight), [40.0, 45.0]);
        expect(e.prEntryIds, isEmpty, reason: 'the app chose 45 from the rating');
        expect(find.byType(PrMedal), findsNothing);
        expect(find.byType(PrToast), findsNothing);
        expect(c.finalPlan.exercises.single.calibrated, isTrue);
        final records = WorkoutSummary.recordsOf(c.session, e.sets, const [], const {},
            calibrated: {for (final x in c.finalPlan.exercises) if (x.calibrated) x.exerciseId});
        expect(records, isEmpty);
        expect(WorkoutSummary.recordsOf(c.session, e.sets, const [], const {}), hasLength(1),
            reason: 'a workout that found nothing keeps its records');
        s.rest.skip();
      });

      testWidgets('an Easy tapped mid-rest, after Undo has gone, still moves the next set up (F25)', (tester) async {
        await FakeClock().run(() async {
          final s = await pumpSession(tester, size: _wider, prefs: _beginner, items: const [_legPress]);
          final c = s.controller;
          final e = c.exercises.single;
          await tester.tap(find.text('Log set 1'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 30));
          expect(c.undoable, isNull);
          await tester.tap(_effort('Easy'));
          await tester.pump();
          expect(e.sets.single.effort, Effort.easy, reason: 'set 1 is rated, not set 2');
          expect(c.draftOf(e).weightKg, 45, reason: 'and calibration moved set 2');
          s.rest.skip();
        });
      });

      testWidgets('a dock folded by hand keeps its effort row while finding the weight (F235)', (tester) async {
        final s = await pumpSession(tester,
            size: _wider, prefs: {..._beginner, 'session.compactDock': true}, items: const [_legPress]);
        expect(find.byType(EffortRow), findsOneWidget, reason: 'the picks are what move the weight');
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        await tester.tap(_effort('Easy'));
        await tester.pump();
        expect(find.text('Finding your weight. Next set: 45 kg.'), findsOneWidget);
        s.rest.skip();
      });

      testWidgets("the dock's reps − to the reps done, then Hard, steps the next sets down (F228)", (tester) async {
        final s = await pumpSession(tester, size: _wider, prefs: _beginner, items: const [_legPress]);
        final c = s.controller;
        final e = c.exercises.single;
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.bySemanticsLabel('Decrease Reps'));
          await tester.pump();
        }
        await tester.tap(_effort('Hard'));
        await tester.pump();
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        expect((e.sets.single.actualReps, e.sets.single.effort), (8, Effort.hard));
        expect(_rows(c, e).skip(1), [(10, 35.0), (10, 35.0)]);
        expect(find.text('Finding your weight. Next set: 35 kg.'), findsOneWidget);
        s.rest.skip();
      });

      testWidgets('a barbell: "Finding your weight. Start with 100 kg."', (tester) async {
        await pumpSession(tester, size: _wider, prefs: _beginner);
        expect(find.text('Finding your weight. Start with 100 kg.'), findsOneWidget);
      });

      testWidgets('a weight set by hand leads it: the chip says it, and the next sets go from it (F227)',
          (tester) async {
        final s = await pumpSession(tester, size: _wider, prefs: _beginner, items: const [_legPress]);
        final c = s.controller;
        final e = c.exercises.single;
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        await tester.tap(_effort('Easy'));
        await tester.pump();
        expect(c.draftOf(e).weightKg, 45);

        // The dock's + (one 5 kg pin on the stack).
        await tester.tap(find.bySemanticsLabel('Increase Weight (kg)'));
        await tester.pump();
        expect(c.draftOf(e).weightKg, 50);
        expect(find.text('Finding your weight. Next set: 50 kg.'), findsOneWidget, reason: 'what the dock shows');
        await tester.tap(_effort('Hard'));
        await tester.pump();
        expect(_rows(c, e).skip(1), [(10, 50.0), (10, 40.0)],
            reason: "the lifter's 50 stays; Hard at all 10 reps on set 1 holds its 40 for set 3");

        // Why? says it as the card does: not the start weight it began with.
        await tester.tap(find.text('Finding your weight. Next set: 50 kg.'));
        await tester.pumpAndSettle();
        expect(find.text('Finding your weight'), findsOneWidget, reason: "the sheet's title");
        expect(find.text('Finding your weight. Next set: 50 kg.'), findsNWidgets(2), reason: 'the card and the sheet');
        expect(find.text('Pick a weight or pin for 10–12 reps.'), findsNothing);
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();
        s.rest.skip();
        await tester.pump();

        // Logged unrated, set 2's 50 carries to set 3.
        await tester.tap(find.text('Log set 2'));
        await tester.pump();
        expect(_rows(c, e).last, (10, 50.0));
        s.rest.skip();
      });

      testWidgets("a weight set by hand and logged unrated: the chip and Why? say it's the next set's, not the start "
          'weight (F227)', (tester) async {
        final squat = testRoutineItems.single.copyWith(targetWeight: 50);
        final s = await pumpSession(tester, size: _wider, prefs: _beginner, items: [squat]);
        final c = s.controller;
        final e = c.exercises.single;
        expect(find.text('Finding your weight. Start with 50 kg.'), findsOneWidget);
        c.updateDraft(e, weight: 60);
        await tester.pump();
        await tester.tap(find.text('Log set 1'));
        await tester.pump();
        s.rest.skip();
        await tester.pump();
        expect(e.sets.single.effort, isNull);
        expect(_rows(c, e)[1], (5, 60.0), reason: 'set 2 goes from set 1');
        expect(find.text('Finding your weight. Next set: 60 kg.'), findsOneWidget);
        expect(find.text('Finding your weight. Start with 50 kg.'), findsNothing);

        await tester.tap(find.text('Finding your weight. Next set: 60 kg.'));
        await tester.pumpAndSettle();
        expect(find.text('Finding your weight. Next set: 60 kg.'), findsNWidgets(2), reason: 'the card and the sheet');
      });

      testWidgets('rating switched to RPE mid-workout: the chip and Why? stop promising, and Feel picks it up (F235)',
          (tester) async {
        final s = await pumpSession(tester, size: _wide, prefs: _beginner, items: const [_legPress]);
        expect(find.text('Pick a weight or pin for 10–12 reps.'), findsOneWidget);
        await s.app.settings.setEffortScale(EffortScale.rpe);
        await tester.pump();
        expect(find.text('Your numbers from here'), findsOneWidget, reason: 'an RPE moves no weight');

        await tester.tap(find.text('Your numbers from here'));
        await tester.pumpAndSettle();
        expect(find.text('Finding your weight needs Easy / Good / Hard. With RPE, your numbers lead.'), findsOneWidget);
        expect(find.textContaining('Rate each set as you go'), findsNothing);
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();

        await s.app.settings.setEffortScale(EffortScale.simple);
        await tester.pump();
        expect(find.text('Pick a weight or pin for 10–12 reps.'), findsOneWidget, reason: 'nothing was changed');
      });

      testWidgets('every set done: "Next time starts at" the last one', (tester) async {
        final s = await pumpSession(tester, size: _wide, prefs: _beginner, items: const [_legPress]);
        for (var n = 1; n <= 3; n++) {
          await tester.tap(find.text('Log set $n'));
          await tester.pump();
          await tester.tap(_effort('Easy'));
          await tester.pump();
          s.rest.skip();
          await tester.pump();
        }
        expect(s.controller.exercises.single.sets.map((x) => x.actualWeight), [40, 45, 50]);
        expect(find.text('Next time starts at 50 kg'), findsOneWidget);
      });

      testWidgets('the last set hard and short of the reps: next time starts a step lighter (F238)', (tester) async {
        final s = await pumpSession(tester, size: _wide, prefs: _beginner, items: const [_legPress]);
        for (var n = 1; n <= 3; n++) {
          if (n == 3) {
            // 6 of the 10, set on the dock: calibration carries on (F227).
            for (var i = 0; i < 4; i++) {
              await tester.tap(find.bySemanticsLabel('Decrease Reps'));
              await tester.pump();
            }
          }
          await tester.tap(find.text('Log set $n'));
          await tester.pump();
          await tester.tap(_effort(n == 3 ? 'Hard' : 'Easy'));
          await tester.pump();
          s.rest.skip();
          await tester.pump();
        }
        final sets = s.controller.exercises.single.sets;
        expect([for (final x in sets) (x.actualReps, x.actualWeight)], [(10, 40.0), (10, 45.0), (6, 50.0)]);
        expect(find.text('Next time starts at 45 kg'), findsOneWidget, reason: 'not the 50 it just fell short at');
      });
    });

    group('form cues', () {
      testWidgets('"More tips" is in the ⋮ sheet and opens only when tapped; "First time?" never opens by itself',
          (tester) async {
        await pumpSession(tester, size: _wide, prefs: _beginner, items: const [_legPress], librarySeed: bundledLibrary);
        await tester.pumpAndSettle();
        expect(find.text('First time? See how it\'s done'), findsOneWidget);
        expect(find.text('Feet flat; lower until your knees bend to about 90°.'), findsOneWidget);
        expect(find.text('Press through your whole foot, not your toes.'), findsNothing);
        expect(find.text('More tips'), findsNothing, reason: 'the card has the one cue');
        expect(find.text('Leg Press'), findsNWidgets(2), reason: 'the card and the dock, no sheet');

        // The ⋮ sheet opens on "More tips", closed until tapped.
        await tester.tap(find.byTooltip('Options for Leg Press'));
        await tester.pumpAndSettle();
        expect(find.text('More tips'), findsOneWidget);
        expect(find.text('•  Press through your whole foot, not your toes.'), findsNothing);
        await tester.tap(find.text('More tips'));
        await tester.pumpAndSettle();
        expect(find.text('•  Feet flat; lower until your knees bend to about 90°.'), findsOneWidget);
        expect(find.text('•  Press through your whole foot, not your toes.'), findsOneWidget);
        await tester.tap(find.text("See how it's done"));
        await tester.pumpAndSettle();
        expect(find.text('More tips'), findsNothing, reason: 'the sheet closed');
        // Its details: since P8 the exercise's page on How to (H18), pushed
        // over the workout, which stays under it.
        _expectHowTo(tester);
        // System back closes the details.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ExerciseDetailScreen), findsNothing);
        expect(find.text('Leg Press'), findsNWidgets(2));

        await tester.tap(find.text('First time? See how it\'s done'));
        await tester.pumpAndSettle();
        _expectHowTo(tester);
      });

      testWidgets('"First time?" for an exercise only a licensed pack demos, as its page plays it (merge review)',
          (tester) async {
        final dir = Directory.systemTemp.createTempSync('wt_session_pack');
        addTearDown(() => dir.deleteSync(recursive: true));
        // A 1 × 1 two-frame GIF: the pack's animation, on the phone.
        File(p.join(dir.path, 'pack', 'band.gif'))
          ..createSync(recursive: true)
          ..writeAsBytesSync([
            ...ascii.encode('GIF89a'), 1, 0, 1, 0, 0x80, 0, 0, 0xFF, 0, 0, 0, 0, 0xFF, //
            0x21, 0xFF, 0x0B, ...ascii.encode('NETSCAPE2.0'), 3, 1, 0, 0, 0,
            for (final pixel in [0x44, 0x4C]) ...[
              0x21, 0xF9, 4, 0, 10, 0, 0, 0, 0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, pixel, 1, 0, //
            ],
            0x3B,
          ]);
        final demos = DemoService.withOptions(dir,
            pack: DemoPack.parse(jsonEncode({
              'baseUrl': 'https://cdn.example.com/',
              'exercises': {'band': 'band.gif'},
            })));
        await pumpSession(tester,
            size: _wide,
            prefs: _beginner,
            demos: demos,
            // Made by the lifter: no dataset photos, no steps.
            seed: (db) => db.insert('exercises', {
                  'id': 'band', 'name': 'Band Pull Apart', 'muscle_group': 'Shoulders',
                  'equipment_type': 'Band', 'is_custom': 1,
                }),
            items: [_legPress.copyWith(id: 'item-band', exerciseId: 'band')]);
        await tester.pumpAndSettle();
        expect(find.text("First time? See how it's done"), findsOneWidget);
        await tester.tap(find.text("First time? See how it's done"));
        await tester.pumpAndSettle();
        final screen = find.byType(ExerciseDetailScreen);
        expect(DefaultTabController.of(tester.element(find.descendant(of: screen, matching: find.byType(TabBar)))).index,
            ExerciseDetailTab.howTo.index);
        expect(find.descendant(of: screen, matching: find.byType(ExerciseDemo).hitTestable()), findsOneWidget,
            reason: 'the pack\'s demo it was offered');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('done before: no "First time?"; an exercise with no cues of its own uses its first instruction',
          (tester) async {
        final library = bundledLibrary;
        final crunch = library.exercises.firstWhere((x) => x.id == 'fedb-Ab_Crunch_Machine');
        await pumpSession(tester,
            size: _wide,
            prefs: _beginner,
            librarySeed: library,
            items: [
              _legPress,
              _legPress.copyWith(id: 'item-crunch', exerciseId: crunch.id, orderInRoutine: 1),
            ],
            beforeStart: (app) => _finished(app, 'seed-leg-press', 40, [10, 10, 10]));
        await tester.pumpAndSettle();
        expect(find.text("First time? See how it's done"), findsOneWidget, reason: 'the crunch only');
        expect(find.text(crunch.instructions.first.trim()), findsOneWidget);
      });

      testWidgets('Intermediate and Advanced see no cue unless they turn it on', (tester) async {
        await pumpSession(tester, size: _wide, items: const [_legPress]);
        expect(find.text('Feet flat; lower until your knees bend to about 90°.'), findsNothing);
        await tester.tap(find.byTooltip('Options for Leg Press'));
        await tester.pumpAndSettle();
        expect(find.text('More tips'), findsNothing);
      });

      testWidgets('an Intermediate with form cues turned on sees them', (tester) async {
        await pumpSession(tester, size: _wide, items: const [_legPress], prefs: {'training.flag.formCues': true});
        expect(find.text('Feet flat; lower until your knees bend to about 90°.'), findsOneWidget);
        await tester.tap(find.byTooltip('Options for Leg Press'));
        await tester.pumpAndSettle();
        expect(find.text('More tips'), findsOneWidget);
      });
    });
  });

  group('Intermediate', () {
    testWidgets('the suggestion waits for Use: "Try 105 kg × 5 (+5)", then Use and Undo', (tester) async {
      final s = await pumpSession(tester, size: _wide, items: [_squatLinear], beforeStart: _squatHistory);
      final c = s.controller;
      final e = c.exercises.single;
      expect(find.text('Try 105 kg × 5 (+5)'), findsOneWidget);
      expect(_rows(c, e), [(5, 100.0), (5, 100.0), (5, 100.0)], reason: 'last time, until Use');
      expect(c.draftOf(e).source, PrefillSource.previous);

      await tester.tap(find.text('Use'));
      await tester.pump();
      expect(_rows(c, e), [(5, 105.0), (5, 105.0), (5, 105.0)]);
      expect(find.text('↑ 5 kg · Why?'), findsOneWidget);
      await tester.tap(find.text('Not today'));
      await tester.pump();
      expect(_rows(c, e), [(5, 100.0), (5, 100.0), (5, 100.0)]);
    });

    testWidgets('nothing on their own routine (no rule) until they opt in', (tester) async {
      await pumpSession(tester, size: _wide, beforeStart: _squatHistory);
      expect(find.textContaining('Try '), findsNothing);
      expect(find.text('Use'), findsNothing);
      expect(find.textContaining('Why?'), findsNothing);
      expect(find.text('3 × 5 · 100 kg'), findsOneWidget, reason: 'the target, as before');
    });

    testWidgets('opted in, their own routine moves by reps first (roadmap §4.4: double)', (tester) async {
      final s = await pumpSession(tester,
          size: _wide, prefs: {'training.suggestOwnRoutines': true}, beforeStart: _squatHistory);
      expect(find.text('Try 100 kg × 6 (+1 rep a set)'), findsOneWidget);
      await tester.tap(find.text('Use'));
      await tester.pump();
      final c = s.controller;
      expect(_rows(c, c.exercises.single), [(6, 100.0), (6, 100.0), (6, 100.0)]);
      expect(find.text('+1 rep a set · Why?'), findsOneWidget);
    });

    testWidgets('"Why?": the last two workouts, the rule in words and the cap; Use from there',
        (tester) async {
      final s = await pumpSession(tester, size: _wide, items: [_squatLinear], beforeStart: (app) async {
        await _finished(app, 'seed-back-squat', 95, [5, 5, 5], daysAgo: 6);
        await _squatHistory(app);
        await _finished(app, 'seed-back-squat', 90, [5, 5, 5], daysAgo: 9);
      });
      await tester.tap(find.text('Try 105 kg × 5 (+5)'));
      await tester.pumpAndSettle();
      expect(find.text('Why 105 kg × 5?'), findsOneWidget);
      expect(find.text('Last time 3 × 5 at 100 kg: every rep. Next is 105 kg.'), findsOneWidget);
      expect(find.text('Last 2 workouts'), findsOneWidget);
      expect(find.text('100 kg × 5, 5, 5'), findsOneWidget);
      expect(find.text('95 kg × 5, 5, 5'), findsOneWidget);
      expect(find.text('90 kg × 5, 5, 5'), findsNothing, reason: 'two only');
      expect(find.text('How it moves'), findsOneWidget);
      expect(find.textContaining('the weight goes up 5 kg'), findsOneWidget);
      expect(find.text('Never more than one step (5 kg) at a time.'), findsOneWidget);
      expect(find.text('Not today'), findsOneWidget);

      await tester.tap(find.text('Use 105 kg × 5'));
      await tester.pumpAndSettle();
      final e = s.controller.exercises.single;
      expect(_rows(s.controller, e), [(5, 105.0), (5, 105.0), (5, 105.0)]);
    });

    testWidgets('"Why?" leads to using suggestions automatically, the switch marked; not once it is on (F234)',
        (tester) async {
      await pumpSession(tester, size: _wide, items: [_squatLinear], beforeStart: _squatHistory);
      await tester.tap(find.text('Try 105 kg × 5 (+5)'));
      await tester.pumpAndSettle();
      final link = find.widgetWithText(TextButton, 'Use suggestions automatically');
      expect(tester.getSize(link).height, greaterThanOrEqualTo(48));
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.byType(TrainingSettingsScreen), findsOneWidget, reason: 'over the workout');
      expect(find.widgetWithText(SwitchListTile, 'Use suggestions automatically'), findsOneWidget);
    });

    testWidgets("a Beginner's Why? after Undo has no link: it is on already", (tester) async {
      await pumpSession(tester, size: _wide, prefs: _beginner, beforeStart: _squatHistory);
      await tester.tap(find.text('Not today'));
      await tester.pump();
      await tester.tap(find.text('Try 105 kg × 5 (+5)'));
      await tester.pumpAndSettle();
      expect(find.text('Use 105 kg × 5'), findsOneWidget);
      expect(find.text('Use suggestions automatically'), findsNothing);
    });

    testWidgets('never done: "Pick a weight you could lift for 10–12 reps with about 2 left."', (tester) async {
      await pumpSession(tester, size: _wider, items: const [_legPress]);
      const hint = 'Pick a weight you could lift for 10–12 reps with about 2 left.';
      expect(find.text(hint), findsOneWidget);
      expect(find.text('Use'), findsNothing);
      expect(find.text('Not today'), findsNothing);
      await tester.tap(find.text(hint));
      await tester.pumpAndSettle();
      expect(find.text('Your first time'), findsOneWidget);
      expect(find.text(hint), findsNWidgets(2), reason: 'the card and the sheet');
    });

    testWidgets('on a 360 dp phone the hint keeps its reps and "about 2 left", on two lines; Why? has it all',
        (tester) async {
      await pumpSession(tester, size: const Size(360, 740), items: const [_legPress]);
      expect(find.text('Pick a weight for\n10–12, about 2 left.'), findsOneWidget);
      // The range the routine aims in: under each set's reps (the target
      // line has the hint in its place), and said with them.
      expect(find.text('3 × 10–12 · 40 kg'), findsNothing);
      expect(find.text('10–12'), findsNWidgets(3));
      expect(tester.getSemantics(find.bySemanticsLabel('Set 1 reps')),
          isSemantics(label: 'Set 1 reps', value: '10 reps, range 10 to 12', isButton: true));
      await tester.tap(find.text('Pick a weight for\n10–12, about 2 left.'));
      await tester.pumpAndSettle();
      expect(find.text('Pick a weight you could lift for 10–12 reps with about 2 left.'), findsOneWidget);
    });

    testWidgets('a level changed mid-workout keeps the plans the workout opened with', (tester) async {
      final s = await pumpSession(tester, size: _wide, items: [_squatLinear], beforeStart: _squatHistory);
      await s.app.training.setLevel(ExperienceLevel.beginner);
      await tester.pumpAndSettle();
      expect(find.text('Try 105 kg × 5 (+5)'), findsOneWidget, reason: 'not applied by the switch');
    });
  });

  group('accessibility', () {
    Future<void> check(WidgetTester tester, String what) async {
      for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
        await expectLater(tester, meetsGuideline(g), reason: '$what: ${g.description}');
      }
    }

    testWidgets("a Beginner's card (chip, Undo, cue, First time?) on a 360 dp phone", (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSession(tester,
          size: const Size(360, 740),
          prefs: _beginner,
          librarySeed: bundledLibrary,
          items: [testRoutineItems.single, _legPress.copyWith(orderInRoutine: 1)],
          beforeStart: _squatHistory);
      await tester.pumpAndSettle();
      expect(find.text('Not today'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Form tip: ')), findsWidgets);
      expect(find.text("First time? See how it's done"), findsOneWidget);
      await check(tester, 'Beginner');
      // The ⋮ sheet with "More tips" open.
      await tester.tap(find.byTooltip('Options for Back Squat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More tips'));
      await tester.pumpAndSettle();
      await check(tester, "Beginner's ⋮ sheet");
      semantics.dispose();
    });

    testWidgets("an Intermediate's card (chip, Use) on a 360 dp phone", (tester) async {
      final semantics = tester.ensureSemantics();
      // The effort chips are 44 dp by design, rated from the start now
      // (owner, 12 Oct); effort_picker_test holds them to that.
      await pumpSession(tester,
          size: const Size(360, 740),
          prefs: {'settings.effortScale': 'off'},
          items: [_squatLinear],
          beforeStart: _squatHistory);
      expect(find.text('Use'), findsOneWidget);
      await check(tester, 'Intermediate');
      semantics.dispose();
    });

    testWidgets('the chip reads as one button that opens Why?, and Use says what it uses', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSession(tester, size: _wide, items: [_squatLinear], beforeStart: _squatHistory);
      expect(
          tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Suggested: 105 kg × 5'))),
          isSemantics(
            label: 'Suggested: 105 kg × 5, 5 kg more than last time. '
                'Last time 3 × 5 at 100 kg: every rep. Next is 105 kg.',
            isButton: true,
            hasTapAction: true,
          ));
      expect(find.bySemanticsLabel('Use 105 kg × 5 for Back Squat'), findsOneWidget);
      semantics.dispose();
    });
  });

  group('"Switch exercise" (§4.9)', () {
    testWidgets(
        'after sets the card keeps its logged sets and closes; the new exercise goes below with the sets '
        'left, finds its own weight, and the routine is offered it', (tester) async {
      final s = await pumpSession(tester,
          size: _wider, prefs: _beginner, items: const [_legPress], librarySeed: bundledLibrary);
      final c = s.controller;
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await tester.pump();

      await tester.tap(find.byTooltip('Options for Leg Press'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace exercise'));
      await tester.pumpAndSettle();
      expect(find.text('1 logged set stays on Leg Press. The new exercise goes below it with 2 sets.'),
          findsOneWidget);
      await tester.tap(find.text('Hack Squat'));
      await tester.pumpAndSettle();

      final (lp, hack) = (c.exercises[0], c.exercises[1]);
      expect([lp.exercise.name, hack.exercise.name], ['Leg Press', 'Hack Squat']);
      expect(lp.sets.single.actualWeight, 40, reason: 'the logged set stays where it was logged');
      expect(lp.rowCount, 1, reason: 'nothing left to do on it');
      expect(find.text('Switched to Hack Squat'), findsOneWidget);
      expect(find.text("First time? See how it's done"), findsOneWidget,
          reason: "the hack squat's; the leg press is done, so its cue and banner go");
      expect(_rows(c, hack), [(10, 10.0), (10, 10.0)],
          reason: "the two sets left, the item's reps at a machine's start weight");
      expect(hack.progression?.calibrating, isTrue, reason: 'a first time on it: finding its weight');
      expect(find.text('Pick a weight or pin for 10–12 reps.'), findsOneWidget);

      for (var n = 1; n <= 2; n++) {
        await tester.tap(find.text('Log set $n'));
        await tester.pump();
        s.rest.skip();
        await tester.pump();
      }
      await tester.tap(find.text('Finish').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();

      expect(find.text('100%'), findsOneWidget, reason: "the hack squat's sets count for the leg press's");
      await tester.scrollUntilVisible(find.text('Update Legs?'), 200, scrollable: find.byType(Scrollable).last);
      expect(find.text('1 change · 1 selected · Details'), findsOneWidget, reason: 'ticked: the lifter chose it');
      await tester.tap(find.text('Update Legs?'));
      await tester.pumpAndSettle();
      expect(find.text('Replace Leg Press with Hack Squat: 10 × 10 kg'), findsOneWidget);
      final update = find.text('Update Legs');
      await tester.ensureVisible(update);
      await tester.tap(update);
      await tester.pumpAndSettle();
      final item = s.app.routines.itemsFor('routine-legs').single;
      expect((item.id, item.exerciseId, item.targetSets, item.targetReps, item.targetRepsMax, item.targetWeight),
          ('item-leg-press', 'fedb-Hack_Squat', 3, 10, 12, 10.0));
      expect(item.progression, ProgressionRule.doubleProgression, reason: 'its rule stays');
    });
  });
}
