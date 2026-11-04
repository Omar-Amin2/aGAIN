// The program editor in send mode (coach-2 T10): a coach makes a program for
// a client, in the client's unit, and sends it; nothing starts on the coach's
// own phone, and the days made here are filed in "For {client}".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/utils/units.dart';

import 'coach/coach_rig.dart';

/// Brings [f] on screen: the editor's list builds its footer only near it.
Future<void> _reveal(WidgetTester tester, Finder f) async {
  if (f.evaluate().isEmpty) {
    await tester.scrollUntilVisible(f, 200,
        scrollable: find.descendant(of: find.byType(ProgramEditorScreen), matching: find.byType(Scrollable)).first);
  }
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
}

/// Taps [f], brought on screen first if it isn't.
Future<void> _tap(WidgetTester tester, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) await _reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// The coach, signed in, with client Mona (in [unit]) and three routines of
/// their own: Push A, Pull A and Legs, each one exercise at 60 kg.
Future<CoachRig> _rig(
  WidgetTester tester, {
  Size size = const Size(390, 1100),
  Map<String, Object> prefs = const {},
}) async {
  final r = await CoachRig.open(tester, size: size, prefs: prefs);
  await r.client('mona', name: 'Mona');
  final days = [
    ('push', 'Push A', 'seed-bench-press'),
    ('pull', 'Pull A', 'seed-lat-pulldown'),
    ('legs', 'Legs', 'seed-back-squat'),
  ];
  for (final (id, name, exercise) in days.reversed) {
    await r.app.routines.save(Routine(id: id, name: name, createdAt: DateTime(2026)), [
      RoutineExercise(
        id: '$id-1',
        routineId: id,
        exerciseId: exercise,
        targetSets: 3,
        targetReps: 8,
        targetWeight: 60,
        orderInRoutine: 0,
      ),
    ]);
  }
  return r;
}

SendTarget _target(CoachRig r, {WeightUnit unit = WeightUnit.kg}) =>
    SendTarget(linkId: '${r.me}_mona', clientUid: 'mona', clientName: 'Mona', unit: unit);

Future<void> _openEditor(WidgetTester tester, CoachRig r, {WeightUnit unit = WeightUnit.kg}) async {
  openProgramEditor(tester.element(find.byType(Navigator).first), sendTo: _target(r, unit: unit));
  await tester.pumpAndSettle();
}

