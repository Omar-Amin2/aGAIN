// Progress photos: reached from the drawer, added from the front camera or
// a batch from the library (one date for the batch), shown in a grid that
// follows the Hive box, and deleted with their files. A fake ImagePicker
// stands in for the camera and library.
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';
import 'package:workout_tracker/widgets/adaptive.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

/// Hands back files it writes into its own folder, and remembers how it was
/// asked.
class FakeImagePicker extends ImagePicker {
  FakeImagePicker() : dir = Directory.systemTemp.createTempSync('wt_picker');

  final Directory dir;

  /// How many photos the library returns (0: the lifter backed out).
  int libraryCount = 3;

  /// Whether the camera comes back without a shot.
  bool cancelCamera = false;

  /// Thrown by the next pick, e.g. a permission denial.
  PlatformException? error;

  ({ImageSource source, CameraDevice device, int? quality, double? maxWidth})? lastShot;
  ({int? limit, int? quality, double? maxWidth})? lastLibrary;

  var _n = 0;
  XFile _file() => XFile((File(p.join(dir.path, 'image_picker_${_n++}.jpg'))
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF]))
      .path);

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
  }) async {
    if (error != null) throw error!;
    lastShot = (source: source, device: preferredCameraDevice, quality: imageQuality, maxWidth: maxWidth);
    return cancelCamera ? null : _file();
  }

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    if (error != null) throw error!;
    lastLibrary = (limit: limit, quality: imageQuality, maxWidth: maxWidth);
    return [for (var i = 0; i < libraryCount; i++) _file()];
  }
}

Future<(AppHarness, FakeImagePicker)> _open(WidgetTester tester) async {
  final picker = FakeImagePicker();
  addTearDown(() => picker.dir.deleteSync(recursive: true));
  final app = await pumpApp(tester, imagePicker: picker);
  await openDrawer(tester);
  await tester.tap(find.descendant(of: find.byType(Drawer), matching: find.text('Progress photos')));
  await tester.pumpAndSettle();
  expect(find.byType(ProgressPhotosScreen), findsOneWidget);
  return (app, picker);
}

Finder _tile(DateTime day) =>
    find.bySemanticsLabel(RegExp('^Progress photo, ${RegExp.escape(DateFormat.yMMMd().format(day))}'));

/// Files in the app's progress folder.
List<FileSystemEntity> _files(AppHarness app) {
  final dir = Directory(p.join(app.documents.path, ProgressPhotoStore.folder));
  return dir.existsSync() ? dir.listSync() : const [];
}

