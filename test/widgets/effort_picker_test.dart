import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/main_shell.dart';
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

  testWidgets('RPE: ½ makes the next chip half a point higher, and there is no 10½',
      (tester) async {
    final s = await pumpSession(tester);
    await logSet1(tester);
    await tester.tap(find.bySemanticsLabel('Half a point higher'));
    await tester.pump();
    expect(
      tester.getSemantics(find.bySemanticsLabel('Half a point higher')),
      isSemantics(isButton: true, hasToggledState: true, isToggled: true, hasEnabledState: true,
          isEnabled: true, hasTapAction: true),
      reason: 'on, and filled so it shows',
    );
    // The chips say what they rate now, and 10 goes: there is no 10½.
    expect(find.text('6½'), findsOneWidget);
    expect(find.text('9½'), findsOneWidget);
    expect(find.bySemanticsLabel('RPE for set 1: 10'), findsNothing);
    expect(find.bySemanticsLabel('RPE for set 1: 10.5'), findsNothing);
    await tester.tap(find.bySemanticsLabel('RPE for set 1: 8.5'));
    await tester.pump();
    expect((await onlySet(s)).rpe, 8.5);
    expect(find.text('8½'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Half a point higher')),
      isSemantics(isButton: true, hasToggledState: true, isToggled: false, hasEnabledState: true,
          isEnabled: true, hasTapAction: true),
      reason: '½ is spent on one tap',
    );

    // The selected chip clears it.
    await tester.tap(find.bySemanticsLabel('RPE for set 1: 8.5'));
    await tester.pump();
    expect((await onlySet(s)).rpe, isNull);
  });

  testWidgets('RIR is stored as RPE 10 − RIR', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.effortScale': 'rir'});
    expect(find.bySemanticsLabel('Reps in reserve for set 1: 2'), findsOneWidget, reason: 'rated before Log too');
    await logSet1(tester);
    expect(find.text('Reps left? RIR · set 1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Reps in reserve for set 1: 2'));
    await tester.pump();
    expect(((await onlySet(s)).rpe, (await onlySet(s)).effort), (8.0, null));
    await tester.tap(find.bySemanticsLabel('Reps in reserve for set 1: 4 or more'));
    await tester.pump();
    expect((await onlySet(s)).rpe, 6);

    await tester.tap(find.byTooltip('What is RIR?'));
    await tester.pumpAndSettle();
    expect(find.text('4+'), findsWidgets);
    expect(find.textContaining('saved as RPE (10 − RIR)'), findsOneWidget);
  });

  testWidgets('Easy / Good / Hard writes effort, never RPE', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.effortScale': 'simple'});
    await logSet1(tester);
    await tester.tap(find.bySemanticsLabel('Effort for set 1: Hard'));
    await tester.pump();
    expect(((await onlySet(s)).effort, (await onlySet(s)).rpe), (Effort.hard, null));
    await tester.tap(find.bySemanticsLabel('Effort for set 1: Hard'));
    await tester.pump();
    expect((await onlySet(s)).effort, isNull, reason: 'the selected one clears');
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

  testWidgets('the effort row keeps one height from before set 1 on', (tester) async {
    await pumpSession(tester);
    final dock = find.byType(SetDock);
    final before = tester.getSize(dock).height;
    await logSet1(tester);
    expect(tester.getSize(dock).height, before);
  });

  testWidgets('on a 320 dp phone every chip keeps 44 dp and the ⓘ moves up', (tester) async {
    await pumpSession(tester, size: const Size(320, 568));
    for (final r in ['6', '7', '8', '9', '10']) {
      final size = tester.getSize(find.bySemanticsLabel('RPE for set 1: $r'));
      expect(size.width, greaterThanOrEqualTo(44), reason: 'chip $r is $size');
      expect(size.height, greaterThanOrEqualTo(48), reason: 'chip $r is $size');
    }
    final info = find.byTooltip('What is RPE?');
    expect(tester.getSize(info).shortestSide, greaterThanOrEqualTo(48));
    expect(tester.getCenter(info).dy, lessThan(tester.getTopLeft(find.bySemanticsLabel('RPE for set 1: 6')).dy),
        reason: 'beside the label, above the chips');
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
    await tester.tap(find.bySemanticsLabel('Half a point higher'));
    await tester.tap(find.bySemanticsLabel('RPE for set 1: 7'));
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
