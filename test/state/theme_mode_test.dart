// Light, dark or the system's choice: stored in `settings.themeMode`, applied
// by MaterialApp, and reflected in the status bar icons.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';

import '../support/harness.dart';
import '../support/navigation.dart';

void main() {
  Future<(SettingsController, SharedPreferences)> controller([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues(values);
    final prefs = await SharedPreferences.getInstance();
    return (SettingsController(prefs), prefs);
  }

  group('SettingsController.themeMode', () {
    test('is dark on a fresh install and on installs from before the setting', () async {
      expect((await controller()).$1.themeMode, ThemeMode.dark);
      expect((await controller({'settings.theme': 'garage'})).$1.themeMode, ThemeMode.dark);
    });

    test('reads every stored value back, and dark for one it does not know', () async {
      for (final mode in ThemeMode.values) {
        expect((await controller({'settings.themeMode': mode.name})).$1.themeMode, mode);
      }
      expect((await controller({'settings.themeMode': 'sepia'})).$1.themeMode, ThemeMode.dark);
    });

    test('saves the choice under settings.themeMode and notifies once', () async {
      final (settings, prefs) = await controller();
      var notified = 0;
      settings.addListener(() => notified++);

      await settings.setThemeMode(ThemeMode.light);
      expect(prefs.getString(SettingsController.themeModeKey), 'light');
      expect(SettingsController(prefs).themeMode, ThemeMode.light, reason: 'survives a restart');

      await settings.setThemeMode(ThemeMode.light);
      expect(notified, 1, reason: 'choosing the same mode again changes nothing');

      await settings.setThemeMode(ThemeMode.system);
      expect(prefs.getString('settings.themeMode'), 'system');
      expect(notified, 2);
    });
  });

  /// The theme the Home tab is drawn with.
  ThemeData homeTheme(WidgetTester tester) => Theme.of(tester.element(find.byType(HomeScreen)));

  /// The status bar style the app's own region asks for (the topmost
  /// AnnotatedRegion of the app, under MaterialApp's builder).
  SystemUiOverlayStyle appRegion(WidgetTester tester) => tester
      .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>))
      .first
      .value;

  testWidgets('MaterialApp follows the mode, and the status bar icons follow the theme',
      (tester) async {
    final app = await pumpApp(tester);
    final material = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(material.themeMode, ThemeMode.dark);
    expect(material.theme!.brightness, Brightness.light);
    expect(material.darkTheme!.brightness, Brightness.dark);
    expect(homeTheme(tester).brightness, Brightness.dark);
    expect(homeTheme(tester).extension<AppPalette>(), AppPalettes.competition);
    expect(appRegion(tester).statusBarIconBrightness, Brightness.light);
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.light,
        reason: 'light icons over the graphite base');

    await app.settings.setThemeMode(ThemeMode.light);
    await tester.pumpAndSettle();
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode, ThemeMode.light);
    expect(homeTheme(tester).brightness, Brightness.light);
    expect(homeTheme(tester).extension<AppPalette>(), AppPalettes.competitionChalk);
    expect(appRegion(tester), appOverlayStyle(Brightness.light));
    expect(SystemChrome.latestStyle?.statusBarIconBrightness, Brightness.dark,
        reason: 'dark icons over chalk');
    expect(SystemChrome.latestStyle?.systemNavigationBarIconBrightness, Brightness.dark);
  });

  testWidgets('System follows the phone, light or dark', (tester) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await pumpApp(tester, prefs: {'settings.themeMode': 'system'});
    expect(homeTheme(tester).brightness, Brightness.light);
    expect(appRegion(tester).statusBarIconBrightness, Brightness.dark,
        reason: 'resolved under MaterialApp, where "system" is already light');

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(homeTheme(tester).brightness, Brightness.dark);
    expect(appRegion(tester).statusBarIconBrightness, Brightness.light);
  });

  testWidgets('the preset is kept across modes', (tester) async {
    final app = await pumpApp(tester, prefs: {'settings.theme': 'garage', 'settings.themeMode': 'light'});
    expect(homeTheme(tester).extension<AppPalette>(), AppPalettes.garageChalk);
    await app.settings.setThemeMode(ThemeMode.dark);
    await tester.pumpAndSettle();
    expect(homeTheme(tester).extension<AppPalette>(), AppPalettes.garage);
  });

  testWidgets("Settings' Mode control switches and saves the mode", (tester) async {
    final app = await pumpApp(tester);
    await openSettingsGroup(tester, SettingsGroup.appearance);

    final segments = find.byType(SegmentedButton<ThemeMode>);
    expect(segments, findsOneWidget);
    expect(tester.widget<SegmentedButton<ThemeMode>>(segments).selected, {ThemeMode.dark});
    expect(find.text('Dark mode'), findsNothing, reason: 'the old disabled switch is gone');

    // Under the Rest timer section (P4), below the first screen.
    await tester.ensureVisible(segments);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: segments, matching: find.text('Light')));
    await tester.pumpAndSettle();
    expect(app.settings.themeMode, ThemeMode.light);
    expect(app.prefs.getString('settings.themeMode'), 'light');
    expect(Theme.of(tester.element(segments)).brightness, Brightness.light);
    expect(tester.widget<SegmentedButton<ThemeMode>>(segments).selected, {ThemeMode.light});

    await tester.tap(find.descendant(of: segments, matching: find.text('System')));
    await tester.pumpAndSettle();
    expect(app.prefs.getString('settings.themeMode'), 'system');

    // Language's "follow the device" is called the same, not "Phone".
    final language = find.byType(SegmentedButton<AppLanguage>);
    await tester.scrollUntilVisible(language, 300, scrollable: find.byType(Scrollable).first);
    expect(find.descendant(of: language, matching: find.text('System')), findsOneWidget);
    expect(find.text('Phone'), findsNothing);
  });
}
