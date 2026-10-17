// Renders the screens P0 changed to PNGs, for before/after comparisons:
//
//   flutter test tool/screenshots/capture_test.dart
//
// writes docs/devices/after/*.png (another folder with
// --dart-define=SCREENSHOT_DIR=...). The app runs on the test harness with
// the demo data, the bundled fonts and Material icons, as an Android phone
// (390 × 844 dp at 2x). `flutter test` alone never runs this file.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/settings_button.dart';
import 'package:workout_tracker/widgets/muscle_grid.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../../test/support/fonts.dart';
import '../../test/support/harness.dart';
import '../../test/support/typing.dart';

const _dir = String.fromEnvironment('SCREENSHOT_DIR', defaultValue: 'docs/devices/after');

/// Material icons from the SDK, which widget tests otherwise draw as boxes.
Future<void> _loadIcons() async {
  // flutter_tester lives in <sdk>/bin/cache/artifacts/engine/<platform>/.
  final engine = File(Platform.resolvedExecutable).parent;
  final font = File('${engine.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf');
  final loader = FontLoader('MaterialIcons')
    ..addFont(font.readAsBytes().then((b) => ByteData.sublistView(b)));
  await loader.load();
}

Future<void> _shot(WidgetTester tester, String name) async {
  await tester.pump();
  // The whole window, routes and overlays included.
  final element = tester.binding.rootElement!;
  await tester.runAsync(() async {
    final image = await captureImage(element);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
    image.dispose();
  });
}

/// The demo data, signed in, on [palette]; [mode] is `dark` or `light`.
Future<AppHarness> _app(WidgetTester tester, AppPalette palette,
    {String mode = 'dark', bool library = false}) async {
  tester.view.physicalSize = phoneSize * 2;
  tester.view.devicePixelRatio = 2;
  final app = await pumpApp(tester,
      size: phoneSize,
      prefs: {'settings.theme': palette.id, 'settings.themeMode': mode},
      librarySeed: library ? bundledLibrary : LibrarySeed.empty,
      seed: (db) => DemoSeeder(db).seedIfEmpty());
  tester.view.physicalSize = phoneSize * 2;
  tester.view.devicePixelRatio = 2;
  await tester.pumpAndSettle();
  return app;
}

/// Opens the demo's Leg Day.
Future<void> _start(WidgetTester tester, AppHarness app) async {
  final legs = app.routines.routines.firstWhere((r) => r.name == 'Leg Day');
  // Not awaited: it completes when the workout closes.
  startWorkout(tester.element(find.byType(MainShell)), routine: legs).ignore();
  await tester.pumpAndSettle();
}

/// Logs two sets, rating the first 8, and rests a little.
Future<void> _logTwo(WidgetTester tester) async {
  await tester.tap(find.text('Log set 1').first);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel('RPE for set 1: 8').first);
  await tester.pump();
  await tester.tap(find.text('Log set 2').first);
  await tester.pump(const Duration(seconds: 12));
  // Let the chips' 150 ms selection fade finish before the picture is taken.
  await tester.pump(const Duration(milliseconds: 200));
}

/// Opens the Progress tab on [segment].
Future<void> _progress(WidgetTester tester, ProgressSegment segment) async {
  final inShell =
      find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first;
  MainShell.openProgress(tester.element(inShell), segment);
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, AppTab tab) async {
  final inShell =
      find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first;
  MainShell.goTo(tester.element(inShell), tab);
  await tester.pumpAndSettle();
}

