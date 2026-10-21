// Where a lifter switching phones or apps starts (P7): Welcome's and the
// plan page's "Restore from a backup", the experienced plan page's
// [Import from Strong or Hevy] (roadmap §4.5: "P7 adds [Import]"), and the
// drawer's "Send feedback" (the closed test's form, `AppInfo.feedbackUrl`).
// After an import the plan page leads with the lifter's own routines.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/config/app_info.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/account_screen.dart';
import 'package:workout_tracker/screens/backup_screen.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/onboarding/onboarding_question_page.dart';
import 'package:workout_tracker/screens/onboarding/plan_preview_page.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/help_links.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

/// Lets real file I/O finish (fake time never does), pumping frames until
/// [done].
Future<void> _pumpUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(done(), isTrue, reason: 'timed out');
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pump(OnboardingQuestionPage.advanceDelay);
  await tester.pumpAndSettle();
}

/// A backup holding the routine Push, handed to the next file pick; the
/// phone itself keeps none.
Future<void> _backupInPicker(WidgetTester tester, AppHarness app) async {
  await app.routines.save(Routine(id: 'push', name: 'Push', createdAt: DateTime(2026)), const [
    RoutineExercise(id: 'push-1', routineId: 'push', exerciseId: 'seed-bench-press', targetSets: 3,
        targetReps: 5, targetWeight: 100, orderInRoutine: 0),
  ]);
  final backup = (await tester.runAsync(app.backup.createBackup))!;
  final bytes = (await tester.runAsync(backup.file.readAsBytes))!;
  await app.routines.delete('push');
  app.picker.next = PickedDocument(name: 'old phone.wtbackup', bytes: Uint8List.fromList(bytes));
}

/// "Restore from a backup", then the file (the other choice is the account).
Future<void> _fromFile(WidgetTester tester) async {
  // Welcome's way in, or the plan page's link.
  final onWelcome = find.text(kHaveAccountLabel).evaluate().isNotEmpty;
  await _tap(tester, find.text(onWelcome ? kHaveAccountLabel : kRestorePrompt));
  expect(find.text('From your account'), findsOneWidget);
  await _tap(tester, find.text('From a backup file'));
}

