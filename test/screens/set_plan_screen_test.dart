// p8d on screen: a 5/3/1 day in the workout (each set's share of the
// training max, the "+" set), starting 5/3/1 asks for the training maxes,
// and Settings' opt-in to Apple Health with the workout it saves on Finish.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/program_picker_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/health_exporter.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';
import 'package:workout_tracker/widgets/session/pr_toast.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/routines_tab.dart';

final _wendler = RoutineExercise(
  id: 'item-squat',
  routineId: 'routine-legs',
  exerciseId: 'seed-back-squat',
  targetSets: 3,
  targetReps: 5,
  targetWeight: 0,
  orderInRoutine: 0,
  restSeconds: 180,
  setPlan: SetPlan(const [
    PlannedSet(reps: 5, percent: 65),
    PlannedSet(reps: 5, percent: 75),
    PlannedSet(reps: 5, percent: 85, amrap: true),
  ]),
  trainingMaxKg: 100,
);

void main() {
  // The real fonts, so the target line's width is a phone's.
  setUpAll(loadAppFonts);

  testWidgets('a 5/3/1 day: each set its share of the training max, the last one "5+"', (tester) async {
    final s = await pumpSession(tester, items: [_wendler]);
    final c = s.controller;
    expect(find.text('5 · 5 · 5+ · TM 100 kg'), findsOneWidget, reason: "the card's target line");
    for (final note in ['65%', '75%', '85%']) {
      expect(find.text(note), findsOneWidget, reason: 'under each pending weight');
    }
    expect(find.text('5+'), findsOneWidget, reason: 'the AMRAP set');
    expect(c.draftOf(c.exercises.single).weightKg, 65);

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect((await s.app.sessions.getAllSets()).single.actualWeight, 65);
    expect(find.text('65%'), findsNothing, reason: 'a logged set shows what was done');
    expect(c.draftOf(c.exercises.single).weightKg, 75);
    s.rest.skip();
  });

  testWidgets('on a 360 dp phone the target gives way but the training max stays; at 200% on its own line (F250)',
      (tester) async {
    await pumpSession(tester, items: [_wendler], size: const Size(360, 640));
    expect(find.text('5 · 5 · 5+ · TM 100 kg'), findsNothing, reason: 'the reps are in the rows');
    expect(find.text('TM 100 kg'), findsOneWidget, reason: "what the 85% notes are of, in no row");
    final rest = tester.getRect(find.textContaining('Rest 3:00'));
    final tm = tester.getRect(find.text('TM 100 kg'));
    expect((tm.center.dy - rest.center.dy).abs(), lessThan(4), reason: 'beside the rest, no extra line');
  });

  testWidgets('at 200% the training max takes a line of its own (F250)', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSession(tester, items: [_wendler], size: const Size(360, 640));
    expect(find.text('TM 100 kg'), findsOneWidget);
    final para = tester.renderObject<RenderParagraph>(find.text('TM 100 kg'));
    expect(para.didExceedMaxLines, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a changed weight's note is its real share of the training max, and says what was planned (F251)",
      (tester) async {
    final s = await pumpSession(tester, items: [_wendler]);
    final c = s.controller;
    final set3 = find.bySemanticsLabel('Set 3 weight');
    expect(tester.getSemantics(set3).value, '85 kilograms, 85% of the training max, 100 kg');

    c.updateDraft(c.exercises.single, weight: 90, row: (setNumber: 3, side: null));
    await tester.pump();
    expect(find.text('85%'), findsNothing, reason: 'the plan no longer says what the cell holds');
    expect(find.text('90%'), findsOneWidget);
    expect(tester.getSemantics(set3).value, '90 kilograms, 90% of the training max, 100 kg, planned 85%');

    // A weight off a whole percent rounds to one, never "87.5%".
    c.updateDraft(c.exercises.single, weight: 87.5, row: (setNumber: 3, side: null));
    await tester.pump();
    expect(find.text('88%'), findsOneWidget);

    // Back to the plan: its own note again.
    c.updateDraft(c.exercises.single, weight: 85, row: (setNumber: 3, side: null));
    await tester.pump();
    expect(find.text('85%'), findsOneWidget);
    expect(find.text('65%'), findsOneWidget, reason: 'other rows are untouched');
  });

  // F252: the "+" set against last cycle's, in the toast's overlay and aloud.
  group('the "+" set says what it did', () {
    /// Last cycle's week 1, with [plus] reps on the "+" set.
    Future<void> lastCycle(AppHarness app, int plus) async {
      final date = FakeClock.defaultStart.subtract(const Duration(days: 28));
      await app.sessions.insertSession(WorkoutSession(
          id: 'w1', date: date, durationSeconds: 3600, routineId: _wendler.routineId,
          finishedAt: date.add(const Duration(hours: 1))));
      for (final (n, kg, reps) in [(1, 65.0, 5), (2, 75.0, 5), (3, 85.0, plus)]) {
        await app.sessions.insertSet(SetEntry(
            id: 'w1-$n', sessionId: 'w1', exerciseId: 'seed-back-squat', actualReps: reps, actualWeight: kg,
            setNumber: n, loggedAt: date));
      }
      await app.history.load();
    }

    Future<void> logPlusSet(WidgetTester tester, SessionHarness s, int reps) async {
      for (final n in [1, 2]) {
        await tester.tap(find.text('Log set $n'));
        await tester.pump();
      }
      s.rest.skip();
      await tester.pump();
      tester.takeAnnouncements();
      s.controller.updateDraft(s.controller.exercises.single, reps: reps);
      await tester.pump();
      await tester.tap(find.text('Log set 3'));
      await tester.pump();
    }

    testWidgets('a miss: a lighter toast, no medal, says to keep the training max; its reps read "3/5+"',
        (tester) async {
      final s = await pumpSession(tester, items: [_wendler], beforeStart: (app) => lastCycle(app, 9));
      await logPlusSet(tester, s, 3);
      const miss = 'Short of 5+: keep this training max next cycle';
      expect(find.descendant(of: find.byType(PrToast), matching: find.text(miss)), findsOneWidget);
      expect(find.descendant(of: find.byType(PrToast), matching: find.byIcon(Icons.military_tech_rounded)),
          findsNothing, reason: 'no record');
      expect(tester.takeAnnouncements().map((a) => a.message), contains('Back Squat: $miss'));
      expect(find.text('3/5+'), findsOneWidget, reason: "under the set's reps, in words, not a colour");
      expect(
          find.byWidgetPredicate(
              (w) => w is Semantics && (w.properties.value ?? '').startsWith('3 reps, short of the 5 it asks for')),
          findsOneWidget);
      await tester.pump(PrToast.hold + PrToast.slide * 2);
      s.rest.skip();
    });

    testWidgets('a rep more at the same weight is a record too: the toast says both, as one announcement',
        (tester) async {
      final s = await pumpSession(tester, items: [_wendler], beforeStart: (app) => lastCycle(app, 9));
      await logPlusSet(tester, s, 10);
      const more = '10 reps on the 5+ set, 1 rep more than last time';
      expect(find.descendant(of: find.byType(PrToast), matching: find.text(more)), findsOneWidget);
      expect(find.text('New best e1RM'), findsOneWidget, reason: '85 × 10 beats 85 × 9');
      expect(tester.takeAnnouncements().map((a) => a.message).where((m) => m.startsWith('Personal record')).single,
          endsWith('. $more'));
      expect(find.textContaining('/5+'), findsNothing, reason: 'no mark on a set that made its reps');
      await tester.pump(PrToast.hold + PrToast.slide * 2);
      s.rest.skip();
    });
  });

  // F257: the sets are the rows', so where the whole line doesn't fit beside
  // the rest (a 360 dp phone; Arabic's longer name from 402 dp) the training
  // max keeps its place, which nothing else on the card shows.
  testWidgets("on a 360 dp phone the target line is the training max alone, not nothing", (tester) async {
    await pumpSession(tester, size: const Size(360, 640), items: [_wendler]);
    expect(find.text('5 · 5 · 5+ · TM 100 kg'), findsNothing, reason: 'too long beside "Rest 3:00"');
    expect(find.text('TM 100 kg'), findsOneWidget);
    expect(find.text('Rest 3:00'), findsOneWidget, reason: 'the rest whole');
  });

  testWidgets('the "+" set reads as one on the dock and the lock screen, which offers no Complete set (F248)',
      (tester) async {
    final s = await pumpSession(tester, items: [_wendler]);
    final c = s.controller;
    for (final n in [1, 2]) {
      await tester.tap(find.text('Log set $n'));
      await tester.pump();
    }
    s.rest.skip();
    await tester.pump();
    expect(find.text('5+ reps'), findsOneWidget, reason: "the dock's reps say the set is as many as possible");
    expect(tester.getSemantics(find.bySemanticsLabel('Reps')).value, '5, at least 5, as many as possible');
    expect(c.nextUpLabel(WeightUnit.kg), 'Back Squat · Set 3 · 5+ × 85 kg');
    expect(c.nextUpLoggable, isFalse, reason: 'one tap would log the fewest reps');

    // The workout's set-type sheet says what the "+" asks, and changes nothing.
    await tester.tap(find.bySemanticsLabel('Set 3, normal. Change set type'));
    await tester.pumpAndSettle();
    expect(find.text("At least the set's reps, then as many as you can with good form"), findsOneWidget);
    await tester.tap(find.text('As many as possible'));
    await tester.pumpAndSettle();
    expect(find.text('As many as possible'), findsOneWidget, reason: 'not a switch here');
  });

  testWidgets('the "+" set\'s label keeps its planned reps once the reps done are typed (F248, F252)', (tester) async {
    final s = await pumpSession(tester, items: [_wendler]);
    final c = s.controller;
    for (final n in [1, 2]) {
      await tester.tap(find.text('Log set $n'));
      await tester.pump();
    }
    s.rest.skip();
    await tester.pump();
    c.updateDraft(c.exercises.single, reps: 3);
    await tester.pump();
    expect(find.text('5+ reps'), findsOneWidget, reason: 'what the set asks for, not "3+ reps"');
    expect(tester.getSemantics(find.bySemanticsLabel('Reps')).value, '3, at least 5, as many as possible');
    expect(c.nextUpLabel(WeightUnit.kg), 'Back Squat · Set 3 · 5+ × 85 kg');
    expect(c.rowValues(c.exercises.single, (setNumber: 3, side: null)).reps, 3,
        reason: 'the row keeps what was typed');

    await s.app.settings.setCompactDock(true);
    await tester.pump();
    final folded = find.descendant(of: find.byType(LogSetButton), matching: find.text('85 kg × 5+ · Back Squat'));
    expect(folded, findsOneWidget, reason: 'the folded dock names it so too');
  });

  testWidgets('starting 5/3/1 asks for its training maxes, suggested from history', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    final day = DateTime.now().subtract(const Duration(days: 3));
    await app.sessions.insertSession(WorkoutSession(
        id: 'old', date: day, durationSeconds: 3600, finishedAt: day.add(const Duration(hours: 1))));
    var n = 0;
    for (final (id, kg, reps) in const [
      ('seed-back-squat', 100.0, 5),
      ('seed-bench-press', 80.0, 5),
      ('fedb-Barbell_Deadlift', 140.0, 3),
    ]) {
      await app.sessions.insertSet(SetEntry(
          id: 's${n++}', sessionId: 'old', exerciseId: id, actualReps: reps, actualWeight: kg, setNumber: 1));
    }
    await app.history.load();

    await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
    await tester.pumpAndSettle();
    await createFromRoutines(tester, 'Starter plan');
    await tester.tap(find.text('Show all 10 plans'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('5/3/1'), 200,
        scrollable: find.descendant(of: find.byType(ProgramPickerScreen), matching: find.byType(Scrollable)).first);
    await tester.tap(find.text('5/3/1'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Start plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start plan'));
    await tester.pumpAndSettle();

    expect(find.byType(TrainingMaxSheet), findsOneWidget);
    expect(find.text('From your history'), findsNWidgets(3));
    expect(find.text('105 kg'), findsOneWidget, reason: '90% of the squat\'s 116.7 kg estimate');
    expect(find.text('82.5 kg'), findsOneWidget);
    expect(find.text('137.5 kg'), findsOneWidget);
    final start = find.widgetWithText(PrimaryButton, 'Set every training max');
    expect(tester.widget<PrimaryButton>(start).onPressed, isNull, reason: 'the press has no history');

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '45');
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Start 5/3/1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start 5/3/1'));
    await tester.pumpAndSettle();

    expect(app.routines.activeProgram?.templateId, 'fixed_531');
    final maxes = {
      for (final r in app.routines.routines.where((r) => r.name.startsWith('5/3/1 W1')))
        app.routines.itemsFor(r.id).first.exerciseId: app.routines.itemsFor(r.id).first.trainingMaxKg,
    };
    expect(maxes, {
      'seed-back-squat': 105,
      'seed-bench-press': 82.5,
      'fedb-Barbell_Deadlift': 137.5,
      'seed-overhead-press': 45,
    });
  });

  testWidgets('backing out of the training maxes starts nothing', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary);
    final element = tester.element(find.byType(GlassNavBar));
    final started = startPlan(element, StarterPrograms.fiveThreeOne);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Start plan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start plan'));
    await tester.pumpAndSettle();
    expect(find.byType(TrainingMaxSheet), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(await started, isNull);
    expect(app.routines.activeProgram, isNull);
  });

  group('Apple Health', () {
    testWidgets('Settings shows the switch only where Health is; on asks the system', (tester) async {
      final health = FakeHealthExporter();
      final app = await pumpApp(tester, health: health);
      await openSettings(tester);
      expect(find.text(SettingsGroup.connections.title), findsOneWidget);
      await tester.tap(find.text(SettingsGroup.connections.title));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apple Health'));
      await tester.pumpAndSettle();
      final row = find.text('Save workouts to Apple Health');
      await revealInSettings(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(health.accessRequests, 1);
      expect(app.prefs.getBool(HealthExport.enabledKey), isTrue);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(app.prefs.getBool(HealthExport.enabledKey), isFalse);
    });

    testWidgets('a refusal leaves it off and says where to allow it', (tester) async {
      final app = await pumpApp(tester, health: FakeHealthExporter(grants: false));
      await openSettingsGroup(tester, SettingsGroup.connections);
      await tester.tap(find.text('Apple Health'));
      await tester.pumpAndSettle();
      final row = find.text('Save workouts to Apple Health');
      await revealInSettings(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.textContaining('Allow it in the Health app'), findsOneWidget);
      expect(app.prefs.getBool(HealthExport.enabledKey), isFalse);
    });

    testWidgets('no Health on this phone, or none in this build: no row, and Workout has none', (tester) async {
      await pumpApp(tester, health: FakeHealthExporter(available: false));
      await openSettingsGroup(tester, SettingsGroup.connections);
      expect(find.text('Save workouts to Apple Health'), findsNothing);
      expect(find.text('Apple Health'), findsNothing);
      await leaveSettings(tester);
      await openSettingsGroup(tester, SettingsGroup.workout);
      expect(find.textContaining('Apple Health'), findsNothing);
    });

    testWidgets('Finish saves the workout to Health when the switch is on', (tester) async {
      final health = FakeHealthExporter();
      final s = await pumpSession(tester, health: health, prefs: {HealthExport.enabledKey: true});
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();
      final saved = health.saved.single;
      final session = s.app.history.sessions.single;
      expect((saved.id, saved.title, saved.sets, saved.volumeKg), (session.id, 'Legs', 1, 500.0));
      expect(saved.start, session.date);
    });

    testWidgets('access turned off in the Health app: the switch stays on and says so, until it is back (F274)',
        (tester) async {
      final health = FakeHealthExporter(grants: false);
      await pumpApp(tester, health: health, prefs: {HealthExport.enabledKey: true});
      await openSettingsGroup(tester, SettingsGroup.connections);
      await tester.tap(find.byKey(const ValueKey('connections.health')));
      await tester.pumpAndSettle();
      final warning = find.textContaining('Access is off in the Health app');
      await revealInSettings(tester, warning);
      final row = find.ancestor(of: find.text('Save workouts to Apple Health'), matching: find.byType(SwitchListTile));
      expect(tester.widget<SwitchListTile>(row).value, isTrue, reason: 'on, so saving picks up again');
      health.grants = true;
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(warning, findsNothing);
      final updatedRow = find.ancestor(of: find.text('Save workouts to Apple Health'), matching: find.byType(SwitchListTile));
      expect(tester.widget<SwitchListTile>(updatedRow).value, isTrue);
    });

    testWidgets("a workout that didn't reach Health says so, quietly, on its summary (F274)", (tester) async {
      final health = FakeHealthExporter(grants: false);
      final s = await pumpSession(tester, health: health, prefs: {HealthExport.enabledKey: true});
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();
      expect(find.byType(WorkoutSummaryScreen), findsOneWidget);
      expect(find.textContaining('Not saved to Apple Health yet: access is off'), findsOneWidget);
      expect(s.app.prefs.getStringList(HealthExport.pendingKey), hasLength(1), reason: 'it waits to go');
    });

    testWidgets('on means from now on; earlier workouts go when asked, imported ones left out (F276)', (tester) async {
      final health = FakeHealthExporter();
      final app = await pumpApp(tester, health: health, prefs: {HealthExport.enabledKey: true});
      for (final (id, days, imported) in [('old', 30, false), ('older', 60, false), ('hevy', 90, true)]) {
        final date = DateTime(2026, 9, 1).subtract(Duration(days: days));
        await app.sessions.insertSession(WorkoutSession(
          id: id,
          date: date,
          durationSeconds: 3600,
          name: 'Legs',
          finishedAt: date.add(const Duration(hours: 1)),
          importSource: imported ? 'hevy' : null,
        ));
        await app.sessions.insertSet(SetEntry(
            id: '$id-1', sessionId: id, exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 100, setNumber: 1, loggedAt: date));
      }
      await app.history.load();
      await openSettingsGroup(tester, SettingsGroup.connections);
      await tester.tap(find.text('Apple Health'));
      await tester.pumpAndSettle();
      final offer = find.text('Add your earlier workouts (2)');
      await revealInSettings(tester, offer);
      await tester.tap(offer);
      await tester.pumpAndSettle();
      expect(health.saved.map((w) => (w.id, w.title)), [('older', 'Legs'), ('old', 'Legs')], reason: 'oldest first');
      expect(find.text('Added 2 workouts to Apple Health.'), findsOneWidget);
      expect(find.textContaining('Add your earlier workouts'), findsNothing, reason: 'offered once');
      expect(app.prefs.getBool(HealthExport.backfilledKey), isTrue);
    });

    testWidgets('with the switch off, Finish sends nothing', (tester) async {
      final health = FakeHealthExporter();
      final s = await pumpSession(tester, health: health);
      await tester.tap(find.text('Log set 1'));
      await tester.pump();
      s.rest.skip();
      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish').last);
      await tester.pumpAndSettle();
      expect(health.saved, isEmpty);
    });
  });
}
