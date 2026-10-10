// The exercise detail (hevy-reference H18, logging.md §18): Summary | History
// | How to. Its four ways in (the library's row and the picker's ⓘ, Trends'
// records, a workout card's name and thumbnail), the chart's metrics and
// 3M / 1Y / All, the records with medals, the Set records to 20 reps with
// grey estimates, the History tab, a Beginner's simpler view, the volume
// settings that moved here, and the guidelines, large text and contrast.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workout_tracker/app_routes.dart';
import 'package:workout_tracker/db/repositories/exercise_repository.dart';
import 'package:workout_tracker/db/repositories/session_repository.dart';
import 'package:workout_tracker/models/body_measurement.dart';
import 'package:workout_tracker/models/exercise.dart';
import 'package:workout_tracker/models/exercise_tracking.dart';
import 'package:workout_tracker/models/experience_level.dart';
import 'package:workout_tracker/models/muscle.dart';
import 'package:workout_tracker/models/routine.dart';
import 'package:workout_tracker/models/routine_exercise.dart';
import 'package:workout_tracker/models/set_entry.dart';
import 'package:workout_tracker/models/set_type.dart';
import 'package:workout_tracker/models/workout_session.dart';
import 'package:workout_tracker/screens/active_session_screen.dart';
import 'package:workout_tracker/screens/exercise_detail_screen.dart';
import 'package:workout_tracker/screens/exercise_library_screen.dart';
import 'package:workout_tracker/screens/main_shell.dart';
import 'package:workout_tracker/state/live_workout.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/utils/units.dart';
import 'package:workout_tracker/widgets/custom_exercise_actions.dart';
import 'package:workout_tracker/widgets/exercise_demo.dart';
import 'package:workout_tracker/widgets/glass_nav_bar.dart';
import 'package:workout_tracker/widgets/muscle_map.dart';
import 'package:workout_tracker/widgets/session/exercise_card.dart';
import 'package:workout_tracker/widgets/session_tile.dart';

import '../support/contrast.dart';
import '../support/fonts.dart';
import '../support/harness.dart';

const _squat = 'seed-back-squat';

/// The squat with the dataset's muscles (the core seeds take them from the
/// asset, which the harness doesn't load).
Future<void> _squatMuscles(Database db) => db.update(
      'exercises',
      {
        'primary_muscles': jsonEncode(['quadriceps']),
        'secondary_muscles': jsonEncode(['glutes', 'hamstrings']),
      },
      where: 'id = ?',
      whereArgs: [_squat],
    );

var _logged = 0;

/// When [_log] dates a workout [daysAgo] days back.
DateTime _start(int daysAgo) => DateTime.now().subtract(Duration(days: daysAgo, hours: 1));

/// A finished workout [daysAgo] days back with [sets] of (exercise, reps,
/// kg, type).
Future<WorkoutSession> _log(AppHarness app, int daysAgo, List<(String, int, double, SetType)> sets,
    {String? name}) async {
  final id = 'detail-${_logged++}';
  final start = _start(daysAgo);
  await app.sessions.insertSession(WorkoutSession(id: id, date: start, durationSeconds: 0, name: name));
  for (final (i, (exercise, reps, kg, type)) in sets.indexed) {
    await app.sessions.insertSet(SetEntry(
      id: '$id-$i',
      sessionId: id,
      exerciseId: exercise,
      actualReps: reps,
      actualWeight: kg,
      setNumber: i + 1,
      setType: type,
    ));
  }
  await app.sessions.finishSession(id, 3600, start.add(const Duration(hours: 1)));
  await app.history.load();
  return app.history.sessions.firstWhere((s) => s.id == id);
}

/// Squats a month ago, two weeks ago and 6 months ago, with a warm-up, a
/// drop set and a high-rep set.
Future<void> _squats(AppHarness app) async {
  await _log(app, 180, [(_squat, 5, 80, SetType.normal)]);
  await _log(app, 30, [
    (_squat, 10, 60, SetType.warmup),
    (_squat, 5, 100, SetType.normal),
    (_squat, 15, 60, SetType.normal),
  ]);
  await _log(app, 14, [
    (_squat, 3, 110, SetType.normal),
    (_squat, 12, 90, SetType.drop),
  ]);
}

Future<void> _open(WidgetTester tester, AppHarness app, String id,
    {ExerciseDetailTab tab = ExerciseDetailTab.summary}) async {
  unawaited(openExerciseDetail(tester.element(find.byType(MainShell)), app.library.find(id)!, tab: tab));
  await tester.pumpAndSettle();
  expect(find.byType(ExerciseDetailScreen), findsOneWidget);
}

Finder _inDetail(Finder f) => find.descendant(of: find.byType(ExerciseDetailScreen), matching: f);

