// F69: the program editor's unsaved work survives the system ending the app
// in the background, as the builder's does (routine_builder_draft_test). It
// is kept as the app is hidden, offered on the Routines tab after a cold
// start and in the editor when opened on it again, cleared by Save or
// Discard, and not offered once the program changed since.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/program_editor_screen.dart';
import 'package:workout_tracker/state/program_draft_store.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

Future<void> _openTab(WidgetTester tester, String tab) async {
  await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tab)));
  await tester.pumpAndSettle();
}

/// Push / Pull / Legs and the program "PPL" made of them, running, open in
/// the editor (its ⋯ › Edit days).
Future<AppHarness> _editPpl(WidgetTester tester) async {
  final app = await pumpApp(tester, size: const Size(390, 1100));
  await savePushPullLegs(app);
  await app.routines.createProgram('PPL', ['push', 'pull', 'legs']);
  await _openTab(tester, 'Routines');
  unawaited(openProgramEditor(tester.element(find.byType(MainShell)), program: app.routines.activeProgram));
  await tester.pumpAndSettle();
  return app;
}

/// The phone leaves the app for another one, and the system ends it there:
/// the editor goes without its Save or Discard.
Future<void> _leaveAndLose(WidgetTester tester) async {
  const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  for (final state in [...away, ...away.reversed.skip(1), AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
  final editor = ModalRoute.of(tester.element(find.byType(ProgramEditorScreen)))!;
  tester.state<NavigatorState>(find.byType(Navigator).first).removeRoute(editor);
  await tester.pumpAndSettle();
}

Future<void> _removePull(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Remove Pull from the program'));
  await tester.pumpAndSettle();
  expect(find.text('Days (2)'), findsOneWidget);
}

void main() {
  testWidgets('edits kept as the app is hidden come back on Routines, and Save writes them', (tester) async {
    final app = await _editPpl(tester);
    await _removePull(tester);
    expect(app.settings.programDraft.draft, isNull, reason: 'an edit writes nothing');

    await _leaveAndLose(tester);
    expect(app.settings.programDraft.draft?.days, ['push', 'legs']);
    expect(find.text('Unsaved program'), findsOneWidget);
    expect(find.text('PPL · 2 days'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(ProgramEditorScreen), findsOneWidget);
    expect(find.text('Days (2)'), findsOneWidget);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(app.routines.routinesIn(app.routines.activeProgram!.id).map((r) => r.id), ['push', 'legs']);
    expect(app.settings.programDraft.draft, isNull, reason: 'saved: nothing left to offer');
    expect(find.text('Unsaved program'), findsNothing);
  });

  testWidgets("the card's Discard has Undo; the editor opened on the program offers it too, and its Discard "
      'leaves nothing', (tester) async {
    final app = await _editPpl(tester);
    await _removePull(tester);
    await _leaveAndLose(tester);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(app.settings.programDraft.draft, isNull);
    expect(find.text('Unsaved program'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Unsaved program'), findsOneWidget);

    // Edit days again, not through Continue: offered at the top.
    unawaited(openProgramEditor(tester.element(find.byType(MainShell)), program: app.routines.activeProgram));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unsaved changes from'), findsOneWidget);
    expect(find.text('Days (3)'), findsOneWidget, reason: 'not applied until asked');
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Days (2)'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Discard changes').last);
    await tester.pumpAndSettle();
    expect(app.settings.programDraft.draft, isNull, reason: 'discarded: nothing left to offer');
    expect(app.routines.routinesIn(app.routines.activeProgram!.id), hasLength(3));
  });

  testWidgets('a draft of a program changed since is not offered', (tester) async {
    final app = await _editPpl(tester);
    await _removePull(tester);
    await _leaveAndLose(tester);
    expect(find.text('Unsaved program'), findsOneWidget);

    // Changed since (here, as a sync or another edit would): its days would
    // undo that.
    final program = app.routines.activeProgram!;
    await app.routines.updateProgram(program.copyWith(name: 'Push Pull Legs'), ['push', 'pull', 'legs']);
    await tester.pumpAndSettle();
    expect(find.text('Unsaved program'), findsNothing);
    unawaited(openProgramEditor(tester.element(find.byType(MainShell)), program: app.routines.activeProgram));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unsaved changes from'), findsNothing);
    expect(app.settings.programDraft.draft, isNull, reason: 'stale: dropped');
  });

  testWidgets("a new program's draft comes back in Create › Program", (tester) async {
    final app = await pumpApp(tester, size: const Size(390, 1100));
    await savePushPullLegs(app);
    await app.settings.programDraft.save(ProgramDraft(
      programId: null,
      name: 'Upper Lower',
      days: const ['push', 'legs'],
      daysPerWeek: 4,
      made: const [],
      openedAs: '',
      savedAt: DateTime(2026, 10, 17, 14, 5),
    ));
    await _openTab(tester, 'Routines');
    expect(find.text('Upper Lower · 2 days'), findsOneWidget);
    unawaited(openProgramEditor(tester.element(find.byType(MainShell))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start program'));
    await tester.pumpAndSettle();
    final started = app.routines.activeProgram!;
    expect((started.name, started.daysPerWeek), ('Upper Lower', 4));
    expect(app.routines.routinesIn(started.id).map((r) => r.id), ['push', 'legs']);
    expect(app.settings.programDraft.draft, isNull);
  });
}
