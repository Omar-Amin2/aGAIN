// P5a's first run on a phone or simulator (roadmap §4.5, §4.9, §4.13): a
// fresh install from Welcome to the first logged set of Full Body A in at
// most 7 taps with no keyboard, Home's rotation by program, the Routines tab
// in sections, the library's beginner chip and Training settings; then, after
// "Erase all data", the Experienced path to the plan page and an empty
// workout, and a level switch through the preset-diff sheet.
//
//   xcrun simctl uninstall <device> com.againgym.app
//   flutter test integration_test/onboarding_flow_test.dart -d <device>
//
// Each step prints "P5A ✓ <step>" as it passes. Each screen worth a picture
// prints "SHOT:<name>_<dark|light>" and holds still for a few seconds, so a
// watcher on the log can run `xcrun simctl io <device> screenshot` (the
// screenshots in docs/devices/p5/ were taken that way).
//
// What a test can't do: tap the OS notification prompt. It is answered
// before the app starts (`rest.permissionAsked`, as the demo script does)
// and counted as the budget's "OS Allow" tap. The real prompt is a manual
// step (docs/plan/manual-steps.md, p5a2 "On a device").
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/main.dart' as app;
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/routines_screen.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/home_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/onboarding/plan_preview_page.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/screens/welcome_screen.dart';
import 'package:workout_tracker/screens/workout_launcher.dart';
import 'package:workout_tracker/screens/workout_summary_screen.dart';
import 'package:workout_tracker/services/install_marker.dart';
import 'package:workout_tracker/state/active_session_controller.dart';
import 'package:workout_tracker/state/history_store.dart';
import 'package:workout_tracker/state/routine_store.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/state/training_profile.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/workout_bar.dart';

late WidgetTester _t;

