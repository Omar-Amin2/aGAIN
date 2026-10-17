// A workout in Arabic (P8 l10n): what a screen reader hears is Arabic too
// (F219), the swipe tip points the way the mirrored swipe goes (F202), and a
// single-side set's lines read يسار / يمين, the current one's bar by its SET
// cell (F244).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/tips.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session/set_table.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';

void main() {
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  const arabic = {SettingsController.languageKey: 'arabic'};

  RoutineExercise item(String id, int order, {int reps = 0, double kg = 0, int? seconds, double? metres}) =>
      RoutineExercise(
          id: 'item-$id', routineId: 'routine-legs', exerciseId: id, targetSets: 3, targetReps: reps,
          targetWeight: kg, orderInRoutine: order, restSeconds: 90,
          targetDurationSeconds: seconds, targetDistanceM: metres);

  testWidgets('the swipe tip says right, and only a swipe to the right deletes a set (F202)', (tester) async {
    final s = await pumpSession(tester, prefs: {...arabic, Tips.enabledKey: true});
    expect(L10n.isArabic, isTrue);
    expect(find.text('اسحب المجموعة لليمين لحذفها.'), findsOneWidget);
    expect(find.byIcon(Icons.swipe_right_rounded), findsOneWidget);

    final squat = s.controller.exercises.single;
    final set3 = find.bySemanticsLabel(tr('{0} weight', [tr('set {0}', [3])]));
    await tester.drag(set3, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(squat.rowCount, 3, reason: 'toward the end does nothing in Arabic');
    await tester.drag(set3, const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(squat.rowCount, 2);
    expect(find.text('تمت إزالة المجموعة 3'), findsOneWidget);
    await tester.tap(find.text(tr('Undo')));
    await tester.pumpAndSettle();
    expect(squat.rowCount, 3);
  });

  testWidgets("a single-side set's lines read يسار and يمين, the current one's bar by SET (F244)", (tester) async {
    await pumpSession(tester,
        prefs: arabic, librarySeed: bundledLibrary, items: [item('fedb-One-Arm_Dumbbell_Row', 0, reps: 10, kg: 20)]);
    final table = find.byType(SetTable);
    expect(find.descendant(of: table, matching: find.text('يسار')), findsNWidgets(3));
    expect(find.descendant(of: table, matching: find.text('يمين')), findsNWidgets(3));
    expect(find.textContaining('الجانب الأيسر'), findsWidgets, reason: "the dock's Log names the side in full");

    // The accent bar sits at the row's start: the right in Arabic.
    final p = tester.element(table).palette;
    final bar = find.descendant(
        of: table, matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == p.selectionEdge));
    final row = tester.getRect(find.descendant(of: table, matching: find.byType(Stack)).first);
    expect(tester.getRect(bar.first).right, closeTo(row.right, 0.5));
  });

  // F257: 5/3/1's "5+" stays "5+", not "+5", and its training max is
  // named in Arabic. On a tablet, so the whole target line fits with the
  // test's square glyphs (set_plan_screen_test has a phone's line).
  testWidgets('a 5/3/1 day: "5+" reads left to right, set by set, and "TM" is الحد التدريبي', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpSession(tester, size: const Size(800, 1280), prefs: arabic, items: [
      item('seed-back-squat', 0, reps: 5).copyWith(
        restSeconds: 180,
        setPlan: () => SetPlan(const [
          PlannedSet(reps: 5, percent: 65),
          PlannedSet(reps: 5, percent: 75),
          PlannedSet(reps: 5, percent: 85, amrap: true),
        ]),
        trainingMaxKg: () => 100,
      ),
    ]);
    final line = find.textContaining('الحد التدريبي');
    expect(line, findsOneWidget, reason: "the card's target line");
    expect(tester.widget<Text>(line).data, startsWith('5 · 5 · \u20665+\u2069 · '),
        reason: 'the "+" set kept left to right, the sets in their order');
    final caption = tester.widget<Text>(find.text('5+'));
    expect(caption.textDirection, TextDirection.ltr, reason: "set 3's reps caption");
    expect(englishOnScreen(tester, alsoKept: {'Back', 'Squat'}), isEmpty, reason: 'no "TM"');
    expect(
        find.byWidgetPredicate(
            (w) => w is Semantics && (w.properties.value ?? '').endsWith(tr(', as many as possible'))),
        findsOneWidget,
        reason: 'the "+" set is heard as one, from its flag, not its text');
    semantics.dispose();
  });

  testWidgets('a screen reader hears no English in an Arabic workout (F219)', (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpSession(tester, prefs: arabic, librarySeed: bundledLibrary, items: [
      item('seed-back-squat', 0, reps: 5, kg: 100),
      item('fedb-One-Arm_Dumbbell_Row', 1, reps: 10, kg: 20),
      item('fedb-Plank', 2, seconds: 45),
      item('fedb-Running_Treadmill', 3, seconds: 1500, metres: 5000),
    ]);
    final report = <String, List<String>>{};
    void look(String when) {
      // The library's English names stay as they are.
      final english = englishInSemantics(tester, alsoKept: {
        for (final e in s.controller.exercises)
          for (final name in [e.exercise.name, e.exercise.displayName]) ...name.split(RegExp('[^A-Za-z]+')),
      });
      if (english.isNotEmpty) report[when] = english;
    }

    look('the workout');
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    look('a set logged, resting');
    for (final e in s.controller.exercises.skip(1)) {
      s.controller.focusRow(e, (setNumber: 1, side: s.controller.currentRowOf(e).side));
      await tester.pump();
      look(e.exercise.name);
    }
    s.rest.skip();
    await tester.pump();
    expect(report, isEmpty);
    semantics.dispose();
  });
}
