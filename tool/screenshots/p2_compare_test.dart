// Renders the five screens P2 reworked (Home, Routines, the exercise
// library, Trends and Settings), and the workout screen the rebuilt glass
// widgets reach (steppers, Log, cards, chips), at the roadmap's 360 × 640
// dp (an Android phone at 2x), for before/after comparisons:
//
//   flutter test tool/screenshots/p2_compare_test.dart \
//     --dart-define=SCREENSHOT_DIR=docs/devices/p2/after
//
// It uses only what the phase-1 tree also has, so the "before" set comes from
// the same file run in a copy of that tag:
//
//   git archive phase-1 | tar -x -C <dir>
//   cp tool/screenshots/p2_compare_test.dart <dir>/tool/screenshots/
//   (cd <dir> && flutter test tool/screenshots/p2_compare_test.dart \
//     --dart-define=SCREENSHOT_DIR=<repo>/docs/devices/p2/before \
//     --dart-define=MODES=dark)
//
// Phase 1 had no light mode, so its set is dark only. Both runs use the demo
// data and the whole bundled library. `flutter test` alone never runs this
// file.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/library_seed.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';

import '../../test/support/fonts.dart';
import '../../test/support/harness.dart';

const _dir = String.fromEnvironment('SCREENSHOT_DIR', defaultValue: 'docs/devices/p2/after');
const _modes = String.fromEnvironment('MODES', defaultValue: 'dark,light');
const _size = Size(360, 640);

/// Material icons from the SDK, which widget tests otherwise draw as boxes.
Future<void> _loadIcons() async {
  final engine = File(Platform.resolvedExecutable).parent;
  final font = File('${engine.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf');
  final loader = FontLoader('MaterialIcons')
    ..addFont(font.readAsBytes().then((b) => ByteData.sublistView(b)));
  await loader.load();
}

Future<void> _shot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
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

BuildContext _shell(WidgetTester tester) => tester.element(
    find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first);

/// Opens the Progress tab on [segment].
Future<void> _progress(WidgetTester tester, ProgressSegment segment) async {
  MainShell.openProgress(_shell(tester), segment);
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, AppTab tab) async {
  MainShell.goTo(_shell(tester), tab);
  await tester.pumpAndSettle();
}

/// Pushes [page] over the tabs, shoots it as [name], and closes it.
Future<void> _page(WidgetTester tester, Widget page, String name) async {
  Navigator.of(_shell(tester)).push(MaterialPageRoute<void>(builder: (_) => page)).ignore();
  await tester.pumpAndSettle();
  await _shot(tester, name);
  Navigator.of(tester.element(find.byWidget(page))).pop();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    await _loadIcons();
  });

  for (final mode in _modes.split(',')) {
    testWidgets('P2 screens, $mode', (tester) async {
      final library = LibrarySeed.parse(File(LibrarySeed.asset).readAsStringSync());
      final app = await pumpApp(
        tester,
        size: _size,
        prefs: {'settings.themeMode': mode},
        seed: (db) async {
          final batch = db.batch();
          library.applyTo(batch);
          library.applyMetadata(batch);
          await batch.commit(noResult: true);
          await DemoSeeder(db).seedIfEmpty();
        },
      );
      tester.view.physicalSize = _size * 2;
      tester.view.devicePixelRatio = 2;
      await tester.pumpAndSettle();

      await _shot(tester, 'home_$mode');
      await _tab(tester, AppTab.routines);
      await _shot(tester, 'routines_$mode');
      await _page(tester, const ExerciseLibraryScreen(), 'library_$mode');
      await _progress(tester, ProgressSegment.trends);
      await _shot(tester, 'trends_$mode');
      await _page(tester, const SettingsScreen(), 'settings_$mode');
      // The first routine's workout, before a set is logged (a running rest
      // timer would never let the frame settle).
      await _tab(tester, AppTab.home);
      unawaited(startWorkout(_shell(tester), routine: app.routines.routines.first));
      await _shot(tester, 'session_$mode');
    });
  }
}