/// Pumps frames for [d] of real time (a running rest timer never lets
/// `pumpAndSettle` finish).
Future<void> _pumpFor(Duration d) async {
  final end = DateTime.now().add(d);
  while (DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

/// [atLeast] of frames, then more while an animation runs, for at most 5 s.
Future<void> _settle([Duration atLeast = const Duration(milliseconds: 700)]) async {
  await _pumpFor(atLeast);
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (SchedulerBinding.instance.transientCallbackCount > 0 && DateTime.now().isBefore(end)) {
    await _t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _waitFor(Finder f, {Duration timeout = const Duration(seconds: 30)}) async {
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

Future<void> _back() async {
  final nav = _t.state<NavigatorState>(find.byType(Navigator).last);
  await nav.maybePop();
  await _settle();
}

Future<void> _step(String name, Future<void> Function() body) async {
  debugPrint('P5A ▶ $name');
  await body();
  debugPrint('P5A ✓ $name');
}

BuildContext get _root => _t.element(find.byType(Navigator).first);
T _read<T>() => Provider.of<T>(_root, listen: false);

/// Dark (the app's default), then light: each prints its marker and holds
/// still while the watcher takes the screenshot.
Future<void> _shot(String name) async {
  final settings = _read<SettingsController>();
  await _settle();
  for (final mode in [ThemeMode.dark, ThemeMode.light]) {
    await settings.setThemeMode(mode);
    await _settle(const Duration(milliseconds: 900));
    debugPrint('SHOT:${name}_${mode.name}');
    await _pumpFor(const Duration(milliseconds: 3500));
  }
  await settings.setThemeMode(ThemeMode.dark);
  await _settle();
}

/// The onboarding tap budget: each counted tap, and never a keyboard.
int _taps = 0;

void _noKeyboard() {
  final focused = find.byWidgetPredicate((w) => w is EditableText && w.focusNode.hasFocus);
  expect(focused, findsNothing, reason: 'no keyboard on the way to the first set');
  expect(MediaQuery.viewInsetsOf(_root).bottom, 0, reason: 'no keyboard inset');
}

Future<void> _count(Finder f) async {
  await _tap(f);
  _taps++;
  _noKeyboard();
}

/// The pricing words no onboarding page may show (roadmap §4.5).
final _pricing = RegExp(r'pro\b|premium|trial|subscribe|upgrade', caseSensitive: false);

void _noPricing(String page) {
  final texts = [
    for (final t in _t.widgetList<RichText>(find.byType(RichText))) t.text.toPlainText(),
    for (final s in _t.widgetList<Semantics>(find.byType(Semantics)))
      if (s.properties.label case final String label) label,
  ];
  final hits = texts.where(_pricing.hasMatch).toList();
  expect(hits, isEmpty, reason: 'no pricing text on $page');
}

/// The exercise library, from the Programs header's Exercises (owner,
/// 5 Dec: no longer a tab), a page over the tabs.
Future<void> _exercises() async {
  await _tab('Programs');
  await _tap(find.byKey(RoutinesScreen.exercisesKey));
  await _waitFor(find.byType(ExerciseLibraryScreen));
}

Future<void> _tab(String label) =>
    _tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text(label)));

Future<void> _settings() async {
  final avatar = find.byTooltip('Settings');
  if (avatar.evaluate().isEmpty) {
    await _tab('Home');
    await _t.scrollUntilVisible(avatar, -300,
        scrollable: find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)).first);
  }
  await _tap(avatar);
  
  await _waitFor(find.byType(SettingsScreen));
}

Finder _segment(String label) =>
    find.descendant(of: find.byType(SegmentedButton<ExperienceLevel>), matching: find.text(label));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P5a: fresh install, onboarding, plan, Home, Routines, library, Training settings',
      (tester) async {
    _t = tester;
    final prefs = await SharedPreferences.getInstance();
    await InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory());
    // The OS prompt, answered before the app starts (see the header). And
    // P4's card's "Exact timing" step, as the demo script does: on Android
    // 12+ it would take the top of the first workout's list.
    await prefs.setBool('rest.permissionAsked', true);
    await prefs.setBool('rest.exactAsked', true);
    await app.main();
    await _waitFor(find.byType(WelcomeScreen));
    await _settle(const Duration(seconds: 1));
    final training = _read<TrainingProfile>();
    expect(training.isOnboarded, isFalse, reason: 'a fresh install');
    expect(_read<RoutineStore>().routines, isEmpty, reason: 'a fresh install');
    debugPrint('P5A on ${MediaQuery.sizeOf(_root).width.round()} × '
        '${MediaQuery.sizeOf(_root).height.round()} dp, unit ${_read<SettingsController>().unit.name}');

    await _step('Welcome', () async {
      expect(find.text('Start training'), findsOneWidget);
      _noPricing('Welcome');
      await _shot('01_welcome');
    });

    await _step('Beginner: Welcome → Q1 New → Q2 3 days → Q3 Gym → plan page', () async {
      await _count(find.text('Start training'));
      expect(training.onboardingStarted, isTrue);
      await _waitFor(find.text('How much have you lifted before?'));
      _noPricing('Q1');
      await _shot('02_q1_level');

      await _count(find.text("I'm new"));
      await _waitFor(find.text('How many days a week can you train?'));
      _noPricing('Q2');
      await _shot('03_q2_days');

      await _count(find.text('3'));
      await _waitFor(find.text('Where do you train?'));
      _noPricing('Q3');
      await _shot('04_q3_equipment');

      await _count(find.text('Full gym'));
      await _waitFor(find.byType(PlanPreviewPage));
      for (final text in [
        'Your plan',
        'Starter Full Body',
        'How it progresses',
        'Free, always',
        'Weight units',
        'Alert when rest ends',
        'Start Full Body A',
        "I'll start at the gym",
        'Other plans',
        'Change answers',
      ]) {
        expect(find.text(text, skipOffstage: false), findsWidgets, reason: text);
      }
      expect(find.textContaining('Downloading how-to pictures'), findsNothing,
          reason: "the starter program's frames ship with the app");
      _noPricing('the plan page');
      expect(_taps, 4);
      await _shot('05_plan');
      // The Start pair is pinned under the page; its links are what scroll.
      await _t.scrollUntilVisible(find.text('Change answers'), 200,
          scrollable: find.descendant(of: find.byType(PlanPreviewPage), matching: find.byType(Scrollable)).first);
      await _settle();
      await _shot('05b_plan_bottom');
    });

    late ActiveSessionController session;
    await _step('Start Full Body A: the first workout, prefilled with the start weights', () async {
      await _count(find.text('Start Full Body A'));
      // The OS prompt's Allow (answered before the app started).
      _taps++;
      await _waitFor(find.byType(ActiveSessionScreen));
      await _settle(const Duration(seconds: 1));
      _noKeyboard();
      session = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      final program = _read<RoutineStore>().activeProgram!;
      expect(program.templateId, StarterPrograms.starterFullBody.id);
      final days = _read<RoutineStore>().routinesIn(program.id);
      expect(days.map((r) => r.name), ['Full Body A', 'Full Body B']);
      expect(session.session.routineId, days.first.id, reason: 'Full Body A, day 0');
      expect(training.level, ExperienceLevel.beginner);
      expect(training.isOnboarded, isTrue);

      final unit = _read<SettingsController>().unit;
      final names = [for (final e in session.exercises) e.exercise.name];
      final weights = [for (final e in session.exercises) unit.fromKg(e.draftWeight)];
      debugPrint('P5A first workout ($unit): ${[
        for (var i = 0; i < names.length; i++) '${names[i]} ${weights[i]}'
      ].join(', ')}');
      expect(names, hasLength(5));
      for (final e in session.exercises) {
        expect(e.draftWeight, e.target!.targetWeight, reason: '${e.exercise.name} starts at its target');
      }
      if (unit == WeightUnit.kg) {
        // §4.6's B1 day A: leg press 40, chest press 15, pulldown 25,
        // shoulder press 5, cable crunch 10.
        expect(weights, [40, 15, 25, 5, 10]);
      } else {
        expect(weights.every((w) => w > 0), isTrue);
      }
      await _shot('06_first_workout');
    });

    await _step('Log set 1: the 7th tap', () async {
      final log = find.byType(LogSetButton);
      expect(tester.widget<LogSetButton>(log).label, 'Log set 1');
      await _count(log);
      await _settle(const Duration(seconds: 1));
      expect(session.exercises.first.sets, hasLength(1), reason: 'set 1 is logged');
      debugPrint('P5A taps to the first logged set: $_taps');
      expect(_taps, lessThanOrEqualTo(7));
      await _shot('06b_first_set_logged');
    });

    await _step('Finish; Home rotates the program: Up next is Full Body B', () async {
      await _t.tap(find.text('Finish').first);
      await _settle(const Duration(seconds: 1));
      await _t.tap(find.text('Finish').last);
      await _waitFor(find.byType(WorkoutSummaryScreen));
      await _settle(const Duration(seconds: 1));
      await _tap(find.text('Done'));
      await _waitFor(find.byType(MainShell));
      await _tab('Home');
      expect(find.text('Up next'), findsOneWidget);
      expect(find.text('Starter Full Body · workout 2 of 2'), findsOneWidget);
      expect(find.text('Full Body B'), findsWidgets);
      expect(find.textContaining('Rest day is a good idea'), findsNothing);
      expect(find.text(kStartFreeformLabel), findsOneWidget, reason: "a Beginner's link (UX round 2's one name)");
      expect(find.text('1 of 3 workouts'), findsOneWidget, reason: "the week's goal bar");
      await _shot('07_home_next_up');
    });

    await _step('Routines tab: grouped by program', () async {
      await _tab('Routines');
      expect(find.text('Starter Full Body · 2'), findsOneWidget);
      expect(find.text('Your plan · Up next follows it'), findsOneWidget);
      expect(find.text('Full Body A'), findsOneWidget);
      expect(find.text('Full Body B'), findsOneWidget);
      expect(find.text('My routines · 0'), findsNothing);
      await _shot('08_routines_by_program');
    });

    await _step("Library: a Beginner's chip, on by itself", () async {
      await _exercises();
      final chip = find.widgetWithText(FilterChip, 'Beginner-friendly');
      expect(chip, findsOneWidget);
      expect(tester.widget<FilterChip>(chip).selected, isTrue);
      expect(find.textContaining('beginner-friendly · '), findsOneWidget);
      expect(find.textContaining('Show all'), findsWidgets);
      await _shot('09_library_beginner_chip');
      await _back();
    });

    await _step('Settings › Training (Beginner), and the diff sheet to Intermediate, cancelled',
        () async {
      await _settings();
      final entry = find.byType(TrainingSettingsEntry);
      expect(find.descendant(of: entry, matching: find.text('Beginner')), findsOneWidget);
      await _shot('10_settings_training_row');
      await _tap(entry);
      await _waitFor(find.byType(TrainingSettingsScreen));
      await _shot('11_training_settings_beginner');
      await _tap(_segment('Intermediate'));
      await _waitFor(find.text('Switch to Intermediate?'));
      expect(find.text("You'll see: rep ranges, RPE, rest per exercise, set types, strength charts."),
          findsOneWidget);
      expect(find.text('Hidden, not deleted: form tips, automatic weight increases.'), findsOneWidget);
      expect(find.text("Programs and history don't change."), findsOneWidget);
      await _shot('12_level_switch_sheet_b_to_i');
      await _tap(find.text('Cancel'));
      expect(find.text('Switch to Intermediate?'), findsNothing);
      expect(training.level, ExperienceLevel.beginner, reason: 'Cancel writes nothing');
      await _back();
      await _waitFor(find.byType(SettingsScreen));
    });

    await _step('Erase all data: back to Welcome', () async {
      final erase = find.text('Erase all data on this phone');
      await _t.scrollUntilVisible(erase, 300,
          scrollable: find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first);
      await _tap(erase);
      await _t.enterText(find.byType(TextField).last, 'ERASE');
      await _settle();
      await _tap(find.text('Erase everything'));
      await _waitFor(find.byType(WelcomeScreen));
      await _settle(const Duration(seconds: 1));
      expect(training.isOnboarded, isFalse);
      expect(_read<RoutineStore>().routines, isEmpty);
      // The OS remembers its answer; this install's flags went with the erase.
      await prefs.setBool('rest.permissionAsked', true);
      await prefs.setBool('rest.exactAsked', true);
    });

    await _step('Experienced: the plan page in 2 taps, an empty workout on the 3rd', () async {
      _taps = 0;
      await _count(find.text('Start training'));
      await _count(find.text("I'm experienced"));
      expect(_taps, 2);
      await _waitFor(find.byType(PlanPreviewPage));
      for (final text in ['Your log, your way', 'Start freeform workout', 'Create a routine', 'Browse starter plans']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.text('Weight units'), findsOneWidget, reason: 'units always show');
      _noPricing('the Experienced plan page');
      await _shot('13_plan_experienced');

      await _count(find.text('Start freeform workout'));
      await _waitFor(find.byType(ActiveSessionScreen));
      await _settle(const Duration(seconds: 1));
      expect(_taps, 3);
      final c = tester.widget<ActiveSessionScreen>(find.byType(ActiveSessionScreen)).controller;
      expect(c.isFreeform, isTrue);
      expect(training.level, ExperienceLevel.advanced);
      expect(_read<RoutineStore>().routines, isEmpty);
      // Going back minimises it, nothing logged too (UX round 2): the
      // workout bar has it, and discards it.
      await _back();
      await _waitFor(find.byType(HomeScreen));
      await _waitFor(find.byKey(WorkoutInProgressBar.barKey));
      await _tap(find.byKey(WorkoutInProgressBar.discardKey));
      await _tap(find.text('Discard workout'));
      await _waitFor(find.text('Discarded Freeform workout.'));
      await _settle();
    });

    await _step('Training settings: Advanced → Beginner through the preset-diff sheet', () async {
      await _settings();
      await _tap(find.byType(TrainingSettingsEntry));
      await _waitFor(find.byType(TrainingSettingsScreen));
      // One override of the lifter's own, which must survive the switch.
      final charts = find.widgetWithText(SwitchListTile, Feature.strengthCharts.title);
      await _tap(charts);
      expect(training.overrides.containsKey(Feature.strengthCharts), isTrue);
      await _t.scrollUntilVisible(_segment('Beginner'), -300,
          scrollable:
              find.descendant(of: find.byType(TrainingSettingsScreen), matching: find.byType(Scrollable)).first);
      await _settle();
      await _shot('14_training_settings_advanced');
      final routinesBefore = _read<RoutineStore>().routines.length;
      final sessionsBefore = _read<HistoryStore>().sessions.length;

      await _tap(_segment('Beginner'));
      await _waitFor(find.text('Switch to Beginner?'));
      expect(find.text("Your 1 custom setting stays; programs and history don't change."), findsOneWidget);
      await _shot('15_level_switch_sheet_a_to_b');
      await _tap(find.text('Switch to Beginner'));
      await _waitFor(find.text("You're on Beginner now."));
      expect(training.level, ExperienceLevel.beginner);
      expect(training.overrides.containsKey(Feature.strengthCharts), isTrue,
          reason: 'overrides survive a level change');
      expect(_read<RoutineStore>().routines.length, routinesBefore);
      expect(_read<HistoryStore>().sessions.length, sessionsBefore);
      await _shot('16_training_settings_after_switch');
    });
  });
}
