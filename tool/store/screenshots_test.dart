// The raw screens for the store screenshots, on the default (black) look
// with the demo data, as iOS draws them:
//
//   flutter test tool/store/screenshots_test.dart
//   python3 tool/store/frame_screenshots.py
//
// The first writes build/store_shots/{phone,ipad}_*.png (iPhone 430 × 932 dp
// at 3x, iPad 13" 1032 × 1376 dp at 2x); the second puts each on a black
// store image with its headline. `flutter test` alone never runs this file.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/db/repositories/profile_repository.dart';
import 'package:workout_tracker/models/user_profile.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/nutrition_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/widgets/backup_nudge.dart';
import 'package:workout_tracker/widgets/program_sheets.dart';

import '../../test/support/fonts.dart';
import '../../test/support/harness.dart';

const _dir = String.fromEnvironment('SCREENSHOT_DIR', defaultValue: 'build/store_shots');

/// Material icons from the SDK, which widget tests otherwise draw as boxes.
Future<void> _loadIcons() async {
  // flutter_tester lives in <sdk>/bin/cache/artifacts/engine/<platform>/.
  final engine = File(Platform.resolvedExecutable).parent;
  final font = File('${engine.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf');
  final loader = FontLoader('MaterialIcons')..addFont(font.readAsBytes().then((b) => ByteData.sublistView(b)));
  await loader.load();
  // iOS draws CupertinoIcons and the system font; the tester has neither,
  // so the icons come from the package and the system text from Barlow.
  final home = Platform.environment['HOME'];
  final cupertino = FontLoader('packages/cupertino_icons/CupertinoIcons')
    ..addFont(File('$home/.pub-cache/hosted/pub.dev/cupertino_icons-2.0.0/assets/CupertinoIcons.ttf')
        .readAsBytes()
        .then((b) => ByteData.sublistView(b)));
  await cupertino.load();
  for (final family in ['CupertinoSystemText', 'CupertinoSystemDisplay', '.SF Pro Text', '.SF Pro Display', '.SF UI Text', '.SF UI Display']) {
    final l = FontLoader(family);
    for (final f in ['Barlow-Regular', 'Barlow-Medium', 'Barlow-SemiBold']) {
      l.addFont(File('assets/fonts/$f.ttf').readAsBytes().then((b) => ByteData.sublistView(b)));
    }
    await l.load();
  }
}

Future<void> _shot(WidgetTester tester, String name) async {
  // Images (exercise thumbnails) decode off the test's fake clock.
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump(const Duration(milliseconds: 300));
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

Future<AppHarness> _app(WidgetTester tester, Size size, double ratio) async {
  void view() {
    tester.view.physicalSize = size * ratio;
    tester.view.devicePixelRatio = ratio;
    // The status bar and home indicator's room, as on the device.
    final top = size.width > 900 ? 24.0 : 59.0;
    tester.view.padding = FakeViewPadding(top: top * ratio, bottom: 20 * ratio);
    tester.view.viewPadding = FakeViewPadding(top: top * ratio, bottom: 20 * ratio);
  }

  view();
  final app = await pumpApp(tester,
      size: size,
      prefs: {'settings.theme': AppPalettes.competition.id, 'settings.themeMode': 'dark', 'profile.displayName': 'Sam'},
      librarySeed: bundledLibrary,
      seed: (db) => DemoSeeder(db).seedIfEmpty());
  view();
  await tester.pumpAndSettle();
  return app;
}

Future<void> _tab(WidgetTester tester, AppTab tab) async {
  final inShell = find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first;
  MainShell.goTo(tester.element(inShell), tab);
  await tester.pumpAndSettle();
}

/// Opens the Progress tab on [segment] (Trends is its second page since 17 Oct).
Future<void> _progress(WidgetTester tester, ProgressSegment segment) async {
  final inShell = find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first;
  MainShell.openProgress(tester.element(inShell), segment);
  await tester.pumpAndSettle();
}

NavigatorState _nav(WidgetTester tester) => Navigator.of(tester.element(find.byType(MainShell, skipOffstage: false)));

Future<void> _all(WidgetTester tester, String device, Size size, double ratio) async {
  final app = await _app(tester, size, ratio);
  final close = find.descendant(of: find.byType(BackupNudgeCard), matching: find.byType(IconButton));
  if (close.evaluate().isNotEmpty) {
    await tester.tap(close.first);
    await tester.pumpAndSettle();
  }
  await _shot(tester, '${device}_2_home');
  await _progress(tester, ProgressSegment.trends);
  await _shot(tester, '${device}_3_trends');
  await _tab(tester, AppTab.routines);
  await _shot(tester, '${device}_4_routines');
  await tester.tap(find.text('Exercises').first);
  await tester.pumpAndSettle();
  await _shot(tester, '${device}_5_library');
  await tester.tap(find.text('Routines').first);
  await tester.pumpAndSettle();
  // The starter plans, as Browse starter plans opens them.
  choosePlan(tester.element(find.byType(MainShell, skipOffstage: false))).ignore();
  await tester.pumpAndSettle();
  await _shot(tester, '${device}_7_programs');
  _nav(tester).popUntil((r) => r.isFirst);
  await tester.pumpAndSettle();
  await _tab(tester, AppTab.home);

  // Nutrition targets, filled in.
  await ProfileRepository(app.db.db).save(const UserProfile(heightCm: 180));
  unawaited(openNutrition(tester.element(find.byType(MainShell))));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ChoiceChip, 'Male'));
  await tester.enterText(find.widgetWithText(TextFormField, 'Birth year'), '1997');
  await tester.pumpAndSettle();
  final build = find.widgetWithText(ChoiceChip, 'Build muscle');
  await tester.ensureVisible(build);
  await tester.tap(build);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  // Back to the top, where the targets are.
  for (final scrollable in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
    if (scrollable.position.axis == Axis.vertical) scrollable.position.jumpTo(0);
  }
  await tester.pumpAndSettle();
  await _shot(tester, '${device}_6_nutrition');
  _nav(tester).popUntil((r) => r.isFirst);
  await tester.pumpAndSettle();

  // A workout: two sets logged, resting.
  final legs = app.routines.routines.firstWhere((r) => r.name == 'Leg Day');
  startWorkout(tester.element(find.byType(MainShell)), routine: legs).ignore();
  await tester.pumpAndSettle();
  // The rest-alert permission card is answered once on a phone; answer it.
  final notNow = find.text('Not now');
  if (notNow.evaluate().isNotEmpty) {
    await tester.tap(notNow.first);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text('Log set 1').first);
  await tester.pump();
  await tester.tap(find.bySemanticsLabel('RPE for set 1: 8').first);
  await tester.pump();
  await tester.tap(find.text('Log set 2').first);
  await tester.pump(const Duration(seconds: 12));
  // Frames for what the last tap started (the dock, the rest bar).
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await _shot(tester, '${device}_1_workout');
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    await _loadIcons();
  });

  testWidgets('iPhone 6.9"', (tester) async {
    await _all(tester, 'phone', const Size(430, 932), 3);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('iPad 13"', (tester) async {
    await _all(tester, 'ipad', const Size(1032, 1376), 2);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
