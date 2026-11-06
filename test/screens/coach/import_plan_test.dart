// Import a PDF (coach-4 T12): the coach's PDF read by the server into days the
// coach checks here, then opens in the program editor's send mode. Nothing is
// sent from this screen, and a counted import survives the app closing.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/coach_program.dart';
import 'package:workout_tracker/screens/coach/import_plan_screen.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/utils/units.dart';

import 'coach_rig.dart';

SharedExercise _lift(String name, {int sets = 3, int reps = 8, int? repsMax, int rest = 120}) => SharedExercise(
  name: name,
  muscleGroup: 'Legs',
  equipment: 'Barbell',
  sets: sets,
  reps: reps,
  repsMax: repsMax,
  restSeconds: rest,
);

/// What the fake server reads from any PDF: three days, one exercise the
/// library has and one it doesn't.
final _plan = CoachProgramPayload(
  name: 'Strength Block',
  daysPerWeek: 3,
  days: [
    SharedRoutine(name: 'Day A', exercises: [_lift('Back Squat', reps: 5, rest: 180), _lift('Zorblax Sled Shove')]),
    SharedRoutine(name: 'Day B', exercises: [_lift('Back Squat', sets: 4, reps: 6, repsMax: 8)]),
    SharedRoutine(name: 'Day C', exercises: [_lift('Zorblax Sled Shove', sets: 2)]),
  ],
);

PickedDocument _pdf({String name = 'plan.pdf', int size = 0}) {
  final bytes = Uint8List(size < 16 ? 16 : size)..setRange(0, 5, utf8.encode('%PDF-'));
  return PickedDocument(name: name, bytes: bytes);
}

Future<CoachRig> _rig(WidgetTester tester, {Size size = const Size(390, 1000), Map<String, Object> prefs = const {}}) async {
  final r = await CoachRig.open(tester, size: size, prefs: prefs);
  await r.client('mona', name: 'Mona');
  r.api.importAnswer = _plan;
  r.api.importsUsed = 3;
  return r;
}

SendTarget _target(CoachRig r) =>
    SendTarget(linkId: '${r.me}_mona', clientUid: 'mona', clientName: 'Mona', unit: WeightUnit.kg);

Future<void> _openScreen(WidgetTester tester, CoachRig r) async {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => ImportPlanScreen(target: _target(r))));
  await tester.pumpAndSettle();
}

/// Taps [f], scrolled to first: a long review builds its end only near it.
Future<void> _tap(WidgetTester tester, Finder f) async {
  if (f.evaluate().isEmpty) {
    await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).last);
  }
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, CoachRig r, PickedDocument doc) async {
  r.app.picker.next = doc;
  await _tap(tester, find.text(tr('Choose a PDF')));
}

