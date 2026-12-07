// The course demo (roadmap §6, the "Demo step" column for P2) as one walk
// through the real app on a phone, tablet or simulator. On a fresh install
// with the demo data:
//
//   flutter test integration_test/demo_script_test.dart \
//     --dart-define=DEMO_DATA=true -d <device>
//
// Each step prints "DEMO ✓ <step>" as it passes, so the run log is the
// record. It branches where the platform or the window does (FAB or bar +,
// SimpleDialog or action sheet, bar or rail, Trends' tabs or dashboard).
// What a test can't do is left to docs/plan/manual-steps.md: the system
// camera and photo picker, the launcher icon, and a first view online.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/theme/layout.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';
import 'package:workout_tracker/widgets/settings_button.dart';
import 'package:workout_tracker/widgets/muscle_grid.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

late WidgetTester _t;

/// Pumps frames for [d] of real time (a running rest timer never lets
/// `pumpAndSettle` finish).
Future<void> _pumpFor(Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

/// Lets transitions finish: [atLeast] of frames (half a second by
/// default), then more while an animation is still running (on a slow or
/// busy device a page or sheet transition can outlast it), for at most 5 s.
Future<void> _settle([Duration atLeast = const Duration(milliseconds: 600)]) async {
  await _pumpFor(atLeast);
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (SchedulerBinding.instance.transientCallbackCount > 0 && DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

/// Pumps until [f] finds something, for up to [timeout].
Future<void> _waitFor(Finder f, {Duration timeout = const Duration(seconds: 20)}) async {
  final end = DateTime.now().add(timeout);
  while (f.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $f');
    await _t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(Finder f) async {
  await _t.ensureVisible(f.first);
  await _t.pump();
  await _t.tap(f.first);
  await _settle();
}

/// Closes the route on top (a sheet, a dialog or a page), as the system
/// back gesture does.
Future<void> _back() async {
  final nav = _t.state<NavigatorState>(find.byType(Navigator).last);
  await nav.maybePop();
  await _settle();
}

Future<void> _step(String name, Future<void> Function() body) async {
  debugPrint('DEMO ▶ $name');
  await body();
  debugPrint('DEMO ✓ $name');
}

BuildContext get _shell => _t.element(find.byType(MainShell));
bool get _ios => AppPlatform.isIOS;
bool get _rail => _shell.useNavRail;
bool get _expanded => _shell.windowSize == WindowSize.expanded;

/// The tab [label] in the bar or the rail.
/// A tab by its label. History, Trends and Measures are the Progress tab's
/// pages (owner, 17 Oct): Progress, then the page's segment.
/// The exercise library, from the Programs header's Exercises (owner,
/// 5 Dec: no longer a tab), a page over the tabs.
Future<void> _exercises() async {
  await _tab('Programs');
  await _tap(find.byKey(RoutinesScreen.exercisesKey));
  await _waitFor(find.byType(ExerciseLibraryScreen));
}

Future<void> _tab(String label) async {
  final page = ProgressSegment.values.any((s) => s.label == label);
  await _tap(find.descendant(
      of: find.byType(_rail ? NavigationRail : GlassNavBar), matching: find.text(page ? 'Progress' : label)));
  if (page) {
    await _tap(find
        .descendant(
            of: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'ProgressScreen'),
            matching: find.text(label))
        .first);
  }
}

/// The avatar that opens the drawer: at the rail's foot on a tablet, in
/// Home's header on a phone.
Future<void> _openDrawer() async {
  final avatar = find.byTooltip('Settings');
  if (avatar.evaluate().isEmpty) {
    await _tab('Home');
    // Home's list may be scrolled past its header.
    await _t.scrollUntilVisible(avatar, -300,
        scrollable: find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first);
  }
  await _tap(avatar);
  await _waitFor(find.byType(SettingsScreen));
}

/// Where the side menu's places are now (owner, 13 Oct): Settings from
/// the gear, Measures and Progress photos on Trends' body card, the guides
/// and About in Settings › Help & about.
Future<void> _drawerItem(String label) async {
  switch (label) {
    case 'Settings':
      await _openDrawer();
    case 'Measures' || 'Progress photos':
      await _tab('Trends');
      final button = find.descendant(
          of: find.byType(TrendsScreen), matching: find.text(label == 'Measures' ? 'Measures' : 'Photos'));
      await _t.scrollUntilVisible(button, 300, scrollable: find.byType(Scrollable).last);
      await _tap(button.last);
    default:
      await _openDrawer();
      await _tap(find.text(SettingsGroup.help.title));
      await _tap(find.text(label));
  }
}

/// [a] and [b] are section titles side by side, on one line.
void _expectPair(String a, String b) {
  final top = _t.getTopLeft(find.text(a, skipOffstage: false)).dy;
  expect(_t.getTopLeft(find.text(b, skipOffstage: false)).dy, closeTo(top, 2),
      reason: '"$a" and "$b" share a row');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the P2 demo steps', (tester) async {
    _t = tester;
    // The rest-alert card answered before, both steps: it would take the
    // top of the first workout's list (and, on Android 12+ with exact
    // alarms off, offer "Exact timing"), moving what the script taps, and
    // its Allow would put a system dialog over the app. Nothing prompts by
    // itself any more (P4). The install marker goes down first: on a fresh
    // install the app would otherwise forget the keys at launch
    // (InstallMarker.deviceLocalKeys).
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    await prefs.setBool('rest.permissionAsked', true);
    await prefs.setBool('rest.exactAsked', true);
    await app.main();
    await _waitFor(find.byType(MainShell));
    await _settle();
    debugPrint('DEMO on ${_ios ? 'iOS' : 'Android'}, '
        '${MediaQuery.sizeOf(_shell).width.round()} × ${MediaQuery.sizeOf(_shell).height.round()} dp');

    await _step('Home: Up next, the OutlinedButton "Start freeform workout", the CircleAvatar', () async {
      expect(find.text('Up next'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Start freeform workout'), findsOneWidget);
      expect(find.byType(CircleAvatar), findsWidgets);
    });

    await _step('Open drawer: Drawer + ListTile, CircleAvatar header', () async {
      await _openDrawer();
      for (final t in ['Progress photos', 'Exercises', 'Settings', 'About & licences']) {
        expect(find.widgetWithText(ListTile, t), findsOneWidget);
      }
      await _back();
    });

    await _step(_rail ? 'Tablet: NavigationRail with the avatar at its foot' : 'Phone: the glass tab bar',
        () async {
      if (_rail) {
        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.descendant(of: find.byType(NavigationRail), matching: find.byType(SettingsButton)),
            findsOneWidget);
      } else {
        expect(find.byType(GlassNavBar), findsOneWidget);
      }
    });

    await _step('Routines tab: ${_ios ? 'the header +' : 'the extended FAB'}, sections', () async {
      await _tab('Routines');
      expect(find.byType(TabBar), findsNothing, reason: 'Exercises is a tab of its own');
      if (_ios) {
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(find.byTooltip('Create a routine, program or folder'), findsOneWidget);
      } else {
        expect(find.widgetWithText(FloatingActionButton, 'Create'), findsOneWidget);
      }
      // H15's sections: the demo's "Upper body" folder (Push and Pull),
      // then "My routines" (Leg Day; the demo lifter runs no program), each
      // section a SliverReorderableList, ReorderableListView's core.
      expect(find.text('Upper body · 2'), findsOneWidget);
      expect(find.text('My routines · 1'), findsOneWidget);
      expect(find.byType(SliverReorderableList), findsNWidgets(2));
    });

    await _step('Edit a routine: pushNamed + arguments, then "Add exercises" in pick mode', () async {
      await _tap(find.text('Push Day'));
      await _waitFor(find.byType(RoutineBuilderScreen));
      expect(find.text('Edit routine'), findsOneWidget);
      // The bar's "+", the builder's one Add (UX round 2).
      await _tap(find.byKey(RoutineBuilderScreen.addKey));
      await _waitFor(find.byType(ExerciseLibraryScreen));
      expect(find.byType(Checkbox), findsWidgets, reason: 'Checkbox.adaptive rows');
      await _back();
      await _back();
      expect(find.byType(RoutineBuilderScreen), findsNothing);
    });

    await _step('Exercises (Programs › its header): SearchBar, Browse by muscle (GridView.count, Image.asset)',
        () async {
      await _exercises();
      expect(find.byType(SearchBar), findsOneWidget);
      await _t.scrollUntilVisible(find.byType(MuscleGrid), 200,
          scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first);
      expect(find.byType(GridView), findsWidgets);
      expect(find.byType(Image), findsWidgets);
    });

    await _step('Search "rdl": Romanian Deadlift first', () async {
      await _t.enterText(find.descendant(of: find.byType(SearchBar), matching: find.byType(TextField)), 'rdl');
      await _settle();
      expect(find.text('Romanian Deadlift'), findsWidgets);
    });

    await _step('Star an exercise: Hive + ValueListenableBuilder', () async {
      final star = find.byTooltip('Add Romanian Deadlift to favorites');
      await _tap(star);
      expect(find.byTooltip('Remove Romanian Deadlift from favorites'), findsOneWidget);
      await _tap(find.byTooltip('Remove Romanian Deadlift from favorites'));
      expect(star, findsOneWidget);
    });

    // Since P8 part 2 the details are the exercise's page (hevy-reference
    // H18), pushed over the library: the how-to's ExpansionTile is on its
    // How to tab, the star in its bar, and the row's star is behind it.
    await _step('Exercise details: ExpansionTile how-to; the star syncs (ValueListenableBuilder)',
        () async {
      await _tap(find.text('Romanian Deadlift'));
      await _waitFor(find.byType(ExerciseDetailScreen));
      await _tap(find.widgetWithText(Tab, 'How to'));
      await _waitFor(find.byType(ExpansionTile));
      Finder onPage(Finder f) => find.descendant(of: find.byType(ExerciseDetailScreen), matching: f);
      final add = find.byTooltip('Add Romanian Deadlift to favorites', skipOffstage: false);
      final remove = find.byTooltip('Remove Romanian Deadlift from favorites', skipOffstage: false);
      expect(add, findsNWidgets(2), reason: 'the page\'s star and the row\'s behind it');
      await _t.tap(onPage(find.byTooltip('Add Romanian Deadlift to favorites')));
      await _settle();
      expect(remove, findsNWidgets(2), reason: 'one tap on the page, both follow');
      await _t.tap(onPage(find.byTooltip('Remove Romanian Deadlift from favorites')));
      await _settle();
      expect(add, findsNWidgets(2));
      await _back();
      expect(find.byType(ExerciseDetailScreen), findsNothing);
    });

    await _step('Sort: RadioListTile.adaptive', () async {
      await _tap(find.text('Sort: Relevance'));
      expect(find.byWidgetPredicate((w) => w is RadioListTile), findsNWidgets(3));
      await _tap(find.text('A–Z'));
      expect(find.text('Sort: A–Z'), findsOneWidget);
      await _tap(find.text('Sort: A–Z'));
      await _tap(find.text('Relevance'));
      await _t.enterText(find.descendant(of: find.byType(SearchBar), matching: find.byType(TextField)), '');
      await _settle();
      await _back();
    });

    await _step('Start workout: PrimaryButton (ElevatedButton)${_ios ? ', CupertinoPageRoute' : ''}', () async {
      await _tab('Home');
      await _tap(find.widgetWithText(ElevatedButton, 'Start workout'));
      await _waitFor(find.byType(ActiveSessionScreen));
      final route = ModalRoute.of(_t.element(find.byType(ActiveSessionScreen)));
      expect(route, _ios ? isA<CupertinoPageRoute<void>>() : isA<MaterialPageRoute<void>>());
    });

    await _step('Log a set: 1 tap unchanged, 2 taps for +2.5; the rest ChoiceChips', () async {
      // The dock's Log names the row it logs (P3's set types): Push Day's
      // bench opens with its two warm-ups, then set 1.
      final log = find.byType(LogSetButton);
      String label() => _t.widget<LogSetButton>(log).label;
      for (var i = 0; i < 2; i++) {
        expect(label(), 'Log warm-up');
        await _t.tap(log);
        await _settle(const Duration(seconds: 1));
      }
      expect(label(), 'Log set 1');
      await _t.tap(log);
      await _settle(const Duration(seconds: 1));
      expect(label(), 'Log set 2');
      await _t.tap(find.bySemanticsLabel(RegExp(r'^Increase Weight')).first);
      await _pumpFor(const Duration(milliseconds: 300));
      await _t.tap(log);
      await _settle(const Duration(seconds: 1));
      expect(label(), 'Log set 3');
      // The rest presets are ChoiceChips (the effort chips are P3's). The
      // card's rest row is brought to the middle of the list first: on a
      // shorter phone (the iPhone Air's 912 dp) the next card's row sits
      // under the dock and its rest bar, and `ensureVisible`'s top would
      // put it under the workout's header.
      final rest = find.bySemanticsLabel(RegExp(r'^Rest \d+:\d\d, change')).first;
      await Scrollable.ensureVisible(_t.element(rest), alignment: 0.5);
      await _settle();
      await _t.tap(rest);
      await _settle(const Duration(seconds: 1));
      expect(find.byType(ChoiceChip), findsWidgets);
      await _t.tap(find.text('Done'));
      await _settle(const Duration(seconds: 1));
    });

    await _step('Unfinished workout: the workout bar on every tab, and Resume', () async {
      // As if the app were closed mid-workout: the screen goes, the sets stay.
      Navigator.of(_t.element(find.byType(ActiveSessionScreen))).pop();
      await _settle(const Duration(seconds: 1));
      await _shell.read<HistoryStore>().load();
      await _settle();
      // UX round 2: the bar above the tabs, not a History badge and banner.
      expect(find.byKey(WorkoutInProgressBar.barKey), findsOneWidget);
      await _tab('History');
      expect(find.byKey(WorkoutInProgressBar.barKey), findsOneWidget);
      await _tap(find.byKey(WorkoutInProgressBar.barKey));
      await _waitFor(find.byType(ActiveSessionScreen));
      await _settle(const Duration(seconds: 1));
      await _t.tap(find.text('Finish'));
      await _settle(const Duration(seconds: 1));
      await _t.tap(find.text('Finish').last);
      // The summary (P3) takes the workout's place; Done goes back to History.
      await _waitFor(find.byType(WorkoutSummaryScreen));
      await _settle(const Duration(seconds: 1));
      await _tap(find.text('Done'));
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(find.byType(WorkoutSummaryScreen), findsNothing);
      expect(find.byKey(WorkoutInProgressBar.barKey), findsNothing);
    });

    await _step('Session detail: showDatePicker + .then ("Change date"), cancelled', () async {
      await _tap(find.byType(SessionTile));
      await _tap(find.text('Change date'));
      expect(find.byType(DatePickerDialog), findsOneWidget);
      expect(find.text('Workout date'), findsOneWidget);
      await _back(); // the picker
      await _back(); // the sheet
    });

    await _step('History: Calendar view, the streak', () async {
      // Opening the session may have scrolled the list past the views.
      await _t.scrollUntilVisible(find.text('Calendar'), -300,
          scrollable:
              find.descendant(of: find.byType(HistoryScreen), matching: find.byType(Scrollable)).first);
      await _tap(find.text('Calendar'));
      expect(find.byType(HistoryCalendar), findsOneWidget);
      expect(find.textContaining('in a row'), findsOneWidget);
      await _tap(find.text('Week'));
      expect(find.byType(HistoryScreen), findsOneWidget);
    });

    await _step(_expanded ? 'Trends: the dashboard (IntrinsicHeight pairs)' : 'Trends: TabBar Overview | Lifts | Goals',
        () async {
      await _tab('Trends');
      expect(find.byType(TrendsScreen), findsOneWidget);
      if (_expanded) {
        expect(find.byType(TabBar), findsNothing);
        expect(find.byType(IntrinsicHeight), findsWidgets);
      } else {
        expect(find.widgetWithText(Tab, 'Overview'), findsOneWidget);
      }
      await _tap(find.widgetWithText(ChoiceChip, 'Duration'));
      expect(find.text('Time trained per week'), findsOneWidget);
      await _tap(find.widgetWithText(ChoiceChip, 'Volume'));
    });

    await _step('Rotate${_rail ? ' the tablet' : ''}: OrientationBuilder', () async {
      expect(find.byType(OrientationBuilder), findsWidgets);
      if (!_rail) return; // phones are locked to portrait
      final before = MediaQuery.sizeOf(_shell);
      // Upright, the 1RM chart pairs with Goals and the records span the width.
      if (_expanded) _expectPair('Estimated 1RM progression', 'Goals');
      await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft]);
      await _pumpFor(const Duration(seconds: 2));
      var how = 'the device turned';
      try {
        if (MediaQuery.sizeOf(_shell).width <= MediaQuery.sizeOf(_shell).height) {
          // iPadOS ignores an app's preferred orientations while the app
          // supports multitasking, so turn the window the app lays out in.
          how = 'the app\'s window turned (iPadOS ignores preferred orientations)';
          _t.view.physicalSize = Size(_t.view.physicalSize.height, _t.view.physicalSize.width);
          await _settle();
        }
        final after = MediaQuery.sizeOf(_shell);
        debugPrint('DEMO rotated ${before.width.round()}×${before.height.round()} → '
            '${after.width.round()}×${after.height.round()}: $how');
        expect(after.width > after.height, isTrue, reason: 'landscape');
        // Sideways, the chart pairs with the records instead.
        if (_expanded) _expectPair('Estimated 1RM progression', 'Personal records');
      } finally {
        _t.view.resetPhysicalSize();
        await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
        await _pumpFor(const Duration(seconds: 2));
        await SystemChrome.setPreferredOrientations(const []);
        await _settle();
      }
      expect(MediaQuery.sizeOf(_shell), before);
    });

    await _step('Add goal: DropdownMenu with enableFilter, Slider.adaptive', () async {
      if (!_expanded) await _tap(find.widgetWithText(Tab, 'Goals'));
      await _tap(find.text('Add goal'));
      expect(find.text('New goal'), findsOneWidget);
      // The demo has a weekly goal, so a new one starts on Target 1RM. The
      // dashboard's lift picker is a DropdownMenu too; the sheet adds one.
      final pickers = find.byType(DropdownMenu<String>).evaluate().length;
      await _tap(find.text('Weekly workouts'));
      expect(find.byType(Slider), findsOneWidget);
      expect(find.byType(DropdownMenu<String>), findsNWidgets(pickers - 1));
      await _back();
    });

    await _step('Settings: SegmentedButton<ThemeMode>, the Chalk palette, the AppBar',
        () async {
      await _drawerItem('Settings');
      await _waitFor(find.byType(SettingsScreen));
      expect(find.byType(AppBar), findsWidgets);
      await _tap(find.text('Light'));
      expect(Theme.of(_t.element(find.byType(SettingsScreen))).brightness, Brightness.light);
      await _tap(find.text('Dark'));
      expect(Theme.of(_t.element(find.byType(SettingsScreen))).brightness, Brightness.dark);
      await _back();
    });

    await _step('Add photo: ${_ios ? 'glass sheet with its X' : 'SimpleDialog'} chooser (FAB.extended on Android)',
        () async {
      await _drawerItem('Progress photos');
      await _waitFor(find.byType(ProgressPhotosScreen));
      if (_ios) {
        await _tap(find.byTooltip('Add photos'));
        expect(find.byWidgetPredicate((w) => w is ChooserSheet), findsOneWidget);
        await _tap(find.byTooltip('Close'));
      } else {
        await _tap(find.widgetWithText(FloatingActionButton, 'Add photos'));
        expect(find.byType(SimpleDialog), findsOneWidget);
        await _back();
      }
      await _back();
    });

    await _step('Dialogs: AdaptiveTextButton in About & licences', () async {
      await _drawerItem('About & licences');
      expect(find.byType(AboutDialog), findsOneWidget);
      expect(find.textContaining('free-exercise-db'), findsWidgets);
      await _back();
    });
  });
}
