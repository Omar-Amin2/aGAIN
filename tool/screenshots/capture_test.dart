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
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/widgets/common.dart';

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

/// The demo data, signed in, on [palette].
Future<AppHarness> _app(WidgetTester tester, AppPalette palette) async {
  tester.view.physicalSize = phoneSize * 2;
  tester.view.devicePixelRatio = 2;
  final app = await pumpApp(tester,
      size: phoneSize,
      prefs: {'settings.theme': palette.id},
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

Future<void> _tab(WidgetTester tester, AppTab tab) async {
  final inShell =
      find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first;
  MainShell.goTo(tester.element(inShell), tab);
  await tester.pumpAndSettle();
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

    await _tab(tester, AppTab.history);
    await _shot(tester, '08_history');
    await _tab(tester, AppTab.trends);
    await _shot(tester, '09_trends');
    await _tab(tester, AppTab.home);

    await tester.tap(find.byType(UserAvatar).first);
    await tester.pumpAndSettle();
    await _shot(tester, '10_settings');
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
}
