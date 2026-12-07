// P8 (part 2) walked through the real app on a simulator or phone, in dark
// and then light mode: the drawer's Measures (the body-weight chart, the
// waist chip), the Log measurement sheet (with its progress-photo row),
// Settings' body-weight row and "Count body weight in volume", the progress
// photos' Compare (pick two, side by side, the before/after slider), an
// exercise's detail screen opened from the library (Summary with the muscle
// map, the chart and the records, Set records, History, How to; and the
// bodyweight Pull-ups' Summary), and Trends' Overview with hard sets per
// muscle and the muscle map. On an install with the demo data:
//
//   flutter test integration_test/p8ui_flow_test.dart \
//     --dart-define=DEMO_DATA=true --dart-define=P8UI_SHOTS=true -d <simulator>
//
// Each step prints "P8UI ✓ <step>". With P8UI_SHOTS it stops at each screen
// worth a screenshot: it prints "P8UI SHOT <name>" and waits (up to 60 s)
// for a file of that name in the app's Documents/p8ui_shots folder, which
// the host writes once it has taken the screenshot. Before each pass it
// prints "P8UI MODE <dark|light>".
//
// What it changes is put back: the two progress photos it adds (drawn here,
// not real ones) are deleted, nothing is logged (the sheet is closed
// unsaved), and the theme is restored.
//
// Note: `flutter test` on a device uninstalls the app when the run ends.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/progress_photo.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/body_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/progress_photo_compare_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/body_store.dart';
import 'package:workout_tracker/state/progress_photo_store.dart';
import 'package:workout_tracker/state/rest_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/exercise_thumb.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/glass_sheet.dart';
import 'package:workout_tracker/widgets/measurement_sheet.dart';
import 'package:workout_tracker/widgets/muscle_map.dart';
import 'package:workout_tracker/widgets/muscle_pictogram.dart';

const _shots = bool.fromEnvironment('P8UI_SHOTS');

late WidgetTester _t;
late Directory _acks;

Future<void> _pumpFor(Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _settle([Duration atLeast = const Duration(milliseconds: 600)]) async {
  await _pumpFor(atLeast);
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (SchedulerBinding.instance.transientCallbackCount > 0 && DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _waitFor(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _waitGone(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isNotEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f to go');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(Finder f) async {
  await _t.ensureVisible(f.first);
  await _t.pump();
  await _t.tap(f.first);
  await _settle();
}

Future<void> _tapInPlace(Finder f) async {
  await _t.tap(f.first);
  await _settle();
}

/// Closes the route on top of the app's navigator, as the system back
/// gesture does.
Future<void> _back() async {
  final nav = Navigator.of(_t.element(find.byType(MainShell, skipOffstage: false)), rootNavigator: true);
  await nav.maybePop();
  await _settle();
}

Future<void> _step(String name, Future<void> Function() body) async {
  debugPrint('P8UI ▶ $name');
  await body();
  debugPrint('P8UI ✓ $name');
}

Future<void> _shot(String name) async {
  if (!_shots) return;
  await _settle(const Duration(milliseconds: 400));
  final ack = File('${_acks.path}/$name');
  if (ack.existsSync()) ack.deleteSync();
  debugPrint('P8UI SHOT $name');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!ack.existsSync()) {
    if (DateTime.now().isAfter(end)) fail('No screenshot taken for $name');
    await _t.pump(const Duration(milliseconds: 50));
  }
}

BuildContext get _shell => _t.element(find.byType(MainShell, skipOffstage: false));
late SettingsController _settings;

/// A tab by its label. History, Trends and Measures are the Progress tab's
/// pages (owner, 17 Oct): Progress, then the page's segment.
/// The exercise library, from the Programs header's Exercises (owner,
/// 5 Dec: no longer a tab), a page over the tabs.
Future<void> _exercises() async {
  await _tab('Programs');
  await _tap(find.byKey(RoutinesScreen.exercisesKey));
  await _waitFor(find.byType(ExerciseLibraryScreen));
}

Future<void> _tab(String label) async {
  final page = ProgressSegment.values.any((s) => s.label == label);
  await _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(page ? 'Progress' : label)));
  if (page) {
    await _tap(find
        .descendant(
            of: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'ProgressScreen'),
            matching: find.text(label))
        .first);
  }
}