/// A stand-in progress photo: a figure on a soft gradient, [i] picking the
/// colours. Written as a PNG into [dir]; returns its path.
Future<String> _fakePhoto(WidgetTester tester, Directory dir, int i) async {
  final path = '${dir.path}/photo_$i.png';
  await tester.runAsync(() async {
    const size = Size(600, 800);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final hue = (200 + i * 37) % 360.0;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(size.width, size.height), [
          HSVColor.fromAHSV(1, hue, 0.25, 0.75).toColor(),
          HSVColor.fromAHSV(1, (hue + 40) % 360, 0.35, 0.35).toColor(),
        ]),
    );
    final figure = Paint()..color = const Color(0xCC2B2E33);
    canvas.drawCircle(const Offset(300, 210), 70, figure);
    canvas.drawRRect(
        RRect.fromLTRBR(170 - i * 4.0, 300, 430 + i * 4.0, 820, const Radius.circular(120)), figure);
    final image = await recorder.endRecording().toImage(size.width.toInt(), size.height.toInt());
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(png!.buffer.asUint8List());
    image.dispose();
  });
  return path;
}

/// Decodes [images] in real time, ahead of the widgets that show them: a
/// load a widget starts itself runs in the test's fake time, where reading
/// the file never finishes. The providers must equal the widgets' own.
Future<void> _precache(WidgetTester tester, List<ImageProvider> images) async {
  final context = tester.element(find.byType(Navigator).first);
  await tester.runAsync(() async {
    for (final image in images) {
      await precacheImage(image, context);
    }
  });
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    await _loadIcons();
  });

  testWidgets('Competition: home, session, dialogs, builder, tabs, settings', (tester) async {
    final app = await _app(tester, AppPalettes.competition);
    await _shot(tester, '01_home');

    await _start(tester, app);
    await _shot(tester, '02_session_idle');
    await _logTwo(tester);
    await _shot(tester, '03_session_logged_resting');

    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await _shot(tester, '05_finish_dialog');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // The card's ⋮ menu (H10); Discard sits at the end of the list (H11).
    await tester.tap(find.byTooltip('Options for Back Squat'));
    await tester.pumpAndSettle();
    await _shot(tester, '06_exercise_menu');
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finish').last);
    await tester.pumpAndSettle();
    expect(find.byType(ActiveSessionScreen), findsNothing);
    // The summary takes the workout's place; Done goes Home.
    await _shot(tester, '13_workout_summary');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(tester.element(find.byType(MainShell))).clearSnackBars();
    await tester.pumpAndSettle();

    final legs = app.routines.routines.firstWhere((r) => r.name == 'Leg Day');
    openRoutineBuilder(tester.element(find.byType(MainShell)), routine: legs).ignore();
    await tester.pumpAndSettle();
    await _shot(tester, '07_routine_builder');
    Navigator.of(tester.element(find.byType(RoutineBuilderScreen))).pop();
    await tester.pumpAndSettle();

    await _progress(tester, ProgressSegment.history);
    await _shot(tester, '08_history');
    await _progress(tester, ProgressSegment.trends);
    await _shot(tester, '09_trends');
    await _tab(tester, AppTab.home);

    await tester.tap(find.byType(SettingsButton).first);
    await tester.pumpAndSettle();
    await _shot(tester, '13_drawer');
    await tester.tap(find.descendant(of: find.byType(Drawer), matching: find.text('Settings')));
    await tester.pumpAndSettle();
    await _shot(tester, '10_settings');
    Navigator.of(tester.element(find.byType(SettingsScreen))).pop();
    await tester.pumpAndSettle();

    await _tab(tester, AppTab.routines);
    await _shot(tester, '14_routines');
    await tester.tap(find.text('Exercises'));
    await tester.pumpAndSettle();
    await _shot(tester, '15_routines_exercises');
  });

  for (final mode in ['dark', 'light']) {
    testWidgets('the library ($mode): browse, a filter, pick mode, details', (tester) async {
      final app = await _app(tester, AppPalettes.competition, mode: mode, library: true);
      await app.favorites.toggle('seed-back-squat');
      await _tab(tester, AppTab.routines);
      await tester.tap(find.text('Exercises'));
      await tester.pumpAndSettle();
      await _shot(tester, '20_library_browse_$mode');
      await tester.drag(find.text('Browse by muscle'), const Offset(0, -300));
      await tester.pumpAndSettle();
      await _shot(tester, '21_library_browse_grid_$mode');
      await tester.tap(find.descendant(of: find.byType(MuscleGrid), matching: find.text('Legs')));
      await tester.pumpAndSettle();
      await _shot(tester, '22_library_legs_$mode');
      await tester.tap(find.text('All equipment'));
      await tester.pumpAndSettle();
      await _shot(tester, '23_library_equipment_sheet_$mode');
      await tester.tap(find.text('Barbell').last);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Sort:'));
      await tester.pumpAndSettle();
      await _shot(tester, '24_library_sort_sheet_$mode');
      Navigator.of(tester.element(find.text('Sort by'))).pop();
      await tester.pumpAndSettle();

      pickExercises(tester.element(find.byType(MainShell)), alreadyAdded: {'seed-bench-press'})
          .ignore();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'press');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overhead Press'));
      await tester.tap(find.text('Leg Press'));
      await tester.pumpAndSettle();
      await _shot(tester, '25_library_pick_$mode');
      await tester.tap(find.byTooltip('About Overhead Press'));
      await tester.pumpAndSettle();
      await _shot(tester, '26_exercise_details_$mode');
    });
  }

  testWidgets('the library on iOS: pick mode\'s checkboxes and radios', (tester) async {
    await _app(tester, AppPalettes.competition, library: true);
    pickExercises(tester.element(find.byType(MainShell))).ignore();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leg Press').first);
    await tester.pumpAndSettle();
    await _shot(tester, '27_library_pick_ios');
    await tester.enterText(find.byType(TextField).first, 'curl');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sort: Relevance'));
    await tester.pumpAndSettle();
    await _shot(tester, '28_library_sort_ios');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final (name, size) in [('tablet', Size(820, 1180)), ('ipad_landscape', Size(1366, 1024))]) {
    testWidgets('the library on a $name: the grid at its width', (tester) async {
      final app = await pumpApp(tester,
          size: size, librarySeed: bundledLibrary, seed: (db) => DemoSeeder(db).seedIfEmpty());
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      await tester.pumpAndSettle();
      app.favorites.toggle('seed-back-squat').ignore();
      await _tab(tester, AppTab.routines);
      await tester.tap(find.text('Exercises'));
      await tester.pumpAndSettle();
      await tester.drag(find.text('Browse by muscle'), const Offset(0, -250));
      await tester.pumpAndSettle();
      await _shot(tester, '29_library_$name');
    });
  }

  testWidgets('Up next: the Change sheet', (tester) async {
    await _app(tester, AppPalettes.competition);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await _shot(tester, '16_up_next_change');
  });

  testWidgets('tablet: the rail from 600 dp', (tester) async {
    const size = Size(820, 1180);
    await pumpApp(tester, size: size, seed: (db) => DemoSeeder(db).seedIfEmpty());
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    await tester.pumpAndSettle();
    await _shot(tester, '17_tablet_rail_home');
    await _tab(tester, AppTab.routines);
    await _shot(tester, '18_tablet_rail_routines');
  });

  testWidgets('the weight dialog after typing 60 over 100', (tester) async {
    final app = await _app(tester, AppPalettes.competition);
    await _start(tester, app);
    await _logTwo(tester);
    // The set dock's weight.
    await tester.tap(find.bySemanticsLabel('Weight'));
    await tester.pumpAndSettle();
    await typeKeys(tester, '60');
    await _shot(tester, '04_weight_dialog_typed_60');
  });

  testWidgets('Garage: the green accent as text', (tester) async {
    final app = await _app(tester, AppPalettes.garage);
    await _start(tester, app);
    await _logTwo(tester);
    await _shot(tester, '11_garage_session_logged');
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    await _shot(tester, '12_garage_finish_dialog');
  });

  testWidgets('Trends: Lifts and Goals tabs on a phone', (tester) async {
    final app = await _app(tester, AppPalettes.competition);
    await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 4);
    await app.goals.add(
        type: GoalType.targetOneRepMax, targetValue: 150, exerciseId: 'seed-back-squat');
    await _progress(tester, ProgressSegment.trends);
    await tester.tap(find.widgetWithText(Tab, 'Lifts'));
    await tester.pumpAndSettle();
    await _shot(tester, '30_trends_lifts');
    await tester.tap(find.byType(DropdownMenu<String>));
    await tester.pumpAndSettle();
    await _shot(tester, '31_trends_lift_picker');
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Goals'));
    await tester.pumpAndSettle();
    await _shot(tester, '32_trends_goals');
    await tester.tap(find.widgetWithText(TextButton, 'Add goal'));
    await tester.pumpAndSettle();
    await _shot(tester, '33_trends_goal_sheet');
  });

  for (final (name, size) in [('portrait', Size(1024, 1366)), ('landscape', Size(1366, 1024))]) {
    testWidgets('Trends: the iPad dashboard, $name', (tester) async {
      final app = await pumpApp(tester, size: size, seed: (db) => DemoSeeder(db).seedIfEmpty());
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 4);
      await tester.pumpAndSettle();
      await _progress(tester, ProgressSegment.trends);
      await _shot(tester, '34_trends_ipad_$name');
    });
  }

  testWidgets('History: a workout\'s Change date', (tester) async {
    await _app(tester, AppPalettes.competition);
    await _progress(tester, ProgressSegment.history);
    await tester.tap(find.byType(SessionTile).first);
    await tester.pumpAndSettle();
    await _shot(tester, '35_session_detail');
    await tester.tap(find.text('Change date'));
    await tester.pumpAndSettle();
    await _shot(tester, '36_change_date_picker');
  });

  for (final mode in ['dark', 'light']) {
    testWidgets('History ($mode): the calendar and its streak', (tester) async {
      await _app(tester, AppPalettes.competition, mode: mode);
      await _progress(tester, ProgressSegment.history);
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();
      await _shot(tester, '42_history_calendar_$mode');
    });
  }

  for (final mode in ['dark', 'light']) {
    testWidgets('Progress photos ($mode): empty, the chooser, the grid, one photo',
        (tester) async {
      final app = await _app(tester, AppPalettes.competition, mode: mode);
      Navigator.of(tester.element(find.byType(MainShell))).pushNamed('/progress-photos').ignore();
      await tester.pumpAndSettle();
      await _shot(tester, '37_progress_photos_empty_$mode');
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await _shot(tester, '38_progress_photos_chooser_$mode');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      final now = DateTime.now();
      final photos = [];
      for (var i = 0; i < 7; i++) {
        final path = await _fakePhoto(tester, app.documents, i);
        photos.addAll(await app.progressPhotos.add([path],
            takenAt: DateTime(now.year, now.month, now.day - 14 * i, 12)));
      }
      // Before the grid builds: three columns, each tile decoded at its own
      // width (as `_PhotoGrid` works it out), and full size for the viewer.
      final tile = (phoneSize.width - 2 * AppSpacing.lg - 2 * AppSpacing.sm) / 3;
      final files = [for (final ph in photos) app.progressPhotos.fileOf(ph)!];
      await _precache(tester, [
        for (final f in files) ResizeImage(FileImage(f), width: (tile * 2).ceil()),
        for (final f in files) FileImage(f),
      ]);
      await tester.pumpAndSettle();
      await _shot(tester, '39_progress_photos_grid_$mode');
      await tester.tapAt(const Offset(70, 200));
      await tester.pumpAndSettle();
      await _shot(tester, '40_progress_photo_$mode');
    });
  }

  testWidgets('About, with the app icon', (tester) async {
    await _app(tester, AppPalettes.competition);
    await _precache(tester, [const AssetImage('assets/images/app_mark.png')]);
    await tester.tap(find.byType(SettingsButton).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('About & licences'));
    await tester.pumpAndSettle();
    await _shot(tester, '41_about');
  });
}
