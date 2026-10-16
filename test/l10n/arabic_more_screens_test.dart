// Arabic on the screens the main audit (arabic_screens_test) doesn't open:
// first launch, the workout summary, Pro's screens once Pro is on sale, the
// exercise library and a library exercise's page (owner, 13 Oct: "check the
// rest of the app as well").
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/insights_plus_screen.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/common.dart';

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
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the workout summary, Pro on sale, Insights+ and the starter plans show Arabic', (tester) async {
    final app = await pumpApp(tester, librarySeed: bundledLibrary, proOnSale: true, prefs: _arabic);
    app.billing.grantLifetime();
    await app.pro.refresh();
    final routines = await savePushPullLegs(app);
    final done = await logFinished(app, routines.first, ago: const Duration(days: 1));
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);

    nav.pushNamed(AppRoutes.workoutSummary, arguments: WorkoutSummaryScreen.arguments(done.id));
    await tester.pumpAndSettle();
    await look(tester, 'workout summary');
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
    await choose(PickedDocument(name: 'aGAIN.csv', bytes: Uint8List.fromList([1, 2, 3])),
        find.byType(InlineError));
    await look(tester, 'a refused file');
    await choose(PickedDocument(name: 'aGAIN.wtbackup', bytes: bytes), find.text(tr('Restore this backup?')));
    await look(tester, 'the restore preview');
    expect(report, isEmpty, reason: 'English left on screen in Arabic:\n${lines()}');
  });

  testWidgets('the import: a wrong file, the review, the mapping sheet and the report show Arabic',
      (tester) async {
    final app = await pumpApp(tester, prefs: _arabic);
    // The file's own names, as the lifter's other app wrote them.
    const fromTheFile = {'Pull', 'Assisted', 'Leg', 'Press', 'Machine', 'Crunch', 'Weighted', 'Seated',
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
}
