// Arabic on the screens the main audit (arabic_screens_test) doesn't open:
// first launch, the workout summary, Pro's screens once Pro is on sale, the
// exercise library and a library exercise's page (owner, 13 Oct: "check the
// rest of the app as well"), the level-up lines, and ending or deleting a
// program, whose sentences used to have English glued in.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/data/onboarding_questions.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/level_advisor.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';
import 'package:workout_tracker/widgets/exercise_merge_sheet.dart';
import 'package:workout_tracker/widgets/level_up_card.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session/session_actions.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';
import '../support/workouts.dart';

const _arabic = {SettingsController.languageKey: 'arabic'};

void main() {
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  final report = <String, List<String>>{};
  Future<void> look(WidgetTester tester, String screen, {Set<String> alsoKept = const {}}) async {
    void read(String where) {
      final english = englishOnScreen(tester, alsoKept: alsoKept);
      if (english.isNotEmpty) report[where] = english;
    }

    read(screen);
    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isNotEmpty) {
      await tester.drag(scrollables.first, const Offset(0, -4000), warnIfMissed: false);
      await tester.pumpAndSettle();
      read('$screen (end)');
    }
  }

  String lines() => [
        for (final MapEntry(:key, :value) in report.entries) ...['## $key', ...value.map((t) => '  $t')],
      ].join('\n');

  setUp(report.clear);

  testWidgets('first launch shows Arabic', (tester) async {
    await pumpApp(tester, onboarded: false, prefs: _arabic);
    expect(L10n.isArabic, isTrue);
    await look(tester, 'welcome');
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pushNamed(AppRoutes.onboardingQuestion);
    await tester.pumpAndSettle();
    await look(tester, 'onboarding question');
    // Q2 for a Beginner on 6 days: the chips, Continue and the rotation note.
    for (final answer in [tr("I'm new"), '6']) {
      await tester.ensureVisible(find.text(answer));
      await tester.pumpAndSettle();
      await tester.tap(find.text(answer));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }
    expect(find.text(tr(kBeginnerRotationNote)), findsOneWidget);
    await look(tester, 'onboarding Q2, a Beginner on 6 days');
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the workout summary, Pro on sale, Insights+ and the starter plans show Arabic', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true, prefs: _arabic);
    app.billing.grantLifetime();
    await app.pro.refresh();
    final routines = await savePushPullLegs(app);
    // A lighter squat before it: the summary's records, e1RM "· +2 more"
    // (weight and set volume too), in Arabic (F270).
    final before = DateTime.now().subtract(const Duration(days: 3));
    await app.sessions.insertSession(WorkoutSession(id: 'before', date: before, durationSeconds: 0));
    await app.sessions.insertSet(const SetEntry(
        id: 'before-1', sessionId: 'before', exerciseId: 'seed-back-squat', actualReps: 5, actualWeight: 90, setNumber: 1,
        ),
      );
    await app.sessions.finishSession('before', 3600, before.add(const Duration(hours: 1)));
    final done = await logFinished(app, routines.first, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);

    nav.pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(done.id));
    await tester.pumpAndSettle();
    await look(tester, 'workout summary');
    expect(find.textContaining('+2 أخرى'), findsOneWidget, reason: "the record's others, in Arabic");
    nav.pop();
    await tester.pumpAndSettle();

    for (final (name, screen) in <(String, Widget)>[
      ('Pro', const ProScreen()),
      ('Insights+', const InsightsPlusScreen()),
    ]) {
      nav.push(MaterialPageRoute<void>(builder: (_) => screen));
      await tester.pumpAndSettle();
      await look(tester, name);
      nav.pop();
      await tester.pumpAndSettle();
    }

    nav.pushNamed(AppRoutes.programs);
    await tester.pumpAndSettle();
    await look(tester, 'starter plans, Pro on sale');
    nav.pop();
    await tester.pumpAndSettle();
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  // The weekday initials are Arabic letters even when wrong (the article's
  // alef on all seven), so englishOnScreen can't catch them: checked here.
  for (final (first, initial) in [(DateTime.monday, 'ن'), (DateTime.saturday, 'س')]) {
    testWidgets('the calendar\'s weekday initials are seven different letters, from the week\'s first ($initial)',
        (tester) async {
      final app = await pumpApp(tester, prefs: {..._arabic, 'settings.weekStart': first});
      await logFinished(app, null, ago: const Duration(days: 2));
      MainShell.openProgress(
          tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first),
          ProgressSegment.history,
        );
      await tester.pumpAndSettle();
      final grid = find.byType(GridView).first;
      final header = find.descendant(
          of: find.ancestor(of: grid, matching: find.byType(Column)).first, matching: find.byType(Row)).first;
      final initials = [
        for (final t in tester.widgetList<Text>(find.descendant(of: header, matching: find.byType(Text)))) t.data,
      ];
      expect(initials, hasLength(7));
      expect(initials.toSet(), hasLength(7), reason: 'one letter per weekday: $initials');
      expect(initials.first, initial);
    });
  }

  testWidgets(
    'empty History calendar stays read-only in Arabic and fits RTL at larger text',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, prefs: _arabic, size: const Size(360, 640));
      MainShell.openProgress(
        tester.element(
          find
              .descendant(
                of: find.byType(MainShell),
                matching: find.byType(Scaffold),
              )
              .first,
        ),
        ProgressSegment.history,
      );
      await tester.pumpAndSettle();
      expect(
        Directionality.of(tester.element(find.byType(HistoryCalendar))),
        TextDirection.rtl,
      );
      expect(find.text('لا تمارين بعد'), findsOneWidget);
      expect(find.text('اضغط على تاريخ لتسجيل تمرين'), findsNothing);
      expect(find.byTooltip('اختر تاريخًا أقدم'), findsNothing);
      expect(find.text('Log a past workout'), findsNothing);
      expect(
        tester.takeException(),
        isNull,
        reason: 'calendar should not overflow at 130% text',
      );
    },
  );

  testWidgets("a question's default Delete is Arabic too", (tester) async {
    await pumpApp(tester, prefs: _arabic);
    confirmDialog(tester.element(find.byType(MainShell)), title: 'x', message: 'y').ignore();
    await tester.pumpAndSettle();
    expect(find.text('حذف'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
  });

  // The main audit opens Training with nothing custom, so the count line
  // reads "Everything follows …" and the reset dialog never opens.
  testWidgets("Training's custom count and its reset dialog show Arabic, for 2 and for 1", (tester) async {
    final app = await pumpApp(tester, prefs: _arabic);
    await app.training.setFlag(Feature.formCues, true);
    await app.settings.setEffortScale(EffortScale.rir);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pushNamed(AppRoutes.trainingSettings);
    await tester.pumpAndSettle();
    final reset = find.widgetWithText(AdaptiveTextButton, tr('Reset to {0} defaults', [ExperienceLevel.intermediate.label]));
    for (final count in [2, 1]) {
      if (count == 1) await app.settings.clearEffortScale();
      await tester.pumpAndSettle();
      await look(tester, 'Training, $count custom');
      await tester.ensureVisible(reset);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      await look(tester, 'the reset dialog, $count custom');
      await tester.tap(find.text(tr('Cancel')));
      await tester.pumpAndSettle();
    }
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the exercise library and a library exercise show Arabic', (tester) async {
    await pumpApp(tester, librarySeed: bundledLibrary, prefs: _arabic);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pushNamed(AppRoutes.library);
    await tester.pumpAndSettle();
    await look(tester, 'library');
    nav.pop();
    await tester.pumpAndSettle();
    // A core library exercise (one with an Arabic name, steps and tips).
    for (final tab in ExerciseDetailTab.values) {
      nav.pushNamed(AppRoutes.exerciseDetail, arguments: {'exerciseId': 'fedb-Barbell_Curl', 'tab': tab});
      await tester.pumpAndSettle();
      await look(tester, 'Barbell Curl, ${tab.name}');
      nav.pop();
      await tester.pumpAndSettle();
    }
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets("a Beginner's Home shows Arabic: the plan cards and this week's bar (F205)", (tester) async {
    // No data: the large plan card leads.
    await pumpApp(tester, prefs: {..._arabic, 'training.level': 'beginner'});
    expect(find.text('ابدأ بخطة'), findsOneWidget);
    await look(tester, 'Beginner Home, fresh install');
    await tester.pumpWidget(const SizedBox());

    // Their own routines, no plan: the compact card and the weekly bar.
    final app = await pumpApp(tester, prefs: {..._arabic, 'training.level': 'beginner'});
    final [push, _, _] = await savePushPullLegs(app);
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 1);
    await logFinished(app, push, ago: thisWeeksAgo(app, const Duration(minutes: 90)));
    await tester.pumpAndSettle();
    expect(find.text('ابدأ بخطة'), findsOneWidget);
    await look(tester, 'Beginner Home, own routines');
    // "of" is two letters, under the audit's word length.
    expect(find.textContaining(' of '), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^هذا الأسبوع: .*، تحقق الهدف\$')), findsOneWidget);
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  // Strings built outside tr(): the chart's change line, Set records' "est."
  // and its spoken rows, and the merge sheet's Custom tag (F84).
  testWidgets('an exercise\'s change line, Set records and the merge sheet show Arabic', (tester) async {
    final app = await pumpApp(tester, prefs: _arabic, seed: (db) async {
      for (final (id, name) in [('mine', 'ضغطي'), ('mine-2', 'ضغطي الثاني')]) {
        await db.insert('exercises', {
          'id': id, 'name': name, 'muscle_group': 'Chest', 'equipment_type': 'Barbell', 'is_custom': 1,
        });
      }
    });
    // Two weights, so the change line reads "+10 kg since …"; 8 reps leaves
    // rows 9–20 of Set records to the estimates.
    for (final (days, kg) in [(8, 60.0), (1, 70.0)]) {
      final id = 'bench-$days';
      final start = DateTime.now().subtract(Duration(days: days));
      await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0));
      await app.sessions.insertSet(SetEntry(
          id: '$id-1', sessionId: id, exerciseId: 'seed-bench-press', actualReps: 8, actualWeight: kg, setNumber: 1,
          ),
        );
      await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
    }
    await app.history.load();
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pushNamed(AppRoutes.exerciseDetail, arguments: {'exerciseId': 'seed-bench-press'});
    await tester.pumpAndSettle();
    expect(find.textContaining(tr('{0}{1} since {2}', ['+', '10 kg', ''])), findsOneWidget);
    final records = find.text(tr('Set records'));
    final list = find
        .byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical)
        .hitTestable()
        .first;
    await tester.scrollUntilVisible(records, 300, scrollable: list);
    await tester.tap(records);
    await tester.pumpAndSettle();
    expect(find.text(tr('est.')), findsWidgets);
    expect(find.semantics.byLabel(RegExp(tr('a set of {0}', ['']))), findsAny);
    expect(find.semantics.byLabel(RegExp('a set of|reps')), findsNothing);
    await look(tester, 'Bench Press, Set records');
    nav.pop();
    await tester.pumpAndSettle();

    nav.pushNamed(AppRoutes.exerciseDetail, arguments: {'exerciseId': 'mine'});
    await tester.pumpAndSettle();
    unawaited(showMergeTargetSheet(tester.element(find.byType(ExerciseDetailScreen)), app.library.find('mine')!,
        ),
      );
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(GlassSheet), matching: find.byType(TextField)), 'ضغطي');
    await tester.pumpAndSettle();
    expect(find.textContaining('· ${tr('Custom')}'), findsWidgets);
    await look(tester, 'merge sheet');
    semantics.dispose();
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('back up and restore: a refused file and a backup\'s preview show Arabic', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, prefs: _arabic);
    final routines = await savePushPullLegs(app);
    await logFinished(app, routines.first, ago: const Duration(days: 1));
    final backup = (await tester.runAsync(app.backup.createBackup))!;
    final bytes = (await tester.runAsync(backup.file.readAsBytes))!;
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const BackupScreen()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await look(tester, 'back up and restore');

    Future<void> choose(PickedDocument file, Finder until) async {
      app.picker.next = file;
      await tester.ensureVisible(find.text(tr('Choose a backup file')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('Choose a backup file')));
      for (var i = 0; i < 300 && until.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
    }

    // The file names are the lifter's: made of words kept in Arabic.
    await choose(PickedDocument(name: 'AGAIN.csv', bytes: Uint8List.fromList([1, 2, 3])),
        find.byType(InlineError));
    await look(tester, 'a refused file');
    await choose(PickedDocument(name: 'AGAIN.wtbackup', bytes: bytes), find.text(tr('Restore this backup?')));
    await look(tester, 'the restore preview');
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the import: a wrong file, the review, the mapping sheet and the report show Arabic',
      (tester) async {
    final app = await pumpApp(tester, prefs: _arabic);
    // The file's own names, as the lifter's other app wrote them.
    const fromTheFile = {'Pull', 'Up', 'Assisted', 'Leg', 'Press', 'Machine', 'Crunch', 'Weighted', 'Seated',
        'Shoulder', 'Morning', 'workout'};
    final handle = tester.ensureSemantics();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const WorkoutImportScreen()));
    await tester.pumpAndSettle();
    Future<void> choose(String name, List<int> bytes) async {
      app.picker.next = PickedDocument(name: name, bytes: Uint8List.fromList(bytes));
      await tester.ensureVisible(find.text(tr('Choose CSV file')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('Choose CSV file')));
      await tester.pumpAndSettle();
    }

    await choose('Hevy', utf8.encode('shopping list\neggs, milk\n'));
    await look(tester, 'import, a wrong file');
    await choose('Hevy', File('test/fixtures/import/hevy_sample.csv').readAsBytesSync());
    await look(tester, 'import review', alsoKept: fromTheFile);
    // The tiles' screen-reader labels end in their status, in Arabic too.
    for (final status in ['matched', 'needs a check', 'new exercise']) {
      expect(find.bySemanticsLabel(RegExp('$status\$')), findsNothing, reason: status);
    }
    await tester.tap(find.text('Pull Up (Assisted)'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(tr('Create a new exercise')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr('Create a new exercise')));
    await tester.pumpAndSettle();
    await look(tester, 'mapping sheet, Create open', alsoKept: fromTheFile);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr('Import {0}', [plural(1, 'workout')])));
    await tester.pumpAndSettle();
    await look(tester, 'import report', alsoKept: fromTheFile);
    handle.dispose();
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the level-up lines, and ending or deleting a program, are whole Arabic sentences',
      (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, prefs: _arabic);
    // Two letters count: "3 of 6" and "in" were glued in.
    final latin = RegExp(r'[A-Za-z]{2,}');
    String nameOf(String id) => app.library.find(id)?.displayName ?? id;
    final toward = LevelReadiness(
        from: ExperienceLevel.beginner, to: ExperienceLevel.intermediate, since: DateTime(2026), weeks: 3, workouts: 8);
    final ready = LevelReadiness(
        from: ExperienceLevel.intermediate,
        to: ExperienceLevel.advanced,
        since: DateTime(2026),
        weeks: 18,
        workouts: 45,
        workingSets: 100,
        rpeSets: 62);
    for (final line in [
      levelReadinessLine(toward, nameOf: nameOf),
      levelReadinessLine(ready, nameOf: nameOf),
      levelUpEvidence(ready, nameOf: nameOf),
    ]) {
      expect(latin.hasMatch(line.replaceAll('RPE', '')), isFalse, reason: line);
    }

    void screen(String where) {
      final english = englishOnScreen(tester);
      if (english.isNotEmpty) report[where] = english;
    }

    final installed = await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
        .install(StarterPrograms.starterFullBody, WeightUnit.kg);
    await tester.pumpAndSettle();
    final shell = tester.element(find.byType(MainShell));
    unawaited(confirmEndProgram(shell, installed.program));
    await tester.pumpAndSettle();
    screen('End program');
    await tester.tap(find.text(tr('End program')).last);
    await tester.pumpAndSettle();
    screen('End program, its snackbar');
    ScaffoldMessenger.of(shell).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    unawaited(confirmDeleteProgram(shell, installed.program));
    await tester.pumpAndSettle();
    screen('Delete program');
    await tester.tap(find.text(tr('Delete its routines too')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr('Delete program')).last);
    await tester.pumpAndSettle();
    screen('Delete program, its snackbar');
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets("a set's removal, the minimised bar, History's delete and End program show Arabic (F171, F176)",
      (tester) async {
    final s = await pumpSession(tester, prefs: _arabic);
    await tester.tap(find.byType(LogSetButton));
    await tester.pump();
    s.rest.skip();
    await tester.pumpAndSettle();
    // A set taken out of the table: its Undo snackbar.
    removeSetWithUndo(tester.element(find.byType(SessionExerciseCard).first), s.controller.exercises.single, 3);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('تمت إزالة المجموعة 3'), findsOneWidget);
    await look(tester, 'set removed');

    // Minimised, a set saved: no "started today" on the bar.
    await tester.tap(find.byTooltip(tr('Minimise workout')));
    await tester.pumpAndSettle();
    expect(find.textContaining('بدأ اليوم'), findsNothing, reason: 'started today');
    await look(tester, 'workout bar');

    // End program: its question and its snackbar.
    final [push, pull, legs] = await savePushPullLegs(s.app);
    // Named with the seed's own words, which stay as typed.
    final program = await s.app.routines.createProgram('Push Pull Legs', [push.id, pull.id, legs.id]);
    await tester.pumpAndSettle();
    unawaited(confirmEndProgram(tester.element(find.byType(HomeScreen)), program));
    await tester.pumpAndSettle();
    await look(tester, 'End program?');
    await tester.tap(find.text(tr('End program')).last);
    await tester.pump(const Duration(milliseconds: 600));
    await look(tester, 'program ended');
    await tester.pumpAndSettle();

    // History's Delete workout: a finished one goes with no question
    // (Undo and Recently deleted bring it back), so its snackbar is read.
    // A question's default Delete is checked above.
    await logFinished(s.app, push, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    await openProgress(tester, ProgressSegment.history);
    // End program's snackbar, still up, would take the tap (the tile sits
    // lower under the Progress tab's header and control).
    ScaffoldMessenger.of(tester.element(find.byType(MainShell))).removeCurrentSnackBar();
    await tester.pumpAndSettle();
      final workoutDay = find.descendant(
        of: find.byType(HistoryCalendar),
        matching: find.bySemanticsLabel(RegExp(r'، تمرين$')),
      );
      expect(workoutDay, findsOneWidget);
      await tester.ensureVisible(workoutDay);
      await tester.pumpAndSettle();
      await tester.tap(workoutDay);
    await tester.pumpAndSettle();
    final delete = find.text(tr('Delete workout'));
    await tester.ensureVisible(delete);
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text(tr('Workout moved to Recently deleted.')), findsOneWidget);
    await look(tester, 'workout deleted');
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });
}
