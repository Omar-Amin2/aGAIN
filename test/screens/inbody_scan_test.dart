// InBody scans on Measures (decisions, 18 Oct): reading a sheet is Pro and
// always ends on the check screen, where nothing is saved until Save scan;
// typing a scan in is free (body fat % keeps its Pro rule); the scan card's
// progress view is Pro; a scan is corrected or deleted with its sheet photo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/screens/body_screen.dart';
import 'package:workout_tracker/screens/inbody_scan_screen.dart';
import 'package:workout_tracker/screens/inbody_scans_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/services/inbody/inbody_sheet_parser.dart';
import 'package:workout_tracker/services/inbody/sheet_text_reader.dart';
import 'package:workout_tracker/widgets/inbody_scans_card.dart';

import '../support/harness.dart';

/// The 270 fixture's lines: what the phone would read off its photo.
List<OcrLine> _sheet270() {
  final json = jsonDecode(File('test/fixtures/inbody/synthetic/inbody270_kg.json').readAsStringSync()) as Map;
  return [for (final l in json['lines'] as List) OcrLine.fromJson(l as Map<Object?, Object?>)];
}

class _FakeReader implements SheetTextReader {
  _FakeReader(this.lines, {this.failure});
  final List<OcrLine> lines;
  final SheetReadFailure? failure;
  final paths = <String>[];

  @override
  Future<List<OcrLine>> read(String path) async {
    paths.add(path);
    if (failure case final f?) throw SheetReadException(f);
    return lines;
  }
}

class _FakePicker extends ImagePicker {
  final dir = Directory.systemTemp.createTempSync('wt_inbody_picker');
  ImageSource? last;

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
    last = source;
    return XFile((File(p.join(dir.path, 'sheet.jpg'))..writeAsBytesSync([0xFF, 0xD8, 0xFF])).path);
  }
}

Future<void> _openMeasures(WidgetTester tester) async {
  unawaited(Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.body));
  await tester.pumpAndSettle();
  expect(find.byType(BodyScreen), findsOneWidget);
}

/// Scrolls the page on top until [f] is built.
Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  if (f.evaluate().isNotEmpty) return;
  // The top page's list: the last vertical one (a text field's scrolls sideways).
  final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last;
  await tester.dragUntilVisible(f, list, const Offset(0, -200));
}

/// Taps [f], scrolling to it first.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await _scrollTo(tester, f);
  await tester.ensureVisible(f.first);
  await tester.pumpAndSettle();
  await tester.tap(f.first);
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.widgetWithText(TextField, label);

