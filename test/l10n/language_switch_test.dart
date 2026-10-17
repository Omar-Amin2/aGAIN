// Settings › Language changes the app in place (F17): the lifter stays on
// Appearance and watches it turn Arabic and right to left; nothing closes,
// the tab stays, and "System" on an English phone changes nothing.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/arabic_audit.dart';
import '../support/harness.dart';
import '../support/navigation.dart' show openSettingsGroup;
import '../support/workouts.dart';

void main() {
  setUpAll(() async => L10n.init());
  tearDown(() {
    L10n.reset();
    TestWidgetsFlutterBinding.instance.platformDispatcher.clearLocaleTestValue();
  });

  testWidgets('switching to Arabic keeps Settings › Appearance open, in Arabic, right to left', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    final app = await pumpApp(tester, prefs: {SettingsController.languageKey: AppLanguage.english.name});
    await savePushPullLegs(app);
    await tester.pumpAndSettle();
    await openSettingsGroup(tester, SettingsGroup.appearance);
    final page = ModalRoute.of(tester.element(find.byType(SettingsGroupScreen)));

    // "System" on an English phone: the same English, so nothing changes.
    // Appearance's Mode has a "System" too: this is Language's.
    final system = find.descendant(of: find.byType(GlassSegmented<AppLanguage>), matching: find.text('System'));
    await tester.ensureVisible(system);
    await tester.pumpAndSettle();
    await tester.tap(system);
    await tester.pumpAndSettle();
    expect(app.settings.language, AppLanguage.system);
    expect(find.byType(SettingsGroupScreen), findsOneWidget);
    expect(L10n.isArabic, isFalse);

    await tester.tap(find.text('العربية'));
    await tester.pumpAndSettle();
    expect(L10n.isArabic, isTrue);
    expect(find.byType(SettingsGroupScreen), findsOneWidget, reason: 'still on Appearance');
    expect(Directionality.of(tester.element(find.byType(SettingsGroupScreen))), TextDirection.rtl);
    expect(englishOnScreen(tester), isEmpty, reason: 'every string read again');
    expect(ModalRoute.of(tester.element(find.byType(SettingsGroupScreen))), same(page),
        reason: 'the same page: nothing closed or rebuilt');

    // Back on the tabs, every one is Arabic too.
    tester.state<NavigatorState>(find.byType(Navigator).first).popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    expect(find.byType(MainShell), findsOneWidget);
    for (final tab in ['Home', 'Routines', 'Progress']) {
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tr(tab))));
      await tester.pumpAndSettle();
      expect(englishOnScreen(tester), isEmpty, reason: tab);
    }
    for (final page in ProgressSegment.values) {
      await openProgress(tester, page);
      expect(englishOnScreen(tester), isEmpty, reason: page.name);
    }
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
  });
}
