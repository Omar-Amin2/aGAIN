// Arabic past the first screen of the routine builder, a program and a
// shared routine, which arabic_screens_test opens only as they first show
// (F71): the builder's progression lines, its reps and rule sheets and a
// warm-up's removal; a program's End and Delete; sharing a routine and
// adding one, or failing to. What a screen reader hears counts too.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_plan.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/routine_share.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';
import 'package:workout_tracker/widgets/routine_builder/progression_sheet.dart';
import 'package:workout_tracker/widgets/routine_builder/reps_presets_sheet.dart';
import 'package:workout_tracker/widgets/routine_share_sheets.dart';
import 'package:workout_tracker/widgets/session/set_labels.dart';

import '../support/arabic_audit.dart';
import '../support/builder.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

const _arabic = {SettingsController.languageKey: 'arabic'};

void main() {
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  final report = <String, List<String>>{};
  void look(WidgetTester tester, String where, {Set<String> alsoKept = const {}}) {
    if (englishOnScreen(tester, alsoKept: alsoKept) case final english when english.isNotEmpty) {
      report[where] = english;
    }
    if (englishInSemantics(tester, alsoKept: alsoKept) case final english when english.isNotEmpty) {
      report['$where, spoken'] = english;
    }
  }

  String lines() => [
        for (final MapEntry(:key, :value) in report.entries) ...['## $key', ...value.map((t) => '  $t')],
      ].join('\n');

  setUp(report.clear);

  BuildContext shell(WidgetTester tester) => tester.element(find.byType(MainShell));

  Future<void> close(WidgetTester tester, Finder inSheet) async {
    Navigator.of(tester.element(inSheet)).pop();
    await tester.pumpAndSettle();
  }

  testWidgets("the builder's progression lines, its rule and reps sheets, and a warm-up's removal show Arabic",
      (tester) async {
    final handle = tester.ensureSemantics();
    final app = await pumpApp(tester, prefs: {..._arabic, 'training.level': 'beginner'}, size: const Size(390, 1600));
    const id = 'routine-push';
    await app.routines.save(Routine(id: id, name: 'Push', createdAt: DateTime(2026)), [
      // A set plan with a rule of its own: "Progression: follows its set plan".
      RoutineExercise(
        id: 'item-bench',
        routineId: id,
        exerciseId: 'seed-bench-press',
        targetSets: 3,
        targetReps: 5,
        targetWeight: 60,
        orderInRoutine: 0,
        warmupSets: 1,
        // Not a Beginner's barbell rule (linear): a rule of its own.
        progression: ProgressionRule.rpe,
        setPlan: SetPlan(const [PlannedSet(reps: 5, percent: 65), PlannedSet(reps: 5, percent: 85, amrap: true)]),
        trainingMaxKg: 100,
      ),
      // A Beginner's rule of its own: "Rule: RPE @ 8".
      const RoutineExercise(
        id: 'item-curl',
        routineId: id,
        exerciseId: 'seed-bicep-curl',
        targetSets: 2,
        targetReps: 10,
        targetWeight: 5,
        orderInRoutine: 1,
        progression: ProgressionRule.rpe,
        targetRpe: 8,
      ),
    ]);
    unawaited(openRoutineBuilder(shell(tester), routine: app.routines.find(id)));
    await tester.pumpAndSettle();
    final bench = app.library.find('seed-bench-press')!.displayName;
    final curl = app.library.find('seed-bicep-curl')!.displayName;
    expect(find.text(tr('Progression: {0}', [tr('follows its set plan')])), findsOneWidget);
    expect(find.text(tr('Rule: {0}', [progressionSummary(ProgressionRule.rpe, 8)])), findsOneWidget);
    look(tester, 'builder');

    await tester.tap(find.text(tr('Rule: {0}', [progressionSummary(ProgressionRule.rpe, 8)])));
    await tester.pumpAndSettle();
    look(tester, 'the rule sheet');
    await close(tester, find.text(tr('It stays as it is when you save.')));

    await tapInCard(tester, curl, tr('{0} reps', [capitalized(tr('set {0}', [1]))]));
    expect(find.byType(RepsPresetSheet), findsOneWidget);
    look(tester, 'the reps sheet');
    await close(tester, find.byType(RepsPresetSheet));

    await tapInCard(tester, bench, tr('{0}. Change set type', [capitalized(tr('warm-up {0}', [1]))]));
    await tester.tap(find.text(tr('Remove set')));
    await tester.pumpAndSettle();
    expect(find.text(tr('{0} of {1} removed', [capitalized(tr('warm-up {0}', [1])), bench])), findsOneWidget);
    look(tester, "a warm-up's removal");
    handle.dispose();
    expect(report, isEmpty, reason: 'English left in Arabic:\n${lines()}');
  });

  testWidgets("a program's End and Delete, and what they say after, show Arabic", (tester) async {
    final handle = tester.ensureSemantics();
    final app = await pumpApp(tester, prefs: _arabic);
    await savePushPullLegs(app);
    await app.routines.createProgram('PPL', ['push', 'pull', 'legs']);
    final program = app.routines.activeProgram!;

    unawaited(confirmEndProgram(shell(tester), program));
    await tester.pumpAndSettle();
    look(tester, 'End program', alsoKept: {'PPL'});
    await tester.tap(find.widgetWithText(TextButton, tr('End program')));
    await tester.pumpAndSettle();
    look(tester, 'ended', alsoKept: {'PPL'});

    unawaited(confirmDeleteProgram(shell(tester), app.routines.findProgram(program.id)!));
    await tester.pumpAndSettle();
    look(tester, 'Delete program', alsoKept: {'PPL'});
    await tester.tap(find.text(tr('Delete program')).last);
    await tester.pumpAndSettle();
    look(tester, 'deleted', alsoKept: {'PPL'});
    handle.dispose();
    expect(report, isEmpty, reason: 'English left in Arabic:\n${lines()}');
  });

  testWidgets('sharing a routine, and adding one or failing to, show Arabic', (tester) async {
    final handle = tester.ensureSemantics();
    final app = await pumpApp(tester, prefs: _arabic);
    await savePushPullLegs(app);
    unawaited(shareRoutine(shell(tester), app.routines.find('push')!));
    await tester.pumpAndSettle();
    look(tester, 'share');
    await tester.tap(find.text(tr('Share as a message')));
    await tester.pumpAndSettle();
    expect(app.sharer.sharedText, hasLength(1));
    look(tester, 'shared');
    await close(tester, find.text(tr('Share as a message')));

    // A friend's routine, in their folder: one exercise this phone has, one
    // of their own. Its name and theirs are their words.
    const shared = SharedRoutine(name: 'Back Day', folder: 'Summer', exercises: [
      SharedExercise(exerciseId: 'seed-lat-pulldown', name: 'Lat Pulldown', muscleGroup: 'Back',
          equipment: 'Cable', sets: 3, reps: 10, weightKg: 50),
      SharedExercise(exerciseId: 'someone-elses-id', name: 'Meadows Row', muscleGroup: 'Back',
          equipment: 'Barbell', sets: 3, reps: 8, repsMax: 12, warmupSets: 1, restSeconds: 90),
    ]);
    const theirs = {'Back', 'Day', 'Summer', 'Meadows', 'Row'};
    unawaited(showAddSharedRoutine(shell(tester),
        file: PickedDocument(name: 'Back Day.wtroutine', bytes: Uint8List.fromList(shared.encodeFile()))));
    await tester.pumpAndSettle();
    expect(find.text('Back Day'), findsOneWidget);
    look(tester, 'add a shared routine', alsoKept: theirs);
    await close(tester, find.text('Back Day'));

    const pasted = {'see', 'you', 'at', 'the', 'gym'};
    unawaited(showAddSharedRoutine(shell(tester), text: 'see you at the gym'));
    await tester.pumpAndSettle();
    look(tester, 'a paste that is no routine', alsoKept: pasted);
    await close(tester, find.text('see you at the gym'));
    unawaited(showAddSharedRoutine(shell(tester), text: '${SharedRoutine.textPrefix}abc.'));
    await tester.pumpAndSettle();
    look(tester, 'a paste cut short', alsoKept: {'wtr', 'abc'});
    handle.dispose();
    expect(report, isEmpty, reason: 'English left in Arabic:\n${lines()}');
  });
}
