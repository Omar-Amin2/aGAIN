// The Strong / Hevy import flow in the running app: Settings › Data opens
// it, a picked file goes through review (units, matches, the mapping sheet,
// routines), the import, the report and Undo.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/screens/import/import_mapping_sheet.dart';
import 'package:workout_tracker/screens/import/workout_import_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/services/document_picker.dart';
import 'package:workout_tracker/services/import/import_service.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/session_tile.dart'
    show showSessionDetail;

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

PickedDocument _doc(String name, [String? text]) => PickedDocument(
      name: name,
      bytes: text == null
          ? Uint8List.fromList(utf8.encode(File('test/fixtures/import/$name').readAsStringSync().replaceAll('\r\n', '\n')))
          : Uint8List.fromList(utf8.encode(text)),
    );

Future<int> _count(Database db, String table) async =>
    (await db.rawQuery('SELECT COUNT(*) AS n FROM $table')).single['n'] as int;

/// Opens the import screen from Settings › Data.
Future<void> _openImport(WidgetTester tester) async {
  await openSettingsGroup(tester, SettingsGroup.data);
  await tester.ensureVisible(find.text('Import from Strong or Hevy'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Import from Strong or Hevy'));
  await tester.pumpAndSettle();
  expect(find.byType(WorkoutImportScreen), findsOneWidget);
  expect(find.text(kImportPrompt), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _chooseFile(WidgetTester tester, AppHarness app, PickedDocument doc) async {
  app.picker.next = doc;
  await _tap(tester, find.text('Choose CSV file'));
}

/// An importer that holds after its first chunk until [gate] opens.
class _GatedImportService extends ImportService {
  _GatedImportService(super.db) : super(runInBackground: runInPlace);

  final gate = Completer<void>();

  @override
  Future<ImportReport> run(ImportPlan plan,
          {Map<String, Exercise> library = const {},
          int Function(Exercise? exercise)? restFor,
          FutureOr<void> Function(int done, int total)? onProgress,
          ImportCancellation? cancellation}) =>
      super.run(plan, library: library, restFor: restFor, cancellation: cancellation,
          onProgress: (done, total) async {
        await onProgress?.call(done, total);
        if (!gate.isCompleted) await gate.future;
      });
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a Hevy file: review, fix a match, import, see it in History, undo', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_sample.csv'));

    expect(find.text('Hevy export'), findsOneWidget);
    expect(find.text('hevy_sample.csv'), findsOneWidget);
    expect(find.text('1 new workout · 4 sets · Dec 2025'), findsOneWidget);
    expect(find.text('Exercises (4)'), findsOneWidget);
    expect(find.text('Leg Press (Machine)'), findsOneWidget);
    expect(find.text('Matched'), findsWidgets);
    expect(find.textContaining('Were these weights'), findsNothing, reason: 'Hevy says kg');

    // Only what needs a look.
    await _tap(tester, find.textContaining('Needs check ('));
    expect(find.text('Crunch (Weighted)'), findsOneWidget);
    expect(find.text('Leg Press (Machine)'), findsNothing);

    // Point it at another exercise through the library search.
    await _tap(tester, find.text('Crunch (Weighted)'));
    expect(find.byType(ImportMappingSheet), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Search the library'), 'bench');
    await tester.pumpAndSettle();
    // One tap picks it: the sheet closes with it.
    await _tap(tester, find.text('Barbell Bench Press'));
    expect(find.byType(ImportMappingSheet), findsNothing);
    expect(find.text('Nothing to check here.'), findsOneWidget, reason: 'now chosen');
    await _tap(tester, find.textContaining('All ('));
    expect(find.text('Barbell Bench Press'), findsOneWidget);

    await _tap(tester, find.text('Import 1 workout'));
    expect(find.text('Imported 1 workout'), findsOneWidget);
    expect(find.textContaining('4 sets'), findsOneWidget);
    expect(app.history.sessions.single.name, 'Morning workout');
    final crunch = app.history.allSets.where((s) => s.actualWeight == 10).single;
    expect(crunch.exerciseId, 'seed-bench-press', reason: 'the lifter\'s choice');
    expect(app.library.all.where((e) => e.isCustom), hasLength(2),
        reason: 'the assisted pull-up and the shoulder press are new');

    // Undo from the report.
    await _tap(tester, find.text('Undo import'));
    await _tap(tester, find.text('Undo import').last);
    expect(find.text('Import undone'), findsOneWidget);
    expect(find.text('Import undone: 1 workout removed.'), findsOneWidget);
    expect(app.history.sessions, isEmpty);
    expect(app.library.all.where((e) => e.isCustom), isEmpty);
    expect(await _count(app.db.db, 'import_batches'), 0);

    await _tap(tester, find.text('Done'));
    expect(find.byType(WorkoutImportScreen), findsNothing);
  });

  testWidgets('a guess is named at the import, confirmed with one tap, and listed in the report',
      (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_sample.csv'));
    expect(find.text('Best guesses: 1 exercise'), findsOneWidget, reason: 'by the Import button');
    await _tap(tester, find.text('Review'));
    expect(find.text('Crunch (Weighted)'), findsOneWidget);
    expect(find.text('Leg Press (Machine)'), findsNothing, reason: 'only the guesses');

    // The report lists a guess imported as it was, by Undo.
    await _tap(tester, find.text('Import 1 workout'));
    expect(find.text('Imported with a best guess (1)'), findsOneWidget);
    expect(find.textContaining('Crunch (Weighted) → '), findsOneWidget);
    expect(find.text('Undo import'), findsOneWidget);
  });

  testWidgets('a tap on the guess already chosen confirms it', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_sample.csv'));
    await _tap(tester, find.text('Crunch (Weighted)'));
    final current = find.ancestor(
        of: find.descendant(of: find.byType(ImportMappingSheet), matching: find.byIcon(Icons.check_rounded)),
        matching: find.byType(ListTile));
    await _tap(tester, current);
    expect(find.byType(ImportMappingSheet), findsNothing);
    expect(find.text('Needs check (0)'), findsOneWidget);
    expect(find.text('Best guesses: 1 exercise'), findsNothing);
  });

  testWidgets('back from a review with matches picked asks before forgetting them', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_sample.csv'));
    await _tap(tester, find.text('Crunch (Weighted)'));
    await tester.enterText(find.widgetWithText(TextField, 'Search the library'), 'bench');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Barbell Bench Press'));

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Discard your matches?'), findsOneWidget);
    expect(find.text('The exercise matches you changed (1 exercise) aren\'t saved until you import.',
        ),
        findsOneWidget,
      );
    await _tap(tester, find.text('Cancel'));
    expect(find.text('Hevy export'), findsOneWidget, reason: 'still the review');
    expect(find.text('Barbell Bench Press'), findsOneWidget, reason: 'the pick kept');

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(TextButton, 'Discard matches'));
    expect(find.text('Choose CSV file'), findsOneWidget, reason: 'the start page');
  });

  testWidgets('Welcome offers the import before the first workout', (tester) async {
    final app = await pumpApp(tester, onboarded: false);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await _tap(tester, find.text(kWelcomeImportLabel));
    expect(find.byType(WorkoutImportScreen), findsOneWidget);
    await _chooseFile(tester, app, _doc('hevy_kg.csv'));
    await _tap(tester, find.text('Import 2 workouts'));
    await _tap(tester, find.text('Done'));
    expect(find.byType(WelcomeScreen), findsOneWidget, reason: 'back where the lifter was');
    expect(app.history.sessions, hasLength(2));
    expect(app.training.isOnboarded, isFalse, reason: 'Start training still comes next');
    await _tap(tester, find.text('Get started'));
    expect(find.text('How much have you lifted before?'), findsOneWidget);
    await _tap(tester, find.text('Skip'));
    expect(find.byType(WelcomeScreen), findsNothing);
    expect(app.history.sessions, hasLength(2), reason: 'the imported workouts are still there');
  });

  testWidgets('imported workouts show their own title in History', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_kg.csv'));
    await _tap(tester, find.text('Import 2 workouts'));
    await _tap(tester, find.text('Done'));
    // Out of Settings (its header has scrolled away).
    await leaveSettings(tester);
    await openProgress(tester, ProgressSegment.history);
    final session = app.history.sessions.first;
    unawaited(
      showSessionDetail(tester.element(find.byType(HistoryScreen)), session),
    );
    await tester.pumpAndSettle();
    expect(find.text(session.name ?? 'Freeform workout'),
        findsOneWidget);
  });

  testWidgets('History shows an imported workout\'s notes and its run as a set, at 1.3',
      (tester) async {
    final app = await pumpApp(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_kg.csv'));
    expect(find.textContaining('will be kept'), findsNothing, reason: 'the run is a set now (p8b)');
    await _tap(tester, find.text('Import 2 workouts'));
    expect(find.textContaining('kept in the workout\'s notes', skipOffstage: false), findsNothing);
    expect(find.textContaining('Left out'), findsOneWidget, reason: 'the empty plank row');
    await _tap(tester, find.text('Done'));
    await leaveSettings(tester);
    await openProgress(tester, ProgressSegment.history);
      final session = app.history.sessions.singleWhere((s) => s.name == 'Legs');
      unawaited(
        showSessionDetail(tester.element(find.byType(HistoryScreen)), session),
      );
      await tester.pumpAndSettle();

    expect(find.text('Notes'), findsOneWidget);
    final notes = tester.widget<SelectableText>(find.byType(SelectableText)).data!;
    expect(notes, startsWith('Quads "on fire".\nNext time: more depth'));
    expect(notes, contains('Squat (Barbell): Belt from set 2'));
    expect(notes, isNot(contains('kept as a note')));
    expect(find.text('3.2 km · 20:00'), findsOneWidget, reason: 'the run, as History shows a cardio set');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a workout the file gives no length shows "—" in History', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(
        tester,
        app,
        _doc('no_end.csv',
            'title,start_time,end_time,exercise_title,set_type,weight_kg,reps\n'
            'Upper,15 Jan 2024 07:05,,Bench Press (Barbell),normal,80,5\n',
      ),
    );
    await _tap(tester, find.text('Import 1 workout'));
    expect(app.history.sessions.single.durationSeconds, 0);
    await _tap(tester, find.text('Done'));
    await leaveSettings(tester);
    await openProgress(tester, ProgressSegment.history);
    final session = app.history.sessions.single;
    unawaited(
      showSessionDetail(tester.element(find.byType(HistoryScreen)), session),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('· —'),
      findsOneWidget,
      reason: 'the detail keeps its missing length',
    );
    expect(find.textContaining('0 min'), findsNothing);
  });

  testWidgets('dates in another language: the error offers the steps to export in English',
      (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    // Months the import has no names for (CJK writes them with digits).
    await _chooseFile(
        tester,
        app,
        _doc('zh.csv',
            'title,start_time,end_time,exercise_title,set_type,weight_kg,reps\n'
            '上肢,"2025年12月22日 08:00","2025年12月22日 09:00",卧推,normal,80,5\n',
        ),
      );
    expect(find.textContaining('Couldn\'t read the date "2025年12月22日 08:00"'), findsOneWidget);
    await _tap(tester, find.text('How to export in English'));
    expect(find.text('Export in English'), findsOneWidget);
    expect(find.textContaining('export your workouts again'), findsOneWidget);
    await _tap(tester, find.text('Got it'));
    expect(find.text('Export in English'), findsNothing);

    // A readable file clears the help with the error.
    await _chooseFile(tester, app, _doc('hevy_kg.csv'));
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('How to export in English'), findsNothing);
  });

  testWidgets('a Hevy file with French months imports', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(
        tester,
        app,
        _doc('fr.csv',
            'title,start_time,end_time,exercise_title,set_type,weight_kg,reps\n'
            'Haut,"22 déc. 2025, 08:00","22 déc. 2025, 09:00",Développé couché,normal,80,5\n',
      ),
    );
    await _tap(tester, find.text('Import 1 workout'));
    expect(app.history.sessions.single.date, DateTime(2025, 12, 22, 8));
  });

  testWidgets('some dates unreadable: the review names them and offers the help before importing',
      (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(
        tester,
        app,
        _doc('mixed.csv',
            'title,start_time,end_time,exercise_title,set_type,weight_kg,reps\n'
            'Upper,"22 Dec 2025, 08:00","22 Dec 2025, 09:00",Bench Press (Barbell),normal,80,5\n'
            'Upper,"2025年12月23日 08:00","2025年12月23日 09:00",Bench Press (Barbell),normal,80,5\n',
        ),
      );
    expect(find.textContaining('1 row with a date that couldn\'t be read ("2025年12月23日 08:00")',
        ),
        findsOneWidget,
      );
    await _tap(tester, find.text('How to export in English'));
    expect(find.text('Export in English'), findsOneWidget);
    await _tap(tester, find.text('Got it'));
    expect(app.history.sessions, isEmpty, reason: 'nothing imported yet');
  });

  testWidgets("from Welcome, a file without units starts on the phone's unit, not written", (tester) async {
    const zones = MethodChannel('flutter_timezone');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(zones, (_) async => 'America/New_York');
    addTearDown(() => messenger.setMockMethodCallHandler(zones, null));
    final app = await pumpApp(tester, onboarded: false);
    await _tap(tester, find.text(kWelcomeImportLabel));
    await _chooseFile(tester, app, _doc('strong_classic.csv'));
    expect(find.text('Were these weights in kg or lb?'), findsOneWidget);
    expect(tester.widget<SegmentedButton<WeightUnit>>(find.byType(SegmentedButton<WeightUnit>)).selected,
        {WeightUnit.lb}, reason: 'English (US) in New York');
    expect(app.settings.unitChosen, isFalse, reason: 'the plan page still offers it');
  });

  testWidgets('a Strong file without units asks kg or lb, with a sample set', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('strong_classic.csv'));
    expect(find.text('Were these weights in kg or lb?'), findsOneWidget);
    expect(find.textContaining('Bench Press (Barbell), 60 × 10'), findsOneWidget);
    await _tap(tester, find.text('lb'));
    await _tap(tester, find.text('Import 3 workouts'));
    final heaviest = app.history.allSets.map((s) => s.actualWeight).reduce((a, b) => a > b ? a : b);
    expect(heaviest, closeTo(180 / 2.2046226218, 1e-9), reason: '180 lb deadlift');
    expect(find.textContaining('kept in the workout\'s notes'), findsNothing,
        reason: 'the plank and the run are sets (p8b)');
    expect([for (final s in app.history.allSets) if (s.actualReps == 0) (s.durationSeconds, s.distanceM?.round())],
        unorderedEquals([(60, null), (1800, 8047)]),
        reason: 'a 60 s hold, and 5 mi in 30:00 (distances in lb files are miles)');
  });

  testWidgets('a file that is not an export says so, and nothing changes', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('notes.txt', 'shopping list\neggs, milk\n'));
    expect(find.textContaining("This doesn't look like a Strong or Hevy export"), findsOneWidget);
    expect(find.text('Choose CSV file'), findsOneWidget);
    expect(await _count(app.db.db, 'workout_sessions'), 0);

    // A closed picker changes nothing either.
    app.picker.next = null;
    await _tap(tester, find.text('Choose CSV file'));
    expect(app.picker.picks, 2);
    expect(find.text('Choose CSV file'), findsOneWidget);
  });

  testWidgets('importing the same file again finds nothing new; Earlier imports can be undone',
      (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_kg.csv'));
    await _tap(tester, find.text('Import 2 workouts'));
    await _tap(tester, find.text('Done'));

    await _tap(tester, find.text('Import from Strong or Hevy'));
    expect(find.text('Earlier imports'), findsOneWidget);
    expect(find.text('From Hevy · 2 workouts'), findsOneWidget);
    await _chooseFile(tester, app, _doc('hevy_kg.csv'));
    expect(find.text('Everything in this file is already on this phone.'), findsOneWidget);
    expect(find.text('Choose another file'), findsOneWidget);
    expect(find.textContaining('Import 0'), findsNothing);

    // Back from the review goes to the start page, not out.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Earlier imports'), findsOneWidget);
    await _tap(tester, find.widgetWithText(GlassButton, 'Undo'));
    await _tap(tester, find.text('Undo import'));
    expect(find.text('Earlier imports'), findsNothing);
    expect(app.history.sessions, isEmpty);
  });

  testWidgets('a name can become a new exercise with its own name and group', (tester) async {
    final app = await pumpApp(tester);
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_sample.csv'));
    await _tap(tester, find.text('Pull Up (Assisted)'));
    expect(find.textContaining('Its weight is assistance'), findsOneWidget);
    await _tap(tester, find.text('Create a new exercise'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Assisted Pull-Up Machine');
    await _tap(tester, find.text('Use this'));
    expect(find.text('New exercise · Back · Machine'), findsOneWidget);
    await _tap(tester, find.text('Import 1 workout'));
    final created = app.library.all.singleWhere((e) => e.name == 'Assisted Pull-Up Machine');
    expect((created.isCustom, created.muscleGroup), (true, 'Back'));
  });

  testWidgets('routines from frequent titles, on by default', (tester) async {
    final app = await pumpApp(tester);
    final rows = ['Date,Workout Name,Exercise Name,Set Order,Weight,Reps'];
    for (var d = 1; d <= 3; d++) {
      rows.add('2024-03-0$d 18:00:00,Push Day,Bench Press (Barbell),1,100,5');
    }
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('push.csv', '${rows.join('\n')}\n'));
    expect(find.text('Create routines from your frequent workouts'), findsOneWidget);
    expect(find.textContaining('Push Day. Each is built'), findsOneWidget);
    await _tap(tester, find.text('Import 3 workouts'));
    expect(find.textContaining('1 routine created'), findsOneWidget);
    expect(app.routines.routines.single.name, 'Push Day');
    expect(app.history.sessions.every((s) => s.routineId == app.routines.routines.single.id),
        isTrue);
  });

  testWidgets('progress while importing, and Stop keeps what was written', (tester) async {
    late _GatedImportService gated;
    final app = await pumpApp(tester, importService: (db) => gated = _GatedImportService(db));
    final rows = ['Date,Workout Name,Exercise Name,Set Order,Weight,Reps'];
    final start = DateTime(2020, 1, 1, 7);
    for (var w = 0; w < 250; w++) {
      final d = start.add(Duration(days: w));
      final date = '${d.year}-${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')} 07:00:00';
      rows.add('$date,Workout ${w % 5},Squat (Barbell),1,100,5');
    }
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('big.csv', '${rows.join('\n')}\n'));
    await tester.tap(find.text('Import 250 workouts'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Imported 100 of 250 workouts…'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, 0.4);
    // Leaving now isn't allowed: the import finishes its chunk first.
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    expect(find.byType(WorkoutImportScreen), findsOneWidget);
    expect(find.text('Stop the import first.'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pump();
    expect(find.text('Stopping after this batch…'), findsOneWidget);
    gated.gate.complete();
    await tester.pumpAndSettle();

    expect(find.textContaining('Stopped before the end'), findsOneWidget);
    expect(find.text('Imported 100 workouts'), findsOneWidget);
    expect(app.history.sessions, hasLength(100));
    expect(app.routines.routines, isEmpty, reason: 'a stopped import makes no routines');
  });

  testWidgets('the review and the report fit a small phone at text scale 1.3', (tester) async {
    final app = await pumpApp(tester, size: const Size(360, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('strong_classic.csv'));
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _tap(tester, find.text('Import 3 workouts'));
    expect(tester.takeException(), isNull);
    expect(find.byType(PrimaryButton), findsOneWidget);
  });

  group('text contrast (4.5:1) in every palette', () {
    // P2's Chalk too: the plate yellow "Check" was 1.6:1 there.
    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('${palette.name} (${palette.brightness.name}): the review list and the '
          'mapping sheet', (tester) async {
        final app = await pumpApp(tester, prefs: {
          'settings.theme': palette.id,
          SettingsController.themeModeKey: palette.brightness.name,
        });
        await _openImport(tester);
        await _chooseFile(tester, app, _doc('hevy_sample.csv'));
        final shown = tester.element(find.byType(WorkoutImportScreen)).palette;
        expect((shown.id, shown.brightness), (palette.id, palette.brightness));
        for (final status in ['Matched', 'Check', 'New']) {
          expectReadableText(tester, find.text(status), palette);
        }
        // The Check icon: 3:1, as any icon that carries meaning.
        final icon = tester.widget<Icon>(find.byIcon(Icons.help_outline_rounded).first);
        for (final s in surfaces(palette).entries) {
          expect(contrast(icon.color!, s.value), greaterThanOrEqualTo(3.0),
              reason: 'the Check icon on ${s.key}');
        }

        await _tap(tester, find.text('Pull Up (Assisted)'));
        expect(find.byType(ImportMappingSheet), findsOneWidget);
        expectReadableText(tester, find.textContaining('Its weight is assistance'), palette);
        expectReadableText(tester, find.textContaining('in this file'), palette);
      });
    }
  });

  testWidgets('the mapping sheet tiles are labelled for screen readers', (tester) async {
    final app = await pumpApp(tester);
    final handle = tester.ensureSemantics();
    await _openImport(tester);
    await _chooseFile(tester, app, _doc('hevy_sample.csv'));
    expect(
        find.bySemanticsLabel(RegExp(r'^Leg Press \(Machine\), 1 set, imports as Leg Press, matched$',
        ),
      ),
      findsOneWidget,
    );
    handle.dispose();
  });
}
