import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/harness.dart';

/// The tab the shell shows.
int shownTab(WidgetTester tester) => tester
    .widget<IndexedStack>(
        find.descendant(of: find.byType(MainShell), matching: find.byType(IndexedStack)))
    .index!;

void main() {
  const tabs = ['Home', 'Routines', 'History', 'Trends'];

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
}
