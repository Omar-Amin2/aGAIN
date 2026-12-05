// What changes with the platform: Settings' chrome, icons, dialog actions.
// iOS runs as `TargetPlatformVariant.only(TargetPlatform.iOS)`, which
// `AppPlatform.isIOS` follows; `AppPlatform.debugIsIOS` forces it alone.
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/buttons.dart';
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

  testWidgets('iOS Settings: the app\'s own AppBar with ‹, no Cupertino bar, and SnackBars show',
      (tester) async {
    // Cupertino's bar made Settings look like another app (owner, 13 Oct).
    await pumpApp(tester);
    await openSettings(tester);
    expect(find.byType(CupertinoPageScaffold), findsNothing);
    expect(find.byType(CupertinoNavigationBar), findsNothing);
    final bar = find.byType(AppBar);
    expect(find.descendant(of: bar, matching: find.text('Settings')), findsOneWidget);
    expect(find.descendant(of: bar, matching: find.byIcon(Icons.arrow_back_ios_rounded)), findsOneWidget);

    // Body & health opens in the app's bar too, and its height saves as
    // the page is left.
    await tester.tap(find.text(SettingsGroup.body.title));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(AppBar), matching: find.text(SettingsGroup.body.title)), findsOneWidget);
    final height = find.widgetWithText(TextFormField, 'Height (cm)');
    await tester.ensureVisible(height);
    await tester.pumpAndSettle();
    await tester.enterText(height, '180');
    await tester.pump();

    for (var i = 0; i < 2; i++) {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  }, variant: ios);

  testWidgets('iOS Tips and Training: the same AppBar as Settings', (tester) async {
    await pumpApp(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    for (final route in [AppRoutes.tips, AppRoutes.trainingSettings]) {
      nav.pushNamed(route);
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoNavigationBar), findsNothing, reason: route);
      expect(find.byType(AppBar), findsOneWidget, reason: route);
      nav.pop();
      await tester.pumpAndSettle();
    }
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

  group('Routines and Exercises: the "New …" action', () {
    Future<void> openRoutines(WidgetTester tester) async {
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Programs')));
      await tester.pumpAndSettle();
    }

    /// Create's rows, each with the line that says what it makes (owner
    /// feedback, UX round 2); no Folder since folders became programs
    /// (owner, 4 Dec), Program first and Day for Routine (owner, 5 Dec).
    const createRows = {
      'Program': 'Days that take turns on Home, in order',
      'Day': 'Exercises and sets, in My workouts',
      'Starter plan': 'A ready-made program to begin with',
      'Shared day': 'One someone sent you',
    };

    void expectCreateSheet(Finder menu) {
      expect(find.descendant(of: menu, matching: find.text('Create')), findsOneWidget);
      for (final MapEntry(key: label, value: detail) in createRows.entries) {
        expect(find.descendant(of: menu, matching: find.text(label)), findsOneWidget);
        expect(find.descendant(of: menu, matching: find.text(detail)), findsOneWidget);
      }
    }

    testWidgets('iOS: no floating button, one header + on each tab', (tester) async {
      await pumpApp(tester);
      await openRoutines(tester);
      expect(find.byType(FloatingActionButton), findsNothing);
      final add = find.descendant(
          of: find.byType(ScreenHeader), matching: find.byIcon(CupertinoIcons.add));
      expect(add, findsOneWidget);
      expect(find.byTooltip('Create a program or day'), findsOneWidget);
      // The header's controls (UX round 2): no ⋯, no folder icon; the
      // library's Exercises, then the "+" (owner, 5 Dec).
      expect(
          [
            for (final b in tester.widgetList<GlassIconButton>(
                find.descendant(of: find.byType(ScreenHeader), matching: find.byType(GlassIconButton))))
              b.tooltip
          ],
          ['Exercises', 'Create a program or day']);
      expect(find.descendant(of: find.byType(ScreenHeader), matching: find.byIcon(CupertinoIcons.folder_badge_plus)),
          findsNothing);
      expect(find.byTooltip('Routines menu'), findsNothing);
      // On the Routines page it asks what to make, in a sheet with the X
      // every bottom sheet has (UX round 1 review).
      await tester.tap(add);
      await tester.pumpAndSettle();
      final menu = find.byWidgetPredicate((w) => w is ChooserSheet);
      expect(menu, findsOneWidget);
      expectCreateSheet(menu);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);

      // The library, from the header's Exercises (owner, 5 Dec): its app
      // bar's + makes a new exercise.
      await tester.tap(find.byKey(RoutinesScreen.exercisesKey));
      await tester.pumpAndSettle();
      expect(find.byTooltip('New exercise'), findsOneWidget);
      await tester.tap(find.byKey(ExerciseLibraryScreen.createKey));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Name'), findsOneWidget, reason: 'the new-exercise sheet');
      // Made, it opens on its How to, as on Android.
      await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Copenhagen Plank');
      await tester.ensureVisible(find.text('Create exercise'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create exercise'));
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseDetailScreen), findsOneWidget);
      expect(DefaultTabController.of(tester.element(find.byType(TabBarView))).index, ExerciseDetailTab.howTo.index);
    }, variant: ios);

    testWidgets('Android: a floating Create and nothing in the header; Create is the same sheet',
        (tester) async {
      await pumpApp(tester);
      await openRoutines(tester);
      expect(find.widgetWithText(FloatingActionButton, 'Create'), findsOneWidget);
      expect(find.byTooltip('Create a program or day'), findsOneWidget);
      // The floating button is the page's one "+" (UX round 2: the ⋯ and
      // the folder icon went into Create); the header has only Exercises.
      expect(
          [
            for (final b in tester.widgetList<GlassIconButton>(
                find.descendant(of: find.byType(ScreenHeader), matching: find.byType(GlassIconButton))))
              b.tooltip
          ],
          ['Exercises']);
      expect(find.byTooltip('Routines menu'), findsNothing);
      expect(find.byTooltip('New folder'), findsNothing);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      // A sheet here too, not a dialog: a menu of things to make.
      expect(find.byType(SimpleDialog), findsNothing);
      final menu = find.byWidgetPredicate((w) => w is ChooserSheet);
      expectCreateSheet(menu);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // The library's + is its app bar's, on Android too: a page over the
      // tabs, with no floating button.
      await tester.tap(find.byKey(RoutinesScreen.exercisesKey));
      await tester.pumpAndSettle();
      expect(find.byKey(ExerciseLibraryScreen.createKey), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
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
      CupertinoIcons.chart_bar_alt_fill,
    ]);
  }, variant: ios);

  testWidgets('and Material icons on Android', (tester) async {
    await pumpApp(tester);
    expect(tabIcons(tester), [
      Icons.home_rounded,
      Icons.list_alt_outlined,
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