/// Types [day] into an open date picker and confirms it with [confirm].
Future<void> _pickDate(WidgetTester tester, DateTime day, {String confirm = 'Add'}) async {
  await tester.tap(find.byTooltip('Switch to input'));
  await tester.pumpAndSettle();
  await tester.enterText(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextField)),
      DateFormat('MM/dd/yyyy').format(day));
  await tester.tap(find.text(confirm));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => AppPlatform.debugIsIOS = null);

  testWidgets('from the drawer: an app bar, an empty grid and an Add photos button',
      (tester) async {
    await _open(tester);
    expect(find.widgetWithText(AppBar, 'Progress photos'), findsOneWidget);
    expect(find.text('No progress photos yet'), findsOneWidget);
    expect(find.widgetWithText(FloatingActionButton, 'Add photos'), findsOneWidget);
    expect(find.text('Add photos'), findsOneWidget, reason: 'one way to add, not two');
    expect(find.byTooltip('Add photos'), findsNothing, reason: 'Android adds from the button');
  });

  testWidgets('a box that couldn\'t be opened: no way to add, and the page says why',
      (tester) async {
    await pumpApp(tester, photoBoxOpens: false);
    await openDrawer(tester);
    await tester.tap(find.descendant(of: find.byType(Drawer), matching: find.text('Progress photos')));
    await tester.pumpAndSettle();
    expect(find.text('Photos can\'t be opened right now'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('Add photos'), findsNothing);

    AppPlatform.debugIsIOS = true;
    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, photoBoxOpens: false);
    await openDrawer(tester);
    await tester.tap(find.descendant(of: find.byType(Drawer), matching: find.text('Progress photos')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add photos'), findsNothing, reason: 'no + in the iOS bar either');
    expect(find.text('Add photos'), findsNothing);
  });

  testWidgets('Android: the button asks in a SimpleDialog; the front camera adds a photo dated now',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final (app, picker) = await _open(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsOneWidget);
    expect(find.widgetWithText(SimpleDialogOption, 'Take a photo'), findsOneWidget);
    expect(find.widgetWithText(SimpleDialogOption, 'Choose from library'), findsOneWidget);

    await tester.tap(find.text('Take a photo'));
    await tester.pumpAndSettle();
    expect(picker.lastShot,
        (source: ImageSource.camera, device: CameraDevice.front, quality: 85, maxWidth: 1440.0));
    expect(find.text('Photo added'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
    expect(_tile(DateTime.now()), findsOneWidget);
    expect(find.text('1 photo · kept in the app, not in your gallery'), findsOneWidget);

    final photo = app.progressPhotos.photos.single;
    expect(photo.imagePath, startsWith('${ProgressPhotoStore.folder}/'));
    expect(_files(app), hasLength(1));
    semantics.dispose();
  });

  testWidgets('a camera that comes back empty adds nothing', (tester) async {
    final (app, picker) = await _open(tester);
    picker.cancelCamera = true;
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a photo'));
    await tester.pumpAndSettle();
    expect(app.progressPhotos.photos, isEmpty);
    expect(find.text('No progress photos yet'), findsOneWidget);
  });

  testWidgets('iOS: no floating button; the bar\'s + asks in an action sheet', (tester) async {
    AppPlatform.debugIsIOS = true;
    await _open(tester);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.widgetWithText(ElevatedButton, 'Add photos'), findsOneWidget,
        reason: 'the empty page offers it beside the small bar icon');
    await tester.tap(find.byTooltip('Add photos'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoActionSheet), findsOneWidget);
    expect(find.widgetWithText(CupertinoActionSheetAction, 'Take a photo'), findsOneWidget);
    await tester.tap(find.widgetWithText(CupertinoActionSheetAction, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoActionSheet), findsNothing);
  });

  testWidgets('a batch from the library takes one date for every photo', (tester) async {
    final semantics = tester.ensureSemantics();
    final (app, picker) = await _open(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from library'));
    await tester.pumpAndSettle();
    expect(picker.lastLibrary, (limit: 10, quality: 85, maxWidth: 1440.0));
    expect(find.text('When were these taken?'), findsOneWidget);
    final picker0 = tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
    expect(picker0.lastDate, DateUtils.dateOnly(DateTime.now()), reason: 'not in the future');

    final day = DateUtils.dateOnly(DateTime.now()).subtract(const Duration(days: 20));
    await _pickDate(tester, day);
    expect(find.text('Added 3 photos'), findsOneWidget);
    expect(_tile(day), findsNWidgets(3));
    expect({for (final ph in app.progressPhotos.photos) ph.takenAt},
        {DateTime(day.year, day.month, day.day, 12)});
    expect(_files(app), hasLength(3));
    semantics.dispose();
  });

  testWidgets('a pick over the limit (older Android can\'t enforce it) adds the first 10',
      (tester) async {
    final (app, picker) = await _open(tester);
    picker.libraryCount = 12;
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from library'));
    await tester.pumpAndSettle();
    await _pickDate(tester, DateUtils.dateOnly(DateTime.now()).subtract(const Duration(days: 3)));
    expect(app.progressPhotos.photos, hasLength(10));
    expect(_files(app), hasLength(10));
    expect(find.text('Added 10 photos, the most at once'), findsOneWidget);
  });

  testWidgets('backing out of the batch date adds nothing', (tester) async {
    final (app, _) = await _open(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose from library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(app.progressPhotos.photos, isEmpty);
    expect(_files(app), isEmpty);
  });

  testWidgets('a denied camera says how to allow it', (tester) async {
    final (_, picker) = await _open(tester);
    picker.error = PlatformException(code: 'camera_access_denied');
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a photo'));
    await tester.pumpAndSettle();
    expect(find.text('Camera access is off'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a photo opens full size, takes a note, and Delete removes it and its file',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final (app, picker) = await _open(tester);
    final taken = DateTime(2026, 9, 14, 12);
    await app.progressPhotos.add([(await picker.pickImage(source: ImageSource.camera))!.path],
        takenAt: taken);
    await tester.pumpAndSettle();
    expect(_files(app), hasLength(1));

    await tester.tap(_tile(taken));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'September 14, 2026'), findsOneWidget);
    expect(find.text('No note'), findsOneWidget);

    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Start of the cut');
    await tester.tap(find.text('Save note'));
    await tester.pumpAndSettle();
    expect(find.text('Start of the cut'), findsOneWidget);
    expect(app.progressPhotos.photos.single.note, 'Start of the cut');

    await tester.tap(find.byTooltip('Delete photo'));
    await tester.pumpAndSettle();
    expect(find.text('Delete photo?'), findsOneWidget);
    // Backup files and this phone's copies carry it; the dialog says so.
    expect(find.text(kDeletePhotoMessage), findsOneWidget);
    expect(kDeletePhotoMessage, contains('safety and weekly copies'));
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.byType(ProgressPhotosScreen), findsOneWidget, reason: 'back on the grid');
    expect(find.text('No progress photos yet'), findsOneWidget);
    expect(app.progressPhotos.photos, isEmpty);
    expect(_files(app), isEmpty);
    semantics.dispose();
  });

  testWidgets('a screen reader opens a photo through the tile\'s tap action', (tester) async {
    final semantics = tester.ensureSemantics();
    final (app, picker) = await _open(tester);
    final taken = DateTime(2026, 9, 14, 12);
    await app.progressPhotos.add([(await picker.pickImage(source: ImageSource.camera))!.path],
        takenAt: taken);
    await tester.pumpAndSettle();

    final tile = find.semantics
        .byLabel(RegExp('^Progress photo, ${RegExp.escape(DateFormat.yMMMd().format(taken))}'));
    expect(tile.evaluate().single, isSemantics(isButton: true, hasTapAction: true),
        reason: 'a button TalkBack and VoiceOver can activate');
    tester.semantics.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('No note'), findsOneWidget, reason: 'the viewer opened');
    semantics.dispose();
  });

  testWidgets('a photo whose file is gone shows a placeholder and can still be deleted',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final (app, picker) = await _open(tester);
    final taken = DateTime(2026, 8, 2, 12);
    await app.progressPhotos.add([(await picker.pickImage(source: ImageSource.camera))!.path],
        takenAt: taken);
    for (final f in _files(app)) {
      f.deleteSync();
    }
    await tester.pumpAndSettle();
    expect(find.text('File missing'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'file missing$')), findsOneWidget);

    await tester.tap(_tile(taken));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(app.progressPhotos.photos, isEmpty);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('the grid and the viewer meet the tap-target and label guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    final (app, picker) = await _open(tester);
    for (var i = 0; i < 4; i++) {
      await app.progressPhotos.add([(await picker.pickImage(source: ImageSource.camera))!.path],
          takenAt: DateTime(2026, 9, 1 + i, 12));
    }
    await tester.pumpAndSettle();
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    await tester.tap(_tile(DateTime(2026, 9, 3)));
    await tester.pumpAndSettle();
    for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(g));
    }
    semantics.dispose();
  });
}
