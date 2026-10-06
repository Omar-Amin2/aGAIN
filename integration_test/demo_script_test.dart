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
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/history_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/progress_photos_screen.dart';
import 'package:workout_tracker/screens/routine_builder_screen.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/trends_screen.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/theme/layout.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/history_calendar.dart';
import 'package:workout_tracker/widgets/main_drawer.dart';
import 'package:workout_tracker/widgets/muscle_grid.dart';
import 'package:workout_tracker/widgets/resume_banner.dart';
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

/// Lets transitions finish: half a second of frames.
Future<void> _settle() => _pumpFor(const Duration(milliseconds: 600));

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
Future<void> _tab(String label) => _tap(find.descendant(
    of: find.byType(_rail ? NavigationRail : GlassNavBar), matching: find.text(label)));

Future<void> _openDrawer() async {
  await _tap(find.byTooltip('Open navigation menu'));
  await _waitFor(find.byType(MainDrawer));
}

Future<void> _drawerItem(String label) async {
  await _openDrawer();
  await _tap(find.descendant(of: find.byType(MainDrawer), matching: find.text(label)));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the P2 demo steps', (tester) async {
    _t = tester;
    // No notification prompt: a system dialog would sit over the app.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('rest.permissionAsked', true);
    await app.main();
    await _waitFor(find.byType(MainShell));
    await _settle();
    debugPrint('DEMO on ${_ios ? 'iOS' : 'Android'}, '
        '${MediaQuery.sizeOf(_shell).width.round()} × ${MediaQuery.sizeOf(_shell).height.round()} dp');

    await _step('Home: Up next, the OutlinedButton "Freeform workout", the CircleAvatar', () async {
      expect(find.text('Up next'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Freeform workout'), findsOneWidget);
      expect(find.byType(CircleAvatar), findsWidgets);
    });

    await _step('Open drawer: Drawer + ListTile, CircleAvatar header', () async {
      await _openDrawer();
      for (final t in ['Progress photos', 'Exercise library', 'Settings', 'About & licences']) {
        expect(find.widgetWithText(ListTile, t), findsOneWidget);
      }
      await _back();
    });

    await _step(_rail ? 'Tablet: NavigationRail with the avatar at its foot' : 'Phone: the glass tab bar',
        () async {
      if (_rail) {
        expect(find.byType(NavigationRail), findsOneWidget);
        expect(find.descendant(of: find.byType(NavigationRail), matching: find.byType(MenuAvatarButton)),
            findsOneWidget);
      } else {
        expect(find.byType(GlassNavBar), findsOneWidget);
      }
    });

    await _step('Routines tab: TabBar, ${_ios ? 'the header +' : 'the extended FAB'}', () async {
      await _tab('Routines');
      expect(find.widgetWithText(Tab, 'Routines'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Exercises'), findsOneWidget);
      if (_ios) {
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(find.byTooltip('New routine'), findsOneWidget);
      } else {
        expect(find.widgetWithText(FloatingActionButton, 'New routine'), findsOneWidget);
      }
      expect(find.byType(ReorderableListView), findsOneWidget);
    });

    await _step('Edit a routine: pushNamed + arguments, then "Add exercises" in pick mode', () async {
      await _tap(find.text('Push Day'));
      await _waitFor(find.byType(RoutineBuilderScreen));
      expect(find.text('Edit routine'), findsOneWidget);
      // The button ends the lazily built list.
      await _t.scrollUntilVisible(find.text('Add exercises'), 300,
          scrollable:
              find.descendant(of: find.byType(RoutineBuilderScreen), matching: find.byType(Scrollable)).first);
      await _tap(find.text('Add exercises'));
      await _waitFor(find.byType(ExerciseLibraryScreen));
      expect(find.byType(Checkbox), findsWidgets, reason: 'Checkbox.adaptive rows');
      await _back();
      await _back();
      expect(find.byType(RoutineBuilderScreen), findsNothing);
    });

    await _step('Exercises tab: SearchBar, Browse by muscle (GridView.count, Image.asset)', () async {
      await _tap(find.widgetWithText(Tab, 'Exercises'));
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

    await _step('Sort: RadioListTile.adaptive', () async {
      await _tap(find.text('Sort: Relevance'));
      expect(find.byWidgetPredicate((w) => w is RadioListTile), findsNWidgets(3));
      await _tap(find.text('A–Z'));
      expect(find.text('Sort: A–Z'), findsOneWidget);
      await _tap(find.text('Sort: A–Z'));
      await _tap(find.text('Relevance'));
      await _t.enterText(find.descendant(of: find.byType(SearchBar), matching: find.byType(TextField)), '');
      await _settle();
    });

    await _step('Start workout: PrimaryButton (ElevatedButton)${_ios ? ', CupertinoPageRoute' : ''}', () async {
      await _tab('Home');
      await _tap(find.widgetWithText(ElevatedButton, 'Start workout'));
      await _waitFor(find.byType(ActiveSessionScreen));
      final route = ModalRoute.of(_t.element(find.byType(ActiveSessionScreen)));
      expect(route, _ios ? isA<CupertinoPageRoute<void>>() : isA<MaterialPageRoute<void>>());
    });

    await _step('Log a set: 1 tap unchanged, 2 taps for +2.5; the rest ChoiceChips', () async {
      await _t.tap(find.text('Log set 1').first);
      await _pumpFor(const Duration(seconds: 1));
      expect(find.text('Log set 2'), findsWidgets);
      await _t.tap(find.bySemanticsLabel(RegExp(r'^Increase Weight')).first);
      await _pumpFor(const Duration(milliseconds: 300));
      await _t.tap(find.text('Log set 2').first);
      await _pumpFor(const Duration(seconds: 1));
      expect(find.text('Log set 3'), findsWidgets);
      // The rest presets are ChoiceChips (the effort chips are P3's).
      await _t.tap(find.bySemanticsLabel(RegExp(r'^Rest \d+:\d\d, change')).first);
      await _pumpFor(const Duration(seconds: 1));
      expect(find.byType(ChoiceChip), findsWidgets);
      await _t.tap(find.text('Done'));
      await _pumpFor(const Duration(seconds: 1));
    });

    await _step('Unfinished workout: the History Badge, and Resume', () async {
      // As if the app were closed mid-workout: the screen goes, the sets stay.
      Navigator.of(_t.element(find.byType(ActiveSessionScreen))).pop();
      await _pumpFor(const Duration(seconds: 1));
      await _shell.read<HistoryStore>().load();
      await _settle();
      expect(find.byType(Badge), findsWidgets);
      await _tab('History');
      expect(find.byType(ResumeBanner), findsOneWidget);
      await _tap(find.text('Resume'));
      await _waitFor(find.byType(ActiveSessionScreen));
      await _pumpFor(const Duration(seconds: 1));
      await _t.tap(find.text('Finish'));
      await _pumpFor(const Duration(seconds: 1));
      await _t.tap(find.text('Finish').last);
      await _pumpFor(const Duration(seconds: 2));
      expect(find.byType(ActiveSessionScreen), findsNothing);
      expect(find.byType(ResumeBanner), findsNothing);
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
      debugPrint('DEMO dbg history=${find.byType(HistoryScreen).evaluate().length} '
          'texts=${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].take(40).toList()}');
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
      await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft]);
      await _pumpFor(const Duration(seconds: 2));
      final after = MediaQuery.sizeOf(_shell);
      debugPrint('DEMO rotated ${before.width.round()}×${before.height.round()} → '
          '${after.width.round()}×${after.height.round()}');
      expect(after.width > after.height, isTrue, reason: 'landscape');
      await SystemChrome.setPreferredOrientations(const []);
      await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      await _pumpFor(const Duration(seconds: 2));
      await SystemChrome.setPreferredOrientations(const []);
      await _settle();
    });

    await _step('Add goal: DropdownMenu with enableFilter, Slider.adaptive', () async {
      if (!_expanded) await _tap(find.widgetWithText(Tab, 'Goals'));
      await _tap(find.text('Add goal'));
      expect(find.text('New goal'), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
      await _tap(find.text('Target 1RM'));
      expect(find.byType(DropdownMenu<String>), findsOneWidget);
      await _back();
    });

    await _step('Settings: SegmentedButton<ThemeMode>, the Chalk palette${_ios ? ', CupertinoPageScaffold' : ''}',
        () async {
      await _drawerItem('Settings');
      await _waitFor(find.byType(SettingsScreen));
      if (_ios) expect(find.byType(CupertinoNavigationBar), findsOneWidget);
      await _tap(find.text('Light'));
      expect(Theme.of(_t.element(find.byType(SettingsScreen))).brightness, Brightness.light);
      await _tap(find.text('Dark'));
      expect(Theme.of(_t.element(find.byType(SettingsScreen))).brightness, Brightness.dark);
      await _back();
    });

    await _step('Add photo: ${_ios ? 'CupertinoActionSheet' : 'SimpleDialog'} chooser (FAB.extended on Android)',
        () async {
      await _drawerItem('Progress photos');
      await _waitFor(find.byType(ProgressPhotosScreen));
      if (_ios) {
        await _tap(find.byTooltip('Add photos'));
        expect(find.byType(CupertinoActionSheet), findsOneWidget);
        await _tap(find.text('Cancel'));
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
