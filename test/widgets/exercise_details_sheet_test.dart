import 'dart:async';
import 'dart:convert';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/services/photo_service.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/exercise_details_sheet.dart';
import 'package:workout_tracker/widgets/undo_snack.dart';

import '../support/harness.dart';
import '../support/workouts.dart';

const _squat = 'seed-back-squat';

// The details sheet's setup (single side, notes, machine photo) moved to
// the exercise detail's How to tab (P8, hevy-reference H18), which
// `showExerciseDetails` opens; these are its tests, on the screen.

/// Opens Back Squat's details (the detail screen on How to) over the shell.
Future<void> _openSheet(WidgetTester tester, AppHarness app) async {
  unawaited(showExerciseDetails(
      tester.element(find.byType(MainShell)), app.library.find(_squat)!));
  await tester.pumpAndSettle();
  expect(find.text('Notes'), findsOneWidget);
}

Finder get _notes =>
    find.descendant(of: find.byType(ExerciseDetailScreen), matching: find.byType(TextField));

/// Closes the screen the way Back does.
Future<void> _closeSheet(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
  await tester.pumpAndSettle();
  expect(find.byType(ExerciseDetailScreen), findsNothing);
}

/// The library picker: hands back a new file each time.
class _Picker extends ImagePicker {
  _Picker() : dir = Directory.systemTemp.createTempSync('wt_machine_picker');
  final Directory dir;
  var _n = 0;

  @override
  bool supportsImageSource(ImageSource source) => true;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async =>
      XFile((File(p.join(dir.path, 'picked_${_n++}.jpg'))..writeAsStringSync('new $_n')).path);
}

/// Back Squat's machine photo, as a file under the documents folder.
Future<String> _photo(AppHarness app, String name) async {
  final relative = p.join(PhotoService.folder, name);
  File(p.join(app.documents.path, relative))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(name);
  await app.library.setPhoto(_squat, relative);
  return relative;
}

File _onDisk(AppHarness app, String relative) => File(p.join(app.documents.path, relative));

File _aside(AppHarness app, String relative) =>
    File(p.join(app.documents.path, PhotoService.removedFolder, p.basename(relative)));

/// Back Squat as stored in the database, not the store's copy.
Future<Exercise> _stored(AppHarness app) async =>
    (await ExerciseRepository(app.db.db).getAll()).singleWhere((e) => e.id == _squat);