Future<void> _openDrawer() async {
  final avatar = find.byTooltip('Settings');
  if (avatar.evaluate().isEmpty) {
    await _tab('Home');
    await _t.scrollUntilVisible(
      avatar,
      -300,
      scrollable:
          find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first,
    );
  }
  await _tap(avatar);
  await _waitFor(find.byType(SettingsScreen));
}

/// Where the side menu's places are now (owner, 13 Oct): Settings from
/// the gear, Measures and Progress photos on Trends' body card (Measures is
/// the Progress tab's page since 17 Oct), the guides and About in
/// Settings › Help & about.
Future<void> _drawerItem(String label) async {
  switch (label) {
    case 'Settings':
      await _openDrawer();
    case 'Measures' || 'Progress photos':
      await _tab('Trends');
      final button = find.descendant(
          of: find.byType(TrendsScreen), matching: find.text(label == 'Measures' ? 'Measures' : 'Photos'));
      await _t.scrollUntilVisible(button, 300, scrollable: find.byType(Scrollable).last);
      await _tapInPlace(button.last);
    default:
      await _openDrawer();
      await _tapInPlace(find.text(SettingsGroup.help.title));
      await _tapInPlace(find.text(label));
  }
}

/// The vertical list on screen inside [of] (tab views keep their other
/// tabs alive off screen).
Finder _list(Finder of) => find
    .descendant(
        of: of,
        matching: find.byWidgetPredicate(
            (w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical))
    .hitTestable()
    .first;

Future<void> _scrollTo(Finder target, Finder of, {double alignment = 0.2}) async {
  await _t.scrollUntilVisible(target, 250, scrollable: _list(of), maxScrolls: 80);
  await Scrollable.ensureVisible(_t.element(target.first), alignment: alignment);
  await _settle();
}

/// A plain drawn picture, standing in for a progress photo (portrait, a
/// figure on a backdrop), written to a temporary PNG.
Future<String> _drawnPhoto(String name, Color backdrop, double waist) async {
  const w = 600.0, h = 800.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = backdrop);
  final body = Paint()..color = const Color(0xFFE0B89A);
  canvas.drawCircle(const Offset(w / 2, 170), 70, body);
  canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromCenter(center: const Offset(w / 2, 430), width: 140 + waist, height: 360),
          const Radius.circular(60)),
      body);
  canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(w / 2 - 70, 600, 50, 200), const Radius.circular(20)),
      body);
  canvas.drawRRect(
      RRect.fromRectAndRadius(
          const Rect.fromLTWH(w / 2 + 20, 600, 50, 200), const Radius.circular(20)),
      body);
  final image = await recorder.endRecording().toImage(w.toInt(), h.toInt());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File('${Directory.systemTemp.path}/$name.png');
  await file.writeAsBytes(png!.buffer.asUint8List(), flush: true);
  return file.path;
}