/// The tab on screen's list (the tab view itself scrolls sideways, and the
/// other tabs are kept alive off screen).
Finder get _list => _inDetail(find.byWidgetPredicate(
        (w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical))
    .hitTestable()
    .first;

ExerciseDetailTab _tabShown(WidgetTester tester) => ExerciseDetailTab
    .values[DefaultTabController.of(tester.element(find.byType(TabBarView))).index];

Future<void> _tab(WidgetTester tester, String name) async {
  await tester.tap(find.widgetWithText(Tab, name));
  await tester.pumpAndSettle();
}

/// Brings the Summary's Set records into view and opens them.
Future<void> _openSetRecords(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.text('Set records'), 300,
      scrollable: _list);
  await tester.tap(find.text('Set records'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  group('the ways in', () {
    testWidgets('the library\'s row opens it on Summary, a named route with the exercise', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.descendant(of: find.byType(GlassNavBar), matching: find.text('Routines')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'Exercises'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'squat');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back Squat').last);
      await tester.pumpAndSettle();

      final route = ModalRoute.of(tester.element(find.byType(ExerciseDetailScreen)))!;
      expect(route.settings.name, AppRoutes.exerciseDetail);
      expect((route.settings.arguments! as Map)['exerciseId'], _squat);
      expect(_tabShown(tester), ExerciseDetailTab.summary);
      expect(_inDetail(find.descendant(of: find.byType(AppBar), matching: find.text('Back Squat'))), findsOneWidget);
      expect(find.text('No sets of it yet'), findsOneWidget, reason: 'nothing logged');
    });

    testWidgets('the picker\'s ⓘ opens it without picking, and its ⋮ knows who holds the exercise',
        (tester) async {
      await pumpApp(tester, seed: (db) => db.insert('exercises', {
            'id': 'band', 'name': 'Band Pull Apart', 'muscle_group': 'Shoulders',
            'equipment_type': 'Band', 'is_custom': 1,
          }));
      final picked = pickExercises(tester.element(find.byType(MainShell)), holder: ExerciseHolder.routineBuilder);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'band pull');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('About Band Pull Apart'));
      await tester.pumpAndSettle();
      expect(_tabShown(tester), ExerciseDetailTab.summary);
      expect((ModalRoute.of(tester.element(find.byType(ExerciseDetailScreen)))!.settings.arguments! as Map)['holder'],
          ExerciseHolder.routineBuilder);
      expect(find.textContaining('outside the routine editor'), findsOneWidget);

      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseLibraryScreen), findsOneWidget, reason: 'back in the picker');
      expect(find.text('Add 1 exercise'), findsNothing, reason: 'previewing picks nothing');
      Navigator.of(tester.element(find.byType(ExerciseLibraryScreen))).pop();
      await tester.pumpAndSettle();
      expect(await picked, anyOf(isNull, isEmpty));
    });

    testWidgets('Trends\' records open it, and so do a Beginner\'s Best sets', (tester) async {
      final app = await pumpApp(tester);
      await _squats(app);
      final shell = tester.element(find.descendant(of: find.byType(MainShell), matching: find.byType(Scaffold)).first);
      MainShell.goTo(shell, AppTab.trends);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'Lifts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back Squat').last);
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseDetailScreen), findsOneWidget);
      expect(_tabShown(tester), ExerciseDetailTab.summary);
      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();

      await app.training.setLevel(ExperienceLevel.beginner);
      await tester.pumpAndSettle();
      expect(find.text('Best sets'), findsOneWidget);
      await tester.tap(find.text('Back Squat').last);
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseDetailScreen), findsOneWidget);
    });

    testWidgets('in a workout the card\'s name opens Summary; its thumbnail opens How to, held by the workout',
        (tester) async {
      await pumpSession(tester);
      final card = find.byType(SessionExerciseCard).first;
      await tester.tap(find.descendant(of: card, matching: find.text('Back Squat')));
      await tester.pumpAndSettle();
      expect(find.byType(ExerciseDetailScreen), findsOneWidget);
      expect(_tabShown(tester), ExerciseDetailTab.summary);
      expect((ModalRoute.of(tester.element(find.byType(ExerciseDetailScreen)))!.settings.arguments! as Map)['holder'],
          ExerciseHolder.workout);
      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.bySemanticsLabel('Details for Back Squat'));
      await tester.pumpAndSettle();
      expect(_tabShown(tester), ExerciseDetailTab.howTo);
      expect(find.text('Machine photo'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
    });

    testWidgets("'/exercise' reads its exercise, tab and holder", (tester) async {
      await pumpApp(tester);
      unawaited(Navigator.of(tester.element(find.byType(MainShell))).pushNamed(AppRoutes.exerciseDetail,
          arguments: {'exerciseId': _squat, 'tab': ExerciseDetailTab.history}));
      await tester.pumpAndSettle();
      final screen = tester.widget<ExerciseDetailScreen>(find.byType(ExerciseDetailScreen));
      expect((screen.exerciseId, screen.initialTab, screen.holder), (_squat, ExerciseDetailTab.history, null));
      expect(_tabShown(tester), ExerciseDetailTab.history);
    });
  });

  group('Summary', () {
    testWidgets('its muscles on the map, named in words for a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, seed: _squatMuscles);
      await _open(tester, app, _squat);
      expect(find.byType(MuscleMap), findsOneWidget);
      expect(find.text('Primary: Quads'), findsOneWidget);
      expect(find.text('Secondary: Glutes, Hamstrings'), findsOneWidget);
      expect(find.semantics.byLabel('Muscles worked. Primary: Quads. Secondary: Glutes, Hamstrings.'), findsOne);
      final map = tester.widget<MuscleMap>(find.byType(MuscleMap));
      expect(map.shades, {
        Muscle.quadriceps: MuscleShade.full,
        Muscle.glutes: MuscleShade.light,
        Muscle.hamstrings: MuscleShade.light,
      });
      semantics.dispose();
    });

    testWidgets('it leads with the demo frames (H18); the steps stay on How to', (tester) async {
      final app = await pumpApp(tester, seed: (db) => db.update(
            'exercises',
            {
              // The app's bundled frames: nothing to download.
              'demo_images': jsonEncode(['Barbell_Squat/0.jpg', 'Barbell_Squat/1.jpg']),
              'instructions': jsonEncode(['Brace', 'Squat']),
            },
            where: 'id = ?',
            whereArgs: [_squat],
          ));
      await _open(tester, app, _squat);
      final demo = _inDetail(find.byType(ExerciseDemo));
      expect(demo, findsOneWidget);
      expect(tester.widget<ExerciseDemo>(demo).showSteps, isFalse);
      final name = find.descendant(of: find.byType(TabBarView), matching: find.text('Back Squat'));
      expect(tester.getTopLeft(demo).dy, lessThan(tester.getTopLeft(name).dy),
          reason: 'above the name, as Hevy has it');
      expect(find.textContaining('How to do it'), findsNothing);
      await _tab(tester, 'How to');
      expect(find.textContaining('How to do it · 2 steps'), findsOneWidget);
    });

    testWidgets('without demo frames none; without muscle data there is no map', (tester) async {
      final app = await pumpApp(tester);
      await _open(tester, app, _squat);
      expect(find.byType(MuscleMap), findsNothing);
      expect(find.byType(ExerciseDemo), findsNothing);
    });

    testWidgets('the chart: the latest value and its day, the metric chips, and 3M / 1Y / All', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester);
      await _squats(app);
      await _open(tester, app, _squat);
      expect(find.text('110 kg'), findsWidgets, reason: 'the heaviest, two weeks ago');
      for (final chip in ['Heaviest weight', 'e1RM', 'Best set volume', 'Session volume', 'Reps']) {
        expect(find.widgetWithText(ChoiceChip, chip), findsOneWidget, reason: chip);
      }
      expect(find.semantics.byLabel(RegExp(r'^Heaviest weight over the last 3 months, 2 workouts: from 100 kg')),
          findsOne);
      expect(find.text('+10 kg since ${DateFormat.MMMd().format(_start(30))}'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Session volume'));
      await tester.pumpAndSettle();
      // 5 × 100 + 15 × 60 (the warm-up left out), then 3 × 110 + 12 × 90 (a
      // drop set counts in volume).
      expect(find.semantics.byLabel(RegExp(r'^Session volume over the last 3 months, 2 workouts: '
          r'from 1400 kg .* to 1410 kg')), findsOne);

      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel(RegExp(r'^Session volume over all time, 3 workouts')), findsOne);
      semantics.dispose();
    });

    testWidgets('nothing in the last 3 months opens on All', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester);
      await _log(app, 200, [(_squat, 5, 80, SetType.normal)]);
      await _log(app, 120, [(_squat, 5, 85, SetType.normal)]);
      await _open(tester, app, _squat);
      expect(find.semantics.byLabel(RegExp(r'^Heaviest weight over all time, 2 workouts')), findsOne);
      await tester.tap(find.text('3M'));
      await tester.pumpAndSettle();
      expect(find.text('No workouts with it in the last 3 months.'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('personal records with medals, each with its day, and how they are counted', (tester) async {
      final app = await pumpApp(tester);
      await _squats(app);
      await _open(tester, app, _squat);
      await tester.scrollUntilVisible(find.text('Best session volume'), 300,
          scrollable: _list);
      for (final r in ['Heaviest weight', 'Best estimated 1RM', 'Best set volume', 'Best session volume']) {
        expect(find.text(r), findsWidgets, reason: r);
      }
      expect(find.byIcon(Icons.emoji_events_rounded), findsNWidgets(4));
      expect(find.text('1410 kg'), findsOneWidget);
      await tester.tap(find.byTooltip('How records are counted'));
      await tester.pumpAndSettle();
      expect(find.textContaining('warm-ups and drop sets don\'t'), findsOneWidget);
    });

    testWidgets('Set records: at least r reps, rows 13–15 from the 15-rep set, grey estimates after (§18.3)',
        (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester);
      await _squats(app);
      await _open(tester, app, _squat);
      await _openSetRecords(tester);
      // 110 × 3, 100 × 5, 80 × 5 long ago, 60 × 15; the warm-up (60 × 10)
      // and the drop set (90 × 12) are left out, or rows 6–12 would be 90.
      expect(find.semantics.byLabel(RegExp(r'^3 reps: 110 kg, ')), findsOne);
      expect(find.semantics.byLabel(RegExp(r'^4 reps: 100 kg, a set of 5 reps')), findsOne);
      expect(find.semantics.byLabel(RegExp(r'^6 reps: 60 kg, a set of 15 reps')), findsOne);
      await tester.scrollUntilVisible(find.text('20 reps'), 300, scrollable: _list);
      await tester.ensureVisible(find.text('20 reps'));
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel(RegExp(r'^13 reps: 60 kg, a set of 15 reps')), findsOne);
      expect(find.semantics.byLabel(RegExp(r'^15 reps: 60 kg, ')), findsOne);
      expect(find.semantics.byLabel(RegExp(r'^16 reps: about .* kg, estimated$')), findsOne);
      expect(find.semantics.byLabel(RegExp(r'^20 reps: about .* kg, estimated$')), findsOne);
      expect(find.semantics.byLabel(RegExp(r'^15 reps: about')), findsNothing, reason: 'estimates fill empty rows only');
      expect(find.text('est.'), findsNWidgets(5));
      expect(find.textContaining('Grey rows are estimates'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a Beginner sees no estimated maxes: no e1RM chip or record, no estimate rows', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'beginner'});
      await _squats(app);
      await _open(tester, app, _squat);
      expect(find.widgetWithText(ChoiceChip, 'e1RM'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Heaviest weight'), findsOneWidget);
      await _openSetRecords(tester);
      expect(find.text('Best estimated 1RM'), findsNothing);
      expect(find.text('est.'), findsNothing);
      expect(find.textContaining('Grey rows'), findsNothing);
      expect(find.text('15 reps'), findsOneWidget, reason: 'the rows done stay');
    });

    testWidgets('bodyweight work: Hevy\'s chips for it, and its volume counts the weigh-in of the day',
        (tester) async {
      final app = await pumpApp(tester, seed: (db) => db.insert('exercises', {
            'id': 'pullup', 'name': 'Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Bodyweight',
            'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
          }));
      await app.body.add(
          kind: MeasurementKind.weight, value: 80, measuredAt: DateTime.now().subtract(const Duration(days: 40)));
      await _log(app, 7, [('pullup', 10, 0, SetType.normal), ('pullup', 5, 10, SetType.normal)]);
      await _open(tester, app, 'pullup');
      for (final chip in ['Most reps', 'Session reps', 'Session volume', 'Added weight']) {
        expect(find.widgetWithText(ChoiceChip, chip), findsOneWidget, reason: chip);
      }
      expect(find.widgetWithText(ChoiceChip, 'e1RM'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Session volume'));
      await tester.pumpAndSettle();
      expect(find.text('1250 kg'), findsWidgets, reason: '80 × 10 + 90 × 5');
    });
  });

  // The merge of main (P5b) into p8ui: the routine's next workout of the
  // exercise, in the summary's words, on Summary.
  group('Summary: Next time', () {
    final legs = Routine(id: 'r-legs', name: 'Leg Day', createdAt: DateTime(2026));
    RoutineExercise squatItem({ProgressionRule? rule}) => RoutineExercise(
          id: 'i-squat',
          routineId: legs.id,
          exerciseId: _squat,
          targetSets: 3,
          targetReps: 5,
          targetWeight: 100,
          orderInRoutine: 0,
          progression: rule,
        );
    Future<void> squatsAt100(AppHarness app) =>
        _log(app, 3, [for (var i = 0; i < 3; i++) (_squat, 5, 100.0, SetType.normal)]);
    Future<void> scrollTo(WidgetTester tester, Finder f) async {
      await tester.scrollUntilVisible(f, 200, scrollable: _list);
      await tester.pumpAndSettle();
    }

    testWidgets("a routine's rule: what its next workout starts with, and why", (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate'});
      await app.routines.save(legs, [squatItem(rule: ProgressionRule.linear)]);
      await squatsAt100(app);
      await _open(tester, app, _squat);
      await scrollTo(tester, _inDetail(find.text('105 kg × 5 · +5 kg')));
      expect(_inDetail(find.text('Next time')), findsOneWidget);
      expect(_inDetail(find.text('Leg Day')), findsOneWidget, reason: 'named by its routine');
      expect(_inDetail(find.text('Last time 3 × 5 at 100 kg: every rep. Next is 105 kg.')), findsOneWidget,
          reason: 'the workout card\'s words, about last time');
      expect(find.bySemanticsLabel(RegExp(r'^Leg Day next time: 105 kg × 5\. Last time')), findsOneWidget);
      semantics.dispose();
    });

    testWidgets("an Intermediate's own routine: nothing until they opt in, then reps first", (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate'});
      await app.routines.save(legs, [squatItem()]);
      await squatsAt100(app);
      await _open(tester, app, _squat);
      expect(_inDetail(find.text('Next time', skipOffstage: false)), findsNothing);

      await app.training.setSuggestOwnRoutines(true);
      await tester.pumpAndSettle();
      await scrollTo(tester, _inDetail(find.text('100 kg × 6 · +1 rep a set')));
      expect(_inDetail(find.text('Leg Day')), findsOneWidget);
    });

    testWidgets('no routine, a rule of none, or no history: no section', (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate'});
      await squatsAt100(app);
      await _open(tester, app, _squat);
      expect(_inDetail(find.text('Next time', skipOffstage: false)), findsNothing, reason: 'in no routine');
      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();

      await app.routines.save(legs, [squatItem(rule: ProgressionRule.none)]);
      await _open(tester, app, _squat);
      expect(_inDetail(find.text('Next time', skipOffstage: false)), findsNothing, reason: 'rule none');
      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();

      await app.routines.save(legs, [
        squatItem(),
        RoutineExercise(
            id: 'i-bench', routineId: legs.id, exerciseId: 'seed-bench-press', targetSets: 3, targetReps: 5,
            targetWeight: 60, orderInRoutine: 1, progression: ProgressionRule.linear),
      ]);
      await _open(tester, app, 'seed-bench-press');
      expect(_inDetail(find.text('Next time', skipOffstage: false)), findsNothing,
          reason: 'never done: a first time says nothing new here');
    });

    // The merge's review: kept alive in the Summary's list.
    testWidgets('scrolled out of view and back, it stays laid out and is not read again', (tester) async {
      late _CountingPlans repo;
      final app = await pumpApp(tester,
          size: const Size(360, 640),
          prefs: {'training.level': 'intermediate'},
          sessionRepository: (db) => repo = _CountingPlans(db));
      await app.routines.save(legs, [squatItem(rule: ProgressionRule.linear)]);
      await _squats(app);
      await squatsAt100(app);
      await _open(tester, app, _squat);
      final row = find.descendant(
          of: find.byType(ExerciseDetailScreen),
          matching: find.text('105 kg × 5 · +5 kg', skipOffstage: false),
          skipOffstage: false);
      await scrollTo(tester, row);
      final reads = repo.reads;
      expect(reads, 1, reason: 'one read for the page');
      final position = tester.state<ScrollableState>(_list).position;
      final at = position.pixels;

      // Set records open (20 rows) and read to their end, then back up to
      // the chart at the top: each time the section is far out of view.
      await _openSetRecords(tester);
      for (final to in [position.maxScrollExtent, 0.0]) {
        position.jumpTo(to);
        await tester.pumpAndSettle();
        expect(find.text('Next time'), findsNothing, reason: 'out of view at $to');
        expect(row, findsOneWidget, reason: 'kept at $to, not rebuilt from nothing');
      }

      // Back to where it was.
      position.jumpTo(at);
      await tester.pump();
      expect(_inDetail(find.text('105 kg × 5 · +5 kg')), findsOneWidget,
          reason: 'laid out on the first frame back, so nothing above it jumps');
      await tester.pumpAndSettle();
      expect(repo.reads, reads, reason: 'the history is not read again');
    });

    testWidgets("a routine with a workout under way lists none: that workout is its next", (tester) async {
      final lowerA = Routine(id: 'r-lower-a', name: 'Lower A', createdAt: DateTime(2026));
      final s = await pumpSession(tester,
          routine: lowerA,
          items: [squatItem(rule: ProgressionRule.linear).copyWith(id: 'i-lower-a', routineId: lowerA.id)],
          prefs: {'training.level': 'intermediate'},
          beforeStart: (app) async {
            await app.routines.save(legs, [squatItem(rule: ProgressionRule.linear)]);
            await squatsAt100(app);
          });
      Future<void> openAndExpect({required bool lowerAListed}) async {
        await _open(tester, s.app, _squat);
        await scrollTo(tester, _inDetail(find.text('Leg Day')));
        expect(_inDetail(find.text('Lower A', skipOffstage: false)), lowerAListed ? findsOneWidget : findsNothing);
        Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
        await tester.pumpAndSettle();
      }

      LiveWorkout live() => tester.element(find.byType(MainShell)).read<LiveWorkout>();

      // Minimised after a set: kept, and one of History's open workouts.
      await tester.tap(find.text('Log set 1'));
      await tester.pumpAndSettle();
      final id = s.controller.session.id;
      await tester.tap(find.byTooltip('Minimise workout'));
      await tester.pumpAndSettle();
      expect(live().keptRoutineId, lowerA.id);
      expect(s.app.history.inProgress.single.routineId, lowerA.id);
      await openAndExpect(lowerAListed: false);

      // Left open when the app was closed (no longer in memory): resumed
      // from Home, it is still Lower A's next workout.
      live().end();
      expect(live().keptRoutineId, isNull);
      expect(s.app.history.inProgress.single.id, id);
      await openAndExpect(lowerAListed: false);

      // Finished: Lower A's next workout is a new one again.
      await s.app.sessions.finishSession(id, 3600, DateTime.now());
      await s.app.history.load();
      expect(s.app.history.inProgress, isEmpty);
      await openAndExpect(lowerAListed: true);
    });

    testWidgets("Edit… changes the exercise's step: the suggestion follows at once", (tester) async {
      final app = await pumpApp(tester, prefs: {'training.level': 'intermediate'});
      final row = await app.library
          .addCustom(name: 'Seated Cable Row', muscleGroup: MuscleGroups.back, equipmentType: 'Cable');
      await app.routines.save(legs, [
        RoutineExercise(
            id: 'i-row', routineId: legs.id, exerciseId: row.id, targetSets: 3, targetReps: 10,
            targetWeight: 40, orderInRoutine: 0, progression: ProgressionRule.linear),
      ]);
      await _log(app, 3, [for (var i = 0; i < 3; i++) (row.id, 10, 40.0, SetType.normal)]);
      await _open(tester, app, row.id);
      await scrollTo(tester, _inDetail(find.text('45 kg × 10 · +5 kg')));

      await app.library.updateCustom(row.id, equipmentType: 'Dumbbell');
      await tester.pumpAndSettle();
      await scrollTo(tester, _inDetail(find.text('42.5 kg × 10 · +2.5 kg')));
      expect(_inDetail(find.text('45 kg × 10 · +5 kg', skipOffstage: false)), findsNothing);
    });

    testWidgets('lays out at 200% on a 360 × 640 phone', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester, size: const Size(360, 640), prefs: {'training.level': 'intermediate'});
      await app.routines.save(legs, [squatItem(rule: ProgressionRule.linear)]);
      await squatsAt100(app);
      await _open(tester, app, _squat);
      await scrollTo(tester, _inDetail(find.text('Last time 3 × 5 at 100 kg: every rep. Next is 105 kg.')));
      expect(tester.takeException(), isNull);
    });
  });

  group('History', () {
    testWidgets('each workout with it, newest first, its sets numbered as the workout does; tap to open',
        (tester) async {
      final app = await pumpApp(tester);
      await _squats(app);
      await _log(app, 3, [('seed-bench-press', 5, 60, SetType.normal)], name: 'Bench only');
      await _open(tester, app, _squat, tab: ExerciseDetailTab.history);
      final cards = find.descendant(of: find.byType(ExerciseDetailScreen), matching: find.textContaining(' · '));
      expect(cards, findsNWidgets(3), reason: 'the bench-only workout isn\'t listed');
      final firstDate = tester.getTopLeft(find.textContaining(DateFormat('EEE, MMM d, y').format(_start(14)))).dy;
      expect(firstDate, lessThan(tester.getTopLeft(find.textContaining(DateFormat('EEE, MMM d, y').format(_start(30)))).dy));
      expect(find.text('W'), findsOneWidget);
      expect(find.text('D'), findsOneWidget);
      expect(find.text('60 kg × 10'), findsOneWidget, reason: 'the warm-up, shown');
      expect(find.text('100 kg × 5'), findsOneWidget);
      expect(find.text('Bench only'), findsNothing);

      await tester.tap(find.text('100 kg × 5'));
      await tester.pumpAndSettle();
      expect(find.text('Tap a set to correct it.'), findsOneWidget, reason: 'the workout\'s own sheet');
      expect(find.text('Repeat workout'), findsOneWidget, reason: 'no workout running');
    });

    testWidgets('opened in a workout, a past workout has no Repeat workout: one workout screen at a time',
        (tester) async {
      await pumpSession(tester, beforeStart: (app) => _log(app, 3, [(_squat, 5, 100, SetType.normal)]));
      await tester.tap(find.descendant(of: find.byType(SessionExerciseCard).first, matching: find.text('Back Squat')));
      await tester.pumpAndSettle();
      await _tab(tester, 'History');
      await tester.tap(find.text('100 kg × 5'));
      await tester.pumpAndSettle();
      expect(find.text('Tap a set to correct it.'), findsOneWidget);
      expect(find.text('Repeat workout'), findsNothing);
      expect(find.text('Save as routine'), findsOneWidget, reason: 'keeping it as a plan starts nothing');
      expect(find.byType(ActiveSessionScreen, skipOffstage: false), findsOneWidget);
    });

    testWidgets('both sides of a single-side set share its number', (tester) async {
      final app = await pumpApp(tester);
      final start = _start(2);
      await app.sessions.insertSession(WorkoutSession(id: 'uni', date: start, durationSeconds: 0));
      for (final (i, (n, side, type)) in [
        (1, Side.left, SetType.warmup),
        (2, Side.left, SetType.normal),
        (2, Side.right, SetType.normal),
        (3, Side.left, SetType.normal),
        (3, Side.right, SetType.normal),
      ].indexed) {
        await app.sessions.insertSet(SetEntry(
            id: 'uni-$i', sessionId: 'uni', exerciseId: 'seed-bicep-curl', actualReps: 10,
            actualWeight: 12, setNumber: n, side: side, setType: type));
      }
      await app.sessions.finishSession('uni', 3600, start.add(const Duration(hours: 1)));
      await app.history.load();
      await _open(tester, app, 'seed-bicep-curl', tab: ExerciseDetailTab.history);
      expect(find.text('W'), findsOneWidget);
      expect(find.text('1'), findsNWidgets(2));
      expect(find.text('2'), findsNWidgets(2));
      expect(find.text('3'), findsNothing);
      expect(find.text('Left'), findsNWidgets(3));
    });

    testWidgets('a set reads as its exercise is logged', (tester) async {
      const bodyweight = Exercise(
          id: 'p', name: 'P', muscleGroup: 'Back', equipmentType: 'Bodyweight', tracking: ExerciseTracking.bodyweight);
      const assisted = Exercise(
          id: 'a', name: 'A', muscleGroup: 'Back', equipmentType: 'Machine', tracking: ExerciseTracking.assisted);
      const run =
          Exercise(id: 'r', name: 'R', muscleGroup: 'Legs', equipmentType: 'Other', tracking: ExerciseTracking.cardio);
      SetEntry s(int reps, double kg, {int? seconds, double? meters}) => SetEntry(
          id: 'x', sessionId: 's', exerciseId: 'x', actualReps: reps, actualWeight: kg, setNumber: 1,
          durationSeconds: seconds, distanceM: meters);
      expect(setSummary(s(12, 0), bodyweight, WeightUnit.kg), '12 reps');
      expect(setSummary(s(8, 10), bodyweight, WeightUnit.kg), '+10 kg × 8');
      expect(setSummary(s(8, 20), assisted, WeightUnit.kg), '−20 kg × 8');
      expect(setSummary(s(0, 0, seconds: 1500, meters: 5250), run, WeightUnit.kg), '5.25 km · 25:00');
      expect(setSummary(s(5, 100), const Exercise(id: 'b', name: 'B', muscleGroup: 'Chest', equipmentType: 'Barbell'),
          WeightUnit.lb), '220.5 lb × 5');
    });

    testWidgets('nothing logged says so', (tester) async {
      final app = await pumpApp(tester);
      await _open(tester, app, _squat, tab: ExerciseDetailTab.history);
      expect(find.text('Not in a workout yet'), findsOneWidget);
    });
  });

  group('How to: how its volume counts', () {
    testWidgets('a dumbbell exercise\'s weight can be per dumbbell: stored, and volume doubles', (tester) async {
      final app = await pumpApp(tester);
      await _log(app, 0, [('seed-bicep-curl', 10, 12, SetType.normal)]);
      await _open(tester, app, 'seed-bicep-curl', tab: ExerciseDetailTab.howTo);
      await tester.scrollUntilVisible(find.text('Weight is per dumbbell'), 300,
          scrollable: _list);
      await tester.tap(find.text('Weight is per dumbbell'));
      await tester.pumpAndSettle();
      final stored = (await ExerciseRepository(app.db.db).getAll()).singleWhere((e) => e.id == 'seed-bicep-curl');
      expect(stored.loadCount, 2);
      expect(app.library.find('seed-bicep-curl')!.loadCount, 2);

      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();
      // Home's week and the workout's tile: 2 × 12 × 10.
      expect(find.descendant(of: find.byType(SessionTile), matching: find.text('240 kg')), findsOneWidget);
    });

    testWidgets('a library bodyweight exercise shows its share; a custom one takes 0 / 50 / 65 / 100%',
        (tester) async {
      final app = await pumpApp(tester, seed: (db) async {
        await db.insert('exercises', {
          'id': 'dips', 'name': 'My Dips', 'muscle_group': 'Chest', 'equipment_type': 'Bodyweight',
          'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 0.0,
        });
        await db.insert('exercises', {
          'id': 'libpush', 'name': 'Library Push-up', 'muscle_group': 'Chest', 'equipment_type': 'Bodyweight',
          'is_custom': 0, 'tracking': 'bodyweight', 'bodyweight_factor': 0.65,
        });
      });
      await _open(tester, app, 'libpush', tab: ExerciseDetailTab.howTo);
      await tester.scrollUntilVisible(find.text('Volume'), 300, scrollable: _list);
      expect(find.text('Counts 65% of your body weight plus added weight'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, '65%'), findsNothing, reason: 'the library\'s share');
      Navigator.of(tester.element(find.byType(ExerciseDetailScreen))).pop();
      await tester.pumpAndSettle();

      await _open(tester, app, 'dips', tab: ExerciseDetailTab.howTo);
      await tester.scrollUntilVisible(find.widgetWithText(ChoiceChip, '100%'), 300,
          scrollable: _list);
      expect(find.textContaining('Counts only added weight'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '100%'));
      await tester.pumpAndSettle();
      expect(find.text('Counts 100% of your body weight plus added weight'), findsOneWidget);
      final stored = (await ExerciseRepository(app.db.db).getAll()).singleWhere((e) => e.id == 'dips');
      expect(stored.bodyweightFactor, 1.0);
      expect(() => app.library.setBodyweightFactor('libpush', 1), throwsArgumentError);
    });

    testWidgets('Settings\' switch off says the body weight isn\'t counted now', (tester) async {
      final app = await pumpApp(tester, prefs: {'settings.bodyweightInVolume': false}, seed: (db) => db.insert(
            'exercises', {
              'id': 'pullup', 'name': 'Pull-up', 'muscle_group': 'Back', 'equipment_type': 'Bodyweight',
              'is_custom': 1, 'tracking': 'bodyweight', 'bodyweight_factor': 1.0,
            }));
      await _open(tester, app, 'pullup', tab: ExerciseDetailTab.howTo);
      await tester.scrollUntilVisible(find.textContaining('isn\'t counted now'), 300,
          scrollable: _list);
      expect(find.textContaining('Settings › Body profile'), findsOneWidget);
    });
  });

  testWidgets('a deleted custom exercise closes its screen', (tester) async {
    final app = await pumpApp(tester, seed: (db) => db.insert('exercises', {
          'id': 'band', 'name': 'Band Pull Apart', 'muscle_group': 'Shoulders',
          'equipment_type': 'Band', 'is_custom': 1,
        }));
    await _open(tester, app, 'band');
    await tester.tap(find.byTooltip('More for Band Pull Apart'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.byType(ExerciseDetailScreen), findsNothing);
    expect(app.library.find('band'), isNull);
  });

  group('accessibility', () {
    testWidgets('every tab meets the tap-target and label guidelines', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester, seed: _squatMuscles);
      await _squats(app);
      await _open(tester, app, _squat);
      Future<void> check(String where) async {
        for (final g in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
          await expectLater(tester, meetsGuideline(g), reason: '$where: ${g.description}');
        }
      }

      await check('Summary');
      await _openSetRecords(tester);
      await check('Set records');
      await _tab(tester, 'History');
      await check('History');
      await _tab(tester, 'How to');
      await check('How to');
      semantics.dispose();
    });

    testWidgets('lays out at 200% on a 360 × 640 phone', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await pumpApp(tester, size: const Size(360, 640), seed: _squatMuscles);
      await _squats(app);
      await _open(tester, app, _squat);
      for (final tab in ['Summary', 'History', 'How to']) {
        await _tab(tester, tab);
        if (tab == 'Summary') await _openSetRecords(tester);
        final list = tester.state<ScrollableState>(_list);
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
      }
      // A RenderFlex overflow anywhere would have failed the test by now.
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

    for (final p in [...AppPalettes.all, ...AppPalettes.chalk]) {
      testWidgets('records and set records read in ${p.name} ${p.brightness.name}', (tester) async {
        final app = await pumpApp(tester, prefs: {
          'settings.theme': p.id,
          'settings.themeMode': p.brightness.name,
        });
        await _squats(app);
        await _open(tester, app, _squat);
        await _openSetRecords(tester);
        expectReadableText(tester, find.text('est.'), p);
        expectReadableText(tester, find.textContaining('≈'), p);
        expectReadableText(tester, find.text('Best session volume'), p);
        expectReadableText(tester, find.textContaining('from 15 reps'), p);
      });
    }
  });
}

/// Counts `SessionPlanner.load`'s history reads: the exercise page's "Next
/// time" is the only reader on it.
class _CountingPlans extends SessionRepository {
  _CountingPlans(super.db);

  var reads = 0;

  @override
  Future<Map<String, List<SetEntry>>> recentSetsFor(Set<String> exerciseIds,
      {int maxSessions = 6, String? routineId}) {
    reads++;
    return super.recentSetsFor(exerciseIds, maxSessions: maxSessions, routineId: routineId);
  }
}