/// Add routines › ticks [names] › Add.
Future<void> _addDays(WidgetTester tester, List<String> names) async {
  await _tap(tester, find.text(tr('Add routines')));
  for (final n in names) {
    final tile = find.widgetWithText(CheckboxListTile, n);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
  }
  await tester.pumpAndSettle();
  // The sheet scrolls at large text.
  final add = find.text(tr('Add {0}', [plural(names.length, 'day')]));
  await tester.ensureVisible(add);
  await tester.pumpAndSettle();
  await tester.tap(add);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('send mode posts the days in order with weights and days a week', (tester) async {
    final r = await _rig(tester);
    await _openEditor(tester, r);

    expect(find.widgetWithText(AppBar, 'Program for Mona'), findsOneWidget);
    expect(find.text('Or browse starter plans'), findsNothing);
    expect(find.text('Days (0)'), findsOneWidget);
    await _addDays(tester, ['Push A', 'Pull A', 'Legs']);
    await tester.tap(find.widgetWithText(ChoiceChip, '3'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Send to Mona'));

    final sent = r.api.sent.single;
    expect(sent.clientUid, 'mona');
    expect(sent.program.name, 'Program for Mona');
    expect(sent.program.daysPerWeek, 3);
    expect(sent.program.days.map((d) => d.name), ['Push A', 'Pull A', 'Legs']);
    expect(sent.program.days.map((d) => d.exercises.single.weightKg), [60, 60, 60]);
    expect(sent.program.days.map((d) => d.program?.day), [0, 1, 2]);
    expect(find.byType(ProgramEditorScreen), findsNothing);
    expect(find.text('Sent Program for Mona to Mona. It starts when they accept it.'), findsOneWidget);
  });

  testWidgets("a lb client's builder shows lb", (tester) async {
    final r = await _rig(tester);
    expect(r.app.settings.unit, WeightUnit.kg, reason: "the coach's own unit is kg");
    await _openEditor(tester, r, unit: WeightUnit.lb);

    await _tap(tester, find.widgetWithText(OutlinedButton, 'New routine'));
    expect(find.byType(RoutineBuilderScreen), findsOneWidget);
    await _tap(tester, find.text('Add exercises'));
    await tester.tap(find.text('Back Squat'));
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();

    expect(find.text('LB'), findsWidgets);
    expect(find.text('KG'), findsNothing);
  });

  testWidgets('a day made here lands in "For Mona"', (tester) async {
    final r = await _rig(tester);
    await _openEditor(tester, r);

    await _tap(tester, find.widgetWithText(OutlinedButton, 'New routine'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Routine name'), 'Legs B');
    await _tap(tester, find.text('Add exercises'));
    await tester.tap(find.text('Back Squat'));
    await tester.pump();
    await tester.tap(find.text('Add 1 exercise'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Save routine'));

    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(find.text('Days (1)'), findsOneWidget);
    final made = r.app.routines.routines.singleWhere((x) => x.name == 'Legs B');
    expect(made.folder, 'For Mona');
  });

  testWidgets("nothing is enrolled on the coach's phone", (tester) async {
    final r = await _rig(tester);
    final before = r.app.routines.activeProgram;
    await _openEditor(tester, r);
    // Nothing about the coach's own Up next.
    expect(find.text('Up next follows it.'), findsNothing);
    await _addDays(tester, ['Push A', 'Legs']);
    await _tap(tester, find.text('Send to Mona'));

    expect(r.api.sent, hasLength(1));
    expect(r.app.routines.activeProgram, before);
    expect(r.app.routines.programs, isEmpty);
    expect(r.app.routines.find('push')!.programId, isNull);
    expect(r.app.settings.programDraft.draft, isNull, reason: 'no draft is kept in send mode');
  });

  testWidgets("offline Send keeps the editor with \"You're offline. Connect and try again.\"", (tester) async {
    final r = await _rig(tester);
    await _openEditor(tester, r);
    await _addDays(tester, ['Push A']);
    r.api.offline = true;
    await _tap(tester, find.text('Send to Mona'));

    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(find.text("You're offline. Connect and try again."), findsOneWidget);
    expect(r.api.sent, isEmpty);
    expect(r.app.settings.coachSent.lastSent(_target(r).linkId), isNull);
  });

  testWidgets('Save as template calls saveTemplate', (tester) async {
    final r = await _rig(tester);
    await _openEditor(tester, r);
    await _addDays(tester, ['Push A', 'Pull A']);
    await _tap(tester, find.byTooltip('Save as template'));

    expect(r.api.savedTemplates.single.name, 'Program for Mona');
    expect(r.api.savedTemplates.single.days.map((d) => d.name), ['Push A', 'Pull A']);
    expect(r.api.sent, isEmpty);
    expect(find.byType(ProgramEditorScreen), findsOneWidget, reason: 'the editor stays open to send');
    expect(find.text('Saved Program for Mona as a template.'), findsOneWidget);
  });

  testWidgets('reopening opens on the last days sent', (tester) async {
    final r = await _rig(tester);
    await _openEditor(tester, r);
    await tester.enterText(find.widgetWithText(TextField, 'Program name'), 'PPL');
    await _addDays(tester, ['Legs', 'Push A']);
    await tester.tap(find.widgetWithText(ChoiceChip, '2'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Send to Mona'));
    // The snack would cover the bar's button.
    ScaffoldMessenger.of(tester.element(find.byType(Navigator).first)).removeCurrentSnackBar();
    // A day deleted since is left out.
    await r.app.routines.delete('push');

    await _openEditor(tester, r);
    expect(find.text('Days (1)'), findsOneWidget);
    final field = tester.widget<EditableText>(
      find.descendant(of: find.widgetWithText(TextField, 'Program name'), matching: find.byType(EditableText)),
    );
    expect(field.controller.text, 'PPL');
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '2')).selected, isTrue);
    await _tap(tester, find.text('Send to Mona'));
    expect(r.api.sent.last.program.days.map((d) => d.name), ['Legs']);
  });

  testWidgets('a program has at most 28 days', (tester) async {
    final r = await _rig(tester);
    await _openEditor(tester, r);
    for (var i = 0; i < 26; i++) {
      await r.app.routines.save(Routine(id: 'x$i', name: 'Extra $i', createdAt: DateTime(2026)), [
        RoutineExercise(id: 'x$i-1', routineId: 'x$i', exerciseId: 'seed-back-squat', targetSets: 3, targetReps: 5, targetWeight: 100, orderInRoutine: 0),
      ]);
    }
    await tester.pumpAndSettle();
    await _tap(tester, find.text(tr('Add routines')));
    for (final c in find.byType(CheckboxListTile).evaluate().toList()) {
      final tile = find.byWidget(c.widget);
      await tester.ensureVisible(tile);
      await tester.tap(tile);
    }
    await tester.pumpAndSettle();
    await _tap(tester, find.text(tr('Add {0}', [plural(29, 'day')])));

    expect(find.text('Days (28)'), findsOneWidget);
    await _reveal(tester, find.text('A program has at most 28 days.'));
    expect(find.text('A program has at most 28 days.'), findsOneWidget);
    final add = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Add routines'));
    expect(add.onPressed, isNull);
  });

  testWidgets('Arabic at text scale 2.0: Send reachable', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final r = await _rig(tester, size: const Size(320, 568), prefs: {SettingsController.languageKey: 'arabic'});
    await _openEditor(tester, r);
    expect(tester.takeException(), isNull);
    expect(L10n.isArabic, isTrue);
    await _addDays(tester, ['Push A']);

    final send = find.text(tr('Send to {0}', ['Mona']));
    expect(send, findsOneWidget);
    expect(tester.getRect(send).bottom, lessThanOrEqualTo(568));
    await _tap(tester, send);
    expect(r.api.sent, hasLength(1));
  });
}
