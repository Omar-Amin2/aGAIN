import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/barbell.dart';
import 'package:workout_tracker/widgets/glass.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session/set_table.dart';
import 'package:workout_tracker/widgets/session/set_type_sheet.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/workout_menu.dart';

/// The set table and dock, Hevy's way (hevy-reference §7.3 H1–H5). Back
/// Squat 3 × 5 at 100 kg unless a test says otherwise.
void main() {
  setUpAll(loadAppFonts);

  /// The dock's values, as a screen reader reads them.
  String dockWeight(WidgetTester tester) =>
      tester.getSemantics(find.bySemanticsLabel('Weight')).getSemanticsData().value;
  String dockReps(WidgetTester tester) =>
      tester.getSemantics(find.bySemanticsLabel('Reps')).getSemanticsData().value;

  /// This workout's sets in the database, as (set, reps, kg).
  Future<List<(int, int, double)>> stored(SessionHarness s) async => [
        for (final e in await s.app.sessions.getAllSets())
          if (e.sessionId == s.controller.session.id) (e.setNumber, e.actualReps, e.actualWeight),
      ];

  /// A finished workout of Back Squat on 2026-09-[day], `(kg, reps, rpe)`.
  Future<void> lastTime(AppHarness app, String id, int day, List<(double, int, double?)> sets,
      {String? routineId = 'routine-legs'}) async {
    final date = DateTime(2026, 9, day, 18);
    await app.sessions.insertSession(WorkoutSession(
      id: id,
      date: date,
      durationSeconds: 3600,
      routineId: routineId,
      finishedAt: date.add(const Duration(hours: 1)),
    ));
    for (var i = 0; i < sets.length; i++) {
      final (kg, reps, rpe) = sets[i];
      await app.sessions.insertSet(SetEntry(
        id: '$id-$i',
        sessionId: id,
        exerciseId: 'seed-back-squat',
        actualReps: reps,
        actualWeight: kg,
        rpe: rpe,
        setNumber: i + 1,
        loggedAt: date.add(Duration(minutes: i)),
      ));
    }
    await app.history.load();
  }

  testWidgets('✓ on row 3 while row 2 is pending logs row 3 only', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump(const Duration(seconds: 5));

    await tester.tap(find.bySemanticsLabel('Mark set 3 done'));
    await tester.pump();
    expect(await stored(s), [(1, 5, 100.0), (3, 5, 100.0)]);
    expect(find.bySemanticsLabel('Set 3 done'), findsOneWidget);
    expect(find.bySemanticsLabel('Mark set 2 done'), findsOneWidget, reason: 'still to do');
    expect(find.text('Log set 2'), findsOneWidget, reason: 'the focus comes back to row 2');
    expect(s.alerts.calls, ['schedule 90s Back Squat', 'schedule 90s Back Squat'],
        reason: 'one tap logs and rests, like Log');
    expect(find.text('2/3'), findsOneWidget);
  });

  testWidgets('the Log button stays in place, set after set', (tester) async {
    final s = await pumpSession(tester, size: const Size(360, 640));
    final log = find.byType(LogSetButton);
    final before = tester.getTopLeft(log);
    for (var n = 1; n <= 3; n++) {
      await tester.tap(find.text('Log set $n'));
      await tester.pump();
      expect(tester.getTopLeft(log), before, reason: 'after set $n, resting');
    }
    s.rest.skip();
    await tester.pump();
    expect(tester.getTopLeft(log), before, reason: 'and once rest is over');
    await tester.tap(find.bySemanticsLabel('Set 1, normal. Change set type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warm-up'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(log), before, reason: 'a type change moves nothing either');
  });

  testWidgets('a tap on a done ✓ takes the set back, keeping its values; Undo logs it again (owner, Dec 2026)',
      (tester) async {
    final s = await pumpSession(tester); // Back Squat 3 × 5 at 100 kg
    final squat = s.controller.exercises.single;
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Set 1 done'));
    await tester.pumpAndSettle();
    expect(await stored(s), isEmpty, reason: 'not done any more');
    expect(squat.rowCount, 3, reason: 'the set stays in the table');
    expect(find.text('Log set 1'), findsOneWidget);
    expect(find.text('Set 1 not done'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(await stored(s), [(1, 5, 100.0)]);
    s.rest.skip();
  });

  testWidgets('tapping a ghost row makes it current and loads its values into the dock',
      (tester) async {
    final s = await pumpSession(tester, beforeStart: (app) async {
      await lastTime(app, 'last', 1, [(100, 5, null), (102.5, 5, null), (105, 3, null)]);
    });
    expect((dockWeight(tester), dockReps(tester)), ('100 kilograms', '5'));

    await tester.tap(find.bySemanticsLabel('Set 3 weight'));
    await tester.pump();
    expect(find.text('Log set 3'), findsOneWidget);
    expect((dockWeight(tester), dockReps(tester)), ('105 kilograms', '3'));
    expect(
      tester.getSemantics(find.bySemanticsLabel('Set 3 weight')).hintOverrides?.onTapHint,
      'type a number',
      reason: 'the current row: a second tap types',
    );

    // A step on the dock changes row 3 only, and Log logs it.
    await tester.tap(find.bySemanticsLabel('Increase Weight (kg)'));
    await tester.pump();
    await tester.tap(find.text('Log set 3'));
    await tester.pump();
    expect(await stored(s), [(3, 3, 107.5)]);
    expect(find.text('Log set 1'), findsOneWidget, reason: 'then back to the first row to do');
  });

  testWidgets('swiping a set deletes it, with Undo; screen readers get a Delete action',
      (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    final ids = [for (final e in await s.app.sessions.getAllSets()) e.id];

    await tester.drag(find.bySemanticsLabel('Set 1 done'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('Set 1 deleted'), findsOneWidget);
    expect([for (final e in await s.app.sessions.getAllSets()) (e.id, e.setNumber)], [(ids[1], 1)]);
    expect(find.text('1/3'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect([for (final e in await s.app.sessions.getAllSets()) (e.id, e.setNumber)],
        [(ids[0], 1), (ids[1], 2)]);
    expect(find.text('2/3'), findsOneWidget);

    final delete = CustomSemanticsAction(label: 'Delete set 2');
    final id = CustomSemanticsAction.getIdentifier(delete);
    final node = find.semantics.byPredicate(
        (n) => n.getSemanticsData().customSemanticsActionIds?.contains(id) ?? false);
    tester.semantics.performAction(node, SemanticsAction.customAction, args: id);
    await tester.pumpAndSettle();
    expect([for (final e in await s.app.sessions.getAllSets()) e.id], [ids[0]]);
    expect(find.text('Set 2 deleted'), findsOneWidget);
  });

  testWidgets("in Arabic the Delete action is Arabic and names the set, not its side; the swipe's icon keeps "
      'its 16 dp from the edge it is on', (tester) async {
    await L10n.init();
    addTearDown(L10n.reset);
    final s = await pumpSession(tester, prefs: {SettingsController.languageKey: 'arabic'});
    await s.app.library.setDetails('seed-back-squat', isUnilateral: true, weakerSide: Side.right);
    await tester.pump();

    // The swipe removes both sides (one Dismissible a set), so the action
    // names the set alone: '{0}, {1} side' is joined with the Arabic comma.
    final delete = CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: 'حذف المجموعة 2'));
    expect(
        find.semantics.byPredicate((n) => n.getSemanticsData().customSemanticsActionIds?.contains(delete) ?? false),
        findsOneWidget);

    // Right to left, a set is swiped left to right: the strip shows on the
    // left, its icon 16 dp in from that edge.
    final row = find.byType(Dismissible).first;
    final gesture = await tester.startGesture(tester.getCenter(row));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump();
    }
    final icon = tester.getRect(find.descendant(of: row, matching: find.byIcon(Icons.delete_outline_rounded)));
    expect(icon.left - tester.getRect(row).left, 16);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('the SET cell opens the set-type sheet, for pending and logged rows', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.bySemanticsLabel('Set 3, normal. Change set type'));
    await tester.pumpAndSettle();
    expect(find.text('Set type'), findsOneWidget);
    for (final row in ['Warm-up', 'Normal', 'Failure', 'Drop set', 'Remove set']) {
      expect(find.text(row), findsOneWidget, reason: row);
    }
    // The (?) explains a type in place.
    await tester.tap(find.byTooltip('About Failure'));
    await tester.pump();
    expect(find.textContaining('taken to failure'), findsOneWidget);
    await tester.tap(find.text('Drop set'));
    await tester.pumpAndSettle();
    expect(find.text('D'), findsOneWidget);
    expect(find.bySemanticsLabel('Drop set. Change set type'), findsOneWidget);

    // A logged set changes in place: as a warm-up it counts for nothing.
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.text('1/3'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Set 1, normal. Change set type'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.bySemanticsLabel('Normal')),
      isSemantics(isInMutuallyExclusiveGroup: true, isChecked: true, hasCheckedState: true,
          isButton: true, hasTapAction: true),
      reason: 'the rows are radios',
    );
    await tester.tap(find.text('Warm-up'));
    await tester.pumpAndSettle();
    expect(find.text('0/3'), findsOneWidget);
    expect(find.textContaining('0 sets, 0 kg'), findsOneWidget);
    expect((await s.app.sessions.getAllSets()).single.setType, SetType.warmup);
    expect(find.bySemanticsLabel('Warm-up 1. Change set type'), findsOneWidget);
    expect(find.bySemanticsLabel('Set 1, normal. Change set type'), findsOneWidget,
        reason: 'the next row is now set 1');

    // Remove set, the sheet's other way to delete.
    await tester.tap(find.bySemanticsLabel('Set 1, normal. Change set type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove set'));
    await tester.pumpAndSettle();
    expect(find.text('Set 1 removed'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Set \d.*Change set type')), findsNothing,
        reason: 'warm-up, then the drop set');
  });

  testWidgets('beginners get warm-up and normal only', (tester) async {
    await pumpApp(tester);
    showSetTypeSheet(tester.element(find.byType(Scaffold).first),
            current: SetType.normal, setName: 'set 1', full: false)
        .ignore();
    await tester.pumpAndSettle();
    expect(find.text('Warm-up'), findsOneWidget);
    expect(find.text('Normal'), findsOneWidget);
    expect(find.text('Remove set'), findsOneWidget);
    expect(find.text('Failure'), findsNothing);
    expect(find.text('Drop set'), findsNothing);
  });

  testWidgets('W, D and F show in plate colours; numbers count normal sets only', (tester) async {
    final s = await pumpSession(tester, items: [testRoutineItems.single.copyWith(warmupSets: 1)]);
    final squat = s.controller.exercises.single;
    await s.controller.setSetType(squat, 4, SetType.failure);
    s.controller.addSet(squat);
    await s.controller.setSetType(squat, 5, SetType.drop);
    await tester.pump();

    final p = tester.element(find.byType(SessionExerciseCard)).palette;
    Color? colour(String label) => tester.widget<Text>(find.text(label)).style?.color;
    expect([for (var n = 1; n <= 5; n++) squat.labelFor(n)], ['W', '1', '2', 'F', 'D']);
    expect(colour('W'), p.warmupText);
    expect(colour('D'), p.dropText);
    expect(colour('F'), p.dangerText);
    expect(find.text('3'), findsNothing, reason: 'the failure set takes no number');
  });

  testWidgets("in P2's Chalk light mode the card is solid and every letter and the medal read",
      (tester) async {
    final s = await pumpSession(tester,
        prefs: {SettingsController.themeModeKey: 'light'},
        items: [testRoutineItems.single.copyWith(warmupSets: 1)]);
    final squat = s.controller.exercises.single;
    await s.controller.setSetType(squat, 4, SetType.failure);
    s.controller.addSet(squat);
    await s.controller.setSetType(squat, 5, SetType.drop);
    await tester.pump();

    final p = tester.element(find.byType(SessionExerciseCard)).palette;
    expect(p.brightness, Brightness.light);
    // P2's deferred item: the session card is a solid GlassPanel, no blur.
    final card = tester.widget<GlassPanel>(
        find.ancestor(of: find.byType(SetTable), matching: find.byType(GlassPanel)).first);
    expect(card.blur, isFalse);
    expect(find.ancestor(of: find.byType(SetTable), matching: find.byType(BackdropFilter)), findsNothing);

    Color? colour(String label) => tester.widget<Text>(find.text(label)).style?.color;
    expect(colour('W'), p.warmupText);
    expect(colour('D'), p.dropText);
    expect(colour('F'), p.dangerText);
    final d = colour('D')!;
    final f = colour('F')!;

    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    squat.prEntryIds.add(squat.sets.single.id);
    // A change to the card rebuilds it (P4's `setRest` with the same value
    // changes nothing, so it no longer does).
    s.controller.updateDraft(squat, reps: 6);
    await tester.pump();
    final medal = tester.widget<Icon>(find.byIcon(Icons.military_tech_rounded));
    expect(medal.color, p.recordText);
    final rows = [
      SetTable.rowColor(p, logged: true, striped: false),
      SetTable.rowColor(p, logged: false, striped: true),
      SetTable.rowColor(p, logged: false, striped: false),
    ];
    for (final (name, c) in [('D', d), ('F', f), ('medal', medal.color!)]) {
      for (final row in rows) {
        expect(contrast(c, row), greaterThanOrEqualTo(name == 'medal' ? 3 : 4.5), reason: name);
      }
    }
    expect(contrast(p.warmupText, rows.first), greaterThanOrEqualTo(4.5),
        reason: 'W on a done chalk row; the plate yellow is 1.3:1 there');
  });

  testWidgets('weights and reps read at full contrast on every row; only PREVIOUS is grey (owner, 12 Oct)',
      (tester) async {
    await pumpSession(tester, beforeStart: (app) async {
      await lastTime(app, 'last', 1, [(90, 5, null), (90, 5, null), (90, 5, null)]);
    });
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final p = tester.element(find.byType(SessionExerciseCard)).palette;
    Iterable<TextStyle> styles(String text) => tester
        .widgetList<Text>(find.descendant(of: find.byType(SetTable), matching: find.text(text)))
        .map((t) => t.style!);

    // Set 1 logged, set 2 current, set 3 still to do (each pre-filled from
    // last time): one look for all.
    expect(styles('90'), hasLength(3));
    expect(styles('5'), hasLength(3));
    for (final style in [...styles('90'), ...styles('5')]) {
      expect(style.color, p.textPrimary);
      expect(style.fontFamily, AppType.display, reason: "the dock's numerals");
      expect(style.fontSize, SetTable.valueSize);
    }
    final previous = styles('90 × 5').first;
    expect(previous.color, p.textSecondary);
    expect(previous.fontSize, lessThan(SetTable.valueSize));
    for (final logged in [true, false]) {
      for (final striped in [true, false]) {
        expect(contrast(p.textPrimary, SetTable.rowColor(p, logged: logged, striped: striped)),
            greaterThanOrEqualTo(7));
      }
    }
  });

  testWidgets('PREVIOUS shows last time, a tap copies it, a long press shows the best',
      (tester) async {
    final s = await pumpSession(tester, beforeStart: (app) async {
      // The best, in a freeform workout before the routine's last one.
      await lastTime(app, 'best', 1, [(70, 8, null)], routineId: null);
      await lastTime(app, 'last', 5, [(62.5, 8, 8), (60, 8, null)]);
    });
    final p = tester.element(find.byType(SessionExerciseCard)).palette;
    expect(find.text('62.5 × 8 @8'), findsOneWidget);
    expect(find.text('60 × 8'), findsOneWidget);
    expect(find.text('–'), findsOneWidget, reason: 'no set 3 last time');
    expect(tester.widget<Text>(find.text('62.5 × 8 @8')).style?.color, p.textSecondary);

    // 2.5 kg up on set 1 carries to set 2; copying last time takes it back.
    await tester.tap(find.bySemanticsLabel('Increase Weight (kg)'));
    await tester.pump();
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(dockWeight(tester), '62.5 kilograms');
    await tester.tap(find.text('60 × 8'));
    await tester.pump();
    expect((dockWeight(tester), dockReps(tester)), ('60 kilograms', '8'));
    expect(find.text('Log set 2'), findsOneWidget);

    await tester.longPress(find.text('62.5 × 8 @8'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Best: 70 × 8 (Sep 1)'), findsOneWidget);
    s.rest.skip();
  });

  testWidgets('the plates read on one line and draw on a tap; the choice is remembered',
      (tester) async {
    final s = await pumpSession(tester);
    expect(find.text('Plates: 20 + 2×25 + 2×15'), findsOneWidget);
    expect(find.byType(BarbellLoadout), findsNothing);

    await tester.tap(find.text('Plates: 20 + 2×25 + 2×15'));
    await tester.pump();
    expect(find.byType(BarbellLoadout), findsOneWidget);
    expect(SettingsController(await SharedPreferences.getInstance()).platesExpanded, isTrue);

    // They follow the current row.
    await tester.tap(find.bySemanticsLabel('Increase Weight (kg)'));
    await tester.pump();
    expect(find.text('Plates: 20 + 2×25 + 2×15 + 2×1.25'), findsOneWidget);
    expect(s.app.settings.platesExpanded, isTrue);
  });

  testWidgets("the bar is drawn in the exercise's own unit, as the plates line reads (F35)", (tester) async {
    final s = await pumpSession(tester); // a kg app
    await s.app.library.setUnitOverride('seed-back-squat', WeightUnit.lb);
    await s.app.settings.setPlatesExpanded(true);
    await tester.pumpAndSettle();
    expect(find.byType(BarbellLoadout), findsOneWidget);
    expect(find.textContaining('lb a side on a 45 lb bar'), findsOneWidget, reason: 'lb plates on a 45 lb bar');
  });

  testWidgets('Undo in the dock takes back the last set and its rest; Log stays put',
      (tester) async {
    final s = await pumpSession(tester);
    final log = find.byType(LogSetButton);
    final at = tester.getRect(log);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Undo')),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
      reason: 'there from the start, disabled',
    );

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    expect(s.rest.isRunning, isTrue);
    expect(find.bySemanticsLabel('Undo set 2'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Undo set 2'));
    await tester.pump();
    expect(await stored(s), [(1, 5, 100.0)]);
    expect(find.bySemanticsLabel('Mark set 2 done'), findsOneWidget);
    expect(find.text('Log set 2'), findsOneWidget);
    expect(s.rest.isRunning, isFalse, reason: "its log's rest goes with it");
    expect(s.alerts.calls.last, 'cancel');
    expect(find.text('1/3'), findsOneWidget);
    expect(find.textContaining(RegExp(r'How hard.*RPE')), findsNothing,
        reason: 'the set is to do again: the effort row waits for its log (workout-ui)');
    expect(tester.getRect(log), at);

    // One undo per log: a second tap takes back nothing.
    expect(
      tester.getSemantics(find.bySemanticsLabel('Undo')),
      isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
    );
    await tester.tap(find.byType(UndoLogButton));
    await tester.pump();
    expect(await stored(s), [(1, 5, 100.0)], reason: 'set 1 stays');
    expect(tester.getRect(log), at);
  });

  testWidgets('Undo is for the set just logged: off after 10 s, or once the lifter picks another row',
      (tester) async {
    final s = await pumpSession(tester, items: [testRoutineItems.single.copyWith(targetSets: 4)]);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(find.bySemanticsLabel('Undo set 1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    expect(find.bySemanticsLabel('Undo set 1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.bySemanticsLabel('Undo set 1'), findsNothing, reason: 'the window has closed');
    expect(find.text('How hard was set 1? RPE'), findsOneWidget,
        reason: 'past the Undo window the effort row stays on the set just done while its rest runs (F25)');

    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    expect(find.bySemanticsLabel('Undo set 2'), findsOneWidget);
    // A tap on a pending row: the lifter has moved on.
    await tester.tap(find.bySemanticsLabel('Set 4 reps'));
    await tester.pump();
    expect(find.bySemanticsLabel('Undo set 2'), findsNothing);
    await tester.tap(find.byType(UndoLogButton));
    await tester.pump();
    expect(await stored(s), [(1, 5, 100.0), (2, 5, 100.0)]);
    s.rest.skip();
  });

  testWidgets('Undo leaves a rest started by hand alone', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    s.rest.skip();
    await tester.pump();
    await tapWorkoutMenu(tester, 'Start rest');
    await tester.pump();
    expect(s.rest.isRunning, isTrue);
    await tester.tap(find.bySemanticsLabel('Undo set 1'));
    await tester.pump();
    expect(await stored(s), isEmpty);
    expect(s.rest.isRunning, isTrue);
    s.rest.skip();
  });

  testWidgets('a logged set shows its rating under its reps', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('RPE for set 1: 8'));
    await tester.pump();
    expect(find.text('@8'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('Set 1 reps')).getSemanticsData().value,
        '5 reps, RPE 8');

    await s.app.settings.setEffortScale(EffortScale.simple);
    await tester.tap(find.text('Log set 2'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Effort for set 2: Hard'));
    await tester.pump();
    expect(find.text('Hard'), findsNWidgets(3), reason: 'on the slider and its thumb, and under set 2');
    expect(find.text('@8'), findsOneWidget, reason: 'set 1 keeps its RPE');
    s.rest.skip();
  });

  testWidgets('with the RIR scale, ratings read in reps in reserve, here and in PREVIOUS', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.effortScale': 'rir'}, beforeStart: (app) async {
      await lastTime(app, 'last', 5, [(62.5, 8, 8), (60, 8, 5)]);
    });
    expect(find.text('62.5 × 8 · 2 RIR'), findsOneWidget, reason: 'stored as RPE 8');
    expect(find.text('60 × 8 · 4+ RIR'), findsOneWidget);
    expect(find.text('62.5 × 8 @8'), findsNothing);

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Reps in reserve for set 1: 2'));
    await tester.pump();
    expect(s.controller.exercises.single.sets.single.rpe, 8);
    expect(find.text('2 RIR'), findsOneWidget, reason: 'under the reps, as picked');
    expect(find.text('@8'), findsNothing);
    expect(tester.getSemantics(find.bySemanticsLabel('Set 1 reps')).getSemanticsData().value,
        '8 reps, 2 reps in reserve');
    s.rest.skip();
  });

  for (final width in [320.0, 390.0]) {
    testWidgets('the plates never cut off: beside Add set, or under it when they need more ($width dp)',
        (tester) async {
      await pumpSession(tester,
          size: Size(width, 800),
          items: [testRoutineItems.single.copyWith(targetWeight: 117.5)]);
      const summary = 'Plates: 20 + 2×25 + 2×20 + 2×2.5 + 2×1.25';
      final plates = find.text(summary);
      expect(tester.renderObject<RenderParagraph>(plates).didExceedMaxLines, isFalse);
      final addSet = tester.getRect(find.text('Add set'));
      final text = tester.getRect(plates);
      if (width == 320) {
        expect(text.top, greaterThan(addSet.bottom), reason: 'a line of its own');
      } else {
        expect(text.left, greaterThan(addSet.right), reason: 'beside Add set');
      }
    });
  }

  testWidgets('on a 320 dp phone KG and REPS narrow, so PREVIOUS keeps one line', (tester) async {
    await pumpSession(tester, size: const Size(320, 640), beforeStart: (app) async {
      await lastTime(app, 'last', 1, [(117.5, 5, null)]);
    });
    final previous = find.text('117.5 × 5');
    expect(tester.getSize(previous).height, lessThan(24), reason: 'one line');
    for (final cell in ['Set 1 weight', 'Set 1 reps', 'Mark set 1 done']) {
      final size = tester.getSize(find.bySemanticsLabel(cell));
      expect(size.shortestSide, greaterThanOrEqualTo(48), reason: '$cell is $size');
    }
  });

  testWidgets('a personal record shows a medal in its SET cell', (tester) async {
    final s = await pumpSession(tester);
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final squat = s.controller.exercises.single;
    // What P3's PR check will do: mark the entry, then change the card.
    squat.prEntryIds.add(squat.sets.single.id);
    s.controller.updateDraft(squat, reps: 6);
    await tester.pump();
    expect(find.byIcon(Icons.military_tech_rounded), findsOneWidget);
    expect(find.bySemanticsLabel('Set 1, personal record. Show records'), findsOneWidget,
        reason: 'the medal opens what it broke, the set type from there (F261)');
  });

  testWidgets('a log rebuilds its own card only', (tester) async {
    await pumpSession(tester, items: [
      ...testRoutineItems,
      const RoutineExercise(
        id: 'item-curl',
        routineId: 'routine-legs',
        exerciseId: 'seed-bicep-curl',
        targetSets: 3,
        targetReps: 10,
        targetWeight: 12,
        orderInRoutine: 1,
      ),
    ]);
    Finder card(String id) => find.byWidgetPredicate(
        (w) => w is SessionExerciseCard && w.item.exercise.id == id);
    final squat = tester.widget(card('seed-back-squat'));
    final curl = tester.widget(card('seed-bicep-curl'));

    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    expect(identical(tester.widget(card('seed-bicep-curl')), curl), isTrue,
        reason: 'its revision did not change');
    expect(identical(tester.widget(card('seed-back-squat')), squat), isFalse);
  });
}