/// On Back up and restore: chooses the picked file and replaces this
/// phone's data with it. The phone is new (nothing on it), so there is no
/// Replace | Merge and no confirm.
Future<void> _restorePicked(WidgetTester tester) async {
  expect(find.byType(BackupScreen), findsOneWidget);
  await tester.ensureVisible(find.text('Choose a backup file'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Choose a backup file'));
  await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
  expect(find.text('This phone has nothing yet, so it becomes the backup.'), findsOneWidget);
  await tester.tap(find.text('Restore'));
  await _pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);
}

/// A Strong export of three "Push Day" workouts, handed to the next file
/// pick: the import makes a routine of them.
void _pushDayInPicker(AppHarness app) {
  final rows = ['Date,Workout Name,Exercise Name,Set Order,Weight,Reps'];
  for (var d = 1; d <= 3; d++) {
    rows.add('2024-03-0$d 18:00:00,Push Day,Bench Press (Barbell),1,100,5');
  }
  app.picker.next = PickedDocument(name: 'push.csv', bytes: Uint8List.fromList(utf8.encode('${rows.join('\n')}\n')));
}

/// The import screen open: picks the file and imports it, then Done.
Future<void> _importPicked(WidgetTester tester) async {
  expect(find.byType(WorkoutImportScreen), findsOneWidget);
  await _tap(tester, find.text('Choose CSV file'));
  await _tap(tester, find.text('Import 3 workouts'));
  await _tap(tester, find.text('Done'));
}

void main() {
  group('After an import, their own routines first', () {
    testWidgets('from Welcome: the plan page starts Push Day, no program, with the weekly goal',
        (tester) async {
      final app = await pumpApp(tester, onboarded: false, librarySeed: bundledLibrary);
      _pushDayInPicker(app);
      await _tap(tester, find.text(kWelcomeImportLabel));
      await _importPicked(tester);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.text('3 workouts imported. Next: a few questions to set up the app.'), findsOneWidget);

      await _tap(tester, find.text('Get started'));
      await _tap(tester, find.text("I've got the basics"));
      await _tap(tester, find.text('4'));
      await _tap(tester, find.text('Full gym'));
      expect(find.byType(PlanPreviewPage), findsOneWidget);
      expect(find.text('Your routines'), findsOneWidget);
      expect(find.text('Upper/Lower'), findsNothing, reason: 'the plan waits behind Browse starter plans');
      expect(find.text("I'll start at the gym"), findsOneWidget);
      await _tap(tester, find.text('Start Push Day'));

      final pushDay = app.routines.routines.single;
      expect(pushDay.name, 'Push Day');
      final session = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      expect(session.session.routineId, pushDay.id);
      expect(app.routines.programs, isEmpty, reason: 'Up next stays theirs');
      expect(app.goals.goals.map((g) => (g.type, g.targetValue)), [(GoalType.weeklySessionCount, 4.0)]);
      expect(app.training.isOnboarded, isTrue);
    });

    testWidgets('a starter plan is still a tap away, and back', (tester) async {
      final app = await pumpApp(tester, onboarded: false, librarySeed: bundledLibrary);
      _pushDayInPicker(app);
      await _tap(tester, find.text(kWelcomeImportLabel));
      await _importPicked(tester);
      await _tap(tester, find.text('Get started'));
      await _tap(tester, find.text("I'm new"));
      await _tap(tester, find.text('3'));
      await _tap(tester, find.text('Full gym'));
      await _tap(tester, find.text('Browse starter plans'));
      await _tap(tester, find.text('Starter Full Body'));
      expect(find.text('Start Full Body A'), findsOneWidget);
      await _tap(tester, find.text('Back to my routines'));
      expect(find.text('Start Push Day'), findsOneWidget);
      await _tap(tester, find.text("I'll start at the gym"));
      expect(find.byType(MainShell), findsOneWidget);
      expect(app.routines.programs, isEmpty);
    });

    testWidgets("an experienced lifter's page shows them after its Import", (tester) async {
      final app = await pumpApp(tester, onboarded: false, librarySeed: bundledLibrary);
      await _tap(tester, find.text('Get started'));
      await _tap(tester, find.text("I'm experienced"));
      expect(find.text('Start freeform workout'), findsOneWidget);
      _pushDayInPicker(app);
      await _tap(tester, find.text(kImportLabel));
      await _importPicked(tester);
      expect(find.byType(PlanPreviewPage), findsOneWidget);
      expect(find.text('Your routines'), findsOneWidget);
      expect(find.text('Start Push Day'), findsOneWidget);
      expect(find.text('Start freeform workout'), findsOneWidget, reason: 'still there, as a link');
      await _tap(tester, find.text('Start Push Day'));
      expect(find.byType(ActiveSessionScreen), findsOneWidget);
      expect(app.goals.goals, isEmpty, reason: 'no weekly goal for Advanced');
    });
  });

  group('Restore from a backup', () {
    testWidgets('on Welcome, beside the import; a restore ends onboarding on the tabs', (tester) async {
      final app = await pumpApp(tester, onboarded: false);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.text(kWelcomeImportLabel), findsOneWidget);
      await _backupInPicker(tester, app);

      await _fromFile(tester);
      expect(find.byType(BackupScreen), findsOneWidget);
      // Back without restoring: still Welcome, nothing asked.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(app.training.isOnboarded, isFalse);

      await _fromFile(tester);
      await _restorePicked(tester);
      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.textContaining('Restored the backup from'), findsOneWidget);
      expect(app.training.isOnboarded, isTrue);
      expect(app.routines.routines.single.name, 'Push');
    });

    /// Welcome › Restore from a backup › From your account, then signing in
    /// to a backed-up account, with [routines] in its backup.
    Future<AppHarness> fromAccount(WidgetTester tester, {required bool routines}) async {
      final app = await pumpApp(tester, onboarded: false);
      final account = app.auth.addAccount(email: 'mona@example.com', password: 'secret123');
      if (routines) {
        final fixture = jsonDecode(File('test/fixtures/mcp_routine.json').readAsStringSync()) as Map<String, Object?>;
        final doc = Map<String, Object?>.of(fixture['routine']! as Map<String, Object?>);
        final id = doc.remove('id')! as String;
        app.remote.seed(account.uid, 'routines', id, {...doc, 'updatedAt': DateTime.now().millisecondsSinceEpoch});
        app.remote.seedHead(account.uid, {'lastWriteAt': app.remote.nowMicros, 'lastWriteDevice': 'old phone'});
      }
      await _tap(tester, find.text(kHaveAccountLabel));
      await _tap(tester, find.text('From your account'));
      expect(find.byType(AccountScreen), findsOneWidget);
      expect(find.widgetWithText(PrimaryButton, 'Sign in'), findsOneWidget,
          reason: 'on Sign in: the lifter has an account');
      await app.account.recordConsent(bodyData: false);
      app.auth.signInAs('mona@example.com');
      await tester.pumpAndSettle();
      return app;
    }

    testWidgets('from the account: once its workouts are down the app opens on the tabs, asking the level',
        (tester) async {
      final app = await fromAccount(tester, routines: true);
      expect(app.routines.routines.single.name, 'Push Day');
      expect(app.training.isOnboarded, isTrue);
      expect(app.training.legacyIntroPending, isTrue, reason: "preferences don't sync: Home asks the level");
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MainShell), findsOneWidget);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.text('Pick your level'), findsOneWidget);
    });

    testWidgets('from an empty account: Welcome stays, with where backup stands', (tester) async {
      final app = await fromAccount(tester, routines: false);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(app.training.isOnboarded, isFalse, reason: 'Start training runs as usual');
      expect(find.text('No account needed. Your workouts stay on this phone.'), findsNothing);
    });

    testWidgets("on an experienced lifter's plan page, with Import; a restore leaves onboarding",
        (tester) async {
      final app = await pumpApp(tester, onboarded: false);
      await _backupInPicker(tester, app);
      await _tap(tester, find.text('Get started'));
      await _tap(tester, find.text("I'm experienced"));
      expect(find.byType(PlanPreviewPage), findsOneWidget);
      for (final offer in ['Start freeform workout', 'Create a routine', 'Browse starter plans', kImportLabel]) {
        expect(find.text(offer), findsOneWidget, reason: offer);
      }

      // [Import]: their history first, then back here to go on.
      await _tap(tester, find.text(kImportLabel));
      expect(find.byType(WorkoutImportScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PlanPreviewPage), findsOneWidget);
      expect(app.training.isOnboarded, isFalse, reason: 'the import alone ends nothing');

      await _fromFile(tester);
      await _restorePicked(tester);
      expect(find.byType(PlanPreviewPage), findsNothing, reason: 'the questions are gone too');
      expect(find.byType(OnboardingQuestionPage), findsNothing);
      expect(find.byType(MainShell), findsOneWidget);
      expect(app.training.isOnboarded, isTrue);
      expect(app.routines.routines.single.name, 'Push');
    });

    testWidgets("a backup chosen on the plan page's Import opens Back up and restore, and still leaves onboarding",
        (tester) async {
      final app = await pumpApp(tester, onboarded: false);
      await _backupInPicker(tester, app);
      await _tap(tester, find.text('Get started'));
      await _tap(tester, find.text("I'm experienced"));
      await _tap(tester, find.text(kImportLabel));
      await tester.tap(find.text('Choose CSV file'));
      await tester.pumpAndSettle();
      expect(find.text('This is an AGAIN backup, not a workout export.'), findsOneWidget);
      // Checked with real file I/O: its spinner never settles on its own.
      await tester.tap(find.text('Open Back up and restore'));
      await _pumpUntil(tester, () => find.text('Restore this backup?').evaluate().isNotEmpty);
      expect(find.byType(WorkoutImportScreen), findsNothing, reason: 'in its place, not over it');
      await tester.tap(find.text('Restore'));
      await _pumpUntil(tester, () => find.byType(BackupScreen).evaluate().isEmpty);
      expect(find.byType(PlanPreviewPage), findsNothing, reason: "the plan page's own leaving ran");
      expect(find.byType(MainShell), findsOneWidget);
      expect(app.routines.routines.single.name, 'Push');
    });

    testWidgets("from the plan page, a restore that couldn't finish still says so on the tabs",
        (tester) async {
      final app = await pumpApp(tester, onboarded: false);
      await _backupInPicker(tester, app);
      // A later step fails: the workouts are in, not everything else.
      app.backup.addStep('Progress photos', () async => throw const FileSystemException('full'));
      await _tap(tester, find.text('Get started'));
      await _tap(tester, find.text("I'm experienced"));
      await _fromFile(tester);
      await _restorePicked(tester);

      expect(find.byType(PlanPreviewPage), findsNothing);
      expect(find.byType(OnboardingQuestionPage), findsNothing);
      expect(find.byType(MainShell), findsOneWidget);
      expect(find.text('Almost restored'), findsOneWidget, reason: 'not popped with the questions');
      expect(find.textContaining('(Progress photos). Restore the backup again to finish.'),
          findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Almost restored'), findsNothing);
      expect(find.byType(MainShell), findsOneWidget);
      expect(app.routines.routines.single.name, 'Push');
    });

    testWidgets("on a Beginner's plan page too; going back from it changes nothing", (tester) async {
      final app = await pumpApp(tester, onboarded: false, librarySeed: bundledLibrary);
      await _tap(tester, find.text('Get started'));
      await _tap(tester, find.text("I'm new"));
      await _tap(tester, find.text('3'));
      await _tap(tester, find.text('Full gym'));
      expect(find.byType(PlanPreviewPage), findsOneWidget);
      expect(find.text(kImportLabel), findsNothing, reason: "a Beginner's page offers the plan");
      await _fromFile(tester);
      expect(find.byType(BackupScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PlanPreviewPage), findsOneWidget);
      expect(app.training.isOnboarded, isFalse);
      expect(app.routines.routines, isEmpty);
    });

    testWidgets("Restore from a backup's two ways fit 360 × 640 at 200% text", (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, onboarded: false, size: const Size(360, 640));
      await _tap(tester, find.text(kHaveAccountLabel));
      for (final way in ['From your account', 'From a backup file']) {
        await tester.ensureVisible(find.text(way));
        await tester.pumpAndSettle();
        expect(find.text(way).hitTestable(), findsOneWidget, reason: way);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Welcome and the plan page fit 360 × 640 at 200% text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, onboarded: false, size: const Size(360, 640));
      await tester.ensureVisible(find.text(kWelcomeImportLabel));
      await tester.pumpAndSettle();
      expect(find.text(kWelcomeImportLabel).hitTestable(), findsOneWidget);
      expect(tester.getSize(find.widgetWithText(TextButton, kWelcomeImportLabel)).height,
          greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('Get started'));
      await _tap(tester, find.text("I'm experienced"));
      await tester.ensureVisible(find.text(kRestorePrompt));
      await tester.pumpAndSettle();
      expect(find.text(kImportLabel).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Send feedback', () {
    final opened = <Uri>[];
    late bool opens;
    setUp(() {
      opened.clear();
      opens = true;
      HelpLinks.openUrl = (u) async {
        opened.add(u);
        return opens;
      };
    });
    tearDown(() {
      AppInfo.debugFeedbackUrl = null;
      HelpLinks.openUrl = (u) async => false;
    });

    testWidgets('no form in this build: no row, rather than one going nowhere', (tester) async {
      await pumpApp(tester);
      await openSettingsGroup(tester, SettingsGroup.help);
      expect(find.text('Send feedback'), findsNothing);
    });

    testWidgets('Settings › Help opens the form in the browser', (tester) async {
      AppInfo.debugFeedbackUrl = Uri.parse('https://forms.gle/feedback-test');
      await pumpApp(tester);
      await openSettingsGroup(tester, SettingsGroup.help);
      expect(find.text('What works, what doesn\'t, what\'s missing'), findsOneWidget);
      await tester.tap(find.text('Send feedback'));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('https://forms.gle/feedback-test')]);
      expect(find.textContaining('Couldn\'t open the feedback form'), findsNothing);
    });

    testWidgets("says so when it can't open", (tester) async {
      AppInfo.debugFeedbackUrl = Uri.parse('https://forms.gle/feedback-test');
      opens = false;
      await pumpApp(tester);
      await openSettingsGroup(tester, SettingsGroup.help);
      await tester.tap(find.text('Send feedback'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn\'t open the feedback form. Check your connection and try again.'),
          findsOneWidget);
      // A launcher that throws says the same.
      HelpLinks.openUrl = (u) async => throw StateError('no browser');
      await tester.tap(find.text('Send feedback'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Couldn\'t open the feedback form'), findsOneWidget);
    });

    test('the build gives an https page or a mailto: address, nothing else', () {
      expect(AppInfo.parseFeedbackUrl('https://forms.gle/abc'), Uri.parse('https://forms.gle/abc'));
      expect(AppInfo.parseFeedbackUrl('  https://docs.google.com/forms/d/x/viewform '),
          Uri.parse('https://docs.google.com/forms/d/x/viewform'));
      expect(AppInfo.parseFeedbackUrl('mailto:feedback@example.com?subject=Workout%20Tracker'),
          isNotNull);
      for (final bad in ['', 'http://forms.gle/abc', 'forms.gle/abc', 'mailto:', 'https://', 'javascript:alert(1)']) {
        expect(AppInfo.parseFeedbackUrl(bad), isNull, reason: bad);
      }
      expect(AppInfo.feedbackUrl, isNull, reason: 'no FEEDBACK_URL in the test build');
    });
  });
}
