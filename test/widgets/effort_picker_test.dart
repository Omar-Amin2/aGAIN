import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/widgets/effort_picker.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

/// P3 item 3: the effort row's scales, and the History edit sheet using the
/// same picker.
void main() {
  setUpAll(loadAppFonts);

  Future<SetEntry> onlySet(SessionHarness s) async => (await s.app.sessions.getAllSets()).single;

  Future<void> logSet1(WidgetTester tester) async {
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
  }

  testWidgets('a swipe down that starts on the slider rates nothing; a held tap still rates', (tester) async {
    final s = await pumpSession(tester);
    await logSet1(tester);
    await tester.pumpAndSettle();
    final eight = tester.getCenter(find.bySemanticsLabel('RPE for set 1: 8'));

    // Resting the finger first, so the slider has seen it come down.
    final swipe = await tester.startGesture(eight);
    await tester.pump(const Duration(milliseconds: 200));
    for (var i = 0; i < 6; i++) {
      await swipe.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await swipe.up();
    await tester.pumpAndSettle();
    expect((await onlySet(s)).rpe, isNull);

    // The panel may have folded under that swipe: open it again.
    if (find.bySemanticsLabel('RPE for set 1: 8').evaluate().isEmpty) {
      await s.app.settings.setCompactDock(false);
      await tester.pumpAndSettle();
    }
    final tap = await tester.startGesture(tester.getCenter(find.bySemanticsLabel('RPE for set 1: 8')));
    await tester.pump(const Duration(milliseconds: 200));
    await tap.up();
    await tester.pumpAndSettle();
    expect((await onlySet(s)).rpe, 8);
  });

  testWidgets('RPE is a slider: a tap or a drag rates on release, in half points; Confirm puts it away',
      (tester) async {
    final s = await pumpSession(tester);
    await logSet1(tester);
    expect(find.text('How hard was set 1? RPE'), findsOneWidget);
    expect(find.text('Confirm'), findsNothing, reason: 'nothing picked yet');
    final question = tester.getRect(find.text('How hard was set 1? RPE'));
    expect(question.bottom, lessThanOrEqualTo(tester.getTopLeft(find.bySemanticsLabel('RPE for set 1: 8')).dy),
        reason: 'the question above the slider');

    await tester.tap(find.bySemanticsLabel('RPE for set 1: 8'));
    await tester.pumpAndSettle();
    expect((await onlySet(s)).rpe, 8);
    expect(find.text('2 reps left'), findsOneWidget, reason: 'what 8 means, on the question line');

    // A drag from 8 to halfway to 9 lands on 8½, and only on release.
    final eight = tester.getCenter(find.bySemanticsLabel('RPE for set 1: 8'));
    final nine = tester.getCenter(find.bySemanticsLabel('RPE for set 1: 9'));
    final gesture = await tester.startGesture(eight);
    await gesture.moveBy(Offset((nine.dx - eight.dx) / 2, 0));
    await tester.pump();
    expect((await onlySet(s)).rpe, 8, reason: 'not while dragging');
    await gesture.up();
    await tester.pumpAndSettle();
    expect((await onlySet(s)).rpe, 8.5);
    expect(find.text('8½'), findsOneWidget);
    expect(find.text('1–2 reps left'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('RPE for set 1: 8.5')),
      isSemantics(isButton: true, isSelected: true, hasSelectedState: true, hasEnabledState: true, isEnabled: true,
          hasTapAction: true),
    );

    // Confirm: the row goes for this set, the rating stays.
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(find.byType(EffortPicker), findsNothing);
    expect((await onlySet(s)).rpe, 8.5);
  });

  testWidgets('RIR is stored as RPE 10 − RIR', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.effortScale': 'rir'});
    expect(find.bySemanticsLabel('Reps in reserve for set 1: 2'), findsNothing, reason: 'asked after Log (workout-ui)');
    await logSet1(tester);
    expect(find.text('Reps left after set 1? RIR'), findsOneWidget);
    // The guide, from the ⓘ at the slider's end before anything is picked.
    await tester.tap(find.byTooltip('What is RIR?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('saved as RPE (10 − RIR)'), findsOneWidget);
    Navigator.of(tester.element(find.textContaining('saved as RPE (10 − RIR)'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Reps in reserve for set 1: 2'));
    await tester.pump();
    expect(((await onlySet(s)).rpe, (await onlySet(s)).effort), (8.0, null));
    await tester.tap(find.bySemanticsLabel('Reps in reserve for set 1: 4 or more'));
    await tester.pump();
    expect((await onlySet(s)).rpe, 6);
    expect(find.text('4 or more'), findsNothing);
    expect(find.text('4+'), findsWidgets);
  });

  testWidgets('Easy / Good / Hard writes effort, never RPE', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.effortScale': 'simple'});
    await logSet1(tester);
    await tester.tap(find.bySemanticsLabel('Effort for set 1: Hard'));
    await tester.pump();
    expect(((await onlySet(s)).effort, (await onlySet(s)).rpe), (Effort.hard, null));
    await tester.tap(find.bySemanticsLabel('Effort for set 1: Good'));
    await tester.pump();
    expect(((await onlySet(s)).effort, (await onlySet(s)).rpe), (Effort.good, null), reason: 'changed by a tap');
  });

  testWidgets('until a scale is picked it follows the level: Beginners rate Easy / Good / Hard',
      (tester) async {
    final s = await pumpSession(tester, prefs: {'training.level': 'beginner'});
    await logSet1(tester);
    expect(find.bySemanticsLabel('Effort for set 1: Good'), findsOneWidget);
    expect(find.bySemanticsLabel('RPE for set 1: 8'), findsNothing);

    // The flags core: a level change reaches the open workout.
    await s.app.training.setLevel(ExperienceLevel.intermediate);
    await tester.pump();
    expect(find.bySemanticsLabel('RPE for set 1: 8'), findsOneWidget);
    expect(s.app.prefs.containsKey('training.effortScale'), isFalse);
    expect(s.app.prefs.containsKey('settings.effortScale'), isFalse);
  });

  testWidgets('with effort off there is no effort row, and logging is unchanged', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.effortScale': 'off'});
    expect(find.text('Rate after logging'), findsNothing);
    expect(find.byTooltip('What is RPE?'), findsNothing);
    await logSet1(tester);
    expect(find.textContaining('Effort'), findsNothing);
    expect(await s.app.sessions.getAllSets(), hasLength(1));
  });

  testWidgets('the effort row comes in above the dock: Log stays where the thumb is', (tester) async {
    await pumpSession(tester);
    final log = find.byType(LogSetButton);
    final before = tester.getRect(log);
    await logSet1(tester);
    expect(find.textContaining(RegExp(r'How hard.*RPE')), findsOneWidget);
    expect(tester.getRect(log), before);
  });

  testWidgets('on a 320 dp phone every number keeps 44 dp, and the ⓘ opens the guide', (tester) async {
    await pumpSession(tester, size: const Size(320, 568));
    await logSet1(tester);
    for (final r in ['6', '7', '8', '9', '10']) {
      final size = tester.getSize(find.bySemanticsLabel('RPE for set 1: $r'));
      expect(size.width, greaterThanOrEqualTo(44), reason: '$r is $size');
      expect(size.height, greaterThanOrEqualTo(44), reason: '$r is $size');
    }
    final info = find.byTooltip('What is RPE?');
    expect(tester.getSize(info).shortestSide, greaterThanOrEqualTo(44));
    expect(tester.getCenter(info).dx, greaterThan(tester.getTopRight(find.bySemanticsLabel('RPE for set 1: 10')).dx),
        reason: 'at the end of the slider');
    await tester.tap(info);
    await tester.pumpAndSettle();
    expect(find.text('RPE: how hard was that set?'), findsOneWidget);
  });

  testWidgets('the History edit sheet rates with the same picker, in the chosen scale',
      (tester) async {
    final date = DateTime(2026, 9, 1, 18);
    final app = await pumpApp(tester, seed: (db) async {});
    await app.sessions.insertSession(WorkoutSession(
        id: 'w', date: date, durationSeconds: 3600, finishedAt: date.add(const Duration(hours: 1))));
    await app.sessions.insertSet(const SetEntry(
        id: 'w-1',
        sessionId: 'w',
        exerciseId: 'seed-back-squat',
        actualReps: 5,
        actualWeight: 100,
        setNumber: 1));
    await app.history.load();
    final session = app.history.sessions.single;

    Future<void> edit() async {
      showSessionDetail(tester.element(find.byType(MainShell)), session).ignore();
      await tester.pumpAndSettle();
      await tester.tap(find.text('100 kg × 5'));
      await tester.pumpAndSettle();
    }

    await edit();
    final seven = tester.getCenter(find.bySemanticsLabel('RPE for set 1: 7'));
    final eight = tester.getCenter(find.bySemanticsLabel('RPE for set 1: 8'));
    await tester.dragFrom(seven, Offset((eight.dx - seven.dx) / 2, 0));
    await tester.pump();
    await tester.tap(find.text('Save set'));
    await tester.pumpAndSettle();
    expect((await app.sessions.getAllSets()).single.rpe, 7.5);
    Navigator.of(tester.element(find.text('Tap a set to correct it, or add one.'))).pop();
    await tester.pumpAndSettle();

    await app.settings.setEffortScale(EffortScale.simple);
    await edit();
    await tester.tap(find.bySemanticsLabel('Effort for set 1: Good'));
    await tester.pump();
    await tester.tap(find.text('Save set'));
    await tester.pumpAndSettle();
    final s = (await app.sessions.getAllSets()).single;
    expect((s.effort, s.rpe), (Effort.good, null), reason: 'the rating replaces the RPE');
  });

  testWidgets('Settings chooses the scale, in one place: Training', (tester) async {
    final app = await pumpApp(tester);
    // Settings › Workout (owner, 13 Oct: Settings in groups).
    await openSettingsGroup(tester, SettingsGroup.workout);
    expect(app.settings.effortScale, EffortScale.rpe, reason: 'RPE until chosen');
    // UX round 2 (one home per action): "Rate each set" is in Training,
    // with its level default, not in Preferences too, where P3 had it and
    // P5 had added Training's beside it. Pre-fill stays in Preferences.
    expect(find.text('Rate each set'), findsNothing);
    await revealInSettings(tester, find.text('Pre-fill sets from'));
    expect(find.text('Pre-fill sets from'), findsOneWidget);
    await revealInSettings(tester, find.byType(TrainingSettingsEntry), delta: -200);
    // The Training entry says it holds it.
    final semantics = tester.ensureSemantics();
    expect(tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Training, '))).hint,
        contains('how you rate each set'));
    semantics.dispose();
    final training = find.text('Training');
    await tester.ensureVisible(training);
    await tester.pumpAndSettle();
    await tester.tap(training);
    await tester.pumpAndSettle();
    expect(find.text('Rate each set'), findsOneWidget);
    expect(find.textContaining('Intermediate default: RPE'), findsOneWidget);
    final rir = find.text('RIR');
    await tester.ensureVisible(rir);
    await tester.pumpAndSettle();
    await tester.tap(rir);
    await tester.pumpAndSettle();
    expect(app.settings.effortScale, EffortScale.rir);
    // P5 keeps the pick with the level (roadmap §4.2).
    expect(app.prefs.getString('training.effortScale'), 'rir');
    expect(app.prefs.containsKey('settings.effortScale'), isFalse);
  });
}
