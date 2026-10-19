// Measures (`/body`, logging.md §16, hevy-reference §4.5 and H21): logging,
// correcting and deleting body measurements with Undo, the chart and its
// range, units, the photo a measurement was logged with, Settings' body
// weight row, Trends' Body weight card, large text and contrast. Every
// measurement kind is free.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/screens/body_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/charts.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/keyboard_dismiss.dart';
import 'package:workout_tracker/widgets/measurement_sheet.dart';
import 'package:workout_tracker/widgets/undo_snack.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

/// Monday 5 January 2026, 18:00 ([FakeClock.defaultStart]).
final _now = FakeClock.defaultStart;

NavigatorState _nav(WidgetTester tester) => Navigator.of(tester.element(find.byType(MainShell)));

/// Opens Measures from Trends' body card, as a lifter would: the Progress
/// tab's Measures page.
Future<void> _openFromTrends(WidgetTester tester) async {
  await openFromTrendsBody(tester, 'Measures');
  expect(find.byType(BodyScreen), findsOneWidget);
}

/// Opens Measures through its route, on [kind].
Future<void> _open(WidgetTester tester, {MeasurementKind? kind}) async {
  unawaited(_nav(tester).pushNamed(AppRoutes.body, arguments: {'kind': ?kind}));
  await tester.pumpAndSettle();
  expect(find.byType(BodyScreen), findsOneWidget);
}

/// Taps [f] once it is scrolled into view.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// The open sheet's value field.
Finder get _valueField => find.descendant(of: find.byType(MeasurementForm), matching: find.byType(TextField)).first;

/// Types [value] into the open sheet and saves it.
Future<void> _enterAndSave(WidgetTester tester, String value, {String save = 'Save'}) async {
  await tester.enterText(_valueField, value);
  await _tap(tester, find.descendant(of: find.byType(MeasurementForm), matching: find.text(save)));
}

/// Picks [day] in the open date picker.
Future<void> _pickDay(WidgetTester tester, DateTime day) async {
  await _tap(tester, find.text('Change date'));
  await tester.tap(find.byTooltip('Switch to input'));
  await tester.pumpAndSettle();
  await tester.enterText(find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextField)),
      DateFormat('MM/dd/yyyy').format(day));
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

/// The history row of measurement [id].
Finder _row(String id) => find.byKey(ValueKey(id));

/// Swipes a history row away, scrolled into view first: the InBody card
/// sits above the history (owner, 19 Oct).
Future<void> _swipeAway(WidgetTester tester, String id) async {
  await tester.ensureVisible(_row(id));
  await tester.pumpAndSettle();
  await tester.drag(_row(id), const Offset(-600, 0));
}

Future<void> _seedWeights(AppHarness app, List<(double, DateTime)> weights) async {
  for (final (kg, at) in weights) {
    await app.body.add(kind: MeasurementKind.weight, value: kg, measuredAt: at);
  }
}

/// A progress photo taken at [at], with a file the app can find.
Future<String> _photo(WidgetTester tester, AppHarness app, DateTime at) async {
  final source = File(p.join(app.documents.path, 'picked_${at.millisecondsSinceEpoch}.jpg'))
    ..writeAsBytesSync([0xFF, 0xD8, 0xFF]);
  final added = await app.progressPhotos.add([source.path], takenAt: at);
  await tester.pumpAndSettle();
  return added.single.id;
}

