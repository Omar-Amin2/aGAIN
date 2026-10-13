import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/buttons.dart';
import 'package:workout_tracker/widgets/settings_button.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

/// The gear on Home: a solid gear in a glass circle a little larger than the
/// other header buttons, since the bare outline was easy to miss (owner,
/// 13 Oct).
void main() {
  setUpAll(loadAppFonts);

  testWidgets('Home\'s gear is a 52 dp glass circle with a solid gear, and opens Settings', (tester) async {
    await pumpApp(tester);
    final button = find.byType(SettingsButton);
    expect(button, findsOneWidget);
    final glass = tester.widget<GlassIconButton>(find.descendant(of: button, matching: find.byType(GlassIconButton)));
    expect(glass.size, 52);
    expect(glass.icon, Icons.settings_rounded);
    expect(tester.getSize(find.descendant(of: button, matching: find.byType(IconButton))).width, greaterThanOrEqualTo(52));
    await openSettings(tester);
    expect(find.byType(SettingsScreen), findsOneWidget);
  });

  testWidgets('iOS: the solid Cupertino gear', (tester) async {
    await pumpApp(tester);
    final glass = tester.widget<GlassIconButton>(
        find.descendant(of: find.byType(SettingsButton), matching: find.byType(GlassIconButton)));
    expect(glass.icon, CupertinoIcons.gear_solid);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