Future<void> _pass(String mode) async {
  debugPrint('P8UI MODE $mode');
  await _settings.setThemeMode(mode == 'dark' ? ThemeMode.dark : ThemeMode.light);
  await _settle(const Duration(seconds: 1));
  final body = _shell.read<BodyStore>();

  await _step('$mode: Measures from the drawer, charting the demo weigh-ins', () async {
    await _drawerItem('Measures');
    await _waitFor(find.byType(BodyScreen));
    expect(find.widgetWithText(AppBar, 'Measures'), findsNothing, reason: "the Progress tab's page");
    final latest = body.latest(MeasurementKind.weight)!;
    expect(latest.value, DemoSeeder.weighIns.last);
    expect(find.text('81.1 kg'), findsWidgets, reason: 'the headline and the newest row');
    expect(find.widgetWithText(ChoiceChip, 'Body weight'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Waist'), findsOneWidget);
    expect(find.text('4M'), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    await _shot('${mode}_01_measures');
    await _tap(find.widgetWithText(ChoiceChip, 'Waist'));
    expect(find.text('86.5 cm'), findsWidgets);
    await _shot('${mode}_02_measures_waist');
    await _tap(find.widgetWithText(ChoiceChip, 'Body weight'));
    // The merge of main into ux1: a swiped entry's Undo is the app's one
    // (UX round 1's showUndoSnack). Undo puts the weigh-in back.
    final row = find.byKey(ValueKey(latest.id));
    await _t.ensureVisible(row);
    await _settle();
    await _t.drag(row, const Offset(-500, 0));
    await _settle();
    await _waitFor(find.text('Body weight entry deleted'));
    expect(body.find(latest.id), isNull);
    expect(find.widgetWithText(SnackBarAction, 'Undo'), findsOneWidget);
    await _shot('${mode}_02b_measures_delete_undo');
    await _tapInPlace(find.text('Undo'));
    await _waitFor(row);
    expect(body.find(latest.id)!.value, latest.value);
  });

  await _step('$mode: the Log measurement sheet, closed unsaved', () async {
    final count = body.measurements.length;
    // iOS logs from the bar's +; Android from the floating button.
    final plus = find.byTooltip('Log measurement');
    await _tapInPlace(plus.evaluate().isNotEmpty
        ? plus
        : find.widgetWithText(FloatingActionButton, 'Log measurement'));
    await _waitFor(find.byType(MeasurementForm));
    expect(find.text('Body weight (kg)'), findsOneWidget);
    expect(find.text('Progress photo'), findsOneWidget, reason: 'there are photos');
    await _t.enterText(
        find.descendant(of: find.byType(MeasurementForm), matching: find.byType(TextField)).first,
        '80.9');
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    await _shot('${mode}_03_add_sheet');
    // Closed by its X (UX round 1's on every sheet).
    expect(find.byType(SheetCloseButton), findsOneWidget);
    await _tapInPlace(find.byTooltip('Close'));
    await _waitGone(find.byType(MeasurementForm));
    expect(body.measurements.length, count, reason: 'nothing logged');
    await _back();
    await _waitGone(find.byType(BodyScreen));
  });

  await _step('$mode: Settings\' body weight row and the volume switch', () async {
    await _drawerItem('Settings');
    final row = find.text('Body weight');
    await _waitFor(find.byType(SettingsScreen));
    await _settle();
    await _t.scrollUntilVisible(row, 300,
        scrollable: _list(find.byType(SettingsScreen)), maxScrolls: 80);
    await Scrollable.ensureVisible(_t.element(row), alignment: 0.3);
    await _settle();
    expect(find.text('81.1 kg · ${_mmmd(body.latest(MeasurementKind.weight)!.measuredAt)}'), findsOneWidget);
    expect(find.text('Count body weight in volume'), findsOneWidget);
    expect(_settings.bodyweightInVolume, isTrue);
    await _shot('${mode}_04_settings_body_weight');
    // The row opens Measures.
    await _tap(find.text('81.1 kg · ${_mmmd(body.latest(MeasurementKind.weight)!.measuredAt)}'));
    await _waitFor(find.byType(BodyScreen));
    await _back();
    await _waitGone(find.byType(BodyScreen));
    await _back();
  });

  await _step('$mode: progress photos\' Compare: pick two, side by side, the slider', () async {
    await _drawerItem('Progress photos');
    await _waitFor(find.byTooltip('Compare photos'));
    await _shot('${mode}_05_progress_photos');
    await _tapInPlace(find.byTooltip('Compare photos'));
    await _waitFor(find.widgetWithText(AppBar, 'Pick 2 photos'));
    final photos = _shell.read<ProgressPhotoStore>().photos;
    for (final photo in [photos.last, photos.first]) {
      await _tapInPlace(find.bySemanticsLabel(
          RegExp('^Progress photo, ${RegExp.escape(_yMMMd(photo.takenAt))}')));
    }
    await _waitFor(find.widgetWithText(AppBar, '2 photos picked'));
    await _shot('${mode}_06_compare_picked');
    await _tapInPlace(find.text('Compare').last);
    await _waitFor(find.byType(ProgressPhotoCompareScreen));
    expect(find.textContaining('days apart'), findsOneWidget);
    expect(find.textContaining('weighed'), findsWidgets, reason: 'the nearest weigh-ins');
    await _shot('${mode}_07_compare_side_by_side');
    await _tapInPlace(find.text('Slider'));
    expect(find.byType(Slider), findsOneWidget);
    await _shot('${mode}_08_compare_slider');
    await _back();
    await _waitGone(find.byType(ProgressPhotoCompareScreen));
    await _back();
    await _waitGone(find.byTooltip('Compare photos'));
  });

  await _step('$mode: Barbell Bench Press\'s detail from the library: Summary, records, History, How to',
      () async {
    await _exercises();
    await _t.enterText(find.byType(TextField).first, 'barbell bench press');
    await _settle();
    FocusManager.instance.primaryFocus?.unfocus();
    await _settle();
    await _tap(find.text('Barbell Bench Press').first);
    await _waitFor(find.byType(ExerciseDetailScreen));
    final detail = find.byType(ExerciseDetailScreen);
    final route = ModalRoute.of(_t.element(detail))!;
    expect(route.settings.name, AppRoutes.exerciseDetail);
    expect(find.widgetWithText(Tab, 'Summary'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'History'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'How to'), findsOneWidget);
    await _shot('${mode}_09_detail_summary');
    await _scrollTo(find.widgetWithText(ChoiceChip, 'e1RM'), detail, alignment: 0.6);
    await _shot('${mode}_10_detail_summary_chart');
    await _scrollTo(find.text('Personal records'), detail, alignment: 0.05);
    await _shot('${mode}_11_detail_records');
    // How records are counted: a glass sheet with the X since the merge.
    await _tapInPlace(find.byTooltip('How records are counted'));
    await _waitFor(find.text('How records are counted'));
    expect(find.byType(SheetCloseButton), findsOneWidget);
    await _shot('${mode}_11b_detail_records_explainer');
    await _tapInPlace(find.byTooltip('Close'));
    await _waitGone(find.byType(SheetCloseButton));
    await _scrollTo(find.text('Set records'), detail, alignment: 0.1);
    await _tapInPlace(find.text('Set records'));
    await _scrollTo(find.text('1 rep'), detail, alignment: 0.1);
    await _shot('${mode}_12_detail_set_records');
    await _scrollTo(find.text('20 reps'), detail, alignment: 0.9);
    expect(find.text('est.'), findsWidgets, reason: 'rows no set reached');
    await _shot('${mode}_13_detail_set_records_20');
    // With history the records lead; the muscles and the demo follow them.
    await _scrollTo(find.descendant(of: detail, matching: find.byType(MuscleMap)), detail, alignment: 0.3);
    expect(find.descendant(of: detail, matching: find.byType(MuscleMap)), findsOneWidget);
    await _tapInPlace(find.widgetWithText(Tab, 'History'));
    await _settle();
    expect(find.textContaining(' kg × '), findsWidgets);
    await _shot('${mode}_14_detail_history');
    await _tapInPlace(find.widgetWithText(Tab, 'How to'));
    await _settle();
    expect(find.text('Form tips'), findsOneWidget);
    await _shot('${mode}_15_detail_how_to');
    // The lifter's notes, under the demo, the tips and Single side: below
    // the fold on a shorter phone (the iPhone 17 Pro), so scrolled to.
    await _scrollTo(find.text('Notes'), detail, alignment: 0.3);
    expect(find.text('Notes'), findsOneWidget);
    await _shot('${mode}_15b_detail_how_to_notes');
    await _back();
    await _waitGone(detail);
    // Back on Programs, out of the library.
    await _back();
    await _waitGone(find.byType(ExerciseLibraryScreen));
  });

  await _step('$mode: the bodyweight Pull-ups\' Summary (the named route)', () async {
    Navigator.of(_shell).pushNamed(AppRoutes.exerciseDetail,
        arguments: {'exerciseId': DemoSeeder.pullUpId});
    await _waitFor(find.byType(ExerciseDetailScreen));
    await _settle();
    final detail = find.byType(ExerciseDetailScreen);
    expect(find.widgetWithText(ChoiceChip, 'Most reps'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'e1RM'), findsNothing);
    await _shot('${mode}_16_pullups_summary');
    await _scrollTo(find.widgetWithText(ChoiceChip, 'Most reps'), detail, alignment: 0.1);
    await _shot('${mode}_17_pullups_chart');
    await _back();
    await _waitGone(detail);
  });

  await _step('$mode: Trends › Overview: hard sets per muscle and the muscle map', () async {
    await _tab('Trends');
    await _tap(find.widgetWithText(Tab, 'Overview'));
    final trends = find.byType(TrendsScreen);
    final map = find.descendant(of: trends, matching: find.byType(MuscleMap));
    await _t.scrollUntilVisible(map, 300, scrollable: _list(trends), maxScrolls: 80);
    await Scrollable.ensureVisible(_t.element(find.text('Hard sets per muscle')), alignment: 0.05);
    await _settle();
    expect(find.text('This week'), findsWidgets);
    expect(find.text('Last week'), findsOneWidget);
    expect(find.text('4-week avg'), findsOneWidget);
    await _shot('${mode}_18_trends_muscle_map');
    await _tap(find.text('Last week'));
    await _settle();
    await Scrollable.ensureVisible(_t.element(find.text('Hard sets per muscle')), alignment: 0.05);
    await _settle();
    await _shot('${mode}_19_trends_last_week');
    await _t.scrollUntilVisible(find.text('Calves'), 200, scrollable: _list(trends), maxScrolls: 80);
    await Scrollable.ensureVisible(_t.element(find.text('Calves').last), alignment: 0.8);
    await _settle();
    expect(find.textContaining('range'), findsWidgets, reason: 'each bar\'s status in words');
    expect(find.descendant(of: trends, matching: find.byType(MusclePictogram)), findsWidgets,
        reason: 'each muscle led by its pictogram (the merge of main into ux1)');
    await _shot('${mode}_20_trends_sets_per_muscle');
    final card = find.descendant(of: trends, matching: find.text('Body weight'));
    await _t.scrollUntilVisible(card, 300, scrollable: _list(trends), maxScrolls: 80);
    await Scrollable.ensureVisible(_t.element(card.last), alignment: 0.3);
    await _settle();
    await _shot('${mode}_21_trends_body_weight_card');
    await _tap(find.text('This week').first);
    // Lifts' Personal records lead with UX round 1's thumbnails.
    await _tap(find.widgetWithText(Tab, 'Lifts'));
    // A Beginner's Lifts list "Best sets" instead; both rows lead so.
    final records = find.descendant(
        of: trends,
        matching: find.byWidgetPredicate((w) => w is Text && (w.data == 'Personal records' || w.data == 'Best sets')));
    await _t.scrollUntilVisible(records, 300, scrollable: _list(trends), maxScrolls: 80);
    await Scrollable.ensureVisible(_t.element(records), alignment: 0.1);
    await _settle();
    expect(find.descendant(of: trends, matching: find.byType(ExerciseThumb)), findsWidgets);
    await _shot('${mode}_22_trends_records_thumbnails');
    await _tap(find.widgetWithText(Tab, 'Overview'));
    await _tab('Home');
  });
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _mmmd(DateTime d) => '${_months[d.month - 1]} ${d.day}';
String _yMMMd(DateTime d) => '${_mmmd(d)}, ${d.year}';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P8 part 2: Measures, Settings, Compare, exercise detail, hard sets, dark and light',
      (tester) async {
    _t = tester;
    final semantics = tester.ensureSemantics();
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    final keys = [
      RestStore.permissionAskedKey,
      RestStore.exactAskedKey,
      SettingsController.themeModeKey,
    ];
    final before = {for (final k in keys) k: prefs.get(k)};
    await prefs.setBool(RestStore.permissionAskedKey, true);
    await prefs.setBool(RestStore.exactAskedKey, true);
    _acks = Directory('${(await getApplicationDocumentsDirectory()).path}/p8ui_shots')
      ..createSync(recursive: true);
    await app.main();
    await _waitFor(find.byType(MainShell));
    _settings = _shell.read<SettingsController>();
    await _settle();
    // Two drawn progress photos, six weeks apart, beside the demo weigh-ins.
    final photoStore = _shell.read<ProgressPhotoStore>();
    final now = clock.now();
    final added = <ProgressPhoto>[
      ...await photoStore.add([await _drawnPhoto('p8ui_before', const Color(0xFF3A4A5C), 40)],
          takenAt: DateTime(now.year, now.month, now.day, 12).subtract(const Duration(days: 41))),
      ...await photoStore.add([await _drawnPhoto('p8ui_after', const Color(0xFF3F5A4A), 10)],
          takenAt: DateTime(now.year, now.month, now.day, 12).subtract(const Duration(days: 1))),
    ];
    await _settle();
    try {
      for (final mode in ['dark', 'light']) {
        await _pass(mode);
      }
    } finally {
      for (final photo in added) {
        await photoStore.delete(photo.id);
      }
      for (final MapEntry(:key, :value) in before.entries) {
        switch (value) {
          case null:
            await prefs.remove(key);
          case final bool b:
            await prefs.setBool(key, b);
          case final String s:
            await prefs.setString(key, s);
          case final int i:
            await prefs.setInt(key, i);
        }
      }
      debugPrint('P8UI MODE done');
      semantics.dispose();
    }
  });
}
