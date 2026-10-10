// What changes with the platform: Settings' chrome, icons, dialog actions.
// iOS runs as `TargetPlatformVariant.only(TargetPlatform.iOS)`, which
// `AppPlatform.isIOS` follows; `AppPlatform.debugIsIOS` forces it alone.
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/common.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';

import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';

final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The icons the tab bar shows, in order.
List<IconData?> tabIcons(WidgetTester tester) => [
      for (final icon in tester.widgetList<Icon>(
          find.descendant(of: find.byType(GlassNavBar), matching: find.byType(Icon))))
        icon.icon,
    ];

void main() {
  setUpAll(loadAppFonts);
  tearDown(() => AppPlatform.debugIsIOS = null);

  group('AppPlatform.isIOS', () {
    test('follows the target platform', () {
      expect(AppPlatform.isIOS, isFalse, reason: 'tests run as Android');
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(AppPlatform.isIOS, isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('debugIsIOS forces it either way', () {
      AppPlatform.debugIsIOS = true;
      expect(AppPlatform.isIOS, isTrue);
      AppPlatform.debugIsIOS = false;
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(AppPlatform.isIOS, isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('isAndroid: the Android target only, never while isIOS is forced', () {
      expect(AppPlatform.isAndroid, isTrue, reason: 'tests run as Android');
      AppPlatform.debugIsIOS = true;
      expect(AppPlatform.isAndroid, isFalse);
      AppPlatform.debugIsIOS = null;
      for (final other in [TargetPlatform.iOS, TargetPlatform.macOS, TargetPlatform.linux]) {
        debugDefaultTargetPlatformOverride = other;
        try {
          expect(AppPlatform.isAndroid, isFalse, reason: '$other');
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }
    });
  });

  testWidgets('iOS Settings: a Cupertino page and nav bar, and SnackBars still show',
      (tester) async {
    await pumpApp(tester);
    await openSettings(tester);
    expect(find.byType(CupertinoPageScaffold), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(CupertinoNavigationBar), matching: find.text('Settings')),
        findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(CupertinoNavigationBarBackButton), findsOneWidget);

    // Body profile's Save confirms with a SnackBar, which needs the
    // Material Scaffold nested inside the Cupertino page.
    final save = find.text('Save profile');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    final snack = find.widgetWithText(SnackBar, 'Body profile saved.');
    expect(snack, findsOneWidget);
    expect(find.descendant(of: find.byType(CupertinoPageScaffold), matching: snack), findsOneWidget);

    await tester.tap(find.byType(CupertinoNavigationBarBackButton));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  }, variant: ios);

  testWidgets('Android Settings: an AppBar with a back arrow, no Cupertino page', (tester) async {
    await pumpApp(tester);
    await openSettings(tester);
    expect(find.byType(CupertinoPageScaffold), findsNothing);
    final bar = find.byType(AppBar);
    expect(find.descendant(of: bar, matching: find.text('Settings')), findsOneWidget);
    expect(find.descendant(of: bar, matching: find.byIcon(Icons.arrow_back_rounded)), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsNothing);
  });

  testWidgets('debugIsIOS alone switches Settings to the Cupertino page', (tester) async {
    await pumpApp(tester);
    AppPlatform.debugIsIOS = true;
    await openSettings(tester);
    expect(find.byType(CupertinoPageScaffold), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
  });

  group('Routines: the "New …" action', () {
    Future<void> openRoutines(WidgetTester tester) async {
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
      await tester.pumpAndSettle();
    }

    testWidgets('iOS: no floating button, a header + that follows the page', (tester) async {
      await pumpApp(tester);
      await openRoutines(tester);
      expect(find.byType(FloatingActionButton), findsNothing);
      final add = find.descendant(
          of: find.byType(ScreenHeader), matching: find.byIcon(CupertinoIcons.add));
      expect(add, findsOneWidget);
      expect(find.byTooltip('New routine, program or folder'), findsOneWidget);
      expect(find.descendant(of: find.byType(ScreenHeader), matching: find.byIcon(CupertinoIcons.folder_badge_plus)),
          findsOneWidget, reason: "Hevy's folder icon on the heading");
      // On the Routines page it asks what to make, in a sheet with the X
      // every bottom sheet has (UX round 1 review).
      await tester.tap(add);
      await tester.pumpAndSettle();
      final menu = find.byWidgetPredicate((w) => w is ChooserSheet);
      expect(menu, findsOneWidget);
      for (final item in ['New routine', 'New program', 'New folder']) {
        expect(find.descendant(of: menu, matching: find.text(item)), findsOneWidget);
      }
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);

      await tester.tap(find.text('Exercises'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('New exercise'), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Name'), findsOneWidget, reason: 'the new-exercise sheet');
    }, variant: ios);

    testWidgets('Android: a floating button and no header +', (tester) async {
      await pumpApp(tester);
      await openRoutines(tester);
      expect(find.widgetWithText(FloatingActionButton, 'New'), findsOneWidget);
      expect(find.byTooltip('New routine, program or folder'), findsOneWidget);
      // The header keeps its ⋯ menu (Starter plans, shared routines) and,
      // on the Routines page, Hevy's New folder icon: no "+".
      expect(find.descendant(of: find.byType(ScreenHeader), matching: find.byTooltip('New routine')),
          findsNothing);
      expect(find.descendant(of: find.byType(ScreenHeader), matching: find.byType(IconButton)),
          findsNWidgets(2));
      expect(find.descendant(of: find.byType(ScreenHeader), matching: find.byTooltip('Routines menu')),
          findsOneWidget);
      final folder =
          find.descendant(of: find.byType(ScreenHeader), matching: find.byTooltip('New folder'));
      expect(folder, findsOneWidget);
      expect(tester.getSize(find.ancestor(of: folder, matching: find.byType(IconButton))).height,
          greaterThanOrEqualTo(48));
      await tester.tap(find.text('Exercises'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('New folder'), findsNothing, reason: 'folders are for routines');
      expect(find.descendant(of: find.byType(ScreenHeader), matching: find.byType(IconButton)),
          findsOneWidget);
    });

    testWidgets('debugIsIOS alone hides the floating button', (tester) async {
      await pumpApp(tester);
      AppPlatform.debugIsIOS = true;
      await openRoutines(tester);
      expect(find.byType(FloatingActionButton), findsNothing);
    });
  });

  testWidgets('the tab bar uses Cupertino icons on iOS', (tester) async {
    await pumpApp(tester);
    expect(tabIcons(tester), [
      CupertinoIcons.house_fill,
      CupertinoIcons.list_bullet,
      CupertinoIcons.calendar,
      CupertinoIcons.chart_bar_alt_fill,
    ]);
  }, variant: ios);

  testWidgets('and Material icons on Android', (tester) async {
    await pumpApp(tester);
    expect(tabIcons(tester), [
      Icons.home_rounded,
      Icons.list_alt_outlined,
      Icons.calendar_month_outlined,
      Icons.insights_outlined,
    ]);
  });

  testWidgets('back and overflow glyphs are Icons.adaptive: ‹ and ⋯ on iOS', (tester) async {
    await pumpApp(tester);
    expect(AppIcons.back, Icons.arrow_back_ios_rounded);
    expect(AppIcons.more, Icons.more_horiz_rounded);

    // A pushed screen's AppBar draws its back button with it.
    Navigator.of(tester.element(find.byType(MainShell)))
        .push(MaterialPageRoute<void>(builder: (_) => const ExerciseLibraryScreen()))
        .ignore();
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.byIcon(Icons.arrow_back_ios_rounded)),
        findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.byIcon(CupertinoIcons.add)),
        findsOneWidget, reason: '"New exercise" in the iOS style');
  }, variant: ios);

  testWidgets('← and ⋮ on Android', (tester) async {
    await pumpApp(tester);
    expect(AppIcons.back, Icons.arrow_back_rounded);
    expect(AppIcons.more, Icons.more_vert_rounded);
  });

  group('AdaptiveTextButton', () {
    Future<void> pumpButtons(WidgetTester tester) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Column(children: [
              AdaptiveTextButton(label: 'See all', onPressed: () {}),
              AdaptiveTextButton.dialogAction(label: 'Delete', isDestructiveAction: true, onPressed: () {}),
            ]),
          ),
        ));

    testWidgets('is a CupertinoButton on iOS, a CupertinoDialogAction in a dialog', (tester) async {
      await pumpButtons(tester);
      expect(find.widgetWithText(CupertinoButton, 'See all'), findsOneWidget);
      final delete = tester.widget<CupertinoDialogAction>(
          find.widgetWithText(CupertinoDialogAction, 'Delete'));
      expect(delete.isDestructiveAction, isTrue);
      expect(find.byType(TextButton), findsNothing);
    }, variant: ios);

    testWidgets('is a TextButton on Android', (tester) async {
      await pumpButtons(tester);
      expect(find.widgetWithText(TextButton, 'See all'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Delete'), findsOneWidget);
      expect(find.byType(CupertinoButton), findsNothing);
    });
  });

  for (final (name, variant, dialog, action) in [
    ('a Cupertino alert on iOS', ios, CupertinoAlertDialog, CupertinoDialogAction),
    ('a Material dialog on Android', TargetPlatformVariant.only(TargetPlatform.android),
        AlertDialog, TextButton),
  ]) {
    testWidgets('confirmDialog is $name, and answers with its actions', (tester) async {
      await pumpApp(tester);
      final context = tester.element(find.byType(HomeScreen));
      Future<bool> ask() => confirmDialog(context, title: 'Delete "Legs"?', message: 'Gone for good.');

      var answer = ask();
      await tester.pumpAndSettle();
      expect(find.byType(dialog), findsOneWidget);
      expect(find.widgetWithText(action, 'Cancel'), findsOneWidget);
      await tester.tap(find.widgetWithText(action, 'Delete'));
      await tester.pumpAndSettle();
      expect(await answer, isTrue);

      answer = ask();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(action, 'Cancel'));
      await tester.pumpAndSettle();
      expect(await answer, isFalse);
      expect(find.byType(dialog), findsNothing);
    }, variant: variant);
  }
}