void main() {
  testWidgets('notes save 600 ms after typing stops', (tester) async {
    final app = await pumpApp(tester);
    await _openSheet(tester, app);
    expect(find.text('Save notes'), findsNothing, reason: 'there is no button to forget');

    await tester.enterText(_notes, 'Seat on 4');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(_notes, 'Seat on 4, pins at 6');
    await tester.pump(const Duration(milliseconds: 500));
    expect((await _stored(app)).notes, isNull, reason: 'each keystroke restarts the wait');

    await tester.pump(const Duration(milliseconds: 100));
    expect((await _stored(app)).notes, 'Seat on 4, pins at 6');
    expect(app.library.find(_squat)!.notes, 'Seat on 4, pins at 6');
  });

  testWidgets('a note cleared comes back with Undo once the screen closes (UX round 1)', (tester) async {
    final app = await pumpApp(tester);
    final squat = app.library.find(_squat)!;
    await app.library.setDetails(_squat, notes: 'Pins on 6', isUnilateral: squat.isUnilateral, weakerSide: null);
    await _openSheet(tester, app);
    await tester.enterText(_notes, '  ');
    await _closeSheet(tester);
    expect((await _stored(app)).notes ?? '', isEmpty, reason: 'cleared, as typed');
    expect(find.text('Cleared the note for Back Squat'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((await _stored(app)).notes, 'Pins on 6');

    // Changed, not cleared: nothing to undo.
    await _openSheet(tester, app);
    await tester.enterText(_notes, 'Pins on 5');
    await _closeSheet(tester);
    await tester.pumpAndSettle();
    expect(find.text('Cleared the note for Back Squat'), findsNothing);
    expect((await _stored(app)).notes, 'Pins on 5');
  });

  testWidgets('closing the screen right after typing still saves the notes', (tester) async {
    final app = await pumpApp(tester);
    await _openSheet(tester, app);

    await tester.enterText(_notes, 'Wide grip');
    await tester.pump(const Duration(milliseconds: 100));
    await _closeSheet(tester);
    expect((await _stored(app)).notes, 'Wide grip');

    // Reopening shows them.
    await _openSheet(tester, app);
    expect(find.text('Wide grip'), findsOneWidget);
  });

  testWidgets('notes and the single-side switch changed together both stick', (tester) async {
    final app = await pumpApp(tester);
    await _openSheet(tester, app);

    await tester.enterText(_notes, 'Left leg first');
    await tester.tap(find.text('Log each side separately'));
    await tester.pump(const Duration(milliseconds: 700));
    // The side picker it shows measures itself a frame later (F123).
    await tester.pumpAndSettle();
    var stored = await _stored(app);
    expect(stored.notes, 'Left leg first');
    expect(stored.isUnilateral, isTrue);

    // The other order, closing at once: the switch, then more notes.
    await tester.tap(find.text('Log each side separately'));
    await tester.enterText(_notes, 'Left leg first, slow down');
    await _closeSheet(tester);
    stored = await _stored(app);
    expect(stored.notes, 'Left leg first, slow down');
    expect(stored.isUnilateral, isFalse);
  });

  testWidgets('a failed autosave says so, and trying again saves', (tester) async {
    late FlakyExerciseRepository repo;
    final app = await pumpApp(tester,
        exerciseRepository: (db) => repo = FlakyExerciseRepository(db)..failUpdate = true);
    await _openSheet(tester, app);

    await tester.enterText(_notes, 'Pins at 3');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Couldn\'t save your notes.'), findsOneWidget);
    expect(app.library.find(_squat)!.notes, isNull);

    repo.failUpdate = false;
    await tester.tap(find.byTooltip('Try saving the notes again'));
    await tester.pump();
    expect(find.text('Couldn\'t save your notes.'), findsNothing);
    expect((await _stored(app)).notes, 'Pins at 3');
  });

  testWidgets('a failed save on close is reported once the screen is gone', (tester) async {
    final app = await pumpApp(tester,
        exerciseRepository: (db) => FlakyExerciseRepository(db)..failUpdate = true);
    await _openSheet(tester, app);

    await tester.enterText(_notes, 'Pins at 3');
    await _closeSheet(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Couldn\'t save your notes for Back Squat.'), findsOneWidget);
    expect(app.library.find(_squat)!.notes, isNull);
  });

  testWidgets('unsaved notes failing as the whole app closes report nothing', (tester) async {
    final app = await pumpApp(tester,
        exerciseRepository: (db) => FlakyExerciseRepository(db)..failUpdate = true);
    await _openSheet(tester, app);
    await tester.enterText(_notes, 'Pins at 3');
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Couldn\'t save your notes.'), findsOneWidget);
    // The test ends with the screen open: tearing the app down disposes it,
    // its last save fails, and there is no page left for a snackbar.
  });

  testWidgets('an autosave still running when the screen closes reports its failure',
      (tester) async {
    late FlakyExerciseRepository repo;
    final app = await pumpApp(tester,
        exerciseRepository: (db) => repo = FlakyExerciseRepository(db)..updateGate = Completer());
    await _openSheet(tester, app);

    await tester.enterText(_notes, 'Pins at 3');
    await tester.pump(const Duration(milliseconds: 600)); // the save starts, and waits
    await _closeSheet(tester);
    expect(find.text('Couldn\'t save your notes for Back Squat.'), findsNothing);

    repo.failUpdate = true;
    repo.updateGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Couldn\'t save your notes for Back Squat.'), findsOneWidget);
  });

  testWidgets('the header: name, a star, muscle, equipment and level', (tester) async {
    final app = await pumpApp(tester,
        seed: (db) =>
            db.update('exercises', {'level': 'beginner'}, where: 'id = ?', whereArgs: [_squat]));
    // The header is the Summary's.
    unawaited(openExerciseDetail(tester.element(find.byType(MainShell)), app.library.find(_squat)!));
    await tester.pumpAndSettle();
    final sheet = find.byType(ExerciseDetailScreen);
    expect(find.descendant(of: sheet, matching: find.text('Legs')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Barbell')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Beginner')), findsOneWidget);

    await tester.tap(find.byTooltip('Add Back Squat to favorites'));
    await tester.pump();
    expect(app.favorites.contains(_squat), isTrue);
    expect(find.byTooltip('Remove Back Squat from favorites'), findsOneWidget);
  });

  testWidgets("the star's top edge is the star's: no sheet X over it (UX round 1 review)", (tester) async {
    final app = await pumpApp(tester);
    await _openSheet(tester, app);
    final star = tester.getRect(find.byTooltip('Add Back Squat to favorites'));
    // A screen since the merge with P8: Back closes it, and no sheet's X
    // sits over its bar.
    expect(find.byTooltip('Close'), findsNothing);
    await tester.tapAt(Offset(star.right - 4, star.top + 1));
    await tester.pumpAndSettle();
    expect(app.favorites.contains(_squat), isTrue);
    expect(find.text('Notes'), findsOneWidget, reason: 'the screen stays open');
  });

  // The sheet showed its Undo in an `UndoBanner` (its barrier covered the
  // snackbars). The How to tab is a screen, so it is the app's one Undo
  // snackbar (`showUndoSnack`), which stays on the screen underneath when
  // the detail closes.
  group('Remove photo has Undo (UX round 1 review)', () {
    Finder snack(String text) => find.descendant(of: find.byType(SnackBar), matching: find.text(text));

    // The How to tab is a lazy list: scroll the button into it.
    Future<void> reveal(WidgetTester tester, Finder f) async {
      // Its list is the screen's first vertical scrollable (a note field's
      // own is inside it).
      final list = find
          .descendant(
            of: find.byType(ExerciseDetailScreen),
            matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down),
          )
          .first;
      await tester.scrollUntilVisible(f, 200, scrollable: list);
      await tester.pumpAndSettle();
    }

    Future<void> tapInSheet(WidgetTester tester, String label) async {
      final f = find.text(label);
      await reveal(tester, f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    testWidgets('the photo goes, its file aside (in no backup); Undo puts it back', (tester) async {
      final app = await pumpApp(tester);
      final rack = await _photo(app, 'rack.jpg');
      await _openSheet(tester, app);
      await tapInSheet(tester, 'Remove photo');
      expect(app.library.find(_squat)!.machinePhotoUrl, isNull);
      expect((await _stored(app)).machinePhotoUrl, isNull);
      expect(_onDisk(app, rack).existsSync(), isFalse, reason: 'out of the folder a backup carries');
      expect(_aside(app, rack).existsSync(), isTrue, reason: 'kept for Undo');
      expect(snack('Photo removed').hitTestable(), findsOneWidget, reason: 'the app\'s Undo snackbar');

      await tester.tap(snack('Undo'));
      await tester.pumpAndSettle();
      expect(snack('Photo removed'), findsNothing);
      expect(app.library.find(_squat)!.machinePhotoUrl, rack);
      expect((await _stored(app)).machinePhotoUrl, rack);
      expect(_onDisk(app, rack).readAsStringSync(), 'rack.jpg', reason: 'the same file');
      expect(_aside(app, rack).existsSync(), isFalse);
      expect(find.text('Remove photo'), findsOneWidget);
    });

    testWidgets('left alone, the file goes after 5 s; closed, its Undo still works underneath', (tester) async {
      final app = await pumpApp(tester);
      final rack = await _photo(app, 'rack.jpg');
      await _openSheet(tester, app);
      await tapInSheet(tester, 'Remove photo');
      await tester.pump(kUndoDuration + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(snack('Photo removed'), findsNothing);
      expect(_aside(app, rack).existsSync(), isFalse);
      expect(_onDisk(app, rack).existsSync(), isFalse);

      // Closed with the Undo up: it moves to the screen underneath, and
      // still puts the photo back on the exercise.
      final seat = await _photo(app, 'seat.jpg');
      await tester.pumpAndSettle();
      await tapInSheet(tester, 'Remove photo');
      await _closeSheet(tester);
      expect(snack('Photo removed'), findsOneWidget);
      await tester.tap(snack('Undo'));
      await tester.pumpAndSettle();
      expect(app.library.find(_squat)!.machinePhotoUrl, seat);
      expect(_onDisk(app, seat).existsSync(), isTrue);

      // Closed and left alone: the file goes once the snackbar does.
      await _openSheet(tester, app);
      await tapInSheet(tester, 'Remove photo');
      await _closeSheet(tester);
      await tester.pump(kUndoDuration + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(_aside(app, seat).existsSync(), isFalse, reason: 'its Undo went with the snackbar');
      expect(_onDisk(app, seat).existsSync(), isFalse);
      expect(app.library.find(_squat)!.machinePhotoUrl, isNull);
    });

    testWidgets('a photo replaced: the old one comes back with Undo, the new one goes', (tester) async {
      final picker = _Picker();
      addTearDown(() => picker.dir.deleteSync(recursive: true));
      final app = await pumpApp(tester, imagePicker: picker);
      final rack = await _photo(app, 'rack.jpg');
      await _openSheet(tester, app);
      await reveal(tester, find.text('From library'));
      await tester.tap(find.text('From library'));
      // The picked file is copied in for real (its spinner turns meanwhile).
      for (var i = 0; i < 20 && find.text('Photo replaced').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final now = app.library.find(_squat)!.machinePhotoUrl!;
      expect(now, isNot(rack));
      expect(find.text('Photo replaced'), findsOneWidget);
      expect(_aside(app, rack).existsSync(), isTrue);

      await tester.tap(snack('Undo'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(app.library.find(_squat)!.machinePhotoUrl, rack);
      expect(_onDisk(app, rack).existsSync(), isTrue);
      expect(_onDisk(app, now).existsSync(), isFalse, reason: 'the new one is deleted');
    });

    /// Taps From library and waits for the picked file to be copied in.
    Future<void> pickFromLibrary(WidgetTester tester, AppHarness app) async {
      final before = app.library.find(_squat)!.machinePhotoUrl;
      await reveal(tester, find.text('From library'));
      // Pressed as such: at the list's end on this 800 dp screen the
      // snackbar lies over it, and a tap there would be its Undo's.
      tester.widget<GlassButton>(find.widgetWithText(GlassButton, 'From library')).onPressed!();
      for (var i = 0; i < 20 && app.library.find(_squat)!.machinePhotoUrl == before; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }

    testWidgets("removed, then a new photo: the Remove's Undo goes first, and the new photo stays (merge review)",
        (tester) async {
      final picker = _Picker();
      addTearDown(() => picker.dir.deleteSync(recursive: true));
      final app = await pumpApp(tester, imagePicker: picker);
      final rack = await _photo(app, 'rack.jpg');
      await _openSheet(tester, app);
      await tapInSheet(tester, 'Remove photo');
      expect(snack('Photo removed'), findsOneWidget);

      // Within its 5 s: as the details sheet did, the Undo is made real
      // (the old file goes) before the new photo goes on, so no Undo is
      // left to put the old one back over it.
      await pickFromLibrary(tester, app);
      final now = app.library.find(_squat)!.machinePhotoUrl!;
      expect(now, isNot(rack));
      expect(snack('Photo removed'), findsNothing);
      expect(find.widgetWithText(SnackBarAction, 'Undo'), findsNothing, reason: 'nothing was replaced');
      expect(_aside(app, rack).existsSync(), isFalse, reason: 'its Undo went, so its file did');
      expect(_onDisk(app, now).existsSync(), isTrue);
      await tester.pump(kUndoDuration + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(app.library.find(_squat)!.machinePhotoUrl, now);
      expect(_onDisk(app, now).existsSync(), isTrue);
    });

    testWidgets("an Undo still up from the page before doesn't delete a photo put on since (merge review)",
        (tester) async {
      final picker = _Picker();
      addTearDown(() => picker.dir.deleteSync(recursive: true));
      final app = await pumpApp(tester, imagePicker: picker);
      final rack = await _photo(app, 'rack.jpg');
      await _openSheet(tester, app);
      await tapInSheet(tester, 'Remove photo');
      // Closed with its Undo up, and opened again: this page didn't show
      // that Undo, which stays on screen.
      await _closeSheet(tester);
      await _openSheet(tester, app);
      await pickFromLibrary(tester, app);
      final now = app.library.find(_squat)!.machinePhotoUrl!;
      expect(snack('Photo removed'), findsOneWidget);

      await tester.tap(snack('Undo'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      // The newer photo wins: it stays, and the old one goes for good.
      expect(app.library.find(_squat)!.machinePhotoUrl, now);
      expect((await _stored(app)).machinePhotoUrl, now);
      expect(_onDisk(app, now).existsSync(), isTrue);
      expect(_aside(app, rack).existsSync(), isFalse);
      expect(_onDisk(app, rack).existsSync(), isFalse);
    });

    test('a launch deletes what an Undo never came for', () {
      final docs = Directory.systemTemp.createTempSync('wt_machine_aside');
      addTearDown(() => docs.deleteSync(recursive: true));
      final photos = PhotoService.forTesting(docs);
      File(p.join(docs.path, PhotoService.folder, 'a.jpg'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('a');
      photos.setAside(p.join(PhotoService.folder, 'a.jpg'));
      expect(Directory(p.join(docs.path, PhotoService.removedFolder)).listSync(), hasLength(1));
      photos.emptyRemoved();
      expect(Directory(p.join(docs.path, PhotoService.removedFolder)).existsSync(), isFalse);
      expect(Directory(p.join(docs.path, PhotoService.folder)).listSync(), isEmpty);
    });
  });

  testWidgets('the how-to starts open for an exercise new to the lifter, closed once it is not',
      (tester) async {
    const steps = ['Brace and sit back.', 'Drive up through the floor.'];
    final app = await pumpApp(tester,
        seed: (db) => db.update('exercises', {'instructions': jsonEncode(steps)},
            where: 'id = ?', whereArgs: [_squat]));
    await _openSheet(tester, app);
    expect(find.text('How to do it · 2 steps'), findsOneWidget);
    expect(find.text('Drive up through the floor.'), findsOneWidget);
    await _closeSheet(tester);

    for (final days in [9, 6, 3]) {
      await logExercises(app, [_squat], ago: Duration(days: days));
    }
    await _openSheet(tester, app);
    expect(find.text('How to do it · 2 steps'), findsOneWidget);
    expect(find.text('Drive up through the floor.'), findsNothing, reason: 'done 3 times');
    await tester.tap(find.text('How to do it · 2 steps'));
    await tester.pumpAndSettle();
    expect(find.text('Drive up through the floor.'), findsOneWidget);
  });
}