void main() {
  testWidgets('review shows matched and new names', (tester) async {
    final r = await _rig(tester);
    await _openScreen(tester, r);
    expect(find.text('Choose a PDF'), findsOneWidget);

    await _choose(tester, r, _pdf());

    expect(r.api.imports, 1);
    expect(find.text('Strength Block'), findsOneWidget);
    for (final day in ['Day A', 'Day B', 'Day C']) {
      expect(find.text(day), findsOneWidget);
    }
    expect(find.text('Back Squat'), findsNWidgets(2));
    expect(find.text('Zorblax Sled Shove'), findsNWidgets(2));
    expect(find.textContaining('Matched'), findsNWidgets(2));
    expect(find.textContaining('New: added as your own exercise'), findsNWidgets(2));
    // Sets × reps and rest.
    expect(find.textContaining('3 × 5, rest 3:00'), findsOneWidget);
    expect(find.textContaining('4 × 6–8, rest 2:00'), findsOneWidget);
    expect(find.text('4 of 100 imports used this month.'), findsOneWidget);
    // Kept at once: a closed app doesn't lose it.
    expect(r.app.settings.coachSent.pendingImport('${r.me}_mona'), isNotNull);
  });

  testWidgets('Open in the editor makes the days in "For Mona" and opens send mode on them', (tester) async {
    final r = await _rig(tester);
    await _openScreen(tester, r);
    await _choose(tester, r, _pdf());

    await _tap(tester, find.text('Open in the editor'));

    expect(find.text('Send to Mona'), findsOneWidget);
    final editor = tester.widget<ProgramEditorScreen>(find.byType(ProgramEditorScreen));
    expect(editor.sendTo!.clientUid, 'mona');
    expect(find.widgetWithText(AppBar, 'Program for Mona'), findsOneWidget);
    // The editor's name field holds the plan's name.
    expect(find.text('Strength Block'), findsOneWidget);
    expect(find.text('Days (3)'), findsOneWidget);

    final made = [for (final r in r.app.routines.routines) if (r.folder == 'For Mona') r];
    expect(made.map((d) => d.name).toSet(), {'Day A', 'Day B', 'Day C'});
    final ids = editor.draft!.days;
    expect([for (final id in ids) r.app.routines.find(id)!.name], ['Day A', 'Day B', 'Day C']);
    expect(editor.draft!.daysPerWeek, 3);
    // The new exercise is made once, as the coach's own.
    expect([for (final e in r.app.library.all) if (e.isCustom && e.name == 'Zorblax Sled Shove') e], hasLength(1));

    final memory = r.app.settings.coachSent;
    final importing = memory.importing('${r.me}_mona')!;
    expect((importing.name, importing.daysPerWeek), ('Strength Block', 3));
    expect(importing.dayIds, ids);
    expect(memory.pendingImport('${r.me}_mona'), isNull);
  });

  testWidgets('nothing is sent', (tester) async {
    final r = await _rig(tester);
    await _openScreen(tester, r);
    await _choose(tester, r, _pdf());
    await _tap(tester, find.text('Open in the editor'));

    expect(r.api.sent, isEmpty);
    expect(r.api.imports, 1);
  });

  testWidgets('a .txt file says "That file isn\'t a PDF." without a call', (tester) async {
    final r = await _rig(tester);
    await _openScreen(tester, r);

    await _choose(tester, r, PickedDocument(name: 'plan.txt', bytes: Uint8List.fromList(utf8.encode('Squat 3x5'))));
    expect(find.text("That file isn't a PDF."), findsOneWidget);

    // A .pdf name on something else is no better.
    await _choose(tester, r, PickedDocument(name: 'plan.pdf', bytes: Uint8List.fromList(utf8.encode('Squat 3x5'))));
    expect(find.text("That file isn't a PDF."), findsOneWidget);
    expect(r.api.imports, 0);
  });

  testWidgets('a 15 MB file is refused on the phone', (tester) async {
    final r = await _rig(tester);
    await _openScreen(tester, r);

    await _choose(tester, r, _pdf(size: 15 * 1024 * 1024));

    expect(find.text('That PDF is over 14 MB. Try a smaller copy.'), findsOneWidget);
    expect(r.api.imports, 0);
    expect(r.app.settings.coachSent.pendingImport('${r.me}_mona'), isNull);
  });

  testWidgets('importsUsedUp shows its line', (tester) async {
    final r = await _rig(tester);
    r.api.importsUsed = 100;
    final print = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) {};
    await _openScreen(tester, r);

    await _choose(tester, r, _pdf());

    expect(find.text("You've used this month's 100 PDF imports. They come back on the 1st."), findsOneWidget);
    expect(find.text('Open in the editor'), findsNothing);
    expect(r.app.settings.coachSent.pendingImport('${r.me}_mona'), isNull);
    debugPrint = print;
  });

  testWidgets('a pending answer reopens on its review after a rebuild, without a second call', (tester) async {
    final r = await _rig(tester);
    await _openScreen(tester, r);
    await _choose(tester, r, _pdf());
    expect(find.text('Strength Block'), findsOneWidget);

    // The screen goes (the app closed); a new one opens on the same link.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.byType(ImportPlanScreen), findsNothing);
    await _openScreen(tester, r);

    expect(find.text('Strength Block'), findsOneWidget);
    expect(find.text('Open in the editor'), findsOneWidget);
    expect(r.api.imports, 1);
    expect(r.app.picker.picks, 1);
  });

  testWidgets('Arabic at text scale 2.0 on 320×568: Open in the editor reachable', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final r = await _rig(tester, size: const Size(320, 568), prefs: {SettingsController.languageKey: 'arabic'});
    await _openScreen(tester, r);
    expect(L10n.isArabic, isTrue);

    await _choose(tester, r, _pdf());
    await _tap(tester, find.text(tr('Open in the editor')));

    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(find.text(tr('Send to {0}', ['Mona'])), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
