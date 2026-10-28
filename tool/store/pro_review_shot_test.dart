// The Pro screen with its plans, for App Review's screenshot of each product
// (store-setup.md §2.8): iPhone 6.9" (440 × 956 dp at 3x = 1320 × 2868), on
// the default (black) look:
//
//   flutter test tool/store/pro_review_shot_test.dart
//
// Writes build/store_shots/pro_review.png. `flutter test` alone never runs
// this file.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/pro_screen.dart';
import 'package:workout_tracker/theme/app_palette.dart';

import '../../test/support/fonts.dart';
import '../../test/support/harness.dart';

/// The icon fonts, as screenshots_test.dart loads them.
Future<void> _loadIcons() async {
  final engine = File(Platform.resolvedExecutable).parent;
  final material = FontLoader('MaterialIcons')
    ..addFont(File('${engine.parent.parent.path}/material_fonts/MaterialIcons-Regular.otf')
        .readAsBytes()
        .then((b) => ByteData.sublistView(b)));
  await material.load();
  final home = Platform.environment['HOME'];
  final cupertino = FontLoader('packages/cupertino_icons/CupertinoIcons')
    ..addFont(File('$home/.pub-cache/hosted/pub.dev/cupertino_icons-2.0.0/assets/CupertinoIcons.ttf')
        .readAsBytes()
        .then((b) => ByteData.sublistView(b)));
  await cupertino.load();
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    await _loadIcons();
  });

  testWidgets('Pro screen, iPhone 6.9"', (tester) async {
    const size = Size(440, 956);
    const ratio = 3.0;
    void view() {
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      tester.view.padding = const FakeViewPadding(top: 62 * ratio, bottom: 20 * ratio);
      tester.view.viewPadding = const FakeViewPadding(top: 62 * ratio, bottom: 20 * ratio);
    }

    view();
    await pumpApp(tester,
        size: size,
        proOnSale: true,
        prefs: {'settings.theme': AppPalettes.competition.id, 'settings.themeMode': 'dark'});
    view();
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(MainShell, skipOffstage: false))).push(ProScreen.route()).ignore();
    await tester.pumpAndSettle();
    // The plans, the buy button and the terms links, the part App Review checks.
    await tester.scrollUntilVisible(find.text('Plans'), 300, scrollable: find.byType(Scrollable).first);
    await Scrollable.ensureVisible(tester.element(find.text('Plans')), alignment: 0.12);
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.runAsync(() async {
      final image = await captureImage(tester.binding.rootElement!);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/store_shots/pro_review.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
      image.dispose();
    });
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