void main() {
  tearDown(() => sheetTextReader = const MethodChannelSheetTextReader());

  testWidgets('Pro: a read sheet opens the check screen; nothing is saved until Save scan', (tester) async {
    final picker = _FakePicker();
    final reader = _FakeReader(_sheet270());
    sheetTextReader = reader;
    await FakeClock().run(() async {
      final app = await pumpApp(tester, proOnSale: true, imagePicker: picker);
      app.billing.grantLifetime();
      await app.pro.refresh();
      await tester.pumpAndSettle();
      await _openMeasures(tester);
      await _tap(tester, find.text('Scan a sheet'));
      await _tap(tester, find.text('Take a photo'));
      expect(picker.last, ImageSource.camera);
      expect(reader.paths, hasLength(1));
      expect(find.byType(InBodyScanScreen), findsOneWidget);
      expect(find.text('Check your scan'), findsOneWidget);
      expect(find.textContaining('Read 8 of 8 values from InBody270'), findsOneWidget);
      expect(find.text('Read from the sheet'), findsNWidgets(8));
      expect(tester.widget<TextField>(_field('Skeletal muscle')).controller!.text, '32.4');
      expect(app.body.measurements, isEmpty, reason: 'read, not saved');

      // Backing out saves nothing.
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(app.body.measurements, isEmpty);

      // Again, correcting one value first.
      await _tap(tester, find.text('Scan a sheet'));
      await _tap(tester, find.text('Choose a photo'));
      expect(picker.last, ImageSource.gallery);
      await tester.enterText(_field('Skeletal muscle'), '32.6');
      await _tap(tester, find.text('Save scan'));
      expect(find.text('Scan saved: 8 values'), findsOneWidget);
      final scan = app.body.scans.single;
      expect(scan.valueOf(MeasurementKind.skeletalMuscle), 32.6);
      expect(scan.valueOf(MeasurementKind.bmr), 1610);
      expect(scan.measuredAt, DateTime(2024, 3, 15, 18, 22), reason: "the sheet's test date");
      expect(app.body.latest(MeasurementKind.weight)!.scanId, scan.id, reason: 'its weight is a weigh-in too');
      expect(app.photos.sheetPhotoOf(scan.id), isNotNull, reason: 'kept on this phone');
      expect(find.byType(InBodyScansCard), findsOneWidget);
      expect(find.text('InBody scans'), findsOneWidget);
    });
  });

  testWidgets('Pro: a photo that can\'t be read still opens the check screen, empty, to type in', (tester) async {
    sheetTextReader = _FakeReader(const [], failure: SheetReadFailure.failed);
    await FakeClock().run(() async {
      final app = await pumpApp(tester, proOnSale: true, imagePicker: _FakePicker());
      app.billing.grantLifetime();
      await app.pro.refresh();
      await tester.pumpAndSettle();
      await _openMeasures(tester);
      await _tap(tester, find.text('Scan a sheet'));
      await _tap(tester, find.text('Take a photo'));
      expect(find.textContaining("Couldn't read this photo"), findsOneWidget);
      await _tap(tester, find.text('Save scan'));
      expect(find.text('Enter at least one value from the sheet.'), findsOneWidget);
      expect(app.body.measurements, isEmpty);
    });
  });

  testWidgets('free, Pro on sale: Scan a sheet opens Pro; typing a scan in is free but body fat % stays Pro',
      (tester) async {
    final reader = _FakeReader(_sheet270());
    sheetTextReader = reader;
    await FakeClock().run(() async {
      final app = await pumpApp(tester, proOnSale: true, imagePicker: _FakePicker());
      await _openMeasures(tester);
      await _tap(tester, find.text('Scan a sheet · Pro'));
      expect(find.byType(ProScreen), findsOneWidget);
      expect(reader.paths, isEmpty);
      Navigator.of(tester.element(find.byType(ProScreen))).pop();
      await tester.pumpAndSettle();

      await _tap(tester, find.text('Type in a scan'));
      expect(find.text('Type in a scan'), findsWidgets);
      expect(find.text('Body fat · Pro'), findsOneWidget);
      expect(_field('Body fat'), findsNothing);
      await tester.enterText(_field('Body weight'), '80.2');
      await tester.enterText(_field('Skeletal muscle'), '35');
      await tester.enterText(_field('BMR'), '1720');
      await _tap(tester, find.text('Save scan'));
      final scan = app.body.scans.single;
      expect(scan.values.keys, unorderedEquals([MeasurementKind.weight, MeasurementKind.skeletalMuscle, MeasurementKind.bmr]));
      expect(app.photos.sheetPhotoOf(scan.id), isNull);

      // The card shows the values, not the progress, and says what Pro adds.
      await _scrollTo(tester, find.textContaining("Pro shows each scan's change"));
      expect(find.textContaining("Pro shows each scan's change"), findsOneWidget);
      expect(find.textContaining(RegExp(r'since the last$')), findsNothing);
      // Each kind charts on its own, free: in the chart title's list once
      // logged (22 Oct: a list, not a chip per kind).
      await _scrollTo(tester, find.bySemanticsLabel(RegExp(r'^Chart: ')));
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Chart: ')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Skeletal muscle'), findsOneWidget);
    });
  });

  testWidgets("Pro: the card shows each value's change since the last and the first scan", (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester, proOnSale: true);
      app.billing.grantLifetime();
      await app.pro.refresh();
      final now = FakeClock.defaultStart;
      Map<MeasurementKind, double> v(double w, double smm, double bfm) => {
            MeasurementKind.weight: w,
            MeasurementKind.skeletalMuscle: smm,
            MeasurementKind.bodyFatMass: bfm,
          };
      await app.body.saveScan(values: v(80, 34, 18), measuredAt: now.subtract(const Duration(days: 60)));
      await app.body.saveScan(values: v(79, 34.5, 16.5), measuredAt: now.subtract(const Duration(days: 30)));
      await app.body.saveScan(values: v(78.5, 35.2, 15), measuredAt: now.subtract(const Duration(days: 1)));
      await _openMeasures(tester);
      await _scrollTo(tester, find.text('+0.7 kg since the last'));
      expect(find.text('+0.7 kg since the last'), findsOneWidget);
      expect(find.text('+1.2 kg since the first'), findsOneWidget);
      expect(find.text('−3 kg since the first'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Muscle against fat over 3 scans')), findsOneWidget);

      await _tap(tester, find.text('All scans (3)'));
      expect(find.byType(InBodyScansScreen), findsOneWidget);
      expect(find.textContaining('Since the scan before: Skeletal muscle +0.7 kg'), findsOneWidget);
    });
  });

  testWidgets('a scan is corrected in place, a cleared value goes, and Delete takes it with its photo',
      (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester, proOnSale: true);
      final scan = await app.body.saveScan(values: {
        MeasurementKind.weight: 80,
        MeasurementKind.visceralFat: 7,
        MeasurementKind.inBodyScore: 76,
      }, measuredAt: FakeClock.defaultStart);
      final weightId = scan.values[MeasurementKind.weight]!.id;
      final photo = File(p.join(app.documents.path, 'sheet.jpg'))..writeAsBytesSync([1]);
      app.photos.keepSheetPhoto(scan.id, photo.path);
      await _openMeasures(tester);
      await _tap(tester, find.text('All scans (1)'));
      await _tap(tester, find.textContaining('Visceral fat level 7'));
      expect(find.text('Edit scan'), findsOneWidget);
      await tester.enterText(_field('Body weight'), '79.4');
      await tester.enterText(_field('InBody score'), '');
      await _tap(tester, find.text('Save scan'));
      final edited = app.body.scan(scan.id)!;
      expect(edited.values.keys, unorderedEquals([MeasurementKind.weight, MeasurementKind.visceralFat]));
      expect(edited.values[MeasurementKind.weight]!.id, weightId, reason: 'corrected in place');
      expect(edited.valueOf(MeasurementKind.weight), 79.4);

      await _tap(tester, find.textContaining('Visceral fat level 7'));
      await _tap(tester, find.byTooltip('Delete scan'));
      await _tap(tester, find.text('Delete scan').last);
      expect(app.body.scans, isEmpty);
      expect(app.body.measurements, isEmpty);
      expect(app.photos.sheetPhotoOf(scan.id), isNull);
      expect(find.text('Scan deleted'), findsOneWidget);
    });
  });
}