/// Hands back a new file for each pick, from the camera or the library.
class _FakePicker extends ImagePicker {
  final dir = Directory.systemTemp.createTempSync('wt_measures_picker');
  ImageSource? last;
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
  }) async {
    last = source;
    return XFile((File(p.join(dir.path, 'picked_${_n++}.jpg'))..writeAsBytesSync([0xFF, 0xD8, 0xFF])).path);
  }
}

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => AppPlatform.debugIsIOS = null);

  testWidgets("from Trends: the Progress tab's Measures with an empty state and a Log measurement button",
      (tester) async {
    await pumpApp(tester);
    await _openFromTrends(tester);
    expect(find.byType(AppBar), findsNothing, reason: "the tab's page, under its header");
    expect(find.text('No measurements yet'), findsOneWidget);
    expect(find.textContaining('the rest are Pro, free for now'), findsOneWidget);
    expect(find.widgetWithText(FloatingActionButton, 'Log measurement'), findsOneWidget);
    expect(find.byTooltip('Log measurement'), findsNothing, reason: 'Android logs from the button');
  });

  testWidgets('iOS: the bar\'s + and the empty page log; no floating button', (tester) async {
    AppPlatform.debugIsIOS = true;
    await pumpApp(tester);
    await _open(tester);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byTooltip('Log measurement'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Log measurement'));
    await tester.pumpAndSettle();
    expect(find.text('Log measurement'), findsWidgets);
    expect(find.byType(MeasurementForm), findsOneWidget);
  });

  testWidgets('logging a weigh-in: it is charted, listed and stored in kg, dated now', (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _open(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('Log measurement'), findsWidgets);
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Body weight')).selected, isTrue);
      expect(find.text('Body weight (kg)'), findsOneWidget);
      expect(find.text('Jan 5, 2026'), findsOneWidget, reason: 'today by default');

      await _enterAndSave(tester, '82,4');
      expect(find.byType(MeasurementForm), findsNothing);
      expect(find.text('Body weight logged'), findsOneWidget);
      final m = app.body.measurements.single;
      expect((m.kind, m.value), (MeasurementKind.weight, 82.4));
      expect(m.measuredAt.difference(_now).inMinutes, 0, reason: 'now, as it is saved');
      expect(find.text('No measurements yet'), findsNothing);
      expect(find.text('82.4 kg'), findsNWidgets(2), reason: 'the headline and the row');
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('One entry in the last 4 months'), findsOneWidget);
      expect(find.descendant(of: _row(m.id), matching: find.text('Jan 5, 2026')), findsOneWidget);
      expect(tester.widget<SparkLine>(find.byType(SparkLine)).values, [82.4]);
    });
  });

  testWidgets('every kind can be logged; an empty one offers its own Log', (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _seedWeights(app, [(82, _now)]);
      await _open(tester);
      for (final kind in MeasurementKind.everyday) {
        expect(find.widgetWithText(ChoiceChip, kind.label), findsOneWidget, reason: kind.label);
      }
      // An InBody scan's own kinds come once one is logged (its card offers them).
      expect(find.widgetWithText(ChoiceChip, 'Skeletal muscle'), findsNothing);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Chest'));
      expect(find.text('No chest entries yet. Log one and it charts here.'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ElevatedButton, 'Log chest'));
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Chest').last).selected, isTrue);
      await _enterAndSave(tester, '101');
      expect(find.text('Chest logged'), findsOneWidget);
      expect(app.body.latest(MeasurementKind.chest)!.value, 101);
      expect(find.text('101 cm'), findsNWidgets(2));

      // Body fat is a percentage at most 75; the sheet says so.
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Body fat').last);
      await _enterAndSave(tester, '80');
      expect(find.text('Body fat is at most 75%'), findsOneWidget);
      await _enterAndSave(tester, '18.5');
      expect(app.body.latest(MeasurementKind.bodyFat)!.value, 18.5);
      expect(find.text('18.5%'), findsNWidgets(2));
    });
  });

  testWidgets('the sheet refuses an empty value, a word and 0, and Save waits', (tester) async {
    final app = await pumpApp(tester);
    await _open(tester);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await _enterAndSave(tester, '');
    expect(find.text('Enter the body weight'), findsOneWidget);
    await _enterAndSave(tester, '0');
    expect(find.text('Must be above 0'), findsOneWidget);
    await _enterAndSave(tester, '1200');
    expect(find.text('Too large'), findsOneWidget);
    expect(app.body.isEmpty, isTrue);
    expect(find.byType(MeasurementForm), findsOneWidget, reason: 'still open');
  });

  testWidgets('a past day is stored at midday; editing the value keeps the day and time',
      (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _open(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      final picker = find.text('Change date');
      await _tap(tester, picker);
      final dialog = tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));
      expect(dialog.lastDate, DateTime(2026, 1, 5), reason: 'not in the future');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await _pickDay(tester, DateTime(2025, 12, 20));
      expect(find.text('Dec 20, 2025'), findsOneWidget);
      await tester.enterText(
          find.descendant(of: find.byType(MeasurementForm), matching: find.byType(TextField)).last,
          '  After the holidays ');
      await _enterAndSave(tester, '83');
      final m = app.body.measurements.single;
      expect((m.measuredAt, m.note), (DateTime(2025, 12, 20, 12), 'After the holidays'));

      await _tap(tester, _row(m.id));
      expect(find.text('Edit measurement'), findsOneWidget);
      expect(tester.widget<TextField>(_valueField).controller!.text, '83');
      await _enterAndSave(tester, '82.5', save: 'Save changes');
      expect(find.text('Body weight saved'), findsOneWidget);
      final edited = app.body.find(m.id)!;
      expect((edited.value, edited.measuredAt, edited.note),
          (82.5, DateTime(2025, 12, 20, 12), 'After the holidays'));
    });
  });

  testWidgets('closing the sheet keeps what was typed: a correction is saved with Undo, a new entry waits',
      (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _seedWeights(app, [(83, _now.subtract(const Duration(days: 1)))]);
      await _open(tester);
      final m = app.body.measurements.single;
      await _tap(tester, _row(m.id));
      await tester.enterText(_valueField, '82.5');
      // The dimmed area above the sheet, as a tap to hide the keyboard lands.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(MeasurementForm), findsNothing);
      expect(app.body.find(m.id)!.value, 82.5);
      expect(find.text('Body weight saved'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.body.find(m.id)!.value, 83);

      // A new one is never logged by closing; it waits for the next time.
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(_valueField, '81');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(app.body.measurements, hasLength(1));
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_valueField).controller!.text, '81');
      await _enterAndSave(tester, '81');
      expect(app.body.measurements, hasLength(2));
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_valueField).controller!.text, '', reason: 'saved: nothing waits');
    });
  });

  testWidgets('swipe to delete, with Undo; and Delete entry in the sheet', (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _seedWeights(app, [(82.4, DateTime(2025, 12, 22, 7)), (81.6, DateTime(2026, 1, 5, 7))]);
      await _open(tester);
      final [newer, older] = app.body.history(MeasurementKind.weight);
      expect(find.descendant(of: _row(newer.id), matching: find.text('−0.8 kg')), findsOneWidget,
          reason: 'the change from the entry before');

      await _swipeAway(tester, newer.id);
      await tester.pumpAndSettle();
      expect(_row(newer.id), findsNothing);
      expect(app.body.find(newer.id), isNull);
      expect(find.text('Body weight entry deleted'), findsOneWidget);
      expect(find.text('82.4 kg'), findsNWidgets(2), reason: 'the chart follows');
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.body.find(newer.id)!.toMap(), newer.toMap());
      expect(_row(newer.id), findsOneWidget);

      await _tap(tester, _row(older.id));
      await _tap(tester, find.text('Delete entry'));
      expect(app.body.find(older.id), isNull);
      expect(find.text('Body weight entry deleted'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.body.measurements, hasLength(2));
    });
  });

  testWidgets('an entry whose delete reached the account first comes back under a new id, its photo with it',
      (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      final photoId = await _photo(tester, app, DateTime(2026, 1, 5, 7));
      await _seedWeights(app, [(81, DateTime(2026, 1, 5, 7))]);
      final m = app.body.measurements.single;
      await app.progressPhotos.linkMeasurement(m.id, photoId);
      // Sync: the delete went up before the Undo, so it can't be forgotten.
      app.body.forgetDelete = (_) async => false;
      await _open(tester);
      await _swipeAway(tester, m.id);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      final back = app.body.measurements.single;
      expect(back.id, isNot(m.id));
      expect((back.kind, back.value, back.measuredAt), (m.kind, m.value, m.measuredAt));
      expect(app.progressPhotos.photoForMeasurement(back.id)?.id, photoId);
      expect(app.progressPhotos.find(photoId)!.measurementIds, [back.id]);
      expect(_row(back.id), findsOneWidget);
    });
  });

  testWidgets('a screen reader deletes an entry with its Delete action, on the row it focuses',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _seedWeights(app, [(81, _now.subtract(const Duration(days: 3))), (80, _now)]);
      await _open(tester);
      final id = CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: 'Delete entry'));
      final withAction = find.semantics.byPredicate(
          (n) => n.getSemanticsData().customSemanticsActionIds?.contains(id) ?? false);
      // Each row's own button carries it: the node with the row's words and
      // its tap, which VoiceOver and TalkBack focus.
      final nodes = withAction.evaluate().toList();
      expect(nodes, hasLength(2));
      for (final n in nodes) {
        final data = n.getSemanticsData();
        expect(data.hasAction(SemanticsAction.tap), isTrue, reason: data.label);
        expect(data.label, matches(RegExp(r'^8[01] kg\n')), reason: 'the row\'s own node');
      }
      final latest = find.semantics.byPredicate((n) {
        final data = n.getSemanticsData();
        return data.label.startsWith('80 kg') && (data.customSemanticsActionIds?.contains(id) ?? false);
      });
      tester.semantics.performAction(latest, SemanticsAction.customAction, args: id);
      await tester.pumpAndSettle();
      expect(app.body.measurements.map((m) => m.value), [81]);
      expect(find.text('Body weight entry deleted'), findsOneWidget);
    });
    semantics.dispose();
  });

  testWidgets('units follow Settings: lb and inches shown, kg and cm stored, an untouched value '
      'kept exactly', (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _seedWeights(app, [(82.4, _now)]);
      await _open(tester);
      expect(find.text('82.4 kg'), findsNWidgets(2));
      await app.settings.setUnit(WeightUnit.lb);
      await tester.pumpAndSettle();
      expect(find.text('181.7 lb'), findsNWidgets(2));

      // Opened and saved as shown, the weight isn't rounded through lb.
      final m = app.body.measurements.single;
      await _tap(tester, _row(m.id));
      expect(find.text('Body weight (lb)'), findsOneWidget);
      await _tap(tester, find.text('Save changes'));
      expect(app.body.find(m.id)!.value, 82.4);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Waist').last);
      expect(find.text('Waist (in)'), findsOneWidget);
      await _enterAndSave(tester, '34');
      final waist = app.body.latest(MeasurementKind.waist)!;
      expect(waist.value, closeTo(34 * 2.54, 1e-9));
      expect(find.text('34 in'), findsNWidgets(2));

      await app.settings.setUnit(WeightUnit.kg);
      await tester.pumpAndSettle();
      expect(find.text('86.4 cm'), findsNWidgets(2));
    });
  });

  testWidgets('the chart: by date over 4M, 1Y or All, with its change and description',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _seedWeights(app, [
        (90, DateTime(2024, 6, 1, 7)),
        (85, DateTime(2025, 6, 1, 7)),
        (83, DateTime(2025, 11, 5, 7)),
        (82, DateTime(2025, 12, 5, 7)),
        (81.5, DateTime(2026, 1, 5, 7)),
      ]);
      await _open(tester);
      List<double> values() => tester.widget<SparkLine>(find.byType(SparkLine)).values;
      expect(values(), [83, 82, 81.5], reason: '4M by default');
      expect(find.text('−1.5 kg since Nov 5, 2025'), findsOneWidget);
      // §16.2's change over 30 days, against the weigh-in of Dec 5.
      expect(find.text('−0.5 kg in 30 days'), findsOneWidget);
      final positions = tester.widget<SparkLine>(find.byType(SparkLine)).positions!;
      expect(positions.last, closeTo(1, 0.01), reason: 'this morning is at the right edge');
      expect(positions[1] - positions[0], closeTo(positions[2] - positions[1], 0.02),
          reason: 'a month apart each');
      expect(
          find.bySemanticsLabel(RegExp(r'^Body weight over the last 4 months, 3 entries: from 83 kg '
              r'on Nov 5, 2025 to 81.5 kg on Jan 5, lowest 81.5 kg, highest 83 kg$')),
          findsOneWidget);

      await _tap(tester, find.text('1Y'));
      expect(values(), [85, 83, 82, 81.5]);
      await _tap(tester, find.text('All'));
      expect(values(), [90, 85, 83, 82, 81.5]);
      expect(find.text('−8.5 kg since Jun 1, 2024'), findsOneWidget);
      expect(find.text('81.5 kg'), findsNWidgets(2));
    });
    semantics.dispose();
  });

  testWidgets('a kind with nothing in the range says so and keeps its latest', (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await app.body.add(kind: MeasurementKind.waist, value: 88, measuredAt: DateTime(2025, 3, 1));
      await _open(tester, kind: MeasurementKind.waist);
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Waist')).selected, isTrue,
          reason: "the route's kind");
      expect(find.text('No waist entries in the last 4 months.'), findsOneWidget);
      expect(find.text('Latest entry before the last 4 months'), findsOneWidget);
      expect(find.text('88 cm'), findsNWidgets(2));
      expect(find.byType(SparkLine), findsNothing);
    });
  });

  testWidgets('a measurement logged with a progress photo opens it from its row', (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      final photoId = await _photo(tester, app, DateTime(2026, 1, 5, 7));
      await _photo(tester, app, DateTime(2025, 12, 1, 7));
      await _open(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('Progress photo'), findsOneWidget);
      expect(find.text('None'), findsOneWidget);
      await _tap(tester, find.text('Add photo'));
      expect(find.text('Choose a progress photo'), findsOneWidget);
      expect(find.bySemanticsLabel('Progress photo, Jan 5, 2026, the same day'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Progress photo, Jan 5, 2026, the same day'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(MeasurementForm), matching: find.text('Jan 5, 2026')),
          findsNWidgets(2), reason: 'the date and the photo');
      await _enterAndSave(tester, '81');

      final m = app.body.measurements.single;
      expect(app.progressPhotos.photoForMeasurement(m.id)!.id, photoId);
      final open = find.descendant(of: _row(m.id), matching: find.byTooltip('Open the progress photo'));
      // The saved snackbar goes first: with the nutrition row above the
      // history, the row sits where it shows.
      ScaffoldMessenger.of(tester.element(find.byType(BodyScreen))).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await _tap(tester, open);
      expect(find.widgetWithText(AppBar, 'January 5, 2026'), findsOneWidget);
      expect(find.text('Body weight 81 kg'), findsOneWidget, reason: "the photo's weigh-in");
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Removed in the sheet, the link goes, with the app's Undo (the
      // merge of main into ux1), which links it again.
      await _tap(tester, _row(m.id));
      await _tap(tester, find.text('Remove photo'));
      await _tap(tester, find.text('Save changes'));
      expect(app.progressPhotos.photoForMeasurement(m.id), isNull);
      expect(open, findsNothing);
      expect(find.text('Body weight saved. Its photo was unlinked.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.progressPhotos.photoForMeasurement(m.id)!.id, photoId);
      expect(open, findsOneWidget);

      // Removed again and left: it stays unlinked once the snackbar goes.
      await _tap(tester, _row(m.id));
      await _tap(tester, find.text('Remove photo'));
      await _tap(tester, find.text('Save changes'));
      await tester.pump(kUndoDuration + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Body weight saved. Its photo was unlinked.'), findsNothing);
      expect(app.progressPhotos.photoForMeasurement(m.id), isNull);

      // A save that changes nothing about the photo says only that it saved.
      await _tap(tester, _row(m.id));
      await _tap(tester, find.text('Save changes'));
      expect(find.text('Body weight saved'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
    });
  });

  group("a deleted entry's Undo is the app's one (showUndoSnack, the merge of main into ux1)", () {
    testWidgets('it says what went for 5 s, then the delete stays', (tester) async {
      await FakeClock().run(() async {
        final app = await pumpApp(tester);
        await _seedWeights(app, [(81, _now.subtract(const Duration(days: 3))), (80, _now)]);
        await _open(tester);
        final latest = app.body.latest(MeasurementKind.weight)!;
        await _swipeAway(tester, latest.id);
        await tester.pumpAndSettle();
        final snack = find.widgetWithText(SnackBar, 'Body weight entry deleted');
        expect(snack, findsOneWidget);
        expect(tester.widget<SnackBar>(snack).duration, kUndoDuration);
        await tester.pump(const Duration(seconds: 4));
        expect(snack, findsOneWidget, reason: 'still up at 4 s');
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(snack, findsNothing);
        expect(app.body.find(latest.id), isNull, reason: 'deleted for good');
      });
    });

    testWidgets('with a screen reader on it stays until dismissed, and is read as it appears', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await FakeClock().run(() async {
        final app = await pumpApp(tester);
        await _seedWeights(app, [(80, _now)]);
        await _open(tester);
        final id = CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: 'Delete entry'));
        tester.semantics.performAction(
            find.semantics.byPredicate((n) => n.getSemanticsData().customSemanticsActionIds?.contains(id) ?? false),
            SemanticsAction.customAction,
            args: id);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(find.text('Body weight entry deleted'), findsOneWidget, reason: 'no time-out for a screen reader');
        expect(tester.getSemantics(find.text('Body weight entry deleted')), isSemantics(isLiveRegion: true),
            reason: 'read as it appears');
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(app.body.measurements, hasLength(1));
      });
      semantics.dispose();
    });

    testWidgets('a failed Undo says so', (tester) async {
      await FakeClock().run(() async {
        final app = await pumpApp(tester);
        await _seedWeights(app, [(80, _now)]);
        await _open(tester);
        final m = app.body.latest(MeasurementKind.weight)!;
        await _swipeAway(tester, m.id);
        await tester.pumpAndSettle();
        // Put back meanwhile some other way: Undo adds nothing (a second
        // Undo), so a real failure is simulated by closing the table.
        await app.db.db.execute('DROP TABLE body_measurements');
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(find.text('Couldn\'t put the measurement back. Try again.'), findsOneWidget);
      });
    });
  });

  group('Save and add another: a check-in of several kinds in one sheet', () {
    testWidgets('keeps the day and the photo, moves on to a kind logged before, and Save still closes',
        (tester) async {
      await FakeClock().run(() async {
        final app = await pumpApp(tester);
        await app.body.add(kind: MeasurementKind.waist, value: 88, measuredAt: DateTime(2025, 12, 1));
        await app.body.add(kind: MeasurementKind.weight, value: 83, measuredAt: DateTime(2025, 12, 1));
        final photoId = await _photo(tester, app, DateTime(2026, 1, 4, 9));
        await _open(tester);
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        await _pickDay(tester, DateTime(2026, 1, 4));
        await _tap(tester, find.text('Add photo'));
        await tester.tap(find.bySemanticsLabel(RegExp(r'^Progress photo, Jan 4, 2026')));
        await tester.pumpAndSettle();
        await tester.enterText(_valueField, '82.4');
        await _tap(tester, find.text('Save and add another'));

        expect(find.byType(MeasurementForm), findsOneWidget, reason: 'still open');
        expect(tester.widget<TextField>(_valueField).controller!.text, isEmpty, reason: "Save can't log a copy");
        expect(tester.widget<TextField>(_valueField).focusNode!.hasFocus, isTrue);
        // Waist was logged before; body fat, first in the chips, never was.
        expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Waist').last).selected, isTrue);
        expect(find.text('Logged for Sun, Jan 4: Body weight 82.4 kg'), findsOneWidget);
        expect(find.descendant(of: find.byType(MeasurementForm), matching: find.text('Jan 4, 2026')),
            findsNWidgets(2), reason: 'the day and the photo stay');
        await _enterAndSave(tester, '86');

        expect(find.byType(MeasurementForm), findsNothing);
        expect(find.text('2 measurements logged'), findsOneWidget);
        final weight = app.body.latest(MeasurementKind.weight)!, waist = app.body.latest(MeasurementKind.waist)!;
        expect((weight.value, weight.measuredAt), (82.4, DateTime(2026, 1, 4, 12)));
        expect((waist.value, waist.measuredAt), (86, DateTime(2026, 1, 4, 12)));
        expect(app.progressPhotos.find(photoId)!.measurementIds, unorderedEquals([weight.id, waist.id]));
      });
    });

    testWidgets('closed with its X after two, it reports both', (tester) async {
      final app = await pumpApp(tester);
      await _open(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(_valueField, '82');
      await _tap(tester, find.text('Save and add another'));
      await tester.enterText(_valueField, '18');
      await _tap(tester, find.text('Save and add another'));
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(MeasurementForm), findsNothing);
      expect(app.body.measurements, hasLength(2));
      expect(find.text('2 measurements logged'), findsOneWidget);
    });

    testWidgets('on sale, a free lifter moves on to waist, never a Pro kind, then no more', (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      await _open(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(_valueField, '82');
      await _tap(tester, find.text('Save and add another'));
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Waist').last).selected, isTrue);
      expect(find.text('Save and add another'), findsNothing, reason: 'nothing free is left to log today');
      await _enterAndSave(tester, '86');
      expect(app.body.latest(MeasurementKind.waist)!.value, 86);
    });

    testWidgets("not on an edit, nor on Settings' weigh-in shortcut", (tester) async {
      final app = await pumpApp(tester);
      await _seedWeights(app, [(82, DateTime(2026, 1, 1))]);
      await _open(tester);
      await _tap(tester, _row(app.body.measurements.single.id));
      expect(find.text('Save and add another'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openSettingsGroup(tester, SettingsGroup.body);
      await _tap(tester, find.widgetWithText(TextButton, 'Log'));
      expect(find.byType(MeasurementForm), findsOneWidget);
      expect(find.text('Save and add another'), findsNothing);
    });
  });

  group("iOS: the bar over the decimal pad, which has no return key", () {
    /// The bar's Save: a Save that isn't the sheet's button.
    final barSave = find.byElementPredicate((e) =>
        e.widget is Text &&
        (e.widget as Text).data == 'Save' &&
        e.findAncestorWidgetOfExactType<PrimaryButton>() == null);

    testWidgets("says Save and saves, as Android's done key does", (tester) async {
      final app = await pumpApp(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      await _open(tester);
      await tester.tap(find.byTooltip('Log measurement'));
      await tester.pumpAndSettle();
      expect(barSave, findsOneWidget, reason: 'while the value is focused');
      await tester.enterText(_valueField, '82.4');
      await tester.tap(barSave);
      await tester.pumpAndSettle();
      expect(app.body.latest(MeasurementKind.weight)!.value, 82.4);
      expect(find.byType(MeasurementForm), findsNothing);
      expect(KeyboardDismissScope.doneAction.value, isNull, reason: 'back to Done with the sheet gone');
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a rejected value keeps the keyboard up, reselected', (tester) async {
      final app = await pumpApp(tester);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
      await _open(tester);
      await tester.tap(find.byTooltip('Log measurement'));
      await tester.pumpAndSettle();
      await tester.enterText(_valueField, '0');
      await tester.tap(barSave);
      await tester.pumpAndSettle();
      expect(find.text('Must be above 0'), findsOneWidget);
      expect(app.body.isEmpty, isTrue);
      final field = tester.widget<TextField>(_valueField);
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.controller!.selection, const TextSelection(baseOffset: 0, extentOffset: 1));
      expect(barSave, findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('once Pro is on sale, a free lifter', () {
    testWidgets("sees the Pro kinds marked; a chip still shows its chart, and the empty card offers Pro, "
        "not a Log that opens on body weight", (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      await _seedWeights(app, [(82, DateTime(2026, 1, 1))]);
      await _open(tester);
      expect(find.widgetWithText(ChoiceChip, 'Waist'), findsOneWidget, reason: 'free');
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Chest · Pro'));
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Chest · Pro')).selected, isTrue);
      expect(find.byType(ProScreen), findsNothing, reason: 'the chip is the chart, not an upsell');
      expect(find.text('Logging chest is Pro. Body weight and waist stay free.'), findsOneWidget);
      expect(find.text('Log chest'), findsNothing);

      // The floating button on a Pro kind: body weight, said so, no keyboard yet.
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('Chest is Pro; this logs body weight.'), findsOneWidget);
      expect(find.text('Body weight (kg)'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.context?.widget, isNot(isA<EditableText>()));
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await _tap(tester, find.text('See what Pro adds'));
      expect(find.byType(ProScreen), findsOneWidget);
      // Bought: the kinds open up on the way back.
      app.billing.grantLifetime();
      await app.pro.refresh();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ChoiceChip, 'Chest'), findsOneWidget);
      expect(find.text('Log chest'), findsOneWidget);
    });

    testWidgets('reads on the empty page what stays free', (tester) async {
      await pumpApp(tester, proOnSale: true);
      await _open(tester);
      expect(find.text('Log your body weight to chart it here, and your waist when you measure it. Body fat, '
          'chest, arms and more are Pro.'), findsOneWidget);
      expect(find.textContaining('free for now'), findsNothing);
    });
  });

  group('a new progress photo from the sheet (F112: a photo row with no photos yet too)', () {
    Future<(AppHarness, _FakePicker)> pump(WidgetTester tester) async {
      final picker = _FakePicker();
      addTearDown(() => picker.dir.deleteSync(recursive: true));
      final app = await pumpApp(tester, imagePicker: picker);
      return (app, picker);
    }

    testWidgets('with no photos, Add photo offers Take a photo / Choose from library; the shot is added '
        'and linked on Save, dated when it was taken', (tester) async {
      await FakeClock().run(() async {
        final (app, picker) = await pump(tester);
        await _open(tester);
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        expect(find.text('Progress photo'), findsOneWidget);
        expect(find.text('None'), findsOneWidget);
        await _tap(tester, find.text('Add photo'));
        expect(find.text('Choose from library'), findsOneWidget);
        await tester.tap(find.text('Take a photo'));
        await tester.pumpAndSettle();
        expect(picker.last, ImageSource.camera);
        expect(app.progressPhotos.length, 0, reason: 'only on Save');
        expect(find.text('Change photo'), findsOneWidget);

        await _pickDay(tester, DateTime(2025, 12, 20));
        await _enterAndSave(tester, '81');
        final m = app.body.measurements.single;
        final photo = app.progressPhotos.photos.single;
        expect(photo.takenAt.difference(_now).inMinutes, 0, reason: "the shot's own moment, not the entry's day");
        expect(app.progressPhotos.photoForMeasurement(m.id)!.id, photo.id);
      });
    });

    testWidgets('closed unsaved, the new photo leaves nothing behind', (tester) async {
      final (app, _) = await pump(tester);
      await _open(tester);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Add photo'));
      await tester.tap(find.text('Choose from library'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(app.progressPhotos.length, 0);
      expect(app.body.isEmpty, isTrue);
    });

    testWidgets("with photos, the picker's library choice is dated by the entry's day, changed after too",
        (tester) async {
      await FakeClock().run(() async {
        final (app, picker) = await pump(tester);
        final old = await _photo(tester, app, DateTime(2025, 11, 1, 9));
        await _open(tester);
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Add photo'));
        expect(find.text('Choose a progress photo'), findsOneWidget);
        await tester.tap(find.text('Choose from library'));
        await tester.pumpAndSettle();
        expect(picker.last, ImageSource.gallery);
        await _pickDay(tester, DateTime(2025, 12, 20));
        await _enterAndSave(tester, '81');
        final added = app.progressPhotos.photos.firstWhere((p) => p.id != old);
        expect(added.takenAt, DateTime(2025, 12, 20, 12));
        expect(app.progressPhotos.photoForMeasurement(app.body.measurements.single.id)!.id, added.id);
      });
    });
  });

  testWidgets("Measures' bar opens the progress photos, on the empty page and with entries", (tester) async {
    final app = await pumpApp(tester);
    await _open(tester);
    await _tap(tester, find.byTooltip('Progress photos'));
    expect(find.byType(ProgressPhotosScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _seedWeights(app, [(82, DateTime(2026, 1, 1))]);
    await tester.pumpAndSettle();
    expect(find.text('No measurements yet'), findsNothing);
    await _tap(tester, find.byTooltip('Progress photos'));
    expect(find.byType(ProgressPhotosScreen), findsOneWidget);
  });

  group('Settings', () {
    testWidgets("the body weight row: 'Body weight 82.4 kg · Jan 5 · Log', Log adds a weigh-in "
        'and the row opens Measures', (tester) async {
      await FakeClock().run(() async {
        final app = await pumpApp(tester);
        await openSettingsGroup(tester, SettingsGroup.body);
        final row = find.text('Body weight');
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        expect(find.text('Not logged yet'), findsOneWidget);
        expect(find.text('Weight (kg)'), findsNothing, reason: 'the old field is gone');

        await _tap(tester, find.widgetWithText(TextButton, 'Log'));
        expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Body weight')).selected, isTrue);
        await _enterAndSave(tester, '82.4');
        expect(find.text('Body weight logged'), findsOneWidget);
        expect(find.text('82.4 kg · Jan 5'), findsOneWidget);
        expect(app.body.latest(MeasurementKind.weight)!.value, 82.4);

        await _tap(tester, find.text('82.4 kg · Jan 5'));
        expect(find.byType(BodyScreen), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(SettingsGroupScreen), findsOneWidget);
      });
    });

    testWidgets("the height saves as the page is left, keeping the profile's old weight and logging no weigh-in",
        (tester) async {
      final app = await pumpApp(tester,
          seed: (db) => db.insert('user_profile', const UserProfile(heightCm: 175, weightKg: 80).toMap()));
      await openSettingsGroup(tester, SettingsGroup.body);
      await tester.ensureVisible(find.text('Body weight'));
      await tester.pumpAndSettle();
      expect(find.text('80 kg · from your profile'), findsOneWidget);
      expect(find.text('Save profile'), findsNothing, reason: 'nothing to forget to tap');
      final height = find.widgetWithText(TextFormField, 'Height (cm)');
      await tester.enterText(height, '400');
      await tester.pump();
      expect(find.text('Too large'), findsOneWidget, reason: 'the error shows in place');
      await tester.enterText(height, '176');
      await tester.pageBack();
      await tester.pumpAndSettle();
      final row = (await app.db.db.query('user_profile')).single;
      expect((row['height_cm'], row['weight_kg']), (176.0, 80.0));
      expect(app.body.isEmpty, isTrue);
    });

    testWidgets('with lb the height is feet and inches: untouched it stays exact, typed it is stored in cm',
        (tester) async {
      final app = await pumpApp(tester,
          seed: (db) => db.insert('user_profile', const UserProfile(heightCm: 180).toMap()));
      await app.settings.setUnit(WeightUnit.lb);
      Future<Object?> stored() async => (await app.db.db.query('user_profile')).single['height_cm'];
      final feet = find.widgetWithText(TextField, 'Height'), inches = find.widgetWithText(TextField, 'Inches');
      await openSettingsGroup(tester, SettingsGroup.body);
      await tester.ensureVisible(inches);
      await tester.pumpAndSettle();
      expect(find.text('Height (cm)'), findsNothing);
      expect(find.descendant(of: feet, matching: find.text('5')), findsOneWidget);
      expect(find.descendant(of: inches, matching: find.text('10.9')), findsOneWidget);
      await tester.tap(inches);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await stored(), 180.0, reason: 'not 180.09 through 5 ft 10.9 in');

      await tester.tap(find.text(SettingsGroup.body.title));
      await tester.pumpAndSettle();
      await tester.ensureVisible(inches);
      await tester.pumpAndSettle();
      await tester.enterText(feet, '6');
      await tester.enterText(inches, '0');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await stored(), closeTo(182.88, 1e-9));
    });

    testWidgets('a height changed in Nutrition targets shows in Settings on the way back', (tester) async {
      final app = await pumpApp(tester,
          seed: (db) => db.insert('user_profile', const UserProfile(heightCm: 175).toMap()));
      await openSettingsGroup(tester, SettingsGroup.body);
      await _tap(tester, find.text('Nutrition targets'));
      final nutritionHeight = find.widgetWithText(TextFormField, 'Height (cm)');
      await tester.enterText(nutritionHeight, '181');
      await tester.enterText(find.widgetWithText(TextFormField, 'Birth year'), '1990');
      await tester.enterText(find.widgetWithText(TextFormField, 'Body weight (kg)'), '80');
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Male'));
      FocusManager.instance.primaryFocus?.unfocus();
      await _tap(tester, find.text('Save targets'));
      await _tap(tester, find.text('Done'));
      expect(find.byType(SettingsGroupScreen), findsOneWidget);
      final height = find.widgetWithText(TextFormField, 'Height (cm)');
      expect(find.descendant(of: height, matching: find.text('181')), findsOneWidget);
      // Left now, it doesn't write the old 175 back.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect((await app.db.db.query('user_profile')).single['height_cm'], 181.0);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets('${platform.name}: 200% text on a 360 × 640 phone, the feet and inches fit', (tester) async {
        AppPlatform.debugIsIOS = platform == TargetPlatform.iOS;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = await pumpApp(tester,
            size: const Size(360, 640),
            seed: (db) => db.insert('user_profile', const UserProfile(heightCm: 180).toMap()));
        await app.settings.setUnit(WeightUnit.lb);
        unawaited(_nav(tester).push(
            MaterialPageRoute<void>(builder: (_) => const SettingsGroupScreen(group: SettingsGroup.body))));
        await tester.pumpAndSettle();
        for (final label in ['Height', 'Inches']) {
          final field = find.widgetWithText(TextField, label);
          await tester.ensureVisible(field);
          await tester.pumpAndSettle();
          expect(field.hitTestable(), findsOneWidget, reason: label);
        }
        // A RenderFlex overflow would have failed the test by now.
      });
    }
  });

  testWidgets("Trends' Body weight card: the latest weigh-in and its change, opening Measures",
      (tester) async {
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await openProgress(tester, ProgressSegment.trends);
      final card = find.text('Body weight');
      await tester.scrollUntilVisible(card, 300, scrollable: find.byType(Scrollable).last);
      expect(find.text('Log body weight'), findsOneWidget);

      await _seedWeights(app, [(83, DateTime(2025, 11, 20, 7)), (82, DateTime(2025, 12, 6, 7)), (81.2, _now)]);
      await tester.pumpAndSettle();
      expect(find.text('81.2 kg'), findsOneWidget);
      expect(find.text('−0.8 kg in 30 days'), findsOneWidget);
      // Both open the Progress tab's Measures, on body weight.
      final segments = find.byType(GlassSegmented<ProgressSegment>);
      ProgressSegment page() => tester.widget<GlassSegmented<ProgressSegment>>(segments).selected;
      await _tap(tester, find.text('81.2 kg'));
      expect(find.byType(BodyScreen), findsOneWidget);
      expect(page(), ProgressSegment.measures);
      await _tap(tester, find.descendant(of: segments, matching: find.text('Trends')));
      final measures =
          find.descendant(of: find.byType(TrendsScreen), matching: find.widgetWithText(TextButton, 'Measures'));
      await _tap(tester, measures);
      expect(find.byType(BodyScreen), findsOneWidget);
      expect(page(), ProgressSegment.measures);
      await _tap(tester, find.descendant(of: segments, matching: find.text('Trends')));

      // Log beside it: the next weigh-in straight from Trends, on Body weight.
      expect(find.bySemanticsLabel('Log body weight'), findsOneWidget, reason: 'not a bare "Log" among the cards');
      await _tap(tester, find.widgetWithText(TextButton, 'Log'));
      expect(find.byType(MeasurementForm), findsOneWidget);
      expect(find.text('Body weight (kg)'), findsOneWidget);
      // The iOS bar over the number pad saves the form, as Android's done
      // key does, while the value has focus.
      expect(KeyboardDismissScope.doneAction.value?.label, 'Save');
      await tester.enterText(_valueField, '80.6');
      KeyboardDismissScope.doneAction.value!.run();
      await tester.pumpAndSettle();
      expect(find.byType(MeasurementForm), findsNothing);
      expect(find.text('Body weight logged'), findsOneWidget);
      expect(app.body.history(MeasurementKind.weight), hasLength(4));
      expect(KeyboardDismissScope.doneAction.value, isNull);
    });
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets("Trends' Body weight card at 200% on a 360 dp ${platform.name} phone: Log under the weigh-in",
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = await pumpApp(tester, size: const Size(360, 640));
        await app.body.add(kind: MeasurementKind.weight, value: 81.2, measuredAt: DateTime.now());
        await openProgress(tester, ProgressSegment.trends);
        final value = find.text('81.2 kg');
        await tester.scrollUntilVisible(value, 300,
            scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'no overflow');
        expect(tester.getTopLeft(find.text('Log')).dy, greaterThan(tester.getBottomLeft(value).dy));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  // The change says the day it is from unless that is about 30 days back.
  for (final (name, weights, line) in [
    ('one weigh-in', [(83.0, DateTime(2025, 10, 1, 7))], 'Your first weigh-in'),
    ('none in 30 days', [(83.0, DateTime(2025, 10, 1, 7)), (82.0, DateTime(2025, 11, 1, 7))],
        'No weigh-in in the last 30 days'),
    ('a year apart', [(90.0, DateTime(2025, 1, 1, 7)), (85.0, _now)], '−5 kg since Jan 1, 2025'),
    ('a week apart', [(85.6, DateTime(2025, 12, 29, 7)), (85.0, _now)], '−0.6 kg since Dec 29, 2025'),
  ]) {
    testWidgets("Trends' Body weight card and Measures: $name", (tester) async {
      await FakeClock().run(() async {
        final app = await pumpApp(tester);
        await _seedWeights(app, weights);
        await openProgress(tester, ProgressSegment.trends);
        await tester.scrollUntilVisible(find.text(line), 300, scrollable: find.byType(Scrollable).last);
        expect(find.text(line), findsOneWidget);
        await _open(tester);
        expect(find.descendant(of: find.byType(BodyScreen), matching: find.text(line)),
            weights.length == 1 ? findsNothing : findsOneWidget,
            reason: 'one entry says so in range');
      });
    });
  }

  testWidgets('the screen and the sheet meet the tap-target and label guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    await FakeClock().run(() async {
      final app = await pumpApp(tester);
      await _seedWeights(app, [(82.4, DateTime(2025, 12, 1, 7)), (81.1, _now)]);
      final photo = await _photo(tester, app, _now);
      await app.progressPhotos.linkMeasurement(app.body.measurements.first.id, photo);
      await _open(tester);
      for (final g in [androidTapTargetGuideline, iOSTapTargetGuideline, labeledTapTargetGuideline]) {
        await expectLater(tester, meetsGuideline(g), reason: g.description);
      }
      await _tap(tester, _row(app.body.measurements.first.id));
      for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
        await expectLater(tester, meetsGuideline(g), reason: 'the sheet: ${g.description}');
      }
    });
    semantics.dispose();
  });

  group('large text (200%) on a 360 × 640 phone', () {
    const small = Size(360, 640);
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets('${platform.name}: the screen, the sheet and the photo picker', (tester) async {
        AppPlatform.debugIsIOS = platform == TargetPlatform.iOS;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await FakeClock().run(() async {
          final app = await pumpApp(tester, size: small);
          await _seedWeights(app, [(82.4, DateTime(2025, 12, 1, 7)), (81.1, _now)]);
          await app.body.add(
              kind: MeasurementKind.weight,
              value: 81,
              measuredAt: DateTime(2025, 12, 15),
              note: 'A long note about how the weigh-in went this morning, before breakfast');
          await _photo(tester, app, _now);
          await _open(tester);
          for (final list in tester.stateList<ScrollableState>(find.byType(Scrollable)).toList()) {
            if (!list.mounted || list.position.axis != Axis.vertical) continue;
            list.position.jumpTo(list.position.maxScrollExtent);
            await tester.pumpAndSettle();
          }
          final row = _row(app.body.measurements.first.id);
          // Back up to the history: the InBody card ends the page.
          await tester.scrollUntilVisible(row, -200,
              scrollable: find.descendant(of: find.byType(BodyScreen), matching: find.byType(Scrollable)).first);
          await tester.pumpAndSettle();
          await _tap(tester, row);
          expect(find.byType(MeasurementForm), findsOneWidget);
          for (final label in ['Save changes', 'Delete entry', 'Change date', 'Change photo', 'Add photo']) {
            final f = find.text(label);
            if (f.evaluate().isEmpty) continue;
            await tester.ensureVisible(f);
            await tester.pumpAndSettle();
            expect(f.hitTestable(), findsOneWidget, reason: '$label in reach');
          }
          await _tap(tester, find.text('Add photo'));
          expect(find.text('Choose a progress photo'), findsOneWidget);
          Navigator.of(tester.element(find.text('Choose a progress photo'))).pop();
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();

          // A new entry's second button.
          await tester.tap(platform == TargetPlatform.iOS
              ? find.byTooltip('Log measurement')
              : find.byType(FloatingActionButton));
          await tester.pumpAndSettle();
          final another = find.text('Save and add another');
          await tester.ensureVisible(another);
          await tester.pumpAndSettle();
          expect(another.hitTestable(), findsOneWidget);
          // A RenderFlex overflow anywhere would have failed the test by now.
        });
      });
    }
  });

  group('text contrast (4.5:1) in every palette, dark and light', () {
    for (final palette in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('${palette.name} (${palette.brightness.name}): the screen and the sheet',
          (tester) async {
        await FakeClock().run(() async {
          final app = await pumpApp(tester, prefs: {
            'settings.theme': palette.id,
            SettingsController.themeModeKey: palette.brightness.name,
          });
          await _seedWeights(app, [(82.4, DateTime(2025, 12, 1, 7)), (81.1, DateTime(2026, 1, 4, 7))]);
          await _open(tester);
          final shown = tester.element(find.byType(BodyScreen)).palette;
          expect((shown.id, shown.brightness), (palette.id, palette.brightness));
          for (final text in [
            find.text('81.1 kg'),
            find.text('Yesterday'),
            find.text('−1.3 kg since Dec 1, 2025'),
            find.text('Jan 4, 2026'),
            find.text('−1.3 kg'),
            find.text('Body weight history'),
            find.text('Waist'),
          ]) {
            expectReadableText(tester, text, palette);
          }
          await _tap(tester, _row(app.body.measurements.first.id));
          for (final text in [
            find.text('Edit measurement'),
            find.text('Date'),
            find.text('Change date'),
            find.text('Delete entry'),
          ]) {
            expectReadableText(tester, text, palette);
          }
        });
      });
    }
  });
}
