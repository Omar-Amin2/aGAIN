import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/db/demo_seeder.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/settings_button.dart';

import '../support/harness.dart';

/// The tab the shell shows.
int shownTab(WidgetTester tester) => tester
    .widget<IndexedStack>(
        find.descendant(of: find.byType(MainShell), matching: find.byType(IndexedStack)))
    .index!;

/// The vertical list of the tab [screen].
ScrollableState listOf(WidgetTester tester, Type screen) => tester
    .stateList<ScrollableState>(find.descendant(of: find.byType(screen), matching: find.byType(Scrollable)))
    .firstWhere((s) => s.position.axis == Axis.vertical);

Future<AppHarness> pumpDemo(WidgetTester tester, {Size size = phoneSize, Map<String, Object> prefs = const {}}) =>
    pumpApp(tester, size: size, prefs: prefs, seed: (db) => DemoSeeder(db).seedIfEmpty(now: FakeClock.defaultStart));

void main() {
  const tabs = ['Home', 'Routines', 'History', 'Trends'];
  setUpAll(() async => L10n.init());
  tearDown(L10n.reset);

  testWidgets("a screen-reader tap on 'Trends' selects index 3", (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    expect(find.byType(GlassNavBar), findsOneWidget);
    expect(shownTab(tester), 0);

    tester.semantics.tap(find.semantics.byLabel('Trends'));
    await tester.pumpAndSettle();
    expect(shownTab(tester), 3);
    expect(find.byType(TrendsScreen), findsOneWidget);
    expect(
      find.semantics.byLabel('Trends').evaluate().single,
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    expect(find.semantics.byLabel('Home').evaluate().single, isSemantics(isSelected: false));
    semantics.dispose();
  });

  for (final (name, size, nav) in [
    ('the phone bar', phoneSize, GlassNavBar),
    ('the tablet rail', const Size(1280, 800), GlassNavRail),
  ]) {
    testWidgets('every destination on $name selects its own tab', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(tester, size: size);
      expect(find.byType(nav), findsOneWidget);
      for (final i in [3, 1, 2, 0]) {
        // The rail's NavigationRail adds "Tab n of 4" after the name.
        tester.semantics.tap(find.semantics.byLabel(RegExp('^${tabs[i]}\\b')));
        await tester.pumpAndSettle();
        expect(shownTab(tester), i, reason: tabs[i]);
      }
      semantics.dispose();
    });
  }

  testWidgets('touch still selects by tapping the bar', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(shownTab(tester), 2);
  });

  testWidgets('a re-tap of the tab shown scrolls it to its top; a drag of the lens back onto it does not (F18)',
      (tester) async {
    await pumpDemo(tester);
    final history = find.descendant(of: find.byType(GlassNavBar), matching: find.text('History'));
    await tester.tap(history);
    await tester.pumpAndSettle();
    final list = listOf(tester, HistoryScreen);
    list.position.jumpTo(600);
    await tester.pumpAndSettle();

    await tester.dragFrom(tester.getCenter(history), const Offset(24, 0));
    await tester.pumpAndSettle();
    expect(shownTab(tester), 2);
    expect(list.position.pixels, 600, reason: 'a drag is no re-tap');

    await tester.tap(history);
    await tester.pumpAndSettle();
    expect(list.position.pixels, 0);
  });

  for (final arabic in [false, true]) {
    testWidgets("a re-tap of Home brings its gear back${arabic ? ', in Arabic' : ''} (F18)", (tester) async {
      await pumpDemo(tester, prefs: {if (arabic) SettingsController.languageKey: AppLanguage.arabic.name});
      final list = listOf(tester, HomeScreen);
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsButton).hitTestable(), findsNothing);
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(tr('Home'))));
      await tester.pumpAndSettle();
      expect(list.position.pixels, 0);
      expect(find.byType(SettingsButton).hitTestable(), findsOneWidget);
    });
  }

  testWidgets("a re-tap on the tablet rail scrolls the tab shown, and only it (F18)", (tester) async {
    await pumpDemo(tester, size: const Size(1280, 800));
    final home = listOf(tester, HomeScreen);
    home.position.jumpTo(home.position.maxScrollExtent);
    final rail = find.byType(GlassNavRail);
    await tester.tap(find.descendant(of: rail, matching: find.text('History')));
    await tester.pumpAndSettle();
    final history = listOf(tester, HistoryScreen);
    history.position.jumpTo(400);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: rail, matching: find.text('History')));
    await tester.pumpAndSettle();
    expect(history.position.pixels, 0);
    expect(home.position.pixels, greaterThan(0), reason: "Home's list is its own");
  });
}
