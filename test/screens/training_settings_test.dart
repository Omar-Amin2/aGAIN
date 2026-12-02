// Training settings (roadmap §4.9): the level as a preset, not a mode.
// Switching shows what appears and what is hidden, keeps what the lifter set
// by hand and leaves routines and history alone; the six switches override
// the level and "Reset to level defaults" undoes them; `{'focus': feature}`
// opens on one switch.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoCheckbox;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/data/starter_programs.dart';
import 'package:workout_tracker/l10n/l10n.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/feature.dart';
import 'package:workout_tracker/models/goal.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/screens/settings_screen.dart';
import 'package:workout_tracker/screens/training_settings_screen.dart';
import 'package:workout_tracker/services/program_installer.dart';
import 'package:workout_tracker/state/settings_controller.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/adaptive.dart';
import 'package:workout_tracker/widgets/program_sheets.dart' show ProgramPreviewSheet;

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';
import '../support/navigation.dart';
import '../support/workouts.dart';

void main() {
  setUpAll(loadAppFonts);

  /// Opens Training settings over the tabs, with [arguments] when given.
  Future<void> openTraining(WidgetTester tester, {Object? arguments}) async {
    unawaited(Navigator.of(tester.element(find.byType(MainShell)))
        .pushNamed(AppRoutes.trainingSettings, arguments: arguments));
    await tester.pumpAndSettle();
    expect(find.byType(TrainingSettingsScreen), findsOneWidget);
  }

  /// A segment of the [T] picker (the level, equipment, the steps).
  Finder segment<T>(String label) =>
      find.descendant(of: find.byType(SegmentedButton<T>), matching: find.text(label));

  Future<void> tapLevel(WidgetTester tester, String label) async {
    await tester.tap(segment<ExperienceLevel>(label));
    await tester.pumpAndSettle();
  }

  Finder switchTile(Feature f) => find.widgetWithText(SwitchListTile, f.title);

  Future<void> toggle(WidgetTester tester, Feature f) async {
    await tester.ensureVisible(switchTile(f));
    await tester.pumpAndSettle();
    await tester.tap(switchTile(f));
    await tester.pumpAndSettle();
  }

  group("Settings' Training setup row", () {
    testWidgets('sits under Training setup, shows level and equipment, and opens /settings/training',
        (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await openSettingsGroup(tester, SettingsGroup.workout);
      final entry = find.byType(TrainingSettingsEntry);
      expect(find.text('Logging'), findsOneWidget);
      await revealInSettings(tester, entry);
      expect(find.text('Training setup'), findsOneWidget);
      expect(find.text('Calendar'), findsOneWidget);
      expect(find.descendant(of: entry, matching: find.text('Level, gyms & equipment')), findsOneWidget);
      expect(find.descendant(of: entry, matching: find.text('Beginner · Full gym')), findsOneWidget);
      expect(tester.getTopLeft(entry).dy, greaterThan(tester.getTopLeft(find.text('Weight units')).dy));

      await tester.tap(entry);
      await tester.pumpAndSettle();
      final screen = find.byType(TrainingSettingsScreen);
      expect(screen, findsOneWidget);
      expect(ModalRoute.of(tester.element(screen))!.settings.name, '/settings/training');
      expect(find.text('Training'), findsWidgets, reason: 'the app bar');
      expect(find.text('Gyms & equipment'), findsOneWidget);
      expect(find.text('Schedule & progression'), findsOneWidget);
      expect(find.text('Workout & builder features'), findsOneWidget);
      expect(find.text('What you see'), findsNothing);
      expect(find.text('How you train'), findsNothing);

      await app.training.setFlag(Feature.restControls, true);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsGroupScreen), findsOneWidget);
      expect(find.descendant(of: entry, matching: find.text('Beginner · 1 custom · Full gym')), findsOneWidget);
    });

    // Both screens have a Cupertino bar with its own back button on iOS. A
    // bar-to-bar flight builds that button outside any route, where it
    // asserts (seen on the iPhone simulator at the P5a verification).
    testWidgets('on iOS, Settings › Training and back push and pop without an error', (tester) async {
      await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await openSettingsGroup(tester, SettingsGroup.workout);
      await revealInSettings(tester, find.byType(TrainingSettingsEntry));
      await tester.tap(find.byType(TrainingSettingsEntry));
      await tester.pumpAndSettle();
      expect(find.byType(TrainingSettingsScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(TrainingSettingsScreen), findsNothing);
      expect(find.byType(SettingsGroupScreen), findsOneWidget);
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

    testWidgets('no level chosen reads as Intermediate', (tester) async {
      await pumpApp(tester);
      await openSettingsGroup(tester, SettingsGroup.workout);
      await revealInSettings(tester, find.byType(TrainingSettingsEntry));
      expect(
        find.descendant(of: find.byType(TrainingSettingsEntry), matching: find.text('Intermediate · Full gym')),
        findsOneWidget,
      );
    });

    testWidgets('shows the active gym profile name in the summary when gyms are on sale', (tester) async {
      final app = await pumpApp(tester, proOnSale: true);
      await openSettingsGroup(tester, SettingsGroup.workout);
      final entry = find.byType(TrainingSettingsEntry);
      await revealInSettings(tester, entry);
      expect(
        find.descendant(of: entry, matching: find.text('Intermediate · My gym · Full gym')),
        findsOneWidget,
      );

      await app.training.addGym('Club', firstName: 'My gym');
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: entry, matching: find.text('Intermediate · Club · Full gym')),
        findsOneWidget,
      );
    });

    for (final language in [AppLanguage.english, AppLanguage.arabic]) {
      testWidgets('fits at 200% on a 360 dp phone, in ${language.name}', (tester) async {
        await L10n.init();
        addTearDown(L10n.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpApp(tester, size: const Size(360, 640), prefs: {
          'training.level': 'beginner',
          'training.flag.formCues': false,
          SettingsController.languageKey: language.name,
        });
        await openSettingsGroup(tester, SettingsGroup.workout);
        final entry = find.byType(TrainingSettingsEntry);
        await revealInSettings(tester, entry);
        expect(find.descendant(of: entry, matching: find.text(tr('Level, gyms & equipment'))), findsOneWidget);
        expect(
          find.descendant(
            of: entry,
            matching: find.textContaining(tr('{0} · {1} custom', [tr('Beginner'), 1])),
          ),
          findsOneWidget,
        );
        // A RenderFlex overflow would have failed the test by now.
      });
    }
  });

  group('switching level', () {
    /// Every row of the tables a level change must not touch.
    Future<Map<String, Object>> snapshot(AppHarness app) async => {
          for (final t in ['routines', 'routine_exercises', 'workout_sessions', 'set_entries', 'programs'])
            t: await app.db.db.query(t, orderBy: 'rowid'),
        };

    testWidgets("shows the diff, keeps overrides; routines and history don't change", (tester) async {
      final app = await pumpApp(tester, prefs: {
        'training.level': 'beginner',
        // Two switches set by hand: set types on, form tips off.
        'training.flag.setTypePicker': true,
        'training.flag.formCues': false,
      });
      await app.routines.save(testRoutine, testRoutineItems);
      await logExercises(app, ['seed-back-squat', 'seed-bench-press'], ago: const Duration(days: 2));
      final routines = app.routines.routines.length;
      final sessions = app.history.sessions.length;
      final before = await snapshot(app);
      expect((routines, sessions), (1, 1));

      await openTraining(tester);
      await tapLevel(tester, 'Intermediate');
      expect(find.text('Switch to Intermediate?'), findsOneWidget);
      // Set types are already on by hand, so they aren't news.
      expect(find.text("You'll see: rep ranges, RPE, rest per exercise, strength charts."), findsOneWidget);
      expect(find.text('Hidden, not deleted: suggestions used automatically.'), findsOneWidget,
          reason: 'form tips are already off by hand');
      expect(find.text('Rate sets in RPE instead of Easy / Good / Hard.'), findsOneWidget);
      expect(
          find.text('New routine exercises start at 3 × 6–10 for big lifts and 3 × 8–12 for the rest.'),
          findsOneWidget);
      expect(find.text('Rest for new exercises: 2:00 after big lifts, 1:30 after the rest.'), findsOneWidget);
      expect(find.text("Your 2 custom settings stay; routines and history don't change."), findsOneWidget);
      expect(find.textContaining('summaries'), findsNothing, reason: 'both levels score a workout');
      expect(app.training.level, ExperienceLevel.beginner, reason: 'nothing changes before Switch');

      await tester.tap(find.text('Switch to Intermediate'));
      await tester.pumpAndSettle();
      expect(find.text("You're on Intermediate now."), findsOneWidget);
      expect(app.training.level, ExperienceLevel.intermediate);
      expect(app.training.overrides, {Feature.setTypePicker: true, Feature.formCues: false},
          reason: 'overrides outlive the level change, even one that now matches it');
      expect(app.settings.effortScale, EffortScale.rpe);
      expect(await snapshot(app), before, reason: 'a level change never rewrites the database');
      expect(app.routines.routines, hasLength(routines));
      expect(app.history.sessions, hasLength(sessions));

      // The switches now read Intermediate's defaults, and stay as set.
      expect(
          find.descendant(
              of: switchTile(Feature.formCues),
              matching: find.textContaining('Intermediate default: off · changed by you')),
          findsOneWidget);
      expect(find.text('2 custom settings: they stay when you switch level.'), findsOneWidget);
    });

    testWidgets('Cancel, or closing the sheet, keeps the level and writes nothing', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await openTraining(tester);
      final keys = {for (final k in app.prefs.getKeys()) k: app.prefs.get(k)};

      await tapLevel(tester, 'Advanced');
      expect(find.text('Switch to Advanced?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Switch to Advanced?'), findsNothing);

      await tapLevel(tester, 'Advanced');
      await tester.tapAt(const Offset(20, 20)); // the barrier
      await tester.pumpAndSettle();
      expect(find.text('Switch to Advanced?'), findsNothing);

      expect(app.training.level, ExperienceLevel.beginner);
      expect({for (final k in app.prefs.getKeys()) k: app.prefs.get(k)}, keys);
      final level = tester.widget<SegmentedButton<ExperienceLevel>>(
          find.byType(SegmentedButton<ExperienceLevel>));
      expect(level.selected, {ExperienceLevel.beginner});
    });

    testWidgets("Intermediate to Advanced: the lifter's own rest and scale stay out of the diff",
        (tester) async {
      final app = await pumpApp(tester, prefs: {
        'training.restCompoundSeconds': 150,
        'training.restOtherSeconds': 90,
        'training.effortScale': 'rir',
      });
      await openTraining(tester);
      await tapLevel(tester, 'Advanced');
      expect(find.textContaining("You'll see"), findsNothing, reason: 'the same switches');
      expect(find.textContaining('Hidden, not deleted'), findsNothing);
      // In the sheet: Training's own line under the scale says "Rate sets …" too.
      expect(find.descendant(of: find.byType(LevelSwitchSheet), matching: find.textContaining('Rate sets')),
          findsNothing, reason: 'RIR was picked by hand');
      expect(find.textContaining('Rest for new exercises'), findsNothing, reason: 'set by hand');
      expect(
          find.text('New routine exercises start at 3 × 5–8 @ RPE 8 for big lifts and '
              '3 × 8–12 for the rest.'),
          findsOneWidget);
      expect(find.text('Workout summaries leave out the score.'), findsOneWidget);
      expect(find.text("Your 1 custom setting stays; routines and history don't change."), findsOneWidget);

      await tester.tap(find.text('Switch to Advanced'));
      await tester.pumpAndSettle();
      expect(app.training.level, ExperienceLevel.advanced);
      expect(app.settings.effortScale, EffortScale.rir);
      expect((app.training.restCompoundSeconds, app.training.restOtherSeconds), (150, 90));
    });
  });

  group('Also start a program', () {
    Finder offer(String name) => find.widgetWithText(CheckboxListTile, 'Also start $name');

    testWidgets("ticked, the new level's program is installed and the lifter's routines stay",
        (tester) async {
      final app = await pumpApp(tester,
          librarySeed: bundledLibrary,
          prefs: {'training.level': 'intermediate', 'training.equipment': 'dumbbells'});
      await app.routines.save(testRoutine, testRoutineItems);
      await openTraining(tester);
      await tapLevel(tester, 'Beginner');
      expect(offer('Dumbbell Basics'), findsOneWidget, reason: 'B2 for dumbbells');
      expect(tester.widget<CheckboxListTile>(offer('Dumbbell Basics')).value, isFalse,
          reason: 'offered, never assumed');
      expect(find.text('Its 2 routines are added; yours stay.'), findsOneWidget);
      await tester.ensureVisible(offer('Dumbbell Basics'));
      await tester.tap(offer('Dumbbell Basics'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Switch to Beginner'));
      await tester.tap(find.text('Switch to Beginner'));
      await tester.pumpAndSettle();

      expect(app.training.level, ExperienceLevel.beginner);
      expect(app.routines.activeProgram?.templateId, 'beg_dumbbell');
      expect(app.routines.routines.map((r) => r.name), ['Dumbbell A', 'Dumbbell B', 'Legs'],
          reason: 'the program days first, the own routine kept');
      expect(find.text("You're on Beginner now, with Dumbbell Basics in your routines."), findsOneWidget);

      // Back to Intermediate: I3 is offered; the running B2 isn't offered again.
      await tapLevel(tester, 'Intermediate');
      expect(offer('Dumbbell Upper/Lower'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('unticked, nothing is installed; the running program is not offered again',
        (tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary, prefs: {'training.level': 'advanced'});
      await openTraining(tester);
      await tapLevel(tester, 'Beginner');
      expect(offer('Starter Full Body'), findsOneWidget);
      await tester.ensureVisible(find.text('Switch to Beginner'));
      await tester.tap(find.text('Switch to Beginner'));
      await tester.pumpAndSettle();
      expect(app.routines.routines, isEmpty);
      expect(app.routines.programs, isEmpty);
      expect(find.text("You're on Beginner now."), findsOneWidget);

      // With B1 running, going back to Beginner offers nothing.
      await ProgramInstaller(routines: app.routines, findExercise: app.library.find)
          .install(StarterPrograms.starterFullBody, WeightUnit.kg);
      await tester.pumpAndSettle();
      await tapLevel(tester, 'Advanced');
      await tester.ensureVisible(find.text('Switch to Advanced'));
      await tester.tap(find.text('Switch to Advanced'));
      await tester.pumpAndSettle();
      await tapLevel(tester, 'Beginner');
      expect(find.byType(CheckboxListTile), findsNothing, reason: 'B1 is running already');
    });
    // Training can't offer it again (the level is already Beginner, so the
    // switch sheet won't open): Try again is that plan's own start.
    testWidgets("an install that fails says so, and Try again is that plan's preview and start", (tester) async {
      // No bundled library: none of B3's exercises is there, so it can't install.
      final app = await pumpApp(tester, prefs: {'training.level': 'advanced', 'training.equipment': 'none'});
      await openTraining(tester);
      await tapLevel(tester, 'Beginner');
      await tester.ensureVisible(offer('No-Equipment Starter'));
      await tester.tap(offer('No-Equipment Starter'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Switch to Beginner'));
      await tester.tap(find.text('Switch to Beginner'));
      await tester.pumpAndSettle();
      expect(app.training.level, ExperienceLevel.beginner);
      expect(app.routines.programs, isEmpty);
      expect(
          find.text("You're on Beginner now. No-Equipment Starter couldn't be set up. Or add it from Routines › "
              'Create › Starter plan.'),
          findsOneWidget);
      expect(find.textContaining('Settings ›'), findsNothing, reason: 'Training has no way to start it');
      await tester.tap(find.widgetWithText(SnackBarAction, 'Try again'));
      await tester.pumpAndSettle();
      expect(find.byType(ProgramPreviewSheet), findsOneWidget);
    });

    testWidgets("the unticked box's edge is 3:1 on the glass card in dark mode (every palette)",
        (tester) async {
      final app = await pumpApp(tester, librarySeed: bundledLibrary, prefs: {'training.level': 'advanced'});
      await openTraining(tester);
      await tapLevel(tester, 'Beginner');
      final ios = defaultTargetPlatform == TargetPlatform.iOS;
      expect(find.byType(CupertinoCheckbox), ios ? findsOneWidget : findsNothing);
      final side = tester.widget<CheckboxListTile>(offer('Starter Full Body')).side! as WidgetStateBorderSide;
      final unticked = side.resolve(const {})!;
      expect(side.resolve(const {WidgetState.selected})!.width, 0, reason: 'ticked, the fill shows it');
      expect(unticked.width, ios ? 1.5 : 2);
      if (ios) {
        expect(tester.widget<CupertinoCheckbox>(find.byType(CupertinoCheckbox)).side, same(side),
            reason: "iOS's own default is grey at 20%");
      }
      expect(app.settings.themeMode, ThemeMode.dark);
      for (final p in [...AppPalettes.all, ...AppPalettes.chalk]) {
        final edge = offerSide(p, defaultTargetPlatform).resolve(const {})!.color;
        // The offer's GlassPanel on the glass sheet (the card at 92% over the
        // dimmed screen), and the app's other glass surfaces.
        final card = surfaces(p)['card']!;
        final sheet =
            Color.alphaBlend(card.withValues(alpha: 0.92), Color.alphaBlend(Colors.black54, p.base));
        final under = {...surfaces(p), 'offer on the sheet': Color.alphaBlend(p.glassFill, sheet)};
        for (final s in under.entries) {
          expect(contrast(edge, s.value), greaterThanOrEqualTo(3),
              reason: '${p.name} ${p.brightness.name}: the edge on ${s.key} is '
                  '${contrast(edge, s.value).toStringAsFixed(2)}:1');
        }
      }
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
  });

  group('LevelChange', () {
    test('Advanced to Beginner lists the switches that go and the ones that come', () {
      final c = LevelChange.between(ExperienceLevel.advanced, ExperienceLevel.beginner);
      expect(c.shownLine, "You'll see: form tips, suggestions used automatically.");
      expect(c.hiddenLine, 'Hidden, not deleted: rep ranges, RPE, rest per exercise, set types, '
          'strength charts.');
      expect(c.effortLine, 'Rate sets as Easy / Good / Hard instead of RPE.');
      expect(c.newItemLine, 'New routine exercises start at 3 × 10.');
      expect(c.restLine, 'Rest for new exercises: 1:30.');
      expect(c.summaryLine, 'Workout summaries show the score again.');
      expect(c.keptLine, "Routines and history don't change.");
    });

    test('the effort line reads naturally for every scale', () {
      expect(LevelChange.between(ExperienceLevel.beginner, ExperienceLevel.intermediate).effortLine,
          'Rate sets in RPE instead of Easy / Good / Hard.');
      expect(LevelChange.between(ExperienceLevel.intermediate, ExperienceLevel.advanced).effortLine, isNull,
          reason: 'RPE at both');
      expect(effortScaleWords(EffortScale.rir), 'by reps in reserve');
      expect(effortScaleName(EffortScale.rir), 'reps in reserve');
      expect(effortScaleWords(EffortScale.simple), 'as Easy / Good / Hard');
    });

    test('an override never shows as changing, whichever way it points', () {
      final c = LevelChange.between(ExperienceLevel.intermediate, ExperienceLevel.beginner,
          overrides: {Feature.strengthCharts: true, Feature.autoApplyProgression: false});
      expect(c.hidden, isNot(contains(Feature.strengthCharts)));
      expect(c.shown, [Feature.formCues]);
      expect(c.customCount, 2);
    });

    test("the new-item line is what the builder gives: the level's numbers, shaped by Advanced "
        'targets as they will be', () {
      expect(LevelChange.between(ExperienceLevel.intermediate, ExperienceLevel.advanced).newItemLine,
          'New routine exercises start at 3 × 5–8 @ RPE 8 for big lifts and 3 × 8–12 for the rest.');
      // Advanced targets turned off by hand: no range or target RPE.
      final off = {Feature.builderAdvanced: false};
      expect(
          LevelChange.between(ExperienceLevel.intermediate, ExperienceLevel.advanced, overrides: off)
              .newItemLine,
          'New routine exercises start at 3 × 5 for big lifts and 3 × 8 for the rest.');
      expect(
          LevelChange.between(ExperienceLevel.advanced, ExperienceLevel.beginner, overrides: off)
              .newItemLine,
          'New routine exercises start at 3 × 10.');
      // On by hand, a Beginner's numbers are still a fixed count.
      expect(
          LevelChange.between(ExperienceLevel.intermediate, ExperienceLevel.beginner,
              overrides: {Feature.builderAdvanced: true}).newItemLine,
          'New routine exercises start at 3 × 10.');
    });

    test('own rest on one side only: the other follows the level', () {
      final c = LevelChange.between(ExperienceLevel.intermediate, ExperienceLevel.advanced,
          ownRest: (compound: null, other: 90));
      expect(c.restLine, 'Rest for new exercises: 3:00 after big lifts, 1:30 after the rest.');
      final same = LevelChange.between(ExperienceLevel.intermediate, ExperienceLevel.advanced,
          ownRest: (compound: 120, other: 90));
      expect(same.restLine, isNull);
    });
  });

  group('the switches', () {
    testWidgets("say the level's default, override it, and reset", (tester) async {
      final app = await pumpApp(tester);
      await openTraining(tester);
      Finder reset() => find.widgetWithText(AdaptiveTextButton, 'Reset to Intermediate defaults');
      expect(tester.widget<AdaptiveTextButton>(reset()).onPressed, isNull, reason: 'nothing to reset');
      expect(find.text('Everything follows Intermediate.'), findsOneWidget);
      for (final f in Feature.values) {
        expect(switchTile(f), findsOneWidget, reason: f.name);
        final preset = f == Feature.formCues || f == Feature.autoApplyProgression ? 'off' : 'on';
        expect(
            find.descendant(
                of: switchTile(f), matching: find.textContaining('Intermediate default: $preset')),
            findsOneWidget, reason: f.name);
        expect(tester.widget<SwitchListTile>(switchTile(f)).value, preset == 'on', reason: f.name);
      }

      await toggle(tester, Feature.formCues);
      expect(app.training.isOn(Feature.formCues), isTrue);
      expect(app.prefs.getBool('training.flag.formCues'), isTrue);
      expect(
          find.descendant(
              of: switchTile(Feature.formCues), matching: find.textContaining('changed by you')),
          findsOneWidget);
      await toggle(tester, Feature.restControls);
      expect(app.prefs.getBool('training.flag.restControls'), isFalse);
      await toggle(tester, Feature.formCues);
      expect(app.prefs.containsKey('training.flag.formCues'), isFalse,
          reason: 'back to the preset: the flag follows the level again');
      expect(app.training.overrides, {Feature.restControls: false});
      expect(find.text('1 custom setting: it stays when you switch level.'), findsOneWidget);

      // A rating scale picked (in Workout) counts as custom too.
      await app.settings.setEffortScale(EffortScale.rir);
      await tester.pumpAndSettle();
      expect(app.settings.effortScale, EffortScale.rir);
      expect(find.text('2 custom settings: they stay when you switch level.'), findsOneWidget);

      await tester.ensureVisible(reset());
      await tester.tap(reset());
      await tester.pumpAndSettle();
      expect(find.text('Reset to Intermediate defaults?'), findsOneWidget);
      expect(find.text("Your 2 custom settings go back to what Intermediate shows. Routines and history "
          "don't change."), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(app.training.overrides, hasLength(1), reason: 'Cancel resets nothing');

      await tester.tap(reset());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AdaptiveTextButton, 'Reset'));
      await tester.pumpAndSettle();
      expect(find.text('Back to Intermediate defaults.'), findsOneWidget);
      expect(app.training.overrides, isEmpty);
      expect(app.settings.effortScalePicked, isFalse);
      expect(app.settings.effortScale, EffortScale.rpe);
      expect(app.prefs.getKeys().where((k) => k.startsWith('training.flag.')), isEmpty);
      expect(tester.widget<SwitchListTile>(switchTile(Feature.restControls)).value, isTrue);
      expect(tester.widget<AdaptiveTextButton>(reset()).onPressed, isNull);
    });

    testWidgets("a Beginner's switches name the Beginner default", (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await openTraining(tester);
      expect(
          find.descendant(
              of: switchTile(Feature.strengthCharts),
              matching: find.textContaining('Beginner default: off')),
          findsOneWidget);
      await toggle(tester, Feature.strengthCharts);
      expect(app.training.isOn(Feature.strengthCharts), isTrue);
      expect(app.training.level, ExperienceLevel.beginner, reason: 'a switch never changes the level');
    });
  });

  group("the 'focus' argument", () {
    const small = Size(360, 640);

    /// The scroll offset of the screen's list.
    double offset(WidgetTester tester) => tester
        .state<ScrollableState>(find.descendant(
            of: find.byType(TrainingSettingsScreen), matching: find.byType(Scrollable)).first)
        .position
        .pixels;

    bool marked(WidgetTester tester, Feature f) => tester
        .widget<FeatureSwitchTile>(find.ancestor(of: switchTile(f), matching: find.byType(FeatureSwitchTile)))
        .marked;

    testWidgets('scrolls to that switch and marks it for a moment', (tester) async {
      await pumpApp(tester, size: small);
      await openTraining(tester, arguments: {'focus': 'autoApplyProgression'});
      final row = tester.getRect(switchTile(Feature.autoApplyProgression));
      expect(offset(tester), greaterThan(0), reason: 'the last switch is below the fold');
      expect(row.top, greaterThanOrEqualTo(0));
      expect(row.bottom, lessThanOrEqualTo(small.height));
      expect(marked(tester, Feature.autoApplyProgression), isTrue);
      expect(marked(tester, Feature.formCues), isFalse);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(marked(tester, Feature.autoApplyProgression), isFalse, reason: 'the mark fades');
    });

    testWidgets('using suggestions says it calibrates a first workout, with Easy / Good / Hard only (F234)',
        (tester) async {
      const note = 'With Easy / Good / Hard, a first workout finds your weight from your ratings.';
      await pumpApp(tester, size: small, prefs: {'training.level': 'beginner'});
      await openTraining(tester);
      expect(find.textContaining(note), findsOneWidget);
      expect(find.textContaining("finishing updates your routine's targets"), findsOneWidget);
      await tapLevel(tester, 'Intermediate');
      await tester.tap(find.text('Switch to Intermediate'));
      await tester.pumpAndSettle();
      expect(find.textContaining(note), findsNothing, reason: 'RPE: no calibration');
    });

    testWidgets('takes the Feature itself (openTrainingSettings)', (tester) async {
      await pumpApp(tester, size: small);
      unawaited(openTrainingSettings(tester.element(find.byType(MainShell)), focus: Feature.strengthCharts));
      await tester.pumpAndSettle();
      expect(marked(tester, Feature.strengthCharts), isTrue);
      final row = tester.getRect(switchTile(Feature.strengthCharts));
      expect(row.bottom, lessThanOrEqualTo(small.height));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('none, or a name this build does not know, opens at the top', (tester) async {
      await pumpApp(tester, size: small);
      for (final arguments in [null, {'focus': 'nonsense'}, {'focus': 7}]) {
        await openTraining(tester, arguments: arguments);
        expect(offset(tester), 0, reason: '$arguments');
        for (final f in Feature.values) {
          expect(marked(tester, f), isFalse, reason: '$arguments ${f.name}');
        }
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(focusFrom(Feature.formCues), Feature.formCues);
      expect(focusFrom('formCues'), Feature.formCues);
      expect(focusFrom(null), isNull);
    });
  });

  group('how you train', () {
    testWidgets('days a week, equipment and the weight steps are stored', (tester) async {
      final app = await pumpApp(tester);
      await openTraining(tester);
      expect(find.text('3 days'), findsOneWidget, reason: 'until answered');

      await tester.ensureVisible(find.byType(Slider));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Slider), const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(app.training.daysPerWeek, 6);
      expect(app.prefs.getInt('training.daysPerWeek'), 6);
      expect(find.text('6 days'), findsOneWidget);
      await tester.drag(find.byType(Slider), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(app.training.daysPerWeek, 2);

      await tester.ensureVisible(segment<EquipmentAccess>('Dumbbells'));
      await tester.pumpAndSettle();
      await tester.tap(segment<EquipmentAccess>('Dumbbells'));
      await tester.pumpAndSettle();
      expect(app.training.equipment, EquipmentAccess.dumbbells);
      expect(app.prefs.getString('training.equipment'), 'dumbbells');

      final steps = find.byType(SegmentedButton<double>);
      expect(steps, findsNWidgets(2), reason: 'dumbbells, then machines and cables');
      for (final (row, label) in [(steps.first, '2 kg'), (steps.last, '2.5 kg')]) {
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: row, matching: find.text(label)));
        await tester.pumpAndSettle();
      }
      expect((app.training.dumbbellStepKg, app.training.machineStepKg), (2.0, 2.5));
      expect(app.prefs.getDouble('training.dumbbellStepKg'), 2.0);
    });

    testWidgets('the weekly goal moves with the days while it equals them', (tester) async {
      // Onboarding's plan page added a goal of the 3 days answered.
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner', 'training.daysPerWeek': 3});
      await savePushPullLegs(app);
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 3);
      await app.goals.add(type: GoalType.targetOneRepMax, targetValue: 100, exerciseId: 'seed-back-squat');
      await openTraining(tester);
      expect(find.text('For your weekly goal and the plans that fit it.'), findsOneWidget);

      await tester.ensureVisible(find.byType(Slider));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Slider), const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(app.training.daysPerWeek, 6);
      expect(app.goals.weekly!.targetValue, 6, reason: 'it followed every step of the drag');
      await tester.drag(find.byType(Slider), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(app.goals.weekly!.targetValue, 2);
      // Written, not only in memory; the 1RM goal untouched.
      await app.goals.load();
      expect(app.goals.goals.map((g) => (g.type, g.targetValue)).toSet(),
          {(GoalType.weeklySessionCount, 2.0), (GoalType.targetOneRepMax, 100.0)});

      // Home's week bar (under Training settings) counts towards it.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('0 of 2 workouts'), findsOneWidget);
    });

    testWidgets('a weekly goal of their own stays, and the caption says where it lives',
        (tester) async {
      final app = await pumpApp(tester, prefs: {'training.daysPerWeek': 3});
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 5);
      await openTraining(tester);
      expect(find.textContaining('Your weekly goal of 5 workouts is your own'), findsOneWidget);
      // Trends' goal form, here: a link to the Trends tab can't switch tabs
      // from a pushed page.
      await tester.ensureVisible(find.widgetWithText(AdaptiveTextButton, 'Edit weekly goal'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AdaptiveTextButton, 'Edit weekly goal'));
      await tester.pumpAndSettle();
      expect(find.text('Edit goal'), findsOneWidget);
      await tester.tapAt(const Offset(20, 20)); // the barrier
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(Slider));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Slider), const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(app.training.daysPerWeek, 6);
      expect(app.goals.weekly!.targetValue, 5);
      await tester.drag(find.byType(Slider), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(app.goals.weekly!.targetValue, 5, reason: 'passing 5 on the way down took nothing');
    });

    testWidgets('with no weekly goal the slider adds none', (tester) async {
      final app = await pumpApp(tester);
      await openTraining(tester);
      await tester.ensureVisible(find.byType(Slider));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Slider), const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(app.training.daysPerWeek, 6);
      expect(app.goals.goals, isEmpty);
    });

    testWidgets('a screen reader hears days a week, not a percentage, on both platforms',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, prefs: {'training.daysPerWeek': 4});
      await app.goals.add(type: GoalType.weeklySessionCount, targetValue: 4);
      await openTraining(tester);
      final slider = find.byType(Slider);
      expect(
          tester.getSemantics(slider),
          isSemantics(
            label: 'Days a week',
            value: '4 days a week',
            increasedValue: '5 days a week',
            decreasedValue: '3 days a week',
            isSlider: true,
            hasIncreaseAction: true,
            hasDecreaseAction: true,
          ));
      expect(find.bySemanticsLabel(RegExp('%')), findsNothing);

      // Adjusting it as a screen reader does moves the goal too.
      tester.semantics.performAction(find.semantics.byLabel('Days a week'), SemanticsAction.increase);
      await tester.pumpAndSettle();
      expect(app.training.daysPerWeek, 5);
      expect(app.goals.weekly!.targetValue, 5);
      expect(
          tester.getSemantics(slider),
          isSemantics(
            label: 'Days a week',
            value: '5 days a week',
            increasedValue: '6 days a week',
            decreasedValue: '4 days a week',
          ));
      semantics.dispose();
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('in pounds the steps are fixed, and say so', (tester) async {
      await pumpApp(tester, prefs: {'settings.unit': 'lb'});
      await openTraining(tester);
      expect(find.byType(SegmentedButton<double>), findsNothing);
      expect(find.textContaining('In pounds, dumbbells move 5 lb'), findsOneWidget);
      expect(find.textContaining('kilograms'), findsNothing, reason: 'no "switch the app to kg" advice');
    });

    testWidgets("equipment goes by the plans' names: segments when they fit, chips that wrap when they don't",
        (tester) async {
      final app = await pumpApp(tester);
      await openTraining(tester);
      for (final label in ['Full gym', 'Dumbbells', 'No equipment']) {
        expect(segment<EquipmentAccess>(label), findsOneWidget, reason: label);
      }
      expect(find.text('None'), findsNothing, reason: 'read like "not set"');

      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedButton<EquipmentAccess>), findsNothing, reason: '"No equipm…" at 200%');
      final none = find.widgetWithText(ChoiceChip, 'No equipment');
      await tester.ensureVisible(none);
      await tester.pumpAndSettle();
      await tester.tap(none);
      await tester.pumpAndSettle();
      expect(app.training.equipment, EquipmentAccess.none);
      expect(tester.widget<ChoiceChip>(none).selected, isTrue);
    });

    testWidgets('rating follows the level until picked, in Settings › Workout', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await openSettingsGroup(tester, SettingsGroup.workout);
      final rating = tester.widget<SegmentedButton<EffortScale>>(find.byType(SegmentedButton<EffortScale>));
      expect(rating.selected, {EffortScale.simple});
      expect(app.settings.effortScalePicked, isFalse);
      // No redundant echo line under the segmented bar.
      expect(find.textContaining('Rate sets '), findsNothing);
    });

    testWidgets('Rate each set in Workout opens the guide to the one picked, and hides it when Off',
        (tester) async {
      await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await openSettingsGroup(tester, SettingsGroup.workout);
      for (final (label, guide, title) in [
        ('Feel', 'Effort guide', 'How did that set feel?'),
        ('RPE', 'RPE guide', 'RPE: how hard was that set?'),
        ('RIR', 'RIR guide', 'RIR: how many reps were left?'),
      ]) {
        await tester.tap(segment<EffortScale>(label));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(AdaptiveTextButton, guide));
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget, reason: label);
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();
      }
      await tester.tap(segment<EffortScale>('Off'));
      await tester.pumpAndSettle();
      expect(find.textContaining(' guide'), findsNothing, reason: 'no scale, no guide');
    }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('My gym active chip is tappable with check icon and high-contrast label (A-12)',
        (tester) async {
      await pumpApp(tester, proOnSale: true);
      await openTraining(tester);
      final chipFinder = find.widgetWithText(ChoiceChip, 'My gym');
      await tester.scrollUntilVisible(chipFinder, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      final chip = tester.widget<ChoiceChip>(chipFinder);
      expect(chip.selected, isTrue);
      expect(chip.onSelected, isNotNull, reason: 'never disabled grey text');
      expect(find.descendant(of: chipFinder, matching: find.byIcon(Icons.check_rounded)), findsOneWidget);

      await tester.tap(chipFinder);
      await tester.pumpAndSettle();
      expect(find.text('Your equipment and weight steps below apply to this gym.'), findsOneWidget);
    });
  });

  group('readiness (roadmap §4.10, LevelAdvisor)', () {
    int daysAgo(int d) => DateTime.now().subtract(Duration(days: d)).millisecondsSinceEpoch;

    testWidgets('a new Beginner: how far there is to go, and what the rule asks', (tester) async {
      await pumpApp(tester, prefs: {'training.level': 'beginner', 'training.levelSetAt': daysAgo(15)});
      await openTraining(tester);
      expect(find.text('Toward Intermediate: 2 of 6 weeks · 0 of 12 workouts · 0 of 2 lifts stalled'),
          findsOneWidget);
      expect(find.textContaining('Intermediate fits after 6 weeks and 12 workouts, once 2 lifts stall'),
          findsOneWidget);
      expect(find.textContaining('it never happens by itself'), findsOneWidget);
    });

    testWidgets('ready: why, from the history and the controls turned on by hand; recomputed as they change',
        (tester) async {
      final app = await pumpApp(tester, prefs: {
        'training.level': 'beginner',
        'training.levelSetAt': daysAgo(50),
        'training.flag.restControls': true,
      });
      for (var i = 0; i < 12; i++) {
        await logFinished(app, null, ago: Duration(days: 2 + i * 3));
      }
      await openTraining(tester);
      expect(find.text('Toward Intermediate: 0 of 2 lifts stalled'), findsOneWidget,
          reason: 'the floors are met; one control on is not two');
      await toggle(tester, Feature.strengthCharts);
      expect(
          find.text('Ready for Intermediate: 12 workouts in 7 weeks, and you turned on rest controls and '
              'strength charts yourself.'),
          findsOneWidget);
    });

    testWidgets('Intermediate is measured toward Advanced; Advanced has no line', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate', 'training.levelSetAt': daysAgo(3)});
      await openTraining(tester);
      expect(find.text('Toward Advanced: 0 of 16 weeks · 0 of 40 workouts · no sets in the last 4 weeks'),
          findsOneWidget);
      await logFinished(app, null, ago: const Duration(days: 1));
      await tester.pumpAndSettle();
      expect(find.text('Toward Advanced: 0 of 16 weeks · 1 of 40 workouts · RPE on 0 of 1 set in 4 weeks (half needed)'),
          findsOneWidget, reason: 'History changed: worked out again');

      await app.training.setLevel(ExperienceLevel.advanced);
      await tester.pumpAndSettle();
      expect(find.textContaining('Toward'), findsNothing);
      expect(find.textContaining('Ready for'), findsNothing);
    });
  });

  group('suggestions on your own routines (roadmap §4.7)', () {
    Finder suggestions() => find.widgetWithText(SwitchListTile, 'Suggestions on your own routines');

    testWidgets('Intermediate and Advanced can turn them on or off here; Beginners always have them',
        (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate'});
      await openTraining(tester);
      await tester.ensureVisible(suggestions());
      expect(tester.widget<SwitchListTile>(suggestions()).value, isFalse, reason: 'not answered: off');
      await tester.tap(suggestions());
      await tester.pumpAndSettle();
      expect(app.training.suggestOwnRoutines, isTrue);
      expect(app.training.suggestOwnRoutinesAsked, isTrue, reason: 'answered here, so never asked');
      await tester.tap(suggestions());
      await tester.pumpAndSettle();
      expect(app.training.suggestOwnRoutines, isFalse);

      await app.training.setLevel(ExperienceLevel.beginner);
      await tester.pumpAndSettle();
      expect(suggestions(), findsNothing);
      await app.training.setLevel(ExperienceLevel.advanced);
      await tester.pumpAndSettle();
      expect(suggestions(), findsOneWidget);
    });
  });

  testWidgets('lays out at 200% on a 360 × 640 phone, the switch sheet too', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, size: const Size(360, 640), prefs: {'training.level': 'beginner'});
    await openTraining(tester);
    final list = tester.state<ScrollableState>(
        find.descendant(of: find.byType(TrainingSettingsScreen), matching: find.byType(Scrollable)).first);
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    list.position.jumpTo(0);
    await tester.pumpAndSettle();
    await tapLevel(tester, 'Advanced');
    expect(find.text('Switch to Advanced?'), findsOneWidget);
    final sheet = find.descendant(of: find.byType(LevelSwitchSheet), matching: find.byType(Scrollable));
    final sheetList = tester.state<ScrollableState>(sheet.first);
    sheetList.position.jumpTo(sheetList.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Switch to Advanced'), findsOneWidget);
    // A RenderFlex overflow anywhere would have failed the test by now.
  }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
}
