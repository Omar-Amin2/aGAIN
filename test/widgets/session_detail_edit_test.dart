// History's workout sheet: correcting its sets (H13), as the workout logs
// them.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/session_tile.dart';
import 'package:workout_tracker/widgets/undo_snack.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

final _date = DateTime(2026, 9, 28, 18);

/// A finished workout of [sets] (exercise, set number, kg, reps, side),
/// logged a minute apart in that order.
Future<WorkoutSession> _workout(AppHarness app, List<(String, int, double, int, Side?)> sets) async {
  final session = WorkoutSession(
      id: 'w', date: _date, durationSeconds: 3000, finishedAt: _date.add(const Duration(minutes: 50)));
  await app.sessions.insertSession(session);
  for (final (i, (exercise, n, kg, reps, side)) in sets.indexed) {
    await app.sessions.insertSet(SetEntry(
      id: 'w-$i',
      sessionId: 'w',
      exerciseId: exercise,
      actualReps: reps,
      actualWeight: kg,
      setNumber: n,
      side: side,
      loggedAt: _date.add(Duration(minutes: i)),
    ));
  }
  await app.history.load();
  return app.history.sessions.single;
}

Future<void> _open(WidgetTester tester, WorkoutSession session) async {
  showSessionDetail(tester.element(find.byType(MainShell)), session).ignore();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    await L10n.init();
  });
  tearDown(L10n.reset);

  testWidgets('a set opens with Weight before Reps, as the workout has them; a tap selects a value', (tester) async {
    final app = await pumpApp(tester);
    await _open(tester, await _workout(app, [('seed-bench-press', 1, 100, 5, null)]));
    await tester.tap(find.text('100 kg × 5'));
    await tester.pumpAndSettle();

    final weight = find.widgetWithText(TextFormField, 'Weight (kg)');
    final reps = find.widgetWithText(TextFormField, 'Reps');
    expect(tester.getTopLeft(weight).dx, lessThan(tester.getTopLeft(reps).dx), reason: 'KG | REPS');
    await tester.tap(weight);
    await tester.pump();
    final field = tester.widget<EditableText>(find.descendant(of: weight, matching: find.byType(EditableText)));
    expect(field.controller.selection, const TextSelection(baseOffset: 0, extentOffset: 3),
        reason: 'the first key replaces the old value');
    expect(tester.widget<TextField>(find.descendant(of: weight, matching: find.byType(TextField))).textInputAction,
        TextInputAction.next);

    // Done on the last field saves.
    await tester.enterText(reps, '6');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(app.history.setsFor('w').single.actualReps, 6);
    expect(find.text('100 kg × 6'), findsOneWidget);
  });

  testWidgets('a single-side set says it goes with both sides, before and after', (tester) async {
    final app = await pumpApp(tester);
    await app.library.setDetails('seed-back-squat', isUnilateral: true);
    await _open(tester, await _workout(app, [
      ('seed-back-squat', 1, 20, 10, Side.left),
      ('seed-back-squat', 1, 20, 10, Side.right),
      ('seed-back-squat', 2, 20, 10, Side.left),
      ('seed-back-squat', 2, 20, 10, Side.right),
    ]));
    await tester.tap(find.text('20 kg × 10').at(2));
    await tester.pumpAndSettle();
    expect(find.text('Set 2, left side'), findsOneWidget);
    final delete = find.text('Delete set 2 (both sides)');
    await tester.ensureVisible(delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(app.history.setsFor('w').map((s) => (s.setNumber, s.side)), [(1, Side.left), (1, Side.right)]);
    expect(find.descendant(of: find.byType(UndoBanner), matching: find.text('Set 2 of Back Squat deleted (both sides)')),
        findsOneWidget);
  });

  for (final arabic in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('${arabic ? 'Arabic' : 'English'} at ${scale * 100}%: each set is a 48 dp row, its "Set N" on one line',
          (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final semantics = tester.ensureSemantics();
        final app = await pumpApp(tester,
            size: const Size(360, 640), prefs: {if (arabic) SettingsController.languageKey: 'arabic'});
        await _open(tester, await _workout(app, [for (var n = 1; n <= 10; n++) ('seed-bench-press', n, 100, 5, null)]));
        expect(tester.takeException(), isNull);
        for (final n in [1, 10]) {
          final label = find.text(tr('Set {0}', [n]));
          await tester.ensureVisible(label);
          await tester.pumpAndSettle();
          final paragraph = tester.renderObject<RenderParagraph>(label);
          expect(paragraph.getMaxIntrinsicWidth(double.infinity), lessThanOrEqualTo(paragraph.size.width + 0.01),
              reason: 'Set $n fits its line, not wrapped or cut');
          final row = find.ancestor(of: label, matching: find.byType(InkWell)).first;
          expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
        }
        if (scale == 1.0) {
          for (final g in [androidTapTargetGuideline, iOSTapTargetGuideline, labeledTapTargetGuideline]) {
            await expectLater(tester, meetsGuideline(g));
          }
        }
        semantics.dispose();
      });
    }
  }

  for (final arabic in [false, true]) {
    testWidgets('${arabic ? 'Arabic' : 'English'}: a set swipes away toward the start, with Undo in the sheet; '
        'the only set doesn\'t', (tester) async {
      final app = await pumpApp(tester, prefs: {if (arabic) SettingsController.languageKey: 'arabic'});
      await _open(tester, await _workout(app, [
        ('seed-bench-press', 1, 100, 5, null),
        ('seed-bench-press', 2, 100, 5, null),
        ('seed-bench-press', 3, 100, 4, null),
      ]));
      // Toward the start: left in English, right in Arabic.
      final start = Offset(arabic ? 600 : -600, 0);
      await tester.drag(find.text(tr('Set {0}', [2])), start);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(app.history.setsFor('w').map((s) => (s.id, s.setNumber)), [('w-0', 1), ('w-2', 2)],
          reason: 'the later set renumbered');
      final banner = find.byType(UndoBanner);
      expect(banner, findsOneWidget);
      await tester.tap(find.descendant(of: banner, matching: find.text(tr('Undo'))));
      await tester.pumpAndSettle();
      expect(app.history.setsFor('w').map((s) => (s.id, s.setNumber)), [('w-0', 1), ('w-1', 2), ('w-2', 3)]);
      expect(find.text(tr('Set {0}', [3])), findsOneWidget, reason: 'its row back');

      // Two quick swipes: each from the numbers the one before left.
      await tester.drag(find.text(tr('Set {0}', [1])), start);
      await tester.pump();
      await tester.drag(find.text(tr('Set {0}', [2])), start);
      await tester.pumpAndSettle();
      expect(app.history.setsFor('w').map((s) => (s.id, s.setNumber)), [('w-2', 1)]);

      // The last set would take the workout: it opens to be corrected instead.
      await tester.drag(find.text(tr('Set {0}', [1])), start);
      await tester.pumpAndSettle();
      expect(app.history.setsFor('w'), hasLength(1));
      expect(find.text(tr('Set {0}', [1])), findsOneWidget);
    });
  }

  testWidgets('a set changed and closed without Save is kept, with Undo; one that can\'t be is said so', (tester) async {
    final app = await pumpApp(tester);
    await _open(tester, await _workout(app, [
      ('seed-bench-press', 1, 100, 5, null),
      ('seed-bench-press', 2, 100, 5, null),
    ]));
    await tester.tap(find.text('Set 1'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Weight (kg)'), '102.5');
    // The dimmed area above the sheets, as a tap to hide the keyboard lands.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Save set'), findsNothing, reason: 'the set sheet closed');
    expect(find.text('Tap a set to correct it, or add one.'), findsOneWidget, reason: "the workout's sheet stays");
    expect(app.history.setsFor('w').first.actualWeight, 102.5);
    expect(find.text('102.5 kg × 5'), findsOneWidget);
    final banner = find.byType(UndoBanner);
    expect(find.descendant(of: banner, matching: find.text('Set 1 of Barbell Bench Press changed')), findsOneWidget);
    await tester.tap(find.descendant(of: banner, matching: find.text('Undo')));
    await tester.pumpAndSettle();
    expect(app.history.setsFor('w').first.actualWeight, 100);

    // Opened and closed with nothing changed: nothing written, no banner.
    await tester.tap(find.text('Set 2'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(banner, findsNothing);

    // Reps cleared: not a set, so nothing changes, and the sheet says why.
    await tester.tap(find.text('Set 2'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Reps'), '');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(app.history.setsFor('w').last.actualReps, 5);
    expect(find.text('Set 2 not changed: Whole number'), findsOneWidget);
  });
}
